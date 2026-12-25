#!/usr/bin/env python3
"""BUILD.u can name every definition outside cantor.internal (and the unit tests): that set is listed."""

import pathlib
import re
import sys

ROOT = pathlib.Path(sys.argv[1] if len(sys.argv) == 2 else pathlib.Path(__file__).resolve().parents[2])
DEFINITION = re.compile(
    r"^(?:(?:unique|structural)(?:\[[^\]]*\])?\s+)?(?:type|ability)\s+(cantor\.[\w.']*[\w'])"
    r"|^(cantor\.[\w.']*[\w'])\s*(?::|(?:\s+[A-Za-z_]\w*)*\s*=(?!=))"
)

# The engine's names are api/cantor.txt; each language's rule library has a list of its own.
SURFACES = {
    "api/cantor.txt": ("cantor-types", "cantor-api", "cantor-internal"),
    "api/cantor-python.txt": ("cantor-python-types", "cantor-python-rules"),
}
assert {p for packages in SURFACES.values() for p in packages} == {d.name for d in (ROOT / "packages").iterdir()}

failed = False
for record, packages in SURFACES.items():
    defined = set()
    for source in sorted(s for p in packages for s in (ROOT / "packages" / p).glob("*.u")):
        for line in source.read_text().splitlines():
            match = DEFINITION.match(line)
            if match:
                name = match.group(1) or match.group(2)
                if not name.startswith(("cantor.internal.", "cantor.test.", "cantor.tests.")):
                    defined.add(name)

    listed = set((ROOT / record).read_text().split())
    for name in sorted(defined - listed):
        print(f"FAIL: {name} can be named by BUILD.u but is not in {record}: move it under cantor.internal or list it")
    for name in sorted(listed - defined):
        print(f"FAIL: {record} lists {name}, which its packages do not define")
    failed = failed or defined != listed
if failed:
    sys.exit(1)
print("PUBLIC NAMES OK")
