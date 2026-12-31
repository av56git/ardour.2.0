/*
 * Copyright (C) 2015-2019 Robin Gareus <robin@gareus.org>
 *
 * This program is free software; you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation; either version 2 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License along
 * with this program; if not, write to the Free Software Foundation, Inc.,
 * 51 Franklin Street, Fifth Floor, Boston, MA 02110-1301 USA.
 */

#include <iostream>
#include <cstdlib>
#if defined COMPILER_MSVC && defined WAF_BUILD
#include "msvc/getopt.h"
#else
#include <getopt.h>
#endif
#include <glibmm.h>
#include <glib/gstdio.h>
#include <cerrno>

#include "common.h"

#include "pbd/basename.h"
#include "pbd/enumwriter.h"
#include "pbd/file_utils.h"
#include "ardour/file_source.h"

#include "ardour/broadcast_info.h"
#include "ardour/export_handler.h"
#include "ardour/export_status.h"
#include "ardour/export_timespan.h"
#include "ardour/export_channel_configuration.h"
#include "ardour/export_format_specification.h"
#include "ardour/export_filename.h"
#include "ardour/route.h"
#include "ardour/session_metadata.h"
#include "ardour/broadcast_info.h"

#include "pbd/i18n.h"

using namespace std;
using namespace ARDOUR;
using namespace SessionUtils;

struct ExportSettings
{
	ExportSettings ()
		: _samplerate (0)
		, _sample_format (ExportFormatBase::SF_16)
		, _normalize (false)
		, _bwf (false)
	{}

	std::string samplerate () const
	{
		stringstream ss;
		ss << _samplerate;
		return ss.str();
	}

	std::string sample_format () const
	{
		return enum_2_string (_sample_format);
	}

	std::string normalize () const
	{
		return _normalize ? "true" : "false";
	}

	std::string bwf () const
	{
		return _bwf ? "true" : "false";
	}

	int _samplerate;
	ExportFormatBase::SampleFormat _sample_format;
	bool _normalize;
	bool _bwf;
};

static bool
is_session_source (Session& session, std::string const& path)
{
	bool found = false;
#ifdef PLATFORM_WINDOWS
	/* The Windows CRT does not provide a usable inode number. */
	Glib::ustring const target = Glib::ustring (PBD::canonical_path (path)).casefold ();
#endif
	session.foreach_source ([&] (std::shared_ptr<Source> source) {
		if (found) {
			return;
		}
		auto file = std::dynamic_pointer_cast<FileSource> (source);
		if (!file) {
			return;
		}
#ifdef PLATFORM_WINDOWS
		found = target == Glib::ustring (PBD::canonical_path (file->path ())).casefold ();
#else
		found = PBD::equivalent_paths (path, file->path ());
#endif
	});
	return found;
}

/* ExportHandler removes incomplete files on failure. Keep the previous
 * mix outside its reach until the new WAV is closed and ready to rename. */
class PendingExport
{
public:
	explicit PendingExport (std::string const& path)
		: destination (path)
	{}

	~PendingExport ()
	{
		if (!temporary.empty ()) {
			g_unlink (temporary.c_str ());
		}
		if (!folder.empty ()) {
			g_rmdir (folder.c_str ());
		}
	}

	bool prepare (ExportFilename& filename)
	{
		GStatBuf st;
		replacing = g_lstat (destination.c_str (), &st) == 0;
		if (replacing) {
			if (!S_ISREG (st.st_mode)) {
				errno = EINVAL;
				return false;
			}
			if (g_access (destination.c_str (), 2) != 0) {
				return false;
			}
			mode = st.st_mode & 0777;
		} else if (errno != ENOENT) {
			return false;
		}

		std::string pattern = Glib::build_filename (filename.get_folder (), ".ardour-export-XXXXXX");
		if (!g_mkdtemp (&pattern[0])) {
			return false;
		}
		folder.swap (pattern);
		temporary = Glib::build_filename (folder, Glib::path_get_basename (destination));
		filename.set_folder (folder);
		return true;
	}

	bool publish ()
	{
		if (replacing && g_chmod (temporary.c_str (), mode) != 0) {
			return false;
		}
		if (g_rename (temporary.c_str (), destination.c_str ()) != 0) {
			return false;
		}
		temporary.clear ();
		return true;
	}

private:
	std::string const destination;
	std::string folder;
	std::string temporary;
	bool replacing = false;
	int mode = 0;
};

