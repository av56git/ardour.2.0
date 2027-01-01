
#include <glibmm/fileutils.h>
#include <glibmm/miscutils.h>

#include <stdexcept>

#include "pbd/textreceiver.h"
#include "pbd/file_utils.h"
#include "ardour/session.h"
#include "ardour/audioengine.h"
#include "ardour/buffer_manager.h"
#include "ardour/thread_buffers.h"
#include "ardour/smf_source.h"
#include "ardour/midi_model.h"

#include "test_util.h"

#include "session_test.h"

CPPUNIT_TEST_SUITE_REGISTRATION (SessionTest);

using namespace std;
using namespace ARDOUR;
using namespace PBD;

void
SessionTest::new_session ()
{
	const string session_name("test_session");
	std::string new_session_dir = Glib::build_filename (new_test_output_dir(), session_name);

	CPPUNIT_ASSERT (!Glib::file_test (new_session_dir, Glib::FILE_TEST_EXISTS));

	create_and_start_dummy_backend ();

	ARDOUR::Session* new_session = load_session (new_session_dir, "test_session");

	CPPUNIT_ASSERT (new_session);

	delete new_session;
	stop_and_destroy_backend ();
}

void
SessionTest::new_session_from_template ()
{
	const string session_name("two_tracks");
	const string session_template_dir_name("2 Track-template");

	std::string new_session_dir = Glib::build_filename (new_test_output_dir(), session_name);

	CPPUNIT_ASSERT (!Glib::file_test (new_session_dir, Glib::FILE_TEST_EXISTS));

	std::string session_template_dir = test_search_path ().front ();
	session_template_dir = Glib::build_filename (session_template_dir, "2 Track-template");

	CPPUNIT_ASSERT (Glib::file_test (session_template_dir, Glib::FILE_TEST_IS_DIR));

	Session* new_session = 0;
	BusProfile* bus_profile = 0;

	create_and_start_dummy_backend ();

	// create a new session based on session template
	new_session = new Session (*AudioEngine::instance (), new_session_dir, session_name,
				bus_profile, session_template_dir);

	CPPUNIT_ASSERT (new_session);

	delete new_session;
	stop_and_destroy_backend ();

	// keep the same audio backend
	create_and_start_dummy_backend ();

	Session* template_session = 0;

	// reopen same session to check that it opens without error
	template_session = new Session (*AudioEngine::instance (), new_session_dir, session_name);

	CPPUNIT_ASSERT (template_session);

	delete template_session;
	stop_and_destroy_backend ();
}

void
SessionTest::open_session_utf8_path ()
{
	std::vector<std::string> utf8_strings;

	get_utf8_test_strings (utf8_strings);

	CPPUNIT_ASSERT (!utf8_strings.empty());

	const string test_dir = new_test_output_dir ("open_session_utf8_path");

	for (std::vector<std::string>::const_iterator i = utf8_strings.begin (); i != utf8_strings.end ();
	     ++i) {

		const string session_name (*i);
		std::string new_session_dir = Glib::build_filename (test_dir, session_name);
		bool new_session_failed = false;

		CPPUNIT_ASSERT (!Glib::file_test (new_session_dir, Glib::FILE_TEST_EXISTS));

		create_and_start_dummy_backend ();

		ARDOUR::Session* session = 0;

		try {
			session = new Session (*AudioEngine::instance(), new_session_dir, session_name);

			CPPUNIT_ASSERT (session);

		} catch(...) {
			new_session_failed = true;

			std::cerr << "Failed to create new session using name : " << *i << std::endl;
		}

		delete session;
		session = 0;
		stop_and_destroy_backend ();

		CPPUNIT_ASSERT (!new_session_failed);

		if (new_session_failed) break;

		create_and_start_dummy_backend ();

		bool open_session_failed = false;

		try {
			// reopen same session to check that it opens without error
			session = new Session (*AudioEngine::instance (), new_session_dir, session_name);

			CPPUNIT_ASSERT (session);
		} catch (...) {
			open_session_failed = true;

			std::cerr << "Failed to open session using name : " << *i << std::endl;
		}

		delete session;
		session = 0;
		stop_and_destroy_backend ();

		CPPUNIT_ASSERT (!open_session_failed);

		if (open_session_failed) break;
	}

}

