#!/usr/bin/env python3
"""The `managed` and `source` lines of a closure record (docs/design/build-sources/managed-dependencies.md).

usage: managed_hashes.py <codebase> <85_frontend.u>    the libraries are those of managedLibs there
"""

import os
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile

codebase, frontend = sys.argv[1], pathlib.Path(sys.argv[2])
libs = re.findall(r'"([^"]+)"', re.search(r"^cantor\.internal\.frontend\.managedLibs = \[(.*)\]$", frontend.read_text(), re.M).group(1))
ucm = ["ucm"] if shutil.which("ucm") else ["mise", "exec", "--", "ucm"]
with tempfile.TemporaryDirectory() as tmp:
    transcript = pathlib.Path(tmp) / "dump.md"
    transcript.write_text("``` ucm\ncantor/main> debug.dump-namespace\n```\n")
    run = subprocess.run(ucm + ["-c", codebase, "transcript.fork", str(transcript)], env={**os.environ, "TMPDIR": tmp},
                         capture_output=True, text=True, timeout=600)
blocks = {}
current = root = None
for line in (run.stdout + run.stderr).splitlines():
    header = re.match(r'Namespace CausalHash \("(\w+)"\)', line)
    if header:
        current = blocks.setdefault(header.group(1), {})
        root = current if root is None else root
        continue
    child = re.match(r'\s+(\S+)\s+CausalHash \("(\w+)"\)$', line)
    if child and current is not None:
        current[child.group(1)] = child.group(2)
try:
    for lib in libs:
        print(f"managed lib.{lib} #{blocks[root['lib']][lib]}")
    print(f"source #{root['cantor']}")
except (KeyError, TypeError):
    sys.exit(f"managed_hashes.py: cannot read the code roots (ucm exit {run.returncode})")
