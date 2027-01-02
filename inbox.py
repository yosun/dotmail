"""Private local state. Only explicit, versioned owner actions can mutate it."""

import socket, json, os, secrets, tempfile, threading, time
import dotmail, mail_auth, recap

from settings import ROOT

file = ROOT / "inbox.json"
csrf = secrets.token_urlsafe(32)
lock = threading.Lock()
sync_lock = threading.Lock()


def read():
    if not file.exists():
        return dict(version=0, threads=[])
    return json.loads(file.read_bytes())


def commit(state):
    state["version"] += 1
    with tempfile.NamedTemporaryFile("w", dir=file.parent, delete=False) as f:
        json.dump(state, f)
        f.flush()
        os.fsync(f.fileno())
    os.replace(f.name, file)


def valid(s, limit, lines=False):
    return (
        type(s) == str
        and len(s) <= limit
        and len(s.encode()) <= 4 * limit
        and all(
            c.isprintable() or ord(c) >= 160 or (lines and c in "\r\n\t") for c in s
        )
    )


def change(state, p, mail):
    rows = state["threads"]
    op = p["op"]
    if set(p) != {"op", "id", "version", "value"}:
        return 400
    t = next((r for r in rows if r["id"] == p["id"]), None)
    v = p["value"]
    if op == "send":
        if not mail or not mail_auth.SEND_ALLOWED:
            return 409
        if type(v) != dict:
            return 400
        nonce = v.pop("attempt", None)
        if not valid(nonce, 36) or len(nonce) != 36:
            return 400
        if nonce in state.get("attempts", []):
            raise mail_auth.Problem(
                "Already submitted. Check the thread before writing another reply."
            )
        if set(v) != {"title", "text", "confirmed"} or v.get("confirmed") is not True:
            return 400
        if t and t["status"] == "unknown":
            return 409
        if t and t["messages"] and t["messages"][-1].get("provisional"):
            try:
                ready = mail.confirm_sent(t, t["messages"][-1])
            except Exception:
                ready = False
            if not ready:
                raise mail_auth.Problem(
                    "Still checking the last Gmail message. Draft kept. Try Send again shortly."
                )
        v = {"title": v["title"], "text": v["text"]}
    if op in ("draft", "send"):
        if (
            type(v) != dict
            or set(v) != {"title", "text"}
            or not valid(v["title"], 200)
            or not valid(v["text"], 50000, True)
        ):
            return 400
        if not v["title"].strip() or not v["text"].strip():
            return 400
        if p["id"] == "":
            t = dotmail.blank(v["title"].strip())
            rows.append(t)
        if (
            not t
            or t["status"] == "unknown"
            or (t["messages"] and t["title"] != v["title"])
        ):
            return 400
        t.update(status="", title=v["title"].strip(), draft=v["text"])
    elif not t:
        return 400
    elif op in ("pinned", "unread", "action", "archived") and type(v) == bool:
        t[op] = v
    elif op == "label" and valid(v, 40):
        t["label"] = v.strip()
    else:
        return 400
    if op == "send":
        if t["status"] == "unknown":
            return 409
        if not mail.check_alias():
            raise mail_auth.Problem(
                mail.alias_error or "Verify your Gmail alias and sync again."
            )
        t["delivery"] = secrets.token_hex(16)
        t["pendingMid"] = dotmail.make_msgid(domain=mail.owner.split("@")[1])
        state["attempts"] = (state.get("attempts", []) + [nonce])[-500:]
        t["status"] = "unknown"
        commit(state)  # durable before network, never retry an ambiguous delivery
        try:
            mail.send(t)
        except (PermissionError, dotmail.ProviderError) as e:
            status = getattr(e, "status", 0)
            if status and status not in (400, 401, 403, 404, 429):
                return 502
            t["status"] = "failed"
            t.pop("pendingMid", None)
            t.pop("delivery", None)
            t["failure"] = {
                0: "Gmail could not verify the alias. Sync to check it.",
                400: "Gmail rejected the message. Check its subject and text.",
                401: "Gmail access expired. Reconnect Gmail.",
                403: "Google refused sending. Check Gmail send permission and account policy.",
                404: "Gmail could not find this thread. Sync Gmail.",
                429: "Gmail rate limit reached. Wait before trying again.",
            }[status]
        except Exception:
            return 502
    if op in ("draft", "send"):
        t["updated"] = int(time.time() * 1000)
    commit(state)
    return 200


