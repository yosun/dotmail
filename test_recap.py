"""Exercise the local endpoint with synthetic mail and a stub model only."""

import io
import json
import subprocess
import unittest
from email.message import Message
from unittest.mock import Mock, patch

from test_dotmail import fake, inbox


class RecapTests(unittest.TestCase):
    def request(self, text="Ferry at 5:30", csrf=inbox.csrf, origin=None, **kwargs):
        request = {"op": "recap", "version": 0, "text": text, **kwargs}
        body = json.dumps(request).encode()
        host = f"127.0.0.1:{fake.cfg['port']}"
        headers = Message()
        headers["Host"] = host
        headers["Origin"] = origin or "http://" + host
        headers["X-Workbench"] = "inbox"
        headers["X-CSRF"] = csrf
        headers["Content-Type"] = "application/json"
        headers["Content-Length"] = str(len(body))
        h = Mock(
            path=fake.cfg["path"] + "inbox",
            headers=headers,
            rfile=io.BytesIO(body),
            wfile=io.BytesIO(),
        )
        inbox.handle(h, fake.cfg, True)
        h.send_header.assert_any_call("Cache-Control", "no-store")
        return h.send_response.call_args.args[0], json.loads(h.wfile.getvalue())

    def setUp(self):
        for target, name in [
            (inbox.recap, "available"),
            (subprocess, "run"),
            (inbox, "read"),
            (inbox, "commit"),
        ]:
            mocker = patch.object(target, name)
            setattr(self, "mock_" + name, mocker.start())
            self.addCleanup(mocker.stop)
        self.mock_available.return_value = True

    def tearDown(self):
        self.mock_read.assert_not_called()
        self.mock_commit.assert_not_called()
        self.assertFalse(inbox.recap.busy.locked())

    def test_stdin_only_and_independent_of_sync_and_writes(self):
        text = "Café 🚢" + "x" * (inbox.recap.LIMIT - 6)
        self.mock_run.return_value = subprocess.CompletedProcess([], 0, b"Ferry at 5:30\n")
        with inbox.lock, inbox.sync_lock:
            self.assertEqual(self.request(text), (200, {"recap": "Ferry at 5:30"}))
        self.assertEqual(self.mock_run.call_count, 1)
        args, kwargs = self.mock_run.call_args
        self.assertNotIn("Café", str(args))
        self.assertEqual(kwargs["input"], text.encode())
        self.assertEqual(kwargs["stderr"], subprocess.DEVNULL)

    def test_auth_and_input_validation(self):
        for code, params in [
            (403, {"csrf": "wrong"}),
            (403, {"origin": "https://example.org"}),
            (400, {"version": False}),
            (400, {"id": "unexpected"}),
            (400, {"text": 5}),
            (400, {"text": "\n  "}),
            (400, {"text": "\x00"}),
            (400, {"text": "\ud800"}),
            (413, {"text": "x" * (inbox.recap.LIMIT + 1)}),
        ]:
            with self.subTest(code=code):
                self.assertEqual(self.request(**params)[0], code)
        self.mock_run.assert_not_called()

    def test_busy_or_unavailable(self):
        with inbox.recap.busy:
            self.assertEqual(self.request()[0], 429)
        self.mock_available.return_value = False
        self.assertEqual(self.request()[0], 503)
        self.mock_run.assert_not_called()

    def test_model_errors_are_private_and_release_the_slot(self):
        for exit_code, status in [(10, 503), (11, 503), (12, 503), (14, 422)]:
            self.mock_run.return_value = subprocess.CompletedProcess(
                [], exit_code, b"secret"
            )
            code, result = self.request()
            self.assertEqual(code, status)
            self.assertNotIn("secret", result["error"])
        self.mock_run.side_effect = subprocess.TimeoutExpired("swift", 60)
        self.assertEqual(self.request()[0], 504)
