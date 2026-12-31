"""Desktop OAuth. No secrets in config, command arguments, logs or web payloads."""

import socket, base64, ctypes as C, hashlib, http.client, json, os, re, secrets, stat
import subprocess, tempfile, threading, time
from pathlib import Path
from urllib.parse import urlencode, parse_qs
import dotmail

from settings import ROOT

ASSIGNMENT = (dotmail.DOT, dotmail.LOGIN)
SEND_ALLOWED = True
SCOPES = {"https://www.googleapis.com/auth/gmail." + s for s in ("readonly", "send")}
marker = ROOT / "mail-connection.json"
mutex = threading.RLock()
pending = None
cache = None


class Problem(Exception):
    pass


def route():
    return ASSIGNMENT


def keychain(data=None):
    address, owner = route()
    service = b"community.dotmail.oauth.v1"
    account = (dotmail.LOGIN + "|" + owner + "|" + address).encode()
    lib = C.CDLL("/System/Library/Frameworks/Security.framework/Security")
    cf = C.CDLL("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation")
    item = C.c_void_p()
    size = C.c_uint32()
    buf = C.c_void_p()
    args = (None, len(service), service, len(account), account)
    try:
        err = lib.SecKeychainFindGenericPassword(
            *args, C.byref(size), C.byref(buf), C.byref(item)
        )
        if data is None:
            if err:
                raise Problem(
                    "Unlock the login Keychain or import the desktop client again."
                )
            return json.loads(C.string_at(buf, size.value))
        if data is False:
            if err == -25300:
                return
            if err or lib.SecKeychainItemDelete(item):
                raise Problem("Keychain removal failed. Unlock it and try again.")
            return
        raw = json.dumps(data).encode()
        if err == -25300:
            err = lib.SecKeychainAddGenericPassword(*args, len(raw), raw, None)
        elif not err:
            err = lib.SecKeychainItemModifyAttributesAndData(item, None, len(raw), raw)
        if err:
            raise Problem("Keychain save failed. Unlock the login Keychain and retry.")
    finally:
        if buf.value:
            lib.SecKeychainItemFreeContent(None, buf)
        if item.value:
            cf.CFRelease(item)


def status():
    if not ASSIGNMENT:
        return dict(verified=False, client=False, connected=False, canSend=False)
    address, owner = route()
    stage = json.loads(marker.read_text()) if marker.exists() else ""
    alias = bool(
        stage == "linked"
        and cache
        and cache[0] > time.monotonic()
        and cache[1].alias_ok
    )
    reason = ""
    if stage != "linked":
        reason = "Connect Gmail to send."
    elif not alias:
        reason = (
            cache[1].alias_error
            if cache and cache[0] > time.monotonic()
            else "Refresh Inbox to check the Gmail sender."
        )
    elif not SEND_ALLOWED:
        reason = "Sending is disabled on this Mac."
    return dict(
        sendReason=reason,
        verified=True,
        login=dotmail.LOGIN,
        owner=owner,
        recipient=address,
        client=bool(stage),
        aliasVerified=alias,
        connected=stage == "linked",
        canSend=SEND_ALLOWED and alias,
        senderReady=True,
    )


def mark(stage):
    with tempfile.NamedTemporaryFile("w", dir=marker.parent, delete=False) as f:
        json.dump(stage, f)
    os.replace(f.name, marker)


def client_fields(obj):
    app = obj.get("installed", {})
    cid, secret = app.get("client_id", ""), app.get("client_secret", "")
    if not (
        re.fullmatch(r"[a-zA-Z0-9_-]{5,180}\.apps\.googleusercontent\.com", cid)
        and re.fullmatch(r"[\w.-]{10,200}", secret, re.ASCII)
    ):
        raise Problem("Choose the downloaded Google Desktop app JSON.")
    return dict(client_id=cid, client_secret=secret)


def choose():
    # Invoked only by an explicit, CSRF-checked import button. No Finder enumeration.
    result = subprocess.run(
        [
            "/usr/bin/osascript",
            "-e",
            'POSIX path of (choose file with prompt "Select the Google Desktop OAuth JSON for Dotmail" of type {"public.json"})',
        ],
        capture_output=True,
        timeout=600,
    )
    if result.returncode:
        raise Problem(
            "No client imported. Select the Google Desktop app JSON to continue."
        )
    path = Path(os.fsdecode(result.stdout).rstrip("\n"))
    if path.suffix != ".json":
        raise Problem("Select a JSON file.")
    with os.fdopen(
        os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK), "rb"
    ) as f:
        st = os.fstat(f.fileno())
        if (
            not stat.S_ISREG(st.st_mode)
            or st.st_uid != os.getuid()
            or st.st_size > 32768
        ):
            raise Problem("Select your downloaded desktop client JSON.")
        return client_fields(json.loads(f.read(32769)))


def google(endpoint, fields):
    conn = http.client.HTTPSConnection("oauth2.googleapis.com", timeout=60)
    try:
        conn.request(
            "POST",
            "/" + endpoint,
            urlencode(fields),
            {"Content-Type": "application/x-www-form-urlencoded"},
        )
        res = conn.getresponse()
        raw = res.read(64000)
        if res.status != 200:
            raise Problem(
                "Google declined access. Reconnect and approve both Gmail permissions."
            )
        return json.loads(raw) if endpoint == "token" else None
    finally:
        conn.close()