def handle(h, cfg, write):
    host = "127.0.0.1:" + str(cfg["port"])

    def reply(code, data=None):
        b = json.dumps(data or {}).encode()
        h.send_response(code)
        for k, v in [
            ("Content-Type", "application/json"),
            ("Content-Length", str(len(b))),
            ("Cache-Control", "no-store"),
            ("X-Content-Type-Options", "nosniff"),
            ("Cross-Origin-Resource-Policy", "same-origin"),
            ("Referrer-Policy", "no-referrer"),
        ]:
            h.send_header(k, v)
        h.end_headers()
        h.wfile.write(b)

    if (
        h.headers.get_all("Host") != [host]
        or h.path != cfg["path"] + "inbox"
        or h.headers.get("X-Workbench") != "inbox"
        or h.headers.get("Sec-Fetch-Site", "same-origin") != "same-origin"
    ):
        return reply(404)
    if write:
        if (
            h.headers.get_all("Origin") != ["http://" + host]
            or h.headers.get_all("X-CSRF") != [csrf]
            or h.headers.get_all("Content-Type") != ["application/json"]
            or "Transfer-Encoding" in h.headers
        ):
            return reply(403)
        try:
            size = int(h.headers["Content-Length"])
            if not 0 < size <= 300000 or len(h.headers.get_all("Content-Length")) != 1:
                return reply(413)
            h.connection.settimeout(5)
            p = json.loads(h.rfile.read(size))
            if (
                type(p) != dict
                or type(p.get("version")) != int
                or type(p.get("op")) != str
            ):
                return reply(400)
        except Exception:
            return reply(400)

    def snapshot(extra=None):
        state = read()
        state["older"] = bool(state.pop("cursor", None))
        state.update(mail_auth.status(), csrf=csrf)
        state.update(extra or {})
        return state

    try:
        if not write:
            info = mail_auth.status()
            if (
                h.headers.get("X-Local-First") != "1"
                and info["connected"]
                and not info["aliasVerified"]
            ):
                try:
                    with mail_auth.mutex:
                        previous = mail_auth.cache
                        client = dotmail.configured()
                        if (
                            client
                            and previous is mail_auth.cache
                            and not client.alias_ok
                        ):
                            client.check_alias()
                except mail_auth.Problem as e:
                    info.update(sendReason=str(e), canSend=False)
                except (socket.timeout, TimeoutError, ConnectionError):
                    info.update(
                        sendReason="Google connection timed out or was interrupted. Save your draft, then refresh the page.",
                        canSend=False,
                    )
                except Exception:
                    info.update(
                        sendReason="Gmail unavailable. Check network and Keychain, then refresh.",
                        canSend=False,
                    )
                else:
                    info = mail_auth.status()
            if h.headers.get("X-Workbench-Status") == "1":
                return reply(200, info)
            return reply(200, snapshot(info))
        if p["op"] == "recap":
            # Read-only. Don't hold the mailbox or sync lock during inference.
            if set(p) != {"op", "version", "text"} or type(p["text"]) != str:
                return reply(400, {"error": "Select text to recap."})
            text = p["text"]
            if len(text) > recap.LIMIT:
                return reply(413, {"error": "Choose up to 6,000 characters to recap."})
            try:
                ok = text.strip() and valid(text, recap.LIMIT, True)
            except UnicodeError:
                ok = False
            if not ok:
                return reply(400, {"error": "Choose valid text to recap."})
            return reply(*recap.summarize(text))
        if p["op"] in ("sync", "older", "headers"):
            if set(p) != {"op", "version"}:
                return reply(400)
            if not sync_lock.acquire(False):
                return reply(423)
            try:
                original = read()
                if original["version"] != p["version"]:
                    return reply(200, snapshot())
                import copy

                work = copy.deepcopy(original)
                mail = dotmail.configured()
                if not mail:
                    return reply(409)
                if not mail.alias_ok:
                    mail.check_alias()
                if p["op"] == "headers":
                    for row in work["threads"]:
                        for msg in reversed(row["messages"]):
                            if msg.get("provisional") and not mail.confirm_sent(
                                row, msg
                            ):
                                raise OSError()
                else:
                    older = p["op"] == "older"
                    if older and not work.get("cursor"):
                        return reply(409)
                    cursor = mail.sync(
                        work["threads"], work.get("cursor") if older else None
                    )
                    if (
                        older
                        or "cursor" not in work
                        or (cursor and not work.get("cursor"))
                    ):
                        work["cursor"] = cursor
                # Never hold the editor lock during background Gmail calls.
                if not lock.acquire(False):
                    return reply(423)
                try:
                    if (
                        work != original
                        and read()["version"] == original["version"]
                        and mail_auth.status()["connected"]
                    ):
                        commit(work)
                    return reply(200, snapshot())
                finally:
                    lock.release()
            finally:
                sync_lock.release()
        if not lock.acquire(False):
            return reply(423)
        try:
            state = read()
            if p["version"] != state["version"]:
                return reply(409)
            op = p["op"]
            if op in ("import", "connect", "disconnect"):
                if set(p) != {"op", "version"}:
                    return reply(400)
                return reply(200, snapshot(mail_auth.manage(op, cfg["port"])))
            mail = None
            if op == "send" and not mail_auth.SEND_ALLOWED:
                return reply(409)
            if op == "send":
                mail = dotmail.configured()
            try:
                code = change(state, p, mail)
            except (KeyError, TypeError, UnicodeError):
                return reply(400)
            return reply(code, snapshot())
        finally:
            lock.release()
    except mail_auth.Problem as e:
        return reply(422, {"error": str(e)})
    except Exception:
        return reply(503)
