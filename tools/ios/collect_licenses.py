#!/usr/bin/env python3
"""Collect dependency license texts shipped with the corresponding sources."""
import hashlib
import re
import sys
from pathlib import Path

root, output, *additional = map(Path, sys.argv[1:])
entries = []
seen = set()
paths = [*root.iterdir(), *(root / "externals").rglob("*")]
for path in sorted(paths):
    if not path.is_file() or not re.match(r"^(licen[sc]e|copying|copyright)(?:[._-].*)?$", path.name, re.I):
        continue
    additional.append(path)
for path in additional:
    content = path.read_text(errors="replace")
    digest = hashlib.sha256(content.encode()).hexdigest()
    if digest in seen:
        continue
    seen.add(digest)
    label = str(path.relative_to(root)) if root in path.parents else path.parent.name + "/" + path.name
    entries.append(label + "\n" + "=" * 72 + "\n" + content)
output.write_text("Lollipop uses the Azahar/Citra emulator engine and the following open-source dependencies.\n\n" +
                  "\n\n".join(entries) + "\n")
