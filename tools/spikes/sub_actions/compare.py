#!/usr/bin/env python3
# Spike (cantor-r2q0): do two runs of the build tool, in two places, make the same invocations once the
# place is replaced by a placeholder?  compare.py <dir1> <dir2> <rust|c>
import glob, json, os, sys

def load(d, kind):
    root = os.path.realpath(d) + "/ws"
    out = []
    for p in glob.glob(d + "/log/*.json"):
        r = json.load(open(p))
        a = r["argv"]
        env = {}
        if kind == "rust":
            env = {k: v for k, v in r["env"].items()
                   if k.startswith("CARGO") and k not in ("CARGO_HOME", "CARGO", "CARGO_MAKEFLAGS") or k in ("OUT_DIR", "BUILD_TAG")}
        move = lambda s: s.replace(root, "$W")
        out.append(json.dumps([[move(x) for x in a], sorted((k, move(v)) for k, v in env.items())]))
    return sorted(out)

a, b = load(sys.argv[1], sys.argv[3]), load(sys.argv[2], sys.argv[3])
print("%s: %d and %d invocations, identical: %s" % (sys.argv[3], len(a), len(b), a == b))
for x in sorted(set(a) ^ set(b))[:4]:
    print("  " + x[:400])
