#!/usr/bin/env python3
# Spike (cantor-r2q0): replays recorded invocations, each in a directory that holds only the inputs its
# adapter declares, with the original tree moved away. Reports whether that was enough, and whether keys
# and outputs agree between two roots.
#   replay.py <workspace> <logdir> <scratch> <rust|c> <coarse|scan|union> [--remap]
import glob, hashlib, json, os, re, shutil, subprocess, sys, time

workspace, logdir, scratch, kind, policy = sys.argv[1:6]
remap = "--remap" in sys.argv
workspace = os.path.realpath(workspace)
records = sorted((json.load(open(p)) for p in glob.glob(logdir + "/*.json")), key=lambda r: r["order"])

def inside(path):
    return path == workspace or path.startswith(workspace + "/")

def digest(path):
    return hashlib.sha256(open(path, "rb").read()).hexdigest()[:16]

def files_under(d, skip=("target",)):
    for top, dirs, names in os.walk(d):
        dirs[:] = [x for x in dirs if x not in skip]
        for n in names:
            yield os.path.join(top, n)

def after(argv, flag):
    return [argv[i + 1] for i, a in enumerate(argv[:-1]) if a == flag]

def absolute(cwd, p):
    return os.path.normpath(os.path.join(cwd, p))

# ---- rust adapter -----------------------------------------------------------------------------------
def rust_compiles(r):
    a = r["argv"]
    return "--crate-name" in a and after(a, "--crate-name")[0] != "___"

def rust_externs(r):
    return [absolute(r["cwd"], e.split("=", 1)[1]) for e in after(r["argv"], "--extern") if "=" in e]

def rust_outputs(r):
    a = r["argv"]
    out = absolute(r["cwd"], after(a, "--out-dir")[0])
    name = after(a, "--crate-name")[0]
    extra = next((x.split("=", 1)[1] for x in a if x.startswith("extra-filename=")), "")
    stems = {name + extra, "lib" + name + extra}
    if not os.path.isdir(out):
        return []
    return [os.path.join(out, n) for n in os.listdir(out)
            if n.split(".")[0] in stems and not n.endswith(".d") and os.path.isfile(os.path.join(out, n))]

# which invocation made each extern, so that the closure does not depend on what else is in deps/
producer = {}
for r in records:
    if kind == "rust" and rust_compiles(r):
        for o in rust_outputs(r):
            producer[o] = r

def rust_closure(r, seen):
    for e in rust_externs(r):
        if e not in seen:
            seen.add(e)
            if e in producer:
                rust_closure(producer[e], seen)
    return seen

# a unit is compiled against the metadata (.rmeta) of its dependencies, but linking needs their code, which
# no argument names
def rust_links(r):
    return any(t in ("bin", "proc-macro", "dylib", "cdylib", "staticlib") for t in after(r["argv"], "--crate-type"))

def depfile_paths(text):
    paths, env = [], []
    for line in text.replace("\\\n", " ").splitlines():
        if line.startswith("# env-dep:"):
            env.append(line[len("# env-dep:"):].split("=", 1)[0])
        elif ":" in line and not line.startswith("#"):
            deps = line.split(":", 1)[1]
            paths += [p.replace("\\ ", " ") for p in re.split(r"(?<!\\)\s+", deps) if p]
    return paths, env

def rust_scan(r):
    dep = scratch + "/scan.d"
    a = [x for x in r["argv"] if not x.startswith("--emit") and not x.startswith("--json") and not x.startswith("--error-format")]
    a = [x for i, x in enumerate(a) if not (x in ("--out-dir",) or (i and a[i - 1] == "--out-dir"))]
    p = subprocess.run(a + ["--emit=dep-info=" + dep], cwd=r["cwd"], env=r["env"], capture_output=True, text=True)
    if p.returncode:
        raise RuntimeError("scan failed: " + p.stderr[-400:])
    return depfile_paths(open(dep).read())

