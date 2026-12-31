#include "mutex_test.h"
#include <cppunit/TestAssert.h>
#include <thread>

CPPUNIT_TEST_SUITE_REGISTRATION (MutexTest);

using namespace std;

MutexTest::MutexTest ()
{
}

void
MutexTest::test_mutex ()
{
	PBD::Mutex::Lock lm (_mutex);

	CPPUNIT_ASSERT (lm.locked( ));

	/* This will fail on POSIX systems but not on some older versions of glib
	 * on win32 as TryEnterCriticalSection is used and it will return true
	 * as CriticalSection is reentrant and fail the assertion.
	 */
	CPPUNIT_ASSERT (!_mutex.trylock());
}

void
MutexTest::test_cond ()
{
	PBD::Mutex::Lock lm (_mutex);

	CPPUNIT_ASSERT (!_cond.wait_for (_mutex, std::chrono::milliseconds (1000)));

	/* Wait until the test releases the mutex inside wait(). Otherwise
	 * the notification can be lost before the test starts waiting. */
	bool ready = false;
	thread t1 ([&]() {
		{
			PBD::Mutex::Lock guard (_mutex);
			ready = true;
		}
		_cond.signal ();
	});
	while (!ready) {
		_cond.wait (_mutex);
	}
	t1.join ();
	CPPUNIT_ASSERT (lm.locked ());
	CPPUNIT_ASSERT (!_mutex.trylock ());

	ready = false;
	thread t2 ([&]() {
		PBD::Mutex::Lock guard (_mutex);
		ready = true;
		_cond.signal ();
	});
	while (!ready && _cond.wait_for (_mutex, std::chrono::milliseconds (1000))) {
		/* Ignore spurious wakeups. */
	}
	bool const notified = ready;
	lm.release ();
	t2.join ();
	CPPUNIT_ASSERT_MESSAGE ("_cond.wait_for failed", notified);
}
