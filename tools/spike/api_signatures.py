#!/usr/bin/env python3
"""Spike (cantor-0j2i): are normalised API signatures from the UCM codebase API stable?

usage: api_signatures.py stability            two codebases built from scratch (no network)
       api_signatures.py cost <codebase>      getDefinition over all of lib.base of a copy of <codebase>
                                              (a codebase whose cantor/main has lib.base, e.g. the
                                              template of tools/dev.sh)

Recorded in docs/development/spikes/api-signatures.md.
"""

import hashlib
import json
import os
import pathlib
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import urllib.parse
import urllib.request

UCM = ["ucm"] if shutil.which("ucm") else ["mise", "exec", "--", "ucm"]

# the same definitions twice: B renames the namespace, the types and abilities (so that the order of
# their names flips) and the type variables, and writes each ability list in the other order
SOURCES = {
    "A": """
unique[cAAAA1111] ability demo.Alog where alog : Text -> ()
unique[cBBBB2222] ability demo.Zstop where zstop : ()
structural type demo.Pair a = Pair a a
unique[cCCCC3333] type demo.Box a = Box a
unique type demo.Fresh = Fresh

demo.one : a -> b ->{demo.Alog, demo.Zstop} demo.Box a
demo.one x y =
  demo.Alog.alog "x"
  demo.Zstop.zstop
  demo.Box.Box x

demo.swapped : a -> b ->{demo.Zstop, demo.Alog} demo.Box a
demo.swapped x y = demo.one x y

demo.poly : (a ->{g} b) -> a ->{g, demo.Alog, demo.Zstop} b
demo.poly f a =
  demo.Alog.alog "p"
  demo.Zstop.zstop
  f a

demo.pair : demo.Pair Text -> Text
demo.pair = cases demo.Pair.Pair a _ -> a

demo.fresh : demo.Fresh -> Nat
demo.fresh _ = 1
""",
    "B": """
unique[cAAAA1111] ability other.Zlog where zlog : Text -> ()
unique[cBBBB2222] ability other.Astop where astop : ()
structural type other.Twin x = Twin x x
unique[cCCCC3333] type other.Crate x = Crate x
unique type other.Fresh = Fresh

other.one : x -> y ->{other.Astop, other.Zlog} other.Crate x
other.one x y =
  other.Zlog.zlog "x"
  other.Astop.astop
  other.Crate.Crate x

other.swapped : x -> y ->{other.Zlog, other.Astop} other.Crate x
other.swapped x y = other.one x y

other.poly : (x ->{e} y) -> x ->{other.Astop, e, other.Zlog} y
other.poly f a =
  other.Zlog.zlog "p"
  other.Astop.astop
  f a

other.pair : other.Twin Text -> Text
other.pair = cases other.Twin.Twin a _ -> a

other.fresh : other.Fresh -> Nat
other.fresh _ = 1
""",
}