static int export_session (Session *session,
		std::string outfile,
		ExportSettings const& settings)
{
	ExportTimespanPtr tsp = session->get_export_handler()->add_timespan();
	std::shared_ptr<ExportChannelConfiguration> ccp = session->get_export_handler()->add_channel_config();
	std::shared_ptr<ARDOUR::ExportFilename> fnp = session->get_export_handler()->add_filename();
	std::shared_ptr<ARDOUR::BroadcastInfo> b;

	XMLTree tree;

	tree.read_buffer(std::string (
"<?xml version=\"1.0\" encoding=\"UTF-8\"?>"
"<ExportFormatSpecification name=\"UTIL-WAV-EXPORT\" id=\"b1280899-0459-4aef-9dc9-7e2277fa6d24\">"
"  <Encoding id=\"F_WAV\" type=\"T_Sndfile\" extension=\"wav\" name=\"WAV\" has-sample-format=\"true\" channel-limit=\"256\"/>"
"  <SampleRate rate=\""+ settings.samplerate () +"\"/>"
"  <SRCQuality quality=\"SRC_SincBest\"/>"
"  <EncodingOptions>"
"    <Option name=\"sample-format\" value=\"" + settings.sample_format () + "\"/>"
"    <Option name=\"dithering\" value=\"D_None\"/>"
"    <Option name=\"tag-metadata\" value=\"true\"/>"
"    <Option name=\"tag-support\" value=\"false\"/>"
"    <Option name=\"broadcast-info\" value=\"" + settings.bwf () +"\"/>"
"  </EncodingOptions>"
"  <Processing>"
"    <Normalize enabled=\""+ settings.normalize () +"\" target=\"0\"/>"
"    <Silence>"
"      <Start>"
"        <Trim enabled=\"false\"/>"
"        <Add enabled=\"false\">"
"          <Duration format=\"Timecode\" hours=\"0\" minutes=\"0\" seconds=\"0\" frames=\"0\"/>"
"        </Add>"
"      </Start>"
"      <End>"
"        <Trim enabled=\"false\"/>"
"        <Add enabled=\"false\">"
"          <Duration format=\"Timecode\" hours=\"0\" minutes=\"0\" seconds=\"0\" frames=\"0\"/>"
"        </Add>"
"      </End>"
"    </Silence>"
"  </Processing>"
"</ExportFormatSpecification>"
	).c_str());

	std::shared_ptr<ExportFormatSpecification> fmp = session->get_export_handler()->add_format(*tree.root());

	/* set up range */
	samplepos_t start, end;
	start = session->current_start_sample();
	end   = session->current_end_sample();
	if (end <= start) {
		cerr << "Export failed: empty session range.\n";
		return -1;
	}
	tsp->set_range (start, end);
	tsp->set_range_id ("session");

	/* add master outs as default */
	auto master = session->master_out ();
	auto master_out = master ? master->output () : nullptr;
	if (!master_out || !master_out->n_ports ().n_audio ()) {
		cerr << _("Export Util: No Master Out Ports to Connect for Audio Export") << endl;
		return -1;
	}

	for (uint32_t n = 0; n < master_out->n_ports().n_audio(); ++n) {
		PortExportChannel * channel = new PortExportChannel ();
		channel->add_port (master_out->audio (n));
		ExportChannelPtr chan_ptr (channel);
		ccp->register_channel (chan_ptr);
	}

	/* output filename */
	if (outfile.empty ()) {
		tsp->set_name ("session");
	} else {
		std::string dirname = Glib::path_get_dirname (outfile);
		std::string basename = Glib::path_get_basename (outfile);

		if (basename.size() > 4 && !basename.compare (basename.size() - 4, 4, ".wav")) {
			basename = PBD::basename_nosuffix (basename);
		}

		fnp->set_folder(dirname);
		tsp->set_name (basename);
	}

	/* set broadcast info */
	if (settings._bwf) {
		b.reset (new BroadcastInfo);
		b->set_from_session (*session, tsp->get_start ());
	}

	fnp->set_timespan (tsp);
	fnp->include_label = false;
	std::string const destination = fnp->get_path (fmp);
	if (Glib::file_test (destination, Glib::FILE_TEST_EXISTS) && is_session_source (*session, destination)) {
		cerr << "Cannot overwrite a session source: " << destination << endl;
		return -1;
	}
	PendingExport output (destination);
	if (!output.prepare (*fnp)) {
		cerr << "Cannot prepare " << destination << ": " << g_strerror (errno) << endl;
		return -1;
	}
	cout << "* Writing " << destination << endl;

	/* do audio export */
	fmp->set_soundcloud_upload(false);
	session->get_export_handler()->add_export_config (tsp, ccp, fmp, fnp, b);

	if (0 != session->get_export_handler()->do_export()) {
		cerr << "Export failed to start.\n";
		return -1;
	}

	std::shared_ptr<ARDOUR::ExportStatus> status = session->get_export_status ();

	// TODO trap SIGINT -> status->abort();

	while (status->running ()) {
		double progress = 0.0;
		switch (status->active_job) {
		case ExportStatus::Normalizing:
			progress = ((float) status->current_postprocessing_cycle) / status->total_postprocessing_cycles;
			printf ("* Normalizing %.1f%%      \r", 100. * progress); fflush (stdout);
			break;
		case ExportStatus::Exporting:
			progress = ((float) status->processed_samples_current_timespan) / status->total_samples_current_timespan;
			printf ("* Exporting Audio %.1f%%  \r", 100. * progress); fflush (stdout);
			break;
		default:
			printf ("* Exporting...            \r");
			break;
		}
		Glib::usleep (1000000);
	}
	printf("\n");

	bool const failed = status->aborted () || status->errors ();
	status->finish (TRS_UI);
	if (failed) {
		cerr << "Export failed or was cancelled.\n";
		return -1;
	}

	if (!output.publish ()) {
		cerr << "Cannot save " << destination << ": " << g_strerror (errno) << endl;
		return -1;
	}

	printf ("* Done.\n");
	return 0;
}

