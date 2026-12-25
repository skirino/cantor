#!/usr/bin/env python3
"""The public API of a namespace of a codebase, one line per name (docs/design/distribution/public-api-compatibility.md).

usage: report.py <codebase> <namespace> [--project <name>] [--exclude <child>]...

Line: <kind> <name> <identity> <readable signature>, sorted by name, names relative to <namespace>. Nested
`lib` namespaces are never entered. The identity of a type or ability is its declaration hash; that of a
term is a digest of its signature with every reference as a hash and the type variables numbered.
"""

import argparse
import hashlib
import json
import os
import pathlib
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import time
import urllib.parse
import urllib.request

UCM = ["ucm"] if shutil.which("ucm") else ["mise", "exec", "--", "ucm"]


class Server:
    """`ucm headless` on a copy of a codebase. Its standard input stays open (it exits at end of input)."""

    def __init__(self, codebase, project):
        self.tmp = tempfile.TemporaryDirectory()
        copy = pathlib.Path(self.tmp.name) / "codebase"
        shutil.copytree(codebase, copy, symlinks=True, ignore=shutil.ignore_patterns("*.lockfile"))
        with socket.socket() as s:
            s.bind(("127.0.0.1", 0))
            port = s.getsockname()[1]
        self.process = subprocess.Popen(
            UCM + ["-c", str(copy), "headless", "--port", str(port), "--token", "tok"],
            stdin=subprocess.PIPE, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
        self.root = f"http://127.0.0.1:{port}/tok/api/projects/{project}/branches/main"
        for _ in range(240):
            try:
                self.list("lib", timeout=5)
                return
            except OSError:
                time.sleep(0.5)
        self.close()
        raise SystemExit("ucm headless did not answer")

    def list(self, namespace, timeout=300):
        query = urllib.parse.urlencode({"namespace": namespace})
        with urllib.request.urlopen(f"{self.root}/list?{query}", timeout=timeout) as response:
            return json.load(response)["namespaceListingChildren"]

    def close(self):
        # the whole process group: the server may be a child of a shell wrapper, and it holds the codebase lock
        try:
            os.killpg(self.process.pid, signal.SIGTERM)
        except ProcessLookupError:
            pass
        try:
            self.process.wait(timeout=20)
        except subprocess.TimeoutExpired:
            os.killpg(self.process.pid, signal.SIGKILL)
            self.process.wait()
        self.tmp.cleanup()


def tokens(signature):
    """The normalised tokens of a signature and their readable form, references still as hashes."""
    out, readable, variables = [], [], {}
    for part in signature:
        segment, annotation = part["segment"], part.get("annotation") or {}
        readable.append(segment)
        if annotation.get("tag") in ("HashQualifier", "TypeReference", "TermReference"):
            out.append(annotation.get("contents", segment))
        elif annotation.get("tag") == "Var":
            out.append(variables.setdefault(segment, f"v{len(variables)}"))
        elif segment.strip():
            out.append(segment.strip())
    return out, " ".join("".join(readable).split())


def walk(server, namespace, excluded):
    """(kind, name below the namespace, identity, readable signature) of everything under `namespace`."""
    found, pending = [], [""]
    while pending:
        below = pending.pop()
        for child in server.list(f"{namespace}.{below}" if below else namespace):
            tag, contents = child["tag"], child["contents"]
            if tag == "Subnamespace":
                name = contents["namespaceName"]
                if name != "lib" and not (not below and name in excluded):
                    pending.append(f"{below}.{name}" if below else name)
            elif tag == "TypeObject":
                kind = "ability" if contents["typeTag"] == "Ability" else "type"
                name = f"{below}.{contents['typeName']}" if below else contents["typeName"]
                found.append((kind, name, contents["typeHash"], ""))
            elif tag == "TermObject":
                kind = "constructor" if contents["termTag"].endswith("Constructor") else "term"
                name = f"{below}.{contents['termName']}" if below else contents["termName"]
                normal, readable = tokens(contents["termType"])
                identity = "#" + hashlib.sha256(" ".join(normal).encode()).hexdigest()[:32]
                found.append((kind, name, identity, readable))
    return found


def report(codebase, namespace, project="cantor", excluded=()):
    server = Server(codebase, project)
    try:
        found = walk(server, namespace, set(excluded))
    finally:
        server.close()
    # readable signatures name the types of the namespace; other references stay hashes
    names = {identity: name for kind, name, identity, _ in found if kind in ("type", "ability")}
    lines = []
    for kind, name, identity, readable in found:
        for hash_, type_name in names.items():
            readable = readable.replace(hash_, type_name)
        readable = readable.replace("##", "")
        lines.append(f"{kind} {name} {identity} {readable}".rstrip())
    return "".join(line + "\n" for line in sorted(lines, key=lambda l: (l.split(" ")[1], l)))


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("codebase")
    parser.add_argument("namespace")
    parser.add_argument("--project", default="cantor")
    parser.add_argument("--exclude", action="append", default=[])
    options = parser.parse_args()
    sys.stdout.write(report(options.codebase, options.namespace, options.project, options.exclude))


if __name__ == "__main__":
    main()
