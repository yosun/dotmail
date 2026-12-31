"""Owner-only Gmail adapter. No OAuth credentials or active route in this build."""

import base64, json, re, uuid, http.client, time, socket
from urllib.parse import urlencode
from email.message import EmailMessage
from email import policy
from email.parser import BytesParser
from email.utils import make_msgid, formatdate

from settings import cfg

DOT, LOGIN = cfg["dot"], cfg["owner"]
MID = re.compile(r"<[A-Za-z0-9._+=%-]+@[A-Za-z0-9.-]+>")


def configured():
    import mail_auth

    return mail_auth.connected()


def blank(title):
    return dict(
        id=uuid.uuid4().hex,
        title=title,
        messages=[],
        draft="",
        label="",
        pinned=False,
        action=False,
        unread=False,
        archived=False,
        updated=int(time.time() * 1000),
        status="",
        threadId="",
    )


def outgoing(owner, thread):
    msg = EmailMessage(policy=policy.SMTP)
    msg["From"], msg["To"], msg["Subject"] = owner, DOT, thread["title"]
    msg["Date"], msg["Message-ID"] = (
        formatdate(),
        thread.get("pendingMid") or make_msgid(domain=owner.split("@")[1]),
    )
    if thread.get("delivery"):
        msg["X-Workbench-Delivery"] = thread["delivery"]
    data = {}
    if thread["messages"]:
        last = thread["messages"][-1]
        msg["In-Reply-To"] = last["mid"]
        msg["References"] = " ".join((last["refs"] + [last["mid"]])[-40:])
        data["threadId"] = thread["threadId"]
    msg.set_content(thread["draft"])
    data["raw"] = base64.urlsafe_b64encode(msg.as_bytes()).decode()
    return data, str(msg["Message-ID"])


def parse(owner, item):
    if set(item.get("labelIds", [])) & {"DRAFT", "SPAM", "TRASH"}:
        return
    msg = BytesParser(policy=policy.default).parsebytes(
        base64.urlsafe_b64decode(item["raw"])
    )

    def address(key):
        fields = msg.get_all(key, [])
        if len(fields) == 1 and not fields[0].defects and len(fields[0].addresses) == 1:
            return fields[0].addresses[0].addr_spec.lower()

    pair = address("From"), address("To")
    if pair not in [(owner, DOT), (DOT, owner)] or any(
        k in msg for k in ["Cc", "Bcc", "Resent-To", "Resent-From"]
    ):
        return
    if "Reply-To" in msg and address("Reply-To") != pair[0]:
        return
    if pair[0] == owner:
        if "SENT" not in item.get("labelIds", []):
            return
    else:
        # Only Google's receiving authentication verdict. Fail closed on forwards.
        auth = " ".join(str(msg.get("Authentication-Results", "")).lower().split())
        if not re.match(r"^mx\.google\.com\s*;", auth) or not re.search(
            r"(?:^|;)\s*dmarc=pass\b[^;]*\bheader\.from=dotmail\.com(?:\s|;|$)", auth
        ):
            return
    mid = str(msg.get("Message-ID", "")).strip()
    if not MID.fullmatch(mid) or len(msg.get_all("Message-ID", [])) != 1:
        return
    body = msg.get_body(preferencelist=("plain",))
    text = (
        body.get_content()
        if body
        else "[No plain text part. View this message in Gmail.]"
    )
    if not isinstance(text, str):
        return
    return dict(
        mid=mid,
        refs=MID.findall(str(msg.get("References", "")))[-40:],
        parent=str(msg.get("In-Reply-To", "")),
        mine=pair[0] == owner,
        text=text[:50000],
        delivery=str(msg.get("X-Workbench-Delivery", ""))[:64],
        date=int(item["internalDate"]),
    )


class ProviderError(OSError):
    def __init__(self, status):
        self.status = status
        super().__init__("Gmail request failed")


