"""Portable control-flow tests; these do not exercise Win32."""
from contextlib import redirect_stderr
from io import StringIO
from types import SimpleNamespace
import unittest
from unittest.mock import patch
import watch_cli as watch


class Harness(unittest.TestCase):
    def test_condition_must_complete_before_deadline(self):
        clock = SimpleNamespace(now=0.0)
        def condition():
            clock.now = 1.25
            return "ready"
        proc = SimpleNamespace(poll=lambda: None)
        with patch.object(watch.time, "monotonic", lambda: clock.now):
            self.assertEqual(watch.wait(proc, 2.0, condition, "on time"), "ready")
            clock.now = 0.0
            with self.assertRaises(TimeoutError):
                watch.wait(proc, 1.0, condition, "late")

    def test_cleanup_reports_all_failures_without_replacing_primary(self):
        calls = []
        clock = SimpleNamespace(now=0.0)
        def require_exit(h, timeout):
            calls.append(h)
            if h == 11:
                clock.now += 20.1
                raise AssertionError("first child")
            self.assertEqual(timeout, 0)  # even after expiry, poll the remaining handle
            raise AssertionError("second child")
        def kill():
            raise OSError("CLI still running")
        proc = SimpleNamespace(poll=lambda: None, kill=kill)
        owned = SimpleNamespace(handles={11: 10001, 22: 10002}, require_exit=require_exit)
        primary = RuntimeError("original failure")
        errors = StringIO()
        with patch.object(watch.time, "monotonic", lambda: clock.now), redirect_stderr(errors):
            try:
                try:
                    raise primary
                finally:
                    watch.cleanup_owned(proc, owned, primary)
            except Exception as outcome:
                self.assertIs(outcome, primary)
            self.assertEqual(calls, [11, 22])
            self.assertIn("CLI still running", errors.getvalue())
            self.assertIn("first child", errors.getvalue())
            self.assertIn("second child", errors.getvalue())
            calls.clear()
            with self.assertRaisesRegex(RuntimeError, "second child"):
                watch.cleanup_owned(proc, owned, None)
            self.assertEqual(calls, [11, 22])


if __name__ == "__main__":
    unittest.main()
