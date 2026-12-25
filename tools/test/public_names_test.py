#!/usr/bin/env python3
"""BUILD.u can name every definition outside cantor.internal (and the unit tests): that set is api/cantor.txt."""

import pathlib
import re
import sys

ROOT = pathlib.Path(sys.argv[1] if len(sys.argv) == 2 else pathlib.Path(__file__).resolve().parents[2])
DEFINITION = re.compile(
    r"^(?:(?:unique|structural)(?:\[[^\]]*\])?\s+)?(?:type|ability)\s+(cantor\.[\w.']*[\w'])"
    r"|^(cantor\.[\w.']*[\w'])\s*(?::|(?:\s+[A-Za-z_]\w*)*\s*=(?!=))"
)

defined = set()
for source in sorted((ROOT / "packages").glob("*/*.u")):
    for line in source.read_text().splitlines():
        match = DEFINITION.match(line)
        if match:
            name = match.group(1) or match.group(2)
            if not name.startswith(("cantor.internal.", "cantor.test.", "cantor.tests.")):
                defined.add(name)

listed = set((ROOT / "api/cantor.txt").read_text().split())
for name in sorted(defined - listed):
    print(f"FAIL: {name} can be named by BUILD.u but is not in api/cantor.txt: move it under cantor.internal or list it")
for name in sorted(listed - defined):
    print(f"FAIL: api/cantor.txt lists {name}, which packages/ does not define")
if defined != listed:
    sys.exit(1)
print("PUBLIC NAMES OK")