def rust_env(r, extra):
    return {k: v for k, v in r["env"].items()
            if k.startswith("CARGO") and k not in ("CARGO_HOME", "CARGO", "CARGO_MAKEFLAGS") or k == "OUT_DIR" or k in extra}

def rust_inputs(r):
    env_extra = []
    closure = rust_closure(r, set())
    if rust_links(r):
        closure |= {p[:-len(".rmeta")] + ".rlib" for p in closure if p.endswith(".rmeta")}
    files = []
    if policy in ("coarse", "union"):
        files = list(files_under(r["env"]["CARGO_MANIFEST_DIR"]))
        if "OUT_DIR" in r["env"] and os.path.isdir(r["env"]["OUT_DIR"]):
            files += files_under(r["env"]["OUT_DIR"], skip=())
    if policy in ("scan", "union"):
        paths, env_extra = rust_scan(r)
        files += [absolute(r["cwd"], p) for p in paths]
    return sorted({f for f in files if inside(f)} | closure), rust_env(r, env_extra)

# ---- C adapter --------------------------------------------------------------------------------------
def c_compiles(r):
    return "-c" in r["argv"]

def c_outputs(r):
    out = [absolute(r["cwd"], p) for p in after(r["argv"], "-o")]
    return [p for p in out if os.path.isfile(p)]

def c_inputs(r):
    a, cwd = r["argv"], r["cwd"]
    sources = [absolute(cwd, x) for x in a[1:] if x.endswith((".c", ".o", ".a"))
               and absolute(cwd, x) not in [absolute(cwd, p) for p in after(a, "-o")]]
    if not c_compiles(r):
        return sorted(sources), {}
    if policy == "coarse":
        dirs = [absolute(cwd, x[2:]) for x in a if x.startswith("-I")] + [os.path.dirname(s) for s in sources]
        files = [f for d in dirs for f in files_under(d, skip=()) if f.endswith((".h", ".c", ".inc"))]
    else:
        scan = [x for i, x in enumerate(a) if x not in ("-c", "-o") and not (i and a[i - 1] == "-o")]
        p = subprocess.run(scan + ["-M"], cwd=cwd, env=r["env"], capture_output=True, text=True)
        if p.returncode:
            raise RuntimeError("scan failed: " + p.stderr[-400:])
        files = [absolute(cwd, x) for x in depfile_paths(p.stdout)[0]]
    return sorted({f for f in files + sources if inside(f)}), {}

compiles = rust_compiles if kind == "rust" else c_compiles
outputs_of = rust_outputs if kind == "rust" else c_outputs
inputs_of = rust_inputs if kind == "rust" else c_inputs
selected = [r for r in records if compiles(r) or (kind == "c" and any(x.endswith(".o") for x in r["argv"]))]

# declarations are computed while the original tree is in place, before the invocation is replayed
plan = []
for r in selected:
    t = time.time()
    try:
        files, env = inputs_of(r)
        error = None
    except RuntimeError as e:
        files, env, error = [], {}, str(e)
    plan.append((r, files, env, time.time() - t, outputs_of(r), error))

saved = scratch + "/original-outputs"
shutil.rmtree(saved, ignore_errors=True)
os.makedirs(saved)
hidden = workspace + ".hidden"
os.rename(workspace, hidden)

def original(p):
    return hidden + p[len(workspace):]

passes = []

def keeps(root):
    return "%s.kept-%d" % (root, len(passes))

