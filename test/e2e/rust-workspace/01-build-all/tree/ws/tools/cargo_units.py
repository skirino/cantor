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
    return "lib%s.dylib" % c if k == "proc-macro" else ("lib%s.rlib" % c if k == "lib" else "bin-" + c)


def closure(name, seen=None):
    seen = [] if seen is None else seen
    for d in pk[name]["dependencies"]:
        if d["name"] in pk and d["name"] not in seen:
            seen.append(d["name"])
            closure(d["name"], seen)
    return seen


TOOLCHAIN = {"target": "//rust:toolchain", "output": "toolchain"}
ENV = {"PATH": "/usr/bin:/bin"}
targets = []


def target(label, argv, inputs, outputs, tree_outputs=()):
    declarations = [{"path": path, "form": "tree" if path in tree_outputs else "file"} for path in outputs]
    targets.append({"label": label, "kind": "cantor.command", "kind_version": 2,
                    "attributes": {"argv": argv, "inputs": inputs, "outputs": declarations, "env": ENV, "timeout": 600,
                                   # the host's shell and linker
                                   "requires": ["host-commands"]}})


files = ["ws/cargo-metadata.json"]
dirs = []
for name, p in sorted(pk.items()):
    cd = crate_dir(p)
    k = kind_of(p)
    c = cname(name)
    ed = p["edition"]
    srcs = [{"source": s} for s in sources(p)]
    dirs.append(cd + "/src")
    lib_src = [t["src_path"] for t in p["targets"] if t["kind"][0] in ("lib", "proc-macro", "bin")][0]
    main_src = cd + "/" + os.path.relpath(lib_src, os.path.dirname(p["manifest_path"]))
    pre, extra_inputs, flags = "", [], ""
    if has_build_script(p):
        bs = cd + "/build.rs"
        build_program = "build-" + c
        build_out = "out-" + c
        build_flags = "flags-" + c + ".txt"
        target("//ws:%s-build" % name,
               ["/bin/sh", "-c", "./rust/toolchain/bin/rustc --crate-name build_script_build --crate-type bin --edition %s -o ws/%s %s" % (ed, build_program, bs)],
               [TOOLCHAIN, {"source": bs}], [build_program])
        target("//ws:%s-build-run" % name,
               ["/bin/sh", "-c", "mkdir -p ws/%s && OUT_DIR=$PWD/ws/%s ./ws/%s > ws/raw-%s.txt && { grep '^cargo:rustc-cfg=' ws/raw-%s.txt | sed 's/^cargo:rustc-cfg=/--cfg /' || true; } > ws/%s" % (build_out, build_out, build_program, c, c, build_flags)],
               [{"target": "//ws:%s-build" % name, "output": build_program}], [build_out, build_flags], tree_outputs=[build_out])
        pre = "OUT_DIR=$PWD/ws/%s " % build_out
        flags = "$(cat ws/%s) " % build_flags
        extra_inputs = [{"target": "//ws:%s-build-run" % name, "output": build_out},
                        {"target": "//ws:%s-build-run" % name, "output": build_flags}]
    direct = [d["name"] for d in p["dependencies"] if d["name"] in pk]
    externs = " ".join("--extern %s=ws/%s" % (cname(d), artifact(pk[d])) for d in sorted(direct))
    dep_inputs = [{"target": "//ws:%s" % d, "output": artifact(pk[d])} for d in sorted(closure(name))]
    crate_type = {"proc-macro": "proc-macro", "lib": "rlib", "bin": "bin"}[k]
    cmd = "%s./rust/toolchain/bin/rustc --crate-name %s --crate-type %s --edition %s --emit=link -o ws/%s %s-L dependency=ws %s%s" % (
        pre, c, crate_type, ed, artifact(p), (externs + " ") if externs else "", flags, main_src)
    target("//ws:%s" % name, ["/bin/sh", "-c", cmd], [TOOLCHAIN] + srcs + dep_inputs + extra_inputs, [artifact(p)])
    if has_build_script(p):
        dirs.append(cd)

# a target that runs the binary
for name, p in sorted(pk.items()):
    if kind_of(p) == "bin":
        run_output = cname(name) + "-out.txt"
        target("//ws:%s-run" % name, ["/bin/sh", "-c", "./ws/%s > ws/%s" % (artifact(p), run_output)],
               [{"target": "//ws:%s" % name, "output": artifact(p)}], [run_output])

print(json.dumps({"protocol_version": 1, "targets": targets,
                  "read_set": {"files": files, "directories": sorted(set(dirs)), "missing": []}}, indent=1))
