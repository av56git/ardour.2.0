
#include <cppunit/TestFixture.h>
#include <cppunit/extensions/HelperMacros.h>

class SessionTest : public CppUnit::TestFixture
{
	CPPUNIT_TEST_SUITE (SessionTest);
	CPPUNIT_TEST (pan_buffers_grow);
	CPPUNIT_TEST (new_session);
	CPPUNIT_TEST (rename_snapshot);
	CPPUNIT_TEST (preserve_disabled_scripts);
	CPPUNIT_TEST (new_session_from_template);
	CPPUNIT_TEST (open_session_utf8_path);
	CPPUNIT_TEST_SUITE_END ();

public:

	void pan_buffers_grow ();
	void new_session ();
	void rename_snapshot ();
	void preserve_disabled_scripts ();
	void new_session_from_template ();
	void open_session_utf8_path ();
};