def replay(root):
    shutil.rmtree(root, ignore_errors=True)
    shutil.rmtree(keeps(root), ignore_errors=True)
    os.makedirs(root)
    root = os.path.realpath(root)
    made, results = {}, []
    move = lambda s: s.replace(workspace, root)
    for r, files, env, _, outs, error in plan:
        sandbox = root + "/s"
        shutil.rmtree(sandbox, ignore_errors=True)
        here = lambda s: s.replace(workspace, sandbox)
        items = []
        for f in files:
            src = made.get(f, original(f))
            if not os.path.isfile(src):
                continue
            os.makedirs(os.path.dirname(here(f)), exist_ok=True)
            shutil.copy2(src, here(f))
            items.append((f[len(workspace):], digest(src)))
        for o in outs:
            os.makedirs(os.path.dirname(here(o)), exist_ok=True)
        os.makedirs(here(r["cwd"]), exist_ok=True)
        argv = [here(x) for x in r["argv"]]
        key_argv = [x.replace(workspace, "$W") for x in r["argv"]]
        if remap:
            argv += ["--remap-path-prefix=" + sandbox + "=/w"] if kind == "rust" else ["-ffile-prefix-map=" + sandbox + "=/w"]
            if sys.platform == "darwin" and kind == "rust" and rust_links(r) and "bin" not in after(r["argv"], "--crate-type"):
                # the linker records the output path as the name of a dynamic library
                argv += ["-Clink-arg=-Wl,-install_name,@rpath/" + os.path.basename(outs[-1] if not any(o.endswith(".dylib") for o in outs) else next(o for o in outs if o.endswith(".dylib")))]
            if sys.platform == "darwin" and kind == "rust" and rust_links(r):
                argv += ["-Clink-arg=-Wl,-oso_prefix," + sandbox]
            if sys.platform == "darwin" and kind == "c" and not compiles(r):
                argv += ["-Wl,-oso_prefix," + sandbox]
        penv = {k: here(v) for k, v in env.items()}
        penv.update(PATH=r["env"]["PATH"], HOME=root, TMPDIR=root)
        if "--zero-ar-date" in sys.argv:
            penv["ZERO_AR_DATE"] = "1"
        key_env = sorted((k, v.replace(workspace, "$W")) for k, v in env.items())
        key = hashlib.sha256(json.dumps([key_argv, key_env, items]).encode()).hexdigest()[:16]
        p = subprocess.run(argv, cwd=here(r["cwd"]), env=penv, capture_output=True, text=True)
        digests = {}
        for o in outs:
            name = o[len(workspace):]
            if p.returncode == 0 and os.path.isfile(here(o)):
                keep = keeps(root) + name
                os.makedirs(os.path.dirname(keep), exist_ok=True)
                shutil.copy2(here(o), keep)
                made[o] = keep
                digests[name] = digest(keep)
        missing = [o[len(workspace):] for o in outs if o[len(workspace):] not in digests]
        message = error or ""
        if p.returncode:
            found = [l for l in p.stderr.splitlines() if "error" in l.lower()]
            message = (found or p.stderr.splitlines() or ["?"])[0][:200]
        results.append({"ok": p.returncode == 0 and not missing and not error, "key": key, "digests": digests,
                        "message": message or ("missing " + " ".join(missing) if missing else "")})
    passes.append(root)
    return results

try:
    # two roots of different lengths, as attempts of a sandbox are
    one = replay(scratch + "/r1")
    time.sleep(2)
    two = replay(scratch + ("/r1" if "--same-root" in sys.argv else "/a-much-longer-root-name/r2"))
finally:
    os.rename(hidden, workspace)

def label(r):
    a = r["argv"]
    if kind == "rust":
        return after(a, "--crate-name")[0]
    return (after(a, "-o") or ["?"])[0]

print("%-22s %5s %6s %8s %8s %8s  %s" % ("unit", "ok", "inputs", "same-key", "same-out", "scan-s/s", "message"))
for (r, files, env, scan, outs, _), x, y in zip(plan, one, two):
    print("%-22s %5s %6d %8s %8s %4.2f/%4.2f  %s" % (
        label(r), x["ok"] and y["ok"], len(files), x["key"] == y["key"], x["digests"] == y["digests"], scan, r["seconds"],
        x["message"]))
    for name in x["digests"]:
        if x["digests"][name] != y["digests"].get(name):
            print("    differs: " + name)
