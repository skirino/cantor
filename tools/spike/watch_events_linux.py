#!/usr/bin/env python3
"""Spike (cantor-ig6e): what inotify reports, when, and whether loss is signalled.

usage: watch_events_linux.py     (Linux; CAP_SYS_ADMIN for the mount case). From macOS with colima:
  docker run --rm --cap-add SYS_ADMIN --security-opt apparmor=unconfined \\
    -v "$PWD/tools/spike:/spike:ro" python:3-alpine python3 /spike/watch_events_linux.py
"""

import ctypes
import mmap
import os
import pathlib
import shutil
import struct
import subprocess
import tempfile
import time

libc = ctypes.CDLL(None, use_errno=True)
NAMES = {0x2: "MODIFY", 0x4: "ATTRIB", 0x8: "CLOSE_WRITE", 0x40: "MOVED_FROM", 0x80: "MOVED_TO", 0x100: "CREATE",
         0x200: "DELETE", 0x400: "DELETE_SELF", 0x800: "MOVE_SELF", 0x2000: "UNMOUNT", 0x4000: "Q_OVERFLOW",
         0x8000: "IGNORED"}
MASK = 0x2 | 0x4 | 0x8 | 0x40 | 0x80 | 0x100 | 0x200 | 0x400 | 0x800
ISDIR = 0x40000000


class Watch:
    """A watch per directory of the tree; new directories are added when their event is read."""

    def __init__(self, root):
        self.fd = libc.inotify_init1(os.O_NONBLOCK)
        if self.fd < 0:
            raise OSError(ctypes.get_errno(), "inotify_init1")
        self.root = str(root)
        self.dirs = {}
        self.events = []
        self.add_tree(self.root)

    def add(self, path):
        wd = libc.inotify_add_watch(self.fd, os.fsencode(path), MASK)
        if wd < 0:
            raise OSError(ctypes.get_errno(), "inotify_add_watch", path)
        self.dirs[wd] = path

    def add_tree(self, top):
        for directory, _, _ in os.walk(top):
            self.add(directory)

    def read(self):
        while True:
            try:
                data = os.read(self.fd, 1 << 16)
            except BlockingIOError:
                return self.events
            offset = 0
            while offset < len(data):
                wd, mask, _, length = struct.unpack_from("iIII", data, offset)
                name = data[offset + 16:offset + 16 + length].rstrip(b"\0").decode()
                offset += 16 + length
                directory = self.dirs.get(wd, "?")
                path = os.path.join(directory, name) if name else directory
                self.events.append((mask, path))
                if mask & ISDIR and mask & (0x100 | 0x80) and os.path.isdir(path):
                    self.add_tree(path)

    def close(self):
        os.close(self.fd)


def show(watch, events):
    found = []
    for mask, path in events:
        item = f"`{os.path.relpath(path, watch.root) if path != '?' else path}` " + "+".join(
            name for bit, name in NAMES.items() if mask & bit)
        if item not in found:
            found.append(item)
    return "; ".join(found[:4]) if found else "**nothing**"


def case(title, change, prepare=None, cleanup=None):
    tmp = pathlib.Path(tempfile.mkdtemp())
    root = tmp / "outer" / "repo"
    (root / "pkg").mkdir(parents=True)
    (root / "pkg/a.txt").write_text("one\n")
    (tmp / "outside").mkdir()
    held = prepare(tmp, root) if prepare else None
    watch = Watch(root)
    change(tmp, root, held, watch)
    print(f"| {title} | {show(watch, watch.read())} |", flush=True)
    watch.close()
    if cleanup:
        cleanup(tmp, root, held)
    shutil.rmtree(tmp, ignore_errors=True)


def write(path, text="two\n"):
    pathlib.Path(path).write_text(text)


def opened(tmp, root):
    return open(root / "pkg/a.txt", "r+b", buffering=0)


def mapped(tmp, root):
    handle = open(root / "pkg/a.txt", "r+b")
    return handle, mmap.mmap(handle.fileno(), 0)


def mapped_write(tmp, root, held, watch):
    held[1][0:3] = b"TWO"
    held[1].flush()


def mapped_closed(tmp, root, held, watch):
    mapped_write(tmp, root, held, watch)
    held[1].close()
    held[0].close()


