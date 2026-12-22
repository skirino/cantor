#!/usr/bin/env python3
"""A discovery process (cantor-3ii): one target per rustc invocation of a Cargo workspace, from the output of
`cargo metadata` that is kept in ws/cargo-metadata.json. Library, proc-macro and binary crates, and build scripts
(compile, then run: the cargo:rustc-cfg lines become flags that the crate's rustc reads when it runs).
Not a Cargo: no features, profiles or external crates."""
import json, os, sys

meta = json.load(open("ws/cargo-metadata.json"))
root = meta["workspace_root"]
pk = {p["name"]: p for p in meta["packages"]}


def rel(path):
    return os.path.relpath(path, root)


def cname(name):
    return name.replace("-", "_")


def kind_of(p):
    ks = [k for t in p["targets"] for k in t["kind"]]
    for k in ("proc-macro", "lib", "bin"):
        if k in ks:
            return k
    raise SystemExit("crate %s has no lib, proc-macro or bin target" % p["name"])


def crate_dir(p):
    return "ws/" + os.path.dirname(rel(p["manifest_path"]))


def has_build_script(p):
    return any("custom-build" in t["kind"] for t in p["targets"])


def sources(p):
    d = crate_dir(p) + "/src"
    out = []
    for dirpath, _, files in os.walk(d):
        for f in sorted(files):
            if f.endswith(".rs"):
                out.append(os.path.join(dirpath, f))
    return sorted(out)


def artifact(p):
    k = kind_of(p)
    c = cname(p["name"])
    return "lib%s.dylib" % c if k == "proc-macro" else ("lib%s.rlib" % c if k == "lib" else c)


def closure(name, seen=None):
    seen = [] if seen is None else seen
    for d in pk[name]["dependencies"]:
        if d["name"] in pk and d["name"] not in seen:
            seen.append(d["name"])
            closure(d["name"], seen)
    return seen


TOOLCHAIN = {"as": "toolchain", "target": "//rust:toolchain", "output": "toolchain"}
ENV = {"PATH": "/usr/bin:/bin"}
targets = []


def target(label, argv, inputs, outputs):
    targets.append({"label": label, "kind": "cantor.command", "kind_version": 1,
                    "attributes": {"argv": argv, "inputs": inputs, "outputs": outputs, "env": ENV, "timeout": 600}})


files = ["ws/cargo-metadata.json"]
dirs = []
for name, p in sorted(pk.items()):
    cd = crate_dir(p)
    k = kind_of(p)
    c = cname(name)
    ed = p["edition"]
    srcs = [{"as": s, "source": s} for s in sources(p)]
    dirs.append(cd + "/src")
    lib_src = [t["src_path"] for t in p["targets"] if t["kind"][0] in ("lib", "proc-macro", "bin")][0]
    main_src = cd + "/" + os.path.relpath(lib_src, os.path.dirname(p["manifest_path"]))
    pre, extra_inputs, flags = "", [], ""
    if has_build_script(p):
        bs = cd + "/build.rs"
        target("//ws:%s-build" % name,
               ["/bin/sh", "-c", "./toolchain/bin/rustc --crate-name build_script_build --crate-type bin --edition %s -o build_script_build %s" % (ed, bs)],
               [TOOLCHAIN, {"as": bs, "source": bs}], ["build_script_build"])
        target("//ws:%s-build-run" % name,
               ["/bin/sh", "-c", "mkdir -p out && OUT_DIR=$PWD/out ./build_script_build > raw.txt && { grep '^cargo:rustc-cfg=' raw.txt | sed 's/^cargo:rustc-cfg=/--cfg /' || true; } > flags.txt"],
               [{"as": "build_script_build", "target": "//ws:%s-build" % name, "output": "build_script_build"}], ["out", "flags.txt"])
        pre = "OUT_DIR=$PWD/out "
        flags = "$(cat flags.txt) "
        extra_inputs = [{"as": "out", "target": "//ws:%s-build-run" % name, "output": "out"},
                        {"as": "flags.txt", "target": "//ws:%s-build-run" % name, "output": "flags.txt"}]
    direct = [d["name"] for d in p["dependencies"] if d["name"] in pk]
    externs = " ".join("--extern %s=%s" % (cname(d), artifact(pk[d])) for d in sorted(direct))
    dep_inputs = [{"as": artifact(pk[d]), "target": "//ws:%s" % d, "output": artifact(pk[d])} for d in sorted(closure(name))]
    crate_type = {"proc-macro": "proc-macro", "lib": "rlib", "bin": "bin"}[k]
    cmd = "%s./toolchain/bin/rustc --crate-name %s --crate-type %s --edition %s --emit=link -o %s %s-L dependency=. %s%s" % (
        pre, c, crate_type, ed, artifact(p), (externs + " ") if externs else "", flags, main_src)
    target("//ws:%s" % name, ["/bin/sh", "-c", cmd], [TOOLCHAIN] + srcs + dep_inputs + extra_inputs, [artifact(p)])
    if has_build_script(p):
        dirs.append(cd)

# a target that runs the binary
for name, p in sorted(pk.items()):
    if kind_of(p) == "bin":
        target("//ws:%s-run" % name, ["/bin/sh", "-c", "./%s > out.txt" % name],
               [{"as": name, "target": "//ws:%s" % name, "output": name}], ["out.txt"])

print(json.dumps({"protocol_version": 1, "targets": targets,
                  "read_set": {"files": files, "directories": sorted(set(dirs)), "missing": []}}, indent=1))
