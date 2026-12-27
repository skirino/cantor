#!/usr/bin/env python3
"""The public types and abilities keep their identity (docs/spec/distribution/public-api-compatibility.md).

usage: public_types_test.py [--update]   (after tools/dev.sh build)

Every public type or ability in packages/ has an explicit GUID (`unique[...]`): without one UCM makes up a new
identity in every codebase, and `structural` types of the same shape are one type. Their hashes in the dev codebase are those recorded in
api/cantor-type-hashes.txt. A changed hash means that rules built against an earlier release no longer
share the type; record it (--update) only when that is intended.
"""

import os
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parents[2]
DEV = pathlib.Path(os.environ.get("CANTOR_DEV", ROOT / ".cantor-dev"))
RECORD = ROOT / "api/cantor-type-hashes.txt"
DECLARATION = re.compile(r"^((?:unique|structural)(?:\[[^\]]*\])?\s+)?(?:type|ability)\s+(cantor\.[\w.']*[\w'])", re.M)

# public: every name outside cantor.internal (which the environment of a BUILD.u removes) and the unit tests
PRIVATE = ("cantor.internal.", "cantor.test.", "cantor.tests.")
declared = {}
for source in sorted((ROOT / "packages").glob("*/*.u")):
    for match in DECLARATION.finditer(source.read_text()):
        if not match.group(2).startswith(PRIVATE):
            declared[match.group(2)] = (match.group(1) or "").strip()

unpinned = [name for name, modifier in sorted(declared.items()) if not modifier.startswith("unique[")]
for name in unpinned:
    print(f"FAIL: {name} has no identity of its own: declare it `unique[<guid>]`")
if unpinned:
    sys.exit(1)

with tempfile.TemporaryDirectory() as tmp:
    transcript = pathlib.Path(tmp) / "names.md"
    # the rule libraries are not part of the dev codebase: load them into the throwaway copy
    libraries = [s for p in ("cantor-python-types", "cantor-python-rules", "cantor-rust-types", "cantor-rust-rules") for s in sorted((ROOT / "packages" / p).glob("*.u"))]
    load = "".join(f"cantor/main> load {s}\ncantor/main> update\n" for s in libraries)
    transcript.write_text("``` ucm\n" + load + "".join(f"cantor/main> names {name}\n" for name in sorted(declared)) + "```\n")
    ucm = ["ucm"] if shutil.which("ucm") else ["mise", "exec", "--", "ucm"]
    run = subprocess.run(ucm + ["-C", str(DEV / "codebase"), "transcript.fork", str(transcript)],
                         cwd=ROOT, env=dict(os.environ, TMPDIR=tmp), capture_output=True, text=True, timeout=600)
    output = transcript.with_suffix(".output.md")
    printed = output.read_text() if output.exists() else ""

found = {}
# (the names of one hash can fill several lines: take the hash under the heading of the queried name)
for name, hash_ in re.findall(r"^\s*'(cantor\.[\w.']*[\w'])':\s*\n\s*Hash\s+Kind\s+Names\s*\n\s*(#\w+)\s+Type\b", printed, re.M):
    found[name] = hash_
missing = sorted(set(declared) - set(found))
if missing:
    print(f"FAIL: no hash for {', '.join(missing)} (ucm exit {run.returncode})\n{printed or run.stderr}")
    sys.exit(1)

lines = "".join(f"{name} {found[name]}\n" for name in sorted(found))
if sys.argv[1:] == ["--update"]:
    RECORD.write_text(lines)
    print(f"recorded {len(found)} hashes in {RECORD.relative_to(ROOT)}")
    sys.exit(0)

recorded = dict(line.split() for line in RECORD.read_text().splitlines())
changed = [name for name in sorted(set(recorded) | set(found)) if recorded.get(name) != found.get(name)]
for name in changed:
    print(f"FAIL: the identity of {name} changed: recorded {recorded.get(name)}, now {found.get(name)}")
if changed:
    print("A new type: add it with tools/test/public_types_test.py --update. A changed one breaks existing rules.")
    sys.exit(1)
print("PUBLIC TYPE HASHES OK")
