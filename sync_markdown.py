"""Copy only the canonical Markdown module from main into prepared builds."""
import os
from pathlib import Path
import sys
import tempfile

start = "<!-- dotmail:markdown -->"
end = "<!-- /dotmail:markdown -->"
source = Path(__file__).with_name("index.html").read_text()
assert source.count(start) == source.count(end) == 1
block = source.split(start)[1].split(end)[0]
if not block.startswith("<style>\n.wbRich") or block.count("<script>") != 2:
    raise ValueError("Unexpected formatter boundaries")
for name in sys.argv[1:]:
    path = Path(name)
    current = path.read_text()
    if current.count(start) != 1 or current.count(end) != 1:
        raise ValueError("Missing Markdown markers: " + name)
    updated = current.split(start)[0] + start + block + end + current.split(end)[1]
    if updated != current:
        with tempfile.NamedTemporaryFile("w", dir=path.parent, delete=False) as f:
            f.write(updated)
        os.chmod(f.name, path.stat().st_mode & 0o777)
        os.replace(f.name, path)
    print("Markdown synchronized:", path.name)
