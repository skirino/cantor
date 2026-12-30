#!/usr/bin/env python3
"""The packages under packages/ (docs/design/distribution/public-api-compatibility.md).

usage: packages.py files        the sources of the packages that are built into the engine, in load order
       packages.py transcript   a UCM transcript that compiles each package with only its dependencies

Both fail when a package.toml names a dependency that the table below does not allow, or a package defines
a name in the private namespace of another.
"""

import pathlib
import re
import sys
import tomllib

ROOT = pathlib.Path(__file__).resolve().parents[1]
PACKAGES = ROOT / "packages"

# The namespaces that the environment of a BUILD.u removes (cantor.internal.frontend.ensureEnvironment), and
# the packages that may define names in each.
PRIVATE = {
    "cantor.internal.": {"cantor-internal"},
    "cantor.api.internal.": {"cantor-api"},
    "cantor.cc.internal.": {"cantor-cc-rules"},
    "cantor.python.internal.": {"cantor-python-types", "cantor-python-rules"},
    "cantor.rust.internal.": {"cantor-rust-types", "cantor-rust-rules"},
}
DEFINITION = re.compile(
    r"^(?:(?:unique|structural)(?:\[[^\]]*\])?\s+)?(?:type|ability)\s+(cantor\.[\w.']*[\w'])"
    r"|^(cantor\.[\w.']*[\w'])\s*(?::|(?:\s+[A-Za-z_]\w*)*\s*=(?!=))"
)
# The cantor packages each package may depend on. Changing package.toml alone cannot widen it.
ALLOWED = {
    "cantor-types": set(),
    "cantor-api": {"cantor-types"},
    "cantor-internal": {"cantor-types", "cantor-api"},
    "cantor-cc-rules": {"cantor-types", "cantor-api"},
    "cantor-python-types": {"cantor-types"},
    "cantor-python-rules": {"cantor-types", "cantor-api", "cantor-python-types"},
    "cantor-rust-types": {"cantor-types"},
    "cantor-rust-rules": {"cantor-types", "cantor-api", "cantor-rust-types"},
}
# What the engine build loads. The packages of a language are rule libraries: a repository names them in
# the [libs] of its cantor.toml.
ENGINE = ("cantor-types", "cantor-api", "cantor-internal")
# The Share libraries a package may name, and where tools/dev.sh installs them.
LIBRARIES = {"@unison/base": "lib.base", "@unison/json": "lib.unison_json_1_4_2"}


def fail(message):
    sys.exit(f"packages.py: {message}")


def load():
    """The dependencies of every package, dependencies before dependents."""
    found = {d.name: tomllib.loads((d / "package.toml").read_text())["deps"] for d in PACKAGES.iterdir() if d.is_dir()}
    if set(found) != set(ALLOWED):
        fail(f"packages/ has {sorted(found)}, the table of allowed dependencies has {sorted(ALLOWED)}")
    for name, deps in found.items():
        for dep in deps:
            if dep not in LIBRARIES and dep not in ALLOWED[name]:
                fail(f"{name} must not depend on {dep}")
    for name in found:
        for source in sources(name):
            for line in source.read_text().splitlines():
                match = DEFINITION.match(line)
                defined = match and (match.group(1) or match.group(2))
                for prefix, owners in PRIVATE.items():
                    if defined and defined.startswith(prefix) and name not in owners:
                        fail(f"{name} must not define {defined}: {prefix} belongs to {', '.join(sorted(owners))}")
    order = []

    def visit(name, path):
        if name in path:
            fail(f"dependency cycle: {' -> '.join(path + [name])}")
        if name not in order:
            for dep in found[name]:
                if dep not in LIBRARIES:
                    visit(dep, path + [name])
            order.append(name)

    for name in ALLOWED:
        visit(name, [])
    return {name: found[name] for name in order}


def sources(name):
    return sorted((PACKAGES / name).glob("*.u"))


def transcript():
    lines = ["```ucm"]
    for name, deps in load().items():
        context = f"cantor/pkg-{name}>"
        lines.append(f"cantor/main> branch.empty pkg-{name}")
        for dep in deps:
            if dep in LIBRARIES:
                lines.append(f"{context} fork /main:{LIBRARIES[dep]} {LIBRARIES[dep]}")
            else:
                lib = dep.replace("-", "_")
                lines.append(f"{context} fork /pkg-{dep}:cantor lib.{lib}.cantor")
        for source in sources(name):
            lines += [f"{context} load {source}", f"{context} update"]
        tests = sorted((PACKAGES / name / "test").glob("*.u"))
        for test in tests:
            lines += [f"{context} load {test}", f"{context} update"]
        for test in tests:
            for term in re.findall(r"^(cantor\.tests\.[\w.]+) :", test.read_text(), re.M):
                lines.append(f"{context} io.test {term}")
    return "\n".join(lines + ["```"]) + "\n"


if __name__ == "__main__":
    if sys.argv[1:] == ["files"]:
        print("".join(f"{source}\n" for name in load() if name in ENGINE for source in sources(name)), end="")
    elif sys.argv[1:] == ["transcript"]:
        print(transcript(), end="")
    else:
        fail("usage: packages.py files | transcript")
