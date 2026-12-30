#!/usr/bin/env python3
# Spike (cantor-r2q0): records each compiler invocation that a build tool makes, then runs it.
# Used as RUSTC_WRAPPER (argv: shim rustc args...) and as CC="shim.py cc".
import json, os, subprocess, sys, time

argv = sys.argv[1:]
log = os.environ["SHIM_LOG"]
record = {"argv": argv, "cwd": os.getcwd(), "env": dict(os.environ)}
start = time.time()
code = subprocess.call(argv)
record.update(code=code, seconds=time.time() - start, order=start)
with open(os.path.join(log, "%.6f-%d.json" % (start, os.getpid())), "w") as f:
    json.dump(record, f)
sys.exit(code)