class Gmail:
    def __init__(self, verified_route, owner, access_token):
        if (
            verified_route != DOT
            or owner != LOGIN
            or not re.fullmatch(r"[a-z0-9._+-]+@[a-z0-9.-]+", owner)
            or owner == DOT
        ):
            raise ValueError()
        self.owner, self.token = owner, access_token
        if not self.check_alias():
            raise ValueError()

    def check_alias(self):
        self.alias_ok = self.request("profile")["emailAddress"].lower() == self.owner
        self.alias_error = "" if self.alias_ok else "Sender mismatch."
        return self.alias_ok

    def request(self, path, data=None):
        # Never repeat writes, especially when Gmail may already have accepted one.
        if data is not None:
            return self._request(path, data)
        try:
            return self._request(path)
        except (
            socket.timeout,
            TimeoutError,
            ConnectionError,
            http.client.RemoteDisconnected,
        ):
            return self._request(path)

    def _request(self, path, data=None):
        conn = http.client.HTTPSConnection("gmail.googleapis.com", timeout=60)
        try:
            conn.request(
                "POST" if data else "GET",
                "/gmail/v1/users/me/" + path,
                json.dumps(data) if data else None,
                {
                    "Authorization": "Bearer " + self.token,
                    "Content-Type": "application/json",
                },
            )
            res = conn.getresponse()
            if res.status != 200:
                raise ProviderError(res.status)
            return json.loads(res.read(4000000))
        finally:
            conn.close()

    def send(self, t):
        import mail_auth

        if not mail_auth.SEND_ALLOWED or mail_auth.route() != (DOT, self.owner):
            raise PermissionError()
        if not self.check_alias():
            raise PermissionError("Unverified send-as identity")
        data, mid = outgoing(self.owner, t)
        receipt = self.request("messages/send", data)
        if t["threadId"] and t["threadId"] != receipt["threadId"]:
            raise ValueError()
        t["threadId"] = receipt["threadId"]
        prev = t["messages"][-1] if t["messages"] else None
        t["messages"].append(
            dict(
                mine=True,
                mid=mid,
                text=t["draft"],
                date=int(time.time() * 1000),
                refs=(prev["refs"] + [prev["mid"]])[-40:] if prev else [],
                parent=prev["mid"] if prev else "",
                gmailId=receipt["id"],
                provisional=True,
                delivery=t.get("delivery", ""),
            )
        )
        t.update(draft="", status="sent", archived=False)
        t.pop("pendingMid", None)
        t.pop("delivery", None)
        try:
            self.confirm_sent(t, t["messages"][-1])
        except Exception:
            pass

    def retrieve(self, gid):
        from email.utils import getaddresses

        if not re.fullmatch("[a-zA-Z0-9_-]+", gid):
            raise ValueError()
        path = "messages/" + gid
        meta = self.request(
            path
            + "?format=metadata&metadataHeaders=From&metadataHeaders=To&metadataHeaders=Cc&metadataHeaders=Bcc"
        )
        if meta.get("sizeEstimate", 0) > 2000000 or set(meta.get("labelIds", [])) & {
            "DRAFT",
            "SPAM",
            "TRASH",
        }:
            return
        headers = meta.get("payload", {}).get("headers", [])
        if any(h["name"].lower() in ("cc", "bcc") for h in headers):
            return
        addresses = [
            a.lower()
            for _, a in getaddresses(
                [h["value"] for h in headers if h["name"].lower() in ("from", "to")]
            )
        ]
        if sorted(addresses) != sorted([self.owner, DOT]):
            return
        item = self.request(path + "?format=raw")
        if item["id"] != gid:
            return
        m = parse(self.owner, item)
        if not m:
            return
        m["gmailId"] = gid
        raw = BytesParser(policy=policy.default).parsebytes(
            base64.urlsafe_b64decode(item["raw"]), headersonly=True
        )
        return item["threadId"], m, " ".join(str(raw.get("Subject", "")).split())[:200]

    def confirm_sent(self, t, m):
        # Never fetch a sent body to obtain reply headers.
        from email.utils import getaddresses

        gid = m.get("gmailId", "")
        if not m.get("mine") or not re.fullmatch("[a-zA-Z0-9_-]+", gid):
            return False
        fields = ["From", "To", "Cc", "Bcc", "Message-ID", "References", "In-Reply-To"]
        item = self.request(
            "messages/"
            + gid
            + "?format=metadata"
            + "".join("&metadataHeaders=" + x for x in fields)
        )
        if (
            item.get("id") != gid
            or item.get("threadId") != t["threadId"]
            or "SENT" not in item.get("labelIds", [])
        ):
            return False
        h = {}
        for x in item["payload"]["headers"]:
            h.setdefault(x["name"].lower(), []).append(x["value"])
        if "cc" in h or "bcc" in h:
            return False
        for k, addr in [("to", DOT), ("from", self.owner)]:
            if [a.lower() for _, a in getaddresses(h.get(k, []))] != [addr]:
                return False
        ids = h.get("message-id", [])
        if len(ids) != 1 or not MID.fullmatch(ids[0].strip()):
            return False
        m.update(
            mid=ids[0].strip(),
            date=int(item["internalDate"]),
            refs=MID.findall(" ".join(h.get("references", [])))[-40:],
        )
        m.pop("provisional", None)
        return True

    def sync(self, threads, cursor=None):
        query = (
            "{(from:"
            + DOT
            + " to:"
            + self.owner
            + ") (from:"
            + self.owner
            + " to:"
            + DOT
            + ")}"
        )
        options = dict(q=query, maxResults=15)
        if cursor:
            options["pageToken"] = cursor
        found = self.request("messages?" + urlencode(options))
        known = {m.get("gmailId"): m for t in threads for m in t["messages"]}
        ids = [r["id"] for r in reversed(found.get("messages", []))]
        # Reconcile Sent by stable Gmail id even when the send fell off page one.
        for t in threads:
            for m in t["messages"]:
                if m.get("provisional"):
                    try:
                        self.confirm_sent(t, m)
                    except (OSError, ValueError):
                        pass
        for t in threads:
            if t.get("pendingMid"):
                q = "in:sent to:" + DOT + " rfc822msgid:" + t["pendingMid"].strip("<>")
                ids.extend(
                    r["id"]
                    for r in self.request(
                        "messages?" + urlencode(dict(q=q, maxResults=2))
                    ).get("messages", [])
                )
        for gid in dict.fromkeys(ids):
            if gid in known:
                continue
            result = self.retrieve(gid)
            if not result:
                continue
            tid, m, subject = result
            t = next(
                (row for row in threads if row["threadId"] and row["threadId"] == tid),
                None,
            )
            pending = next(
                (
                    row
                    for row in threads
                    if m["mine"]
                    and row.get("pendingMid")
                    and (
                        row["pendingMid"] == m["mid"]
                        or (row.get("delivery") and row["delivery"] == m["delivery"])
                    )
                ),
                None,
            )
            if pending:
                if t and t is not pending:
                    pending["messages"].extend(t["messages"])
                    pending["unread"] |= t["unread"]
                    if t["draft"]:
                        t.update(threadId="", messages=[], status="")
                    else:
                        threads.remove(t)
                t = pending
                t.update(threadId=tid, status="sent", draft="", archived=False)
                t.pop("pendingMid", None)
                t.pop("delivery", None)
            if not t:
                t = blank(subject)
                t.update(threadId=tid, updated=0)
                threads.append(t)
            if any(x["mid"] == m["mid"] for x in t["messages"]):
                continue
            t["messages"].append(m)
            t["messages"].sort(key=lambda x: x["date"])
            if not m["mine"] and m["date"] >= t["updated"]:
                t.update(unread=True, archived=False)
            t["updated"] = max(t["updated"], m["date"])
        return found.get("nextPageToken")
