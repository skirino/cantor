#!/usr/bin/env python3
"""Old consumers of every release still work (docs/design/distribution/public-api-compatibility.md).

usage: compat_test.py   (after tools/dev.sh build)

For each test/compat/<release>/:
  source/     repositories of a user, built with the current cantor (the runner of tools/test/e2e.sh);
              together they use every function that api/stable.txt names
  exchange/   old.u is compiled against the types and functions of the commit or tag named in `roots`,
              new.u against the current ones, and new.u runs old.u's rules
The control runs the exchange again with a shared type of the old side given another identity, which has to
fail: that each side compiles alone does not show that they work together.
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
sys.path.insert(0, str(ROOT / "tools"))
import packages  # noqa: E402

SHARED = ("cantor-types", "cantor-api")


def fail(message):
    sys.exit(f"FAIL: {message}")


def git(*args):
    return subprocess.run(["git", "-C", str(ROOT), *args], check=True, capture_output=True, text=True).stdout


def unused_stable_functions(sources):
    """The cantor.dsl functions of api/stable.txt that no source mentions (types are checked by their hashes)."""
    code = "\n".join(line.split("--")[0] for source in sources for line in source.read_text().splitlines())
    names = re.findall(r"^cantor\.dsl\.(\S+)$", (ROOT / "api/stable.txt").read_text(), re.M)
    functions = [n for n in names if not n.endswith("*") and not n.split(".")[-1][0].isupper()]
    return [n for n in functions if not re.search(rf"(?<![\w']){re.escape(n)}(?![\w'])", code)]


def old_sources(ref, into):
    """The sources of the shared packages at `ref`, in load order."""
    out = []
    for package in SHARED:
        for path in sorted(git("ls-tree", "--name-only", ref, f"packages/{package}/").split()):
            if path.endswith(".u"):
                file = into / package / pathlib.Path(path).name
                file.parent.mkdir(parents=True, exist_ok=True)
                file.write_text(git("show", f"{ref}:{path}"))
                out.append(file)
    return out


def exchange(release, old, tmp):
    """Runs the exchange of `release` with the old shared sources `old`; (passed, UCM's report)."""
    lines = ["``` ucm", "cantor/main> branch.empty compat-old"]
    lines += [f"cantor/compat-old> fork /main:{lib} {lib}" for lib in packages.LIBRARIES.values()]
    for source in [*old, release / "exchange/old.u"]:
        lines += [f"cantor/compat-old> load {source}", "cantor/compat-old> update"]
    lines += ["cantor/main> branch compat-new",
              "cantor/compat-new> fork /compat-old:cantor.compat lib.old.cantor.compat",
              f"cantor/compat-new> load {release / 'exchange/new.u'}",
              "cantor/compat-new> update",
              "cantor/compat-new> io.test cantor.compat.tests.exchange", "```"]
    transcript = tmp / "exchange.md"
    transcript.write_text("\n".join(lines) + "\n")
    ucm = ["ucm"] if shutil.which("ucm") else ["mise", "exec", "--", "ucm"]
    run = subprocess.run(ucm + ["-C", str(DEV / "codebase"), "transcript.fork", str(transcript)], cwd=ROOT,
                         env=dict(os.environ, TMPDIR=str(tmp)), capture_output=True, text=True, timeout=1200)
    output = transcript.with_suffix(".output.md")
    report = output.read_text() if output.exists() else run.stdout + run.stderr
    return run.returncode == 0 and "✗" not in report and "🚫" not in report, report


def main():
    releases = sorted(d for d in (ROOT / "test/compat").iterdir() if d.is_dir())
    if not releases:
        fail("test/compat has no release")
    unused = unused_stable_functions([s for d in releases for s in d.glob("source/**/*.u")])
    if unused:
        fail(f"no consumer in test/compat uses the stable function(s): {', '.join(unused)}")
    for release in releases:
        subprocess.run([str(ROOT / "tools/test/e2e.sh")], check=True,
                       env=dict(os.environ, E2E_DIR=str(release.relative_to(ROOT))))
        ref = (release / "roots").read_text().strip()
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            old = old_sources(ref, tmp / "old")
            passed, report = exchange(release, old, tmp)
            if not passed:
                print(report)
                fail(f"{release.name}: the old side ({ref}) and the current one do not exchange values")
            print(f"ok: {release.name}: rules of {ref} work with the current types")
            types = tmp / "old/cantor-types/00_types.u"
            text = types.read_text()
            changed = re.sub(r"(unique\[)c(\w+\] type cantor\.dsl\.Pkg\b)", r"\1cf\2", text)
            if changed == text:
                fail("the control found no identity of cantor.dsl.Pkg to change")
            types.write_text(changed)
            passed, report = exchange(release, old, tmp)
            # the old side still compiles alone: what fails is the consumer passing its Pkg to the old rule
            if passed or "The 1st argument to `rule`" not in report:
                print(report)
                fail(f"{release.name}: the control with another cantor.dsl.Pkg did not fail in the consumer")
            print(f"ok: {release.name}: with another identity of a shared type the consumer fails")
    print("COMPAT OK")


if __name__ == "__main__":
    main()
