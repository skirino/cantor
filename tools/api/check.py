#!/usr/bin/env python3
"""Compares the public APIs of a codebase with the recorded baselines (docs/design/distribution/public-api-compatibility.md).

usage: check.py [--update] [--codebase <dir>]     (default: the dev codebase, after tools/dev.sh build)
       check.py diff <old> <new>                  two report files

For every surface the whole namespace is reported (tools/api/report.py) and compared with
api/report/<surface>.txt. Every difference is printed. It fails when a name that api/stable.txt lists was
removed or changed and api/boundaries.md does not record it, or when a listed name is in no surface; other
differences do not fail. The baselines
are the last release's: only --update rewrites them.
"""

import argparse
import os
import pathlib
import re
import sys

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import report as reports  # noqa: E402

ROOT = pathlib.Path(__file__).resolve().parents[2]
DEV = pathlib.Path(os.environ.get("CANTOR_DEV", ROOT / ".cantor-dev"))


def pin(name):
    return re.search(rf'^{name}="([^"]+)"', (ROOT / "tools/dev.sh").read_text(), re.M).group(1)


def surfaces():
    """(surface, namespace, excluded children): the namespaces of the pinned releases, compared by surface."""
    return [
        ("cantor", "cantor", ("internal", "test", "tests")),
        ("base", "lib.base", ()),
        ("json", "lib.unison_json_" + pin("JSON_RELEASE").replace(".", "_"), ()),
    ]


def parse(text):
    """name -> (kind, identity, readable). A name can be a type and a term (a namespace holds both)."""
    found = {}
    for line in text.splitlines():
        kind, name, identity, *readable = line.split(" ", 3)
        found[name, "declaration" if kind in ("type", "ability") else "term"] = (kind, identity, "".join(readable))
    return found


def compare(old, new):
    """(change, name, old entry, new entry) with change in added, removed, changed."""
    out = []
    for key in sorted(old.keys() | new.keys()):
        a, b = old.get(key), new.get(key)
        if a is None:
            out.append(("added", key[0], None, b))
        elif b is None:
            out.append(("removed", key[0], a, None))
        elif a[:2] != b[:2]:
            out.append(("changed", key[0], a, b))
    return out


def describe(surface, changes):
    """The changes as text; the terms whose signature mentions a changed type are listed under it."""
    types = [name for change, name, a, _ in changes if change == "changed" and a[0] in ("type", "ability")]
    lines, grouped = [], set()
    for type_name in types:
        lines.append(f"{surface}: changed declaration {type_name}")
        mentions = re.compile(rf"(?<![\w.]){re.escape(type_name)}(?![\w.'])")
        for index, (change, name, a, b) in enumerate(changes):
            if change == "changed" and a[0] not in ("type", "ability") and mentions.search(b[2]):
                lines.append(f"{surface}:   {change} {name} : {b[2]}")
                grouped.add(index)
    for index, (change, name, a, b) in enumerate(changes):
        if index in grouped or (change == "changed" and name in types and a[0] in ("type", "ability")):
            continue
        kind, _, readable = b or a
        was = f"\n{surface}:     was: {a[2]}" if change == "changed" and a[2] != b[2] else ""
        lines.append(f"{surface}: {change} {kind} {name}{' : ' + readable if readable else ''}{was}")
    return "".join(line + "\n" for line in lines)


def stable_names(text):
    return [line.split("#")[0].strip() for line in text.splitlines() if line.split("#")[0].strip()]


def violations(surface, changes, stable, boundaries):
    """Stable names (written with the surface: `cantor.TargetSpec`, or `x.*`) removed or changed."""
    out = []
    for change, name, _, _ in changes:
        full = f"{surface}.{name}"
        covered = any(full == s or (s.endswith(".*") and full.startswith(s[:-1])) for s in stable)
        if change != "added" and covered and f"`{full}`" not in boundaries:
            out.append(f"FAIL: {full} is stable and was {change}; keep it, or record the boundary in api/boundaries.md")
    return out


def check(found, baselines, stable, boundaries, out=sys.stdout):
    """found: surface -> report text. Prints the differences; returns the failures."""
    failures = []
    for surface, text in found.items():
        baseline = baselines / f"{surface}.txt"
        if not baseline.exists():
            failures.append(f"FAIL: no baseline {baseline} (check.py --update records one)")
            continue
        changes = compare(parse(baseline.read_text()), parse(text))
        out.write(describe(surface, changes))
        failures += violations(surface, changes, stable, boundaries)
        # a mistyped line would otherwise commit to nothing (a removed name is reported above)
        names = {f"{surface}.{name}" for report in (baseline.read_text(), text) for name, _ in parse(report)}
        failures += [f"FAIL: {s} is listed as stable, but there is no such name" for s in stable
                     if s.startswith(f"{surface}.") and not s.endswith(".*") and s not in names]
    return failures


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--update", action="store_true")
    parser.add_argument("--codebase", default=str(DEV / "codebase"))
    parser.add_argument("diff", nargs="*", help="diff <old> <new>")
    options = parser.parse_args()
    if options.diff:
        _, old, new = options.diff
        sys.stdout.write(describe(pathlib.Path(new).stem, compare(parse(pathlib.Path(old).read_text()), parse(pathlib.Path(new).read_text()))))
        return
    found = {surface: reports.report(options.codebase, namespace, excluded=excluded)
             for surface, namespace, excluded in surfaces()}
    baselines = ROOT / "api/report"
    if options.update:
        baselines.mkdir(exist_ok=True)
        for surface, text in found.items():
            (baselines / f"{surface}.txt").write_text(text)
            print(f"recorded {text.count(chr(10))} names in api/report/{surface}.txt")
        return
    failures = check(found, baselines, stable_names((ROOT / "api/stable.txt").read_text()),
                     (ROOT / "api/boundaries.md").read_text())
    for failure in failures:
        print(failure)
    if failures:
        sys.exit(1)
    print("API OK")


if __name__ == "__main__":
    main()