static void usage () {
	// help2man compatible format (standard GNU help-text)
	printf (UTILNAME " - export an ardour session from the commandline.\n\n");
	printf ("Usage: " UTILNAME " [ OPTIONS ] <session-dir> <session/snapshot-name>\n\n");
	printf ("Options:\n\
  -b, --bitdepth <depth>     set export-format (16, 24, 32, float)\n\
  -B, --broadcast            include broadcast wave header\n\
  -h, --help                 display this help and exit\n\
  -n, --normalize            normalize signal level (to 0dBFS)\n\
  -o, --output  <file>       export output file name\n\
  -s, --samplerate <rate>    samplerate to use\n\
  -V, --version              print version information and exit\n\
\n");
	printf ("\n\
This tool exports the session-range of a given ardour-session to a wave file,\n\
using the master-bus outputs.\n\
By default a 16bit signed .wav file at session-rate is exported.\n\
If the no output-file is given, the session's export dir is used.\n\
\n\
Note: the tool expects a session-name without .ardour file-name extension.\n\
\n");

	printf ("Report bugs to <https://tracker.ardour.org/>\n"
	        "Website: <https://ardour.org/>\n");
	::exit (EXIT_SUCCESS);
}

int main (int argc, char* argv[])
{
	ExportSettings settings;
	std::string outfile;

	const char *optstring = "b:Bhno:s:V";

	const struct option longopts[] = {
		{ "bitdepth",   1, 0, 'b' },
		{ "broadcast",  0, 0, 'B' },
		{ "help",       0, 0, 'h' },
		{ "normalize",  0, 0, 'n' },
		{ "output",     1, 0, 'o' },
		{ "samplerate", 1, 0, 's' },
		{ "version",    0, 0, 'V' },
		{ 0, 0, 0, 0 }
	};

	int c = 0;
	while (EOF != (c = getopt_long (argc, argv,
					optstring, longopts, (int *) 0))) {
		switch (c) {

			case 'b':
				if (!strcmp (optarg, "16")) {
					settings._sample_format = ExportFormatBase::SF_16;
				} else if (!strcmp (optarg, "24")) {
					settings._sample_format = ExportFormatBase::SF_24;
				} else if (!strcmp (optarg, "32")) {
					settings._sample_format = ExportFormatBase::SF_32;
				} else if (!strcmp (optarg, "float")) {
					settings._sample_format = ExportFormatBase::SF_Float;
				} else {
					cerr << "Invalid bit depth (expected 16, 24, 32 or float).\n";
					return EXIT_FAILURE;
				}
				break;

			case 'B':
				settings._bwf = true;
				break;

			case 'n':
				settings._normalize = true;
				break;

			case 'o':
				outfile = optarg;
				break;

			case 's':
				{
					char* end = nullptr;
					long const sr = strtol (optarg, &end, 10);
					if (*end == 0 && sr >= 8000 && sr <= 192000) {
						settings._samplerate = sr;
					} else {
						cerr << "Invalid sample rate (expected 8000 to 192000 Hz).\n";
						return EXIT_FAILURE;
					}
				}
				break;

			case 'V':
				printf ("ardour-utils version %s\n\n", VERSIONSTRING);
				printf ("Copyright (C) GPL 2015,2017 Robin Gareus <robin@gareus.org>\n");
				exit (EXIT_SUCCESS);
				break;

			case 'h':
				usage ();
				break;

			default:
				cerr << "Error: unrecognized option. See --help for usage information.\n";
				::exit (EXIT_FAILURE);
				break;
		}
	}

	if (optind + 2 > argc) {
		cerr << "Error: Missing parameter. See --help for usage information.\n";
		::exit (EXIT_FAILURE);
	}

	SessionUtils::init(false);
	Session* s = 0;

	s = SessionUtils::load_session (argv[optind], argv[optind+1]);

	if (settings._samplerate == 0) {
		settings._samplerate = s->nominal_sample_rate ();
	}

	int result = EXIT_FAILURE;
	try {
		if (export_session (s, outfile, settings) == 0) {
			result = EXIT_SUCCESS;
		}
	} catch (std::exception const& e) {
		cerr << "Export failed: " << e.what () << endl;
	} catch (Glib::Error const& e) {
		cerr << "Export failed: " << e.what () << endl;
	}

	SessionUtils::unload_session(s);
	SessionUtils::cleanup();

	return result;
}
