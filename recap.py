"""Optional, on-device recaps of user-selected text. No mailbox access."""

from pathlib import Path
import platform
import subprocess
import threading


LIMIT = 6000
helper = Path(__file__).resolve().with_name("Recap.swift")
busy = threading.Lock()


def available():
    version = platform.mac_ver()[0].split(".")[0]
    if not version.isdecimal() or int(version) < 26:
        return False
    # Avoid triggering an interactive developer tools installer via xcrun.
    return subprocess.run(
        ["/usr/bin/xcode-select", "--print-path"],
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        timeout=3,
    ).returncode == 0


def summarize(text):
    if not busy.acquire(False):
        return 429, {"error": "A recap is already running. Try again shortly."}
    try:
        if not available():
            return 503, {"error": "Recaps need macOS 26 and Swift tools 26 or later."}
        result = subprocess.run(
            [
                "/usr/bin/xcrun",
                "--sdk",
                "macosx",
                "swift",
                "-target",
                "arm64-apple-macosx26.0",
                str(helper),
            ],
            input=text.encode("utf-8"),
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            timeout=60,
        )
        if result.returncode == 0:
            answer = result.stdout.decode("utf-8").strip()
            if answer and len(answer) <= 2000:
                return 200, {"recap": answer}
        if result.returncode in (0, 13, 14):
            return 422, {"error": "Apple Intelligence couldn't recap these excerpts."}
        reason = {
            10: "Turn on Apple Intelligence to create on-device recaps.",
            11: "The on-device model isn't ready yet. Try again later.",
            12: "Apple Intelligence is unavailable on this Mac.",
        }.get(
            result.returncode,
            "Recaps need Swift tools 26 or later and Apple Intelligence.",
        )
        return 503, {"error": reason}
    except subprocess.TimeoutExpired:
        return 504, {"error": "The on-device recap timed out."}
    except (OSError, UnicodeError):
        return 503, {"error": "Couldn't run the on-device recap."}
    finally:
        busy.release()