def session(token):
    global cache
    addr, owner = route()
    if set(token.get("scope", "").split()) != SCOPES:
        raise Problem("Grant exactly the requested Gmail read and send permissions.")
    try:
        g = dotmail.Gmail(addr, owner, token["access_token"])
    except ValueError:
        raise Problem(
            "Google account mismatch. Choose the configured Gmail address for Google sign-in."
        )
    cache = (time.monotonic() + min(3500, int(token.get("expires_in", 3600)) - 90), g)
    return g


def connected():
    with mutex:
        if not status()["connected"]:
            return None
        if cache and cache[0] > time.monotonic():
            return cache[1]
        app = keychain()
        fields = dict(app, grant_type="refresh_token")
        try:
            token = google("token", fields)
        except (
            socket.timeout,
            TimeoutError,
            ConnectionError,
            http.client.RemoteDisconnected,
        ):
            token = google("token", fields)
        return session(token)


def manage(op, port):
    global pending, cache
    with mutex:
        addr, owner = route()
        if op == "disconnect":
            pending = cache = None
            try:
                app = keychain()
            except Problem:
                app = {}
            keychain(False)
            mark("")
            if app.get("refresh_token"):
                try:
                    google("revoke", {"token": app["refresh_token"]})
                except Exception:
                    return {
                        "notice": "Disconnected locally. Remove access in Google Account permissions too."
                    }
            elif not app:
                return {
                    "notice": "Local connection removed. Verify permissions in your Google Account."
                }
            return {
                "notice": "Disconnected. Local drafts and messages remain on this Mac."
            }
        if op == "import":
            if status()["client"]:
                raise Problem("Disconnect before replacing the client.")
            app = choose()
            keychain(app)
            mark("client")
            return {
                "notice": "Desktop client stored in Keychain. Connect with Google next."
            }
        if op != "connect" or not status()["client"] or status()["connected"]:
            raise Problem("Check connection setup first.")
        app = keychain()
        verifier = secrets.token_urlsafe(64)
        challenge = (
            base64.urlsafe_b64encode(hashlib.sha256(verifier.encode()).digest())
            .decode()
            .rstrip("=")
        )
        nonce = secrets.token_urlsafe(32)
        redirect = "http://127.0.0.1:" + str(port)
        pending = (time.monotonic() + 600, nonce, verifier, redirect, app["client_id"])
        return {
            "authorize": "https://accounts.google.com/o/oauth2/v2/auth?"
            + urlencode(
                dict(
                    client_id=app["client_id"],
                    response_type="code",
                    redirect_uri=redirect,
                    scope=" ".join(sorted(SCOPES)),
                    state=nonce,
                    code_challenge=challenge,
                    code_challenge_method="S256",
                    login_hint=dotmail.LOGIN,
                    access_type="offline",
                    prompt="select_account consent",
                )
            )
        }


def finish(query):
    global pending, cache
    params = parse_qs(query, max_num_fields=20)
    with mutex:
        route()
        if (
            not pending
            or pending[0] < time.monotonic()
            or params.get("state") != [pending[1]]
        ):
            raise Problem("Expired or invalid connection. Start again in Dotmail.")
        _, _, verifier, redirect, cid = pending
        pending = None
        if len(params.get("code", [])) != 1:
            raise Problem("Google sign-in cancelled. No connection made.")
        app = keychain()
        if app["client_id"] != cid:
            raise Problem("Client changed. Start again.")
        token = google(
            "token",
            dict(
                app,
                code=params["code"][0],
                code_verifier=verifier,
                grant_type="authorization_code",
                redirect_uri=redirect,
            ),
        )
        try:
            if not token.get("refresh_token") or not token.get("scope"):
                raise Problem("Missing offline grant. Reconnect.")
            gmail = session(token)
            keychain(dict(app, refresh_token=token["refresh_token"]))
            mark("linked")
            return gmail.alias_ok
        except Exception:
            cache = None
            try:
                google("revoke", {"token": token["access_token"]})
            except Exception:
                pass
            raise


def callback(h, cfg):
    if (
        h.headers.get_all("Host") != ["127.0.0.1:" + str(cfg["port"])]
        or len(h.path) > 8192
    ):
        return h.send_error(404)
    try:
        alias = finish(h.path[2:])
        result = (
            "Gmail connected. "
            + (
                "Gmail accepted the sender."
                if alias
                else "Sender unavailable or unverified. Sending locked."
            )
            + " Close this tab and refresh Inbox in Dotmail."
        )
    except Problem as e:
        result = str(e)
    except Exception:
        result = "Connection failed. Return to Dotmail and try again."
    # Replace the callback URL in browser history. No private path or code in Location.
    with mutex:
        ticket = secrets.token_urlsafe(24)
        now = time.monotonic()
        for key in list(results):
            if results[key][0] < now:
                results.pop(key)
        if len(results) >= 20:
            results.pop(next(iter(results)))
        results[ticket] = (now + 60, result)
    h.send_response(303)
    h.send_header("Location", "/mail-result/" + ticket)
    h.send_header("Cache-Control", "no-store")
    h.send_header("Referrer-Policy", "no-referrer")
    h.end_headers()


results = {}


def show_result(h, cfg):
    if h.headers.get_all("Host") != ["127.0.0.1:" + str(cfg["port"])]:
        return h.send_error(404)
    with mutex:
        expires, result = results.pop(h.path[len("/mail-result/") :], (0, ""))
    if expires < time.monotonic():
        return h.send_error(404)
    h.send_response(200)
    h.send_header("Content-Type", "text/plain; charset=utf-8")
    h.send_header("Cache-Control", "no-store")
    h.send_header(
        "Content-Security-Policy", "default-src 'none'; frame-ancestors 'none'"
    )
    h.send_header("Referrer-Policy", "no-referrer")
    h.end_headers()
    h.wfile.write(result.encode())
