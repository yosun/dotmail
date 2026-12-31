"""One local profile per macOS login. No project-local secrets."""

import os
import json
import re
import secrets
from pathlib import Path

ROOT = Path.home() / "Library" / "Application Support" / "Dotmail Community"
CONFIG = ROOT / "settings.json"


def setup():
    if CONFIG.exists():
        raise SystemExit("Already configured. Run python3 serve.py")
    owner = input("Primary Gmail address registered with your Dot: ").strip().lower()
    dot = input("Your Dot's @dotmail.com address: ").strip().lower()
    validate(owner, dot)
    ROOT.mkdir(mode=0o700, parents=True, exist_ok=True)
    with CONFIG.open("x") as f:
        json.dump(
            dict(
                owner=owner,
                dot=dot,
                path="/" + secrets.token_urlsafe(32) + "/",
                port=49152 + secrets.randbelow(15000),
            ),
            f,
        )


def validate(owner, dot):
    if (
        not all(re.fullmatch(r"[a-z0-9._+-]+@[a-z0-9.-]+", s) for s in (owner, dot))
        or not dot.endswith("@dotmail.com")
        or owner.endswith("@dotmail.com")
    ):
        raise SystemExit(
            "Enter your Gmail address and a separate @dotmail.com address."
        )


os.umask(0o077)
if __name__ == "__main__":
    setup()
    print("Ready. Run python3 serve.py")
elif not CONFIG.exists():
    raise SystemExit("Run python3 settings.py first.")
else:
    cfg = json.loads(CONFIG.read_text())
    validate(cfg["owner"], cfg["dot"])
