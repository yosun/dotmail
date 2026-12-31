"""Offline integration checks. No real Gmail, messages or Keychain."""

import unittest, tempfile, uuid, base64
from unittest.mock import patch
from email.parser import BytesParser
from email import policy
from pathlib import Path
import sys
from types import ModuleType

sandbox = tempfile.TemporaryDirectory()
fake = ModuleType("settings")
fake.ROOT = Path(sandbox.name)
fake.cfg = {
    "owner": "reader@example.org",
    "dot": "example@dotmail.com",
    "port": 50000,
    "path": "/test/",
}
with patch.dict(sys.modules, settings=fake):
    import inbox, dotmail, mail_auth


class Tests(unittest.TestCase):
    def setUp(self):
        inbox.file.unlink(missing_ok=True)
        self.sent = []
        self.request = patch.object(dotmail.Gmail, "request", side_effect=self.gmail)
        self.request.start()
        self.addCleanup(self.request.stop)
        self.client = dotmail.Gmail(dotmail.DOT, dotmail.LOGIN, "dummy")

    def gmail(self, path, data=None):
        if path == "profile":
            return dict(emailAddress=dotmail.LOGIN)
        if path == "messages/send":
            self.sent.append(
                BytesParser(policy=policy.default).parsebytes(
                    base64.urlsafe_b64decode(data["raw"])
                )
            )
            return dict(id="msg" + str(len(self.sent)), threadId="same")
        raise OSError("No provider connection")

    def send(self, state, tid="", attempt=None):
        with patch.dict(sys.modules, mail_auth=mail_auth):
            return inbox.change(
                state,
                dict(
                    op="send",
                    id=tid,
                    version=state["version"],
                    value=dict(
                        confirmed=True,
                        title="First scene",
                        text="Test",
                        attempt=attempt or str(uuid.uuid4()),
                    ),
                ),
                self.client,
            )

    def test_pair_and_reply(self):
        state = inbox.read()
        nonce = str(uuid.uuid4())
        self.assertEqual(self.send(state, attempt=nonce), 200)
        with self.assertRaises(mail_auth.Problem):
            self.send(state, attempt=nonce)
        t = state["threads"][0]
        self.assertTrue(t["messages"][0]["provisional"])
        with self.assertRaises(mail_auth.Problem):
            self.send(state, t["id"])
        self.assertEqual(len(self.sent), 1)
        t["messages"][0].pop("provisional")
        self.assertEqual(self.send(state, t["id"]), 200)
        self.assertEqual(self.sent[1]["In-Reply-To"], self.sent[0]["Message-ID"])
        self.assertEqual(self.sent[1]["To"], dotmail.DOT)
        self.assertEqual(self.sent[1]["From"], dotmail.LOGIN)

    def test_wrong_route(self):
        with self.assertRaises(ValueError):
            dotmail.Gmail("different@dotmail.com", dotmail.LOGIN, "dummy")

    def test_ambiguous(self):
        with patch.object(self.client, "send", side_effect=TimeoutError):
            self.assertEqual(self.send(inbox.read()), 502)
            self.assertEqual(inbox.read()["threads"][0]["status"], "unknown")

    def test_local_draft(self):
        state = inbox.read()
        self.assertEqual(
            inbox.change(
                state,
                dict(
                    op="draft", version=0, id="", value={"title": "Hi", "text": "Hello"}
                ),
                None,
            ),
            200,
        )
        self.assertEqual(inbox.read()["threads"][0]["draft"], "Hello")
        self.assertFalse(self.sent)


if __name__ == "__main__":
    unittest.main()
