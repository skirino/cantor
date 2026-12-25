#!/usr/bin/env python3
"""Spike (cantor-n63k): what kqueue vnode watching reports about a source tree, and what direct validation costs.

usage: watch_coverage.py     (macOS; works in temporary directories of its own)
"""

import hashlib
import os
import pathlib
import resource
import select
import tempfile
import time


class Watch:
    def __init__(self, paths):
        self.queue = select.kqueue()
        self.names = {}
        for path in paths:
            fd = os.open(path, os.O_EVTONLY if hasattr(os, "O_EVTONLY") else os.O_RDONLY)
            self.names[fd] = str(path)
            flags = (select.KQ_NOTE_WRITE | select.KQ_NOTE_DELETE | select.KQ_NOTE_RENAME | select.KQ_NOTE_EXTEND
                     | select.KQ_NOTE_ATTRIB | select.KQ_NOTE_REVOKE)
            event = select.kevent(fd, select.KQ_FILTER_VNODE, select.KQ_EV_ADD | select.KQ_EV_CLEAR, flags)
            self.queue.control([event], 0)

    def events(self):
        return self.queue.control(None, 64, 0.2)

    def close(self):
        for fd in self.names:
            os.close(fd)
        self.queue.close()


def case(title, watched, change):
    with tempfile.TemporaryDirectory() as tmp:
        root = pathlib.Path(tmp) / "outer" / "repo"
        (root / "pkg").mkdir(parents=True)
        (root / "pkg/a.txt").write_text("one\n")
        watch = Watch([root / w for w in watched])
        change(root)
        seen = watch.events()
        watch.close()
        print(f"| {title} | {', '.join(watched)} | {'reported' if seen else '**nothing**'} |")


def overwrite(root):
    (root / "pkg/a.txt").write_text("two\n")


def replace(root):
    (root / "pkg/new").write_text("two\n")
    os.replace(root / "pkg/new", root / "pkg/a.txt")


def replaced_then_written(root):
    replace(root)


def create(root):
    (root / "pkg/absent.txt").write_text("x")


def move_root(root):
    os.rename(root, root.with_name("moved"))
    (root / "pkg").mkdir(parents=True)
    (root / "pkg/a.txt").write_text("other\n")


def move_above(root):
    os.rename(root.parent, root.parent.with_name("elsewhere"))
    (root / "pkg").mkdir(parents=True)


def deep_create(root):
    (root / "pkg/sub").mkdir()
    (root / "pkg/sub/b.txt").write_text("x")


def coverage():
    print("| change | watched | event |\n|---|---|---|")
    case("write into an existing file", ["pkg"], overwrite)
    case("write into an existing file", ["pkg/a.txt"], overwrite)
    case("replace a file by rename", ["pkg"], replace)
    case("a missing path is created", ["pkg"], create)
    case("a file two levels down is created", ["."], deep_create)
    case("the root is renamed and another takes its path", [".", "pkg", "pkg/a.txt"], move_root)
    case("a directory above the root is renamed", [".", "pkg", "pkg/a.txt"], move_above)
    # after a replacement by rename the watched file is the old one
    with tempfile.TemporaryDirectory() as tmp:
        path = pathlib.Path(tmp) / "a"
        path.write_text("one")
        watch = Watch([path])
        (path.with_name("new")).write_text("two")
        os.replace(path.with_name("new"), path)
        watch.events()
        path.write_text("three")
        print(f"| write after the file was replaced | a (watched before) | {'reported' if watch.events() else '**nothing**'} |")
        watch.close()


def cost():
    print("\n| files (4 KiB each) | stat all | read and hash all |\n|---|---|---|")
    for count in (1000, 10000):
        with tempfile.TemporaryDirectory() as tmp:
            paths = []
            for i in range(count):
                path = pathlib.Path(tmp) / f"d{i % 100}" / f"f{i}"
                path.parent.mkdir(exist_ok=True)
                path.write_bytes(os.urandom(4096))
                paths.append(path)
            start = time.monotonic()
            for path in paths:
                os.stat(path)
            statted = time.monotonic()
            for path in paths:
                hashlib.sha256(path.read_bytes()).digest()
            hashed = time.monotonic()
            print(f"| {count} | {(statted - start) * 1000:.0f} ms | {(hashed - statted) * 1000:.0f} ms |")
    print(f"\nopen file limit (soft, hard): {resource.getrlimit(resource.RLIMIT_NOFILE)}; load average {os.getloadavg()[0]:.0f}")


if __name__ == "__main__":
    coverage()
    cost()
