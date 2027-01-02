"""Update the shared, offline history UI in a previously integrated Dotmail build."""
from pathlib import Path
import os
import sys
import tempfile


START = "<!-- dotmail:history -->"
END = "<!-- /dotmail:history -->"


def parts(path):
    code = path.read_text(encoding="utf-8")
    if code.count(START) != 1 or code.count(END) != 1:
        raise ValueError(f"Missing unique history markers in {path}")
    before, rest = code.split(START)
    block, after = rest.split(END)
    return before, block, after


def synchronize(target):
    _, module, _ = parts(Path(__file__).with_name("index.html"))
    if module.count("<script>") != 1 or "const MailHistory =" not in module:
        raise ValueError("Unexpected history module")
    if any(api in module for api in ("fetch(", "localStorage", "XMLHttpRequest")):
        raise ValueError("Keep service and storage adapters outside the shared history UI")
    before, old, after = parts(target)
    if module == old:
        return
    with tempfile.NamedTemporaryFile(
        "w", dir=target.parent, encoding="utf-8", delete=False
    ) as result:
        result.write(before + START + module + END + after)
    os.chmod(result.name, target.stat().st_mode & 0o777)
    os.replace(result.name, target)


if __name__ == "__main__":
    for arg in sys.argv[1:]:
        synchronize(Path(arg))
