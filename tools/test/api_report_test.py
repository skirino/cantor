#!/usr/bin/env python3
"""The API report and its comparison (tools/api) on two small codebases built from nothing."""

import io
import pathlib
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools/api"))
import check  # noqa: E402
import report  # noqa: E402

COMMON = """
unique[cAAAA1111] ability demo.Log where log : Text -> ()
"""
OLD = COMMON + """
unique[cCCCC3333] type demo.Box = Box Nat
demo.body : Nat -> Nat
demo.body x = x
demo.signature : Nat -> Nat
demo.signature x = x
demo.open : demo.Box -> Nat
demo.open = cases demo.Box.Box n -> n
demo.renamed : Text ->{demo.Log} ()
demo.renamed t = demo.Log.log t
demo.lib.other : Nat
demo.lib.other = 1
"""
NEW = COMMON + """
unique[cCCCC3333] type demo.Box = Box Nat Nat
demo.body : Nat -> Nat
demo.body x = x Nat.+ 1
demo.signature : Nat -> Text
demo.signature _ = "x"
demo.open : demo.Box -> Nat
demo.open = cases demo.Box.Box n _ -> n
demo.newName : Text ->{demo.Log} ()
demo.newName t = demo.Log.log t
demo.lib.other : Text
demo.lib.other = "1"
"""


def build(work, source):
    work.mkdir()
    (work / "defs.u").write_text(source)
    (work / "setup.md").write_text(
        "``` ucm\nscratch/main> builtins.mergeio lib.builtin\nscratch/main> load defs.u\nscratch/main> add\n```\n")
    run = subprocess.run(report.UCM + ["-C", str(work / "cb"), "transcript.in-place", "setup.md"],
                         cwd=work, capture_output=True, text=True, timeout=300)
    if run.returncode != 0:
        raise SystemExit(f"setup failed:\n{run.stdout}\n{run.stderr}")
    return report.report(work / "cb", "demo", "scratch")


def expect(what, condition):
    if not condition:
        raise SystemExit(f"FAIL: {what}")
    print(f"ok: {what}")


def main():
    with tempfile.TemporaryDirectory() as tmp:
        tmp = pathlib.Path(tmp)
        old, new = build(tmp / "old", OLD), build(tmp / "new", NEW)
        changes = check.compare(check.parse(old), check.parse(new))
        by_name = {name: change for change, name, _, _ in changes}
        expect("a change of a body alone is not a difference", "body" not in by_name and "body" in old)
        expect("a changed signature is", by_name.get("signature") == "changed")
        expect("a changed declaration changes the type and what mentions it",
               by_name.get("Box") == "changed" and by_name.get("open") == "changed" and by_name.get("Box.Box") == "changed")
        expect("a new name appears and a rename is a removal and an addition",
               by_name.get("newName") == "added" and by_name.get("renamed") == "removed")
        expect("an ability and its operation are reported", "ability Log #" in old and "constructor Log.log #" in old)
        expect("a built-in is referred to by name, without an invented hash", "term body" in old and "Nat -> Nat" in old)
        expect("nested lib namespaces are left out", "lib.other" not in old)
        text = check.describe("demo", changes)
        expect("terms are listed under the changed type they mention",
               text.index("changed declaration Box") < text.index("changed open") < text.index("removed term renamed"))

        baselines = tmp / "baselines"
        baselines.mkdir()
        (baselines / "demo.txt").write_text(old)
        quiet = io.StringIO()
        stable = ["demo.signature", "demo.Box.*", "demo.body"]
        failed = check.check({"demo": new}, baselines, stable, "", quiet)
        expect("a change of a stable name fails and names it",
               sorted(f.split()[1] for f in failed) == ["demo.Box.Box", "demo.signature"])
        expect("a recorded boundary lets it pass",
               check.check({"demo": new}, baselines, stable, "`demo.signature` `demo.Box.Box`", quiet) == [])
        expect("other differences do not fail", check.check({"demo": new}, baselines, [], "", quiet) == [])
        expect("a stable name that does not exist fails",
               [f.split()[1] for f in check.check({"demo": new}, baselines, ["demo.sgnature"], "", quiet)] == ["demo.sgnature"])
        expect("a missing baseline fails", check.check({"other": new}, baselines, [], "", quiet) != [])
        expect("the comparison leaves the baseline", (baselines / "demo.txt").read_text() == old)
    print("API REPORT OK")


if __name__ == "__main__":
    main()