def new_directories(tmp, root, held, watch):
    (root / "x/y/z").mkdir(parents=True)
    write(root / "x/y/z/f")


def write_after_new_directories(tmp, root, held, watch):
    new_directories(tmp, root, held, watch)
    watch.read()
    watch.events.clear()
    write(root / "x/y/z/f", "three\n")


def mount_inside(tmp, root, held, watch):
    subprocess.run(["mount", "-t", "tmpfs", "tmpfs", str(root / "mnt")], check=True)
    write(root / "mnt/inside")


def coverage():
    print("| change | events |\n|---|---|")
    case("overwrite a file", lambda t, r, h, w: write(r / "pkg/a.txt"))
    case("write, descriptor still open", lambda t, r, h, w: h.write(b"TWO") and None, prepare=opened)
    case("mmap write + msync, still mapped", mapped_write, prepare=mapped)
    case("mmap write, unmapped and closed", mapped_closed, prepare=mapped)
    case("truncate", lambda t, r, h, w: os.truncate(r / "pkg/a.txt", 0))
    case("chmod +x", lambda t, r, h, w: os.chmod(r / "pkg/a.txt", 0o755))
    case("replace by rename", lambda t, r, h, w: (write(r / "pkg/new"), os.replace(r / "pkg/new", r / "pkg/a.txt")) and None)
    case("delete", lambda t, r, h, w: os.remove(r / "pkg/a.txt"))
    case("create a missing path", lambda t, r, h, w: write(r / "pkg/absent"))
    case("create below new directories, read afterwards", new_directories)
    case("write into them once their watches are added", write_after_new_directories)
    case("move a full directory into the tree", lambda t, r, h, w: os.rename(t / "outside", r / "moved"),
         prepare=lambda t, r: write(t / "outside/f"))
    case("write through a directory symlink", lambda t, r, h, w: write(r / "linked/a.txt"),
         prepare=lambda t, r: (r / "linked").symlink_to("pkg"))
    case("write through a hard link outside the root", lambda t, r, h, w: write(t / "outside/alias"),
         prepare=lambda t, r: os.link(r / "pkg/a.txt", t / "outside/alias"))
    case("rename the root", lambda t, r, h, w: os.rename(r, r.with_name("moved")))
    case("rename a directory above the root", lambda t, r, h, w: os.rename(r.parent, t / "elsewhere"))
    case("mount over a directory, write on it", mount_inside, prepare=lambda t, r: (r / "mnt").mkdir(),
         cleanup=lambda t, r, h: subprocess.run(["umount", str(r / "mnt")], check=True))


def delay(trials=5000):
    with tempfile.TemporaryDirectory() as tmp:
        watch = Watch(tmp)
        missed = 0
        for i in range(trials):
            path = os.path.join(tmp, f"f{i}")
            with open(path, "w") as handle:
                handle.write("x")
            watch.events.clear()
            missed += not any(mask & 0x8 and p == path for mask, p in watch.read())
        print(f"\nnon-blocking read right after close: {missed} of {trials} writes not yet queued")
        watch.close()


def loss(count=20000):
    with tempfile.TemporaryDirectory() as tmp:
        watch = Watch(tmp)
        paths = [os.path.join(tmp, f"f{i}") for i in range(count)]
        for path in paths:
            os.close(os.open(path, os.O_CREAT | os.O_WRONLY))
        events = watch.read()
        reported = {p for _, p in events}
        print(f"{count} files created before reading: {sum(p in reported for p in paths)} reported, "
              f"overflow signalled: {any(mask & 0x4000 for mask, _ in events)}")
        watch.close()


def cost(count=10000):
    with tempfile.TemporaryDirectory() as tmp:
        for i in range(count):
            os.makedirs(f"{tmp}/d{i % 100}/e{i}")
        start = time.monotonic()
        watch = Watch(tmp)
        print(f"watching {len(watch.dirs)} directories: {(time.monotonic() - start) * 1000:.0f} ms to add")
        watch.close()
    for name in ["max_user_watches", "max_queued_events"]:
        print(f"{name}: {pathlib.Path('/proc/sys/fs/inotify', name).read_text().strip()}")


if __name__ == "__main__":
    print(f"Linux {os.uname().release} {os.uname().machine}\n")
    coverage()
    delay()
    loss()
    cost()