void
SessionTest::rename_snapshot ()
{
	string const dir = Glib::build_filename (new_test_output_dir (), "Original");
	create_and_start_dummy_backend ();
	Session* session = load_session (dir, "Original");
	CPPUNIT_ASSERT (session);
	CPPUNIT_ASSERT_EQUAL (0, session->save_state ("Take"));
	CPPUNIT_ASSERT_EQUAL (0, session->save_state ("Mix"));
	string const take = Glib::build_filename (dir, "Take.ardour");
	string const mix = Glib::build_filename (dir, "Mix.ardour");
	string const before = Glib::file_get_contents (mix);
	session->rename_state ("Take", "Mix");
	CPPUNIT_ASSERT_EQUAL (before, Glib::file_get_contents (mix));
	CPPUNIT_ASSERT (Glib::file_test (take, Glib::FILE_TEST_IS_REGULAR));
	session->rename_state ("Take", "Original");
	session->rename_state ("Take", "bad/name");
	CPPUNIT_ASSERT (Glib::file_test (take, Glib::FILE_TEST_IS_REGULAR));
	session->rename_state ("Take", "Final");
	CPPUNIT_ASSERT (!Glib::file_test (take, Glib::FILE_TEST_EXISTS));
	CPPUNIT_ASSERT (Glib::file_test (Glib::build_filename (dir, "Final.ardour"), Glib::FILE_TEST_IS_REGULAR));
	delete session;
	stop_and_destroy_backend ();
}

void
SessionTest::pan_buffers_grow ()
{
	/* A larger process block needs more samples even at the same width. */
	std::unique_ptr<ThreadBuffers, decltype (&BufferManager::put_thread_buffers)> buffers (
	    BufferManager::get_thread_buffers (), BufferManager::put_thread_buffers);
	CPPUNIT_ASSERT (buffers.get ());
	ChanCount const channels (DataType::AUDIO, 2);
	buffers->ensure_buffers (channels, 256);
	uint32_t const larger = buffers->npan_samples + 4096;
	buffers->ensure_buffers (channels, larger);
	CPPUNIT_ASSERT (buffers->npan_samples >= larger);
	CPPUNIT_ASSERT (buffers->npan_buffers >= 2);
	for (uint32_t channel = 0; channel < 2; ++channel) {
		buffers->pan_automation_buffer[channel][larger - 1] = 0;
	}
}

void
SessionTest::preserve_disabled_scripts ()
{
	string const dir = Glib::build_filename (new_test_output_dir (), "Scripts");
	string const path = Glib::build_filename (dir, "Scripts.ardour");
	create_and_start_dummy_backend ();
	std::unique_ptr<Session> session (load_session (dir, "Scripts"));
	CPPUNIT_ASSERT_EQUAL (0, session->save_state ());
	session.reset ();
	stop_and_destroy_backend ();

	XMLTree original;
	CPPUNIT_ASSERT (original.read (path));
	XMLNode* script = original.root ()->child ("Script");
	CPPUNIT_ASSERT (script);
	/* A fresh serialization would lose this extra property. */
	script->set_property ("test-marker", "preserve");
	CPPUNIT_ASSERT (original.write ());

	create_and_start_dummy_backend ();
	bool const previous = Session::get_disable_lua_scripts ();
	Session::set_disable_lua_scripts (true);
	session.reset (load_session (dir, "Scripts"));
	/* Opening another session with scripts enabled must not affect this save. */
	Session::set_disable_lua_scripts (false);
	CPPUNIT_ASSERT (session->lua_scripts_disabled ());
	CPPUNIT_ASSERT_EQUAL (0, session->save_state ("Copy"));
	session.reset ();
	Session::set_disable_lua_scripts (previous);
	stop_and_destroy_backend ();

	XMLTree saved;
	CPPUNIT_ASSERT (saved.read (Glib::build_filename (dir, "Copy.ardour")));
	XMLNode* copy = saved.root ()->child ("Script");
	CPPUNIT_ASSERT (copy);
	CPPUNIT_ASSERT (*copy == *script);
}