class Server:
    """`ucm headless` on a codebase. Its standard input stays open (it exits at end of input)."""

    def __init__(self, codebase, port, project="scratch"):
        self.process = subprocess.Popen(
            UCM + ["-c", str(codebase), "headless", "--port", str(port), "--token", "tok"],
            stdin=subprocess.PIPE, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
        self.root = f"http://127.0.0.1:{port}/tok/api/projects/{project}/branches/main"
        for _ in range(120):
            try:
                self.get("/getDefinition?names=none", timeout=5)
                return
            except OSError:
                time.sleep(0.5)
        self.close()
        raise SystemExit("ucm headless did not answer")

    def get(self, path, timeout=300):
        with urllib.request.urlopen(self.root + path, timeout=timeout) as response:
            return json.load(response)

    def definitions(self, names):
        query = urllib.parse.urlencode([("names", n) for n in names])
        return self.get("/getDefinition?" + query)

    def close(self):
        # the whole process group: the server itself may be a child of a shell wrapper, and it holds the
        # codebase lock
        try:
            os.killpg(self.process.pid, signal.SIGTERM)
        except ProcessLookupError:
            pass
        try:
            self.process.wait(timeout=20)
        except subprocess.TimeoutExpired:
            os.killpg(self.process.pid, signal.SIGKILL)
            self.process.wait()


def tokens(signature, sort_abilities):
    """The normalised tokens of a signature: no layout, references as hashes, variables numbered."""
    out, variables = [], {}
    for part in signature:
        segment, annotation = part["segment"], part.get("annotation") or {}
        tag = annotation.get("tag")
        if tag in ("TypeReference", "TermReference"):
            out.append(annotation["contents"])
        elif tag == "Var":
            out.append(variables.setdefault(segment, f"v{len(variables)}"))
        elif segment.strip():
            out.append(segment.strip())
    if not sort_abilities:
        return out
    result, i = [], 0
    while i < len(out):
        if out[i] != "{":
            result.append(out[i])
            i += 1
            continue
        end = out.index("}", i)
        members, current = [], []
        for t in out[i + 1:end]:
            if t == ",":
                members.append(current)
                current = []
            else:
                current.append(t)
        if current:
            members.append(current)
        # (variables are numbered again below, after the references have their order)
        members.sort(key=lambda m: (not m[0].startswith("#"), m))
        result.append("{")
        for k, m in enumerate(members):
            result += ([","] if k else []) + m
        result.append("}")
        i = end + 1
    return result


def stability():
    found, types = {}, {}
    with tempfile.TemporaryDirectory() as tmp:
        for port, (which, source) in enumerate(sorted(SOURCES.items()), start=47321):
            work = pathlib.Path(tmp) / which
            work.mkdir()
            (work / "defs.u").write_text(source)
            (work / "setup.md").write_text(
                "``` ucm\nscratch/main> builtins.mergeio lib.builtin\nscratch/main> load defs.u\nscratch/main> add\n```\n")
            run = subprocess.run(UCM + ["-C", str(work / "cb"), "transcript.in-place", "setup.md"],
                                 cwd=work, capture_output=True, text=True, timeout=300)
            if run.returncode != 0:
                raise SystemExit(f"setup of {which} failed:\n{run.stdout}\n{run.stderr}")
            namespace = "demo" if which == "A" else "other"
            server = Server(work / "cb", port)
            try:
                names = [f"{namespace}.{n}" for n in ("one", "swapped", "poly", "pair", "fresh")]
                for h, d in server.definitions(names)["termDefinitions"].items():
                    found[which, d["bestTermName"].split(".")[-1]] = d["signature"]
                pair, box = ("Pair", "Box") if which == "A" else ("Twin", "Crate")
                for kind, name in (("structural", pair), ("unique[guid]", box), ("unique", "Fresh")):
                    definitions = server.definitions([f"{namespace}.{name}"])["typeDefinitions"]
                    types[which, kind] = next(iter(definitions))
            finally:
                server.close()
    for kind in ("structural", "unique[guid]", "unique"):
        a, b = types["A", kind], types["B", kind]
        print(f"type {kind:13} same hash in both codebases: {a == b}")
    for name in ("one", "swapped", "poly", "pair", "fresh"):
        for label, sort in (("as printed", False), ("abilities sorted", True)):
            a, b = tokens(found["A", name], sort), tokens(found["B", name], sort)
            print(f"{name:8} {label:17} equal: {a == b}")
            if a != b and sort:
                print("    A:", " ".join(t[:10] for t in a))
                print("    B:", " ".join(t[:10] for t in b))
    print("one vs swapped within A, as printed:", tokens(found["A", "one"], False) == tokens(found["A", "swapped"], False))


def walk(server, namespace):
    """Every term and type name under a namespace, without nested lib namespaces."""
    listing = server.get("/list?" + urllib.parse.urlencode({"namespace": namespace}))
    terms, types = [], []
    for child in listing["namespaceListingChildren"]:
        tag, contents = child["tag"], child["contents"]
        if tag == "TermObject":
            terms.append(f"{namespace}.{contents['termName']}")
        elif tag == "TypeObject":
            types.append(f"{namespace}.{contents['typeName']}")
        elif tag == "Subnamespace" and contents["namespaceName"] != "lib":
            more_terms, more_types = walk(server, f"{namespace}.{contents['namespaceName']}")
            terms += more_terms
            types += more_types
    return terms, types


def cost(codebase):
    with tempfile.TemporaryDirectory() as tmp:
        copy = pathlib.Path(tmp) / "cb"
        shutil.copytree(codebase, copy, symlinks=True)
        server = Server(copy, 47323, "cantor")
        try:
            start = time.monotonic()
            terms, types = walk(server, "lib.base")
            walked = time.monotonic()
            print(f"walk: {len(terms)} term names, {len(types)} type names in {walked - start:.0f} s", flush=True)
            digests, failed, batch = {}, 0, 100
            for i in range(0, len(terms), batch):
                try:
                    for h, d in server.definitions(terms[i:i + batch])["termDefinitions"].items():
                        digests[h] = hashlib.sha256(" ".join(tokens(d["signature"], True)).encode()).hexdigest()
                except OSError:
                    failed += 1
                if i % (10 * batch) == 0:
                    print(f"  {i + batch} names after {time.monotonic() - walked:.0f} s", flush=True)
            done = time.monotonic()
        finally:
            server.close()
    print(f"getDefinition: {len(digests)} distinct terms in {done - walked:.0f} s (batches of {batch}, {failed} failed)")
    print(f"load average: {os.getloadavg()[0]:.1f}")


if __name__ == "__main__":
    if sys.argv[1:] == ["stability"]:
        stability()
    elif len(sys.argv) == 3 and sys.argv[1] == "cost":
        cost(pathlib.Path(sys.argv[2]))
    else:
        raise SystemExit(__doc__)
