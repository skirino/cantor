#!/usr/bin/env python3
"""Spike (cantor-ig6e): what FSEvents reports, how late, and whether loss is signalled.

usage: watch_events_macos.py [coverage] [delay] [burst] [loss]     (macOS with the command line tools; default: all)

Works in temporary directories under ~/.cache (so that a colima VM can reach them) and removes them.
"""

import contextlib
import mmap
import os
import pathlib
import shutil
import signal
import statistics
import subprocess
import sys
import tempfile
import threading
import time

HERE = pathlib.Path(__file__).resolve().parent
FLAGS = ["MustScanSubDirs", "UserDropped", "KernelDropped", "IdsWrapped", "HistoryDone", "RootChanged", "Mount",
         "Unmount", "Created", "Removed", "InodeMetaMod", "Renamed", "Modified", "FinderInfoMod", "ChangeOwner",
         "XattrMod", "IsFile", "IsDir", "IsSymlink"]
SCAN = 0x1
WORK = pathlib.Path.home() / ".cache" / "cantor-spike-watch"


class Watcher:
    def __init__(self, binary, root, delay_ms=0):
        self.root = os.path.realpath(root)
        self.process = subprocess.Popen([binary, self.root, str(delay_ms)], stdin=subprocess.PIPE,
                                        stdout=subprocess.PIPE, text=True, bufsize=1)
        self.events = []
        self.seen = {}
        self.flushed = 0
        self.changed = threading.Condition()
        self.ready = False
        self.cookies = 0
        threading.Thread(target=self.read, daemon=True).start()
        self.wait(lambda: self.ready)

    def read(self):
        for line in self.process.stdout:
            with self.changed:
                if line.startswith("E "):
                    _, flags, path = line.rstrip("\n").split(" ", 2)
                    self.events.append((int(flags, 16), path))
                    self.seen.setdefault(path, time.monotonic())
                elif line == "flushed\n":
                    self.flushed += 1
                elif line == "ready\n":
                    self.ready = True
                self.changed.notify_all()

    def wait(self, predicate, timeout=60):
        with self.changed:
            return self.changed.wait_for(predicate, timeout)

    def flush(self):
        before = self.flushed
        self.process.stdin.write("flush\n")
        self.wait(lambda: self.flushed > before)

    def cookie(self, timeout=60):
        self.cookies += 1
        path = os.path.join(self.root, f".cookie-{self.cookies}")
        with open(path, "w"):
            pass
        return self.wait(lambda: path in self.seen, timeout)

    def close(self):
        self.process.kill()
        self.process.wait()


@contextlib.contextmanager
def tree():
    WORK.mkdir(parents=True, exist_ok=True)
    tmp = pathlib.Path(os.path.realpath(tempfile.mkdtemp(dir=WORK)))
    root = tmp / "outer" / "repo"
    (root / "pkg").mkdir(parents=True)
    (root / "pkg/a.txt").write_text("one\n")
    (tmp / "outside").mkdir()
    try:
        yield tmp, root
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


def names(flags):
    return "+".join(name for bit, name in enumerate(FLAGS) if flags & (1 << bit) and not name.startswith("Is"))


def show(watcher, events):
    found = []
    for flags, path in events:
        if ".cookie-" in path:
            continue
        item = f"`{os.path.relpath(path, watcher.root)}` {names(flags)}"
        if item not in found:
            found.append(item)
    return "; ".join(found[:4]) if found else "**nothing**"


def case(binary, title, change, prepare=None, cleanup=None):
    with tree() as (tmp, root):
        held = prepare(tmp, root) if prepare else None
        time.sleep(1.0)
        watcher = Watcher(binary, root)
        watcher.cookie()
        with watcher.changed:
            start = len(watcher.events)
        keep = change(tmp, root, held)
        time.sleep(0.5)
        # a moved root takes no cookie
        if os.path.isdir(watcher.root):
            watcher.cookie()
        else:
            time.sleep(5.0)
        watcher.flush()
        time.sleep(1.0)
        print(f"| {title} | {show(watcher, watcher.events[start:])} |", flush=True)
        watcher.close()
        if cleanup:
            cleanup(tmp, root, keep or held)


def write(path, text="two\n"):
    pathlib.Path(path).write_text(text)


def open_for_write(tmp, root):
    return open(root / "pkg/a.txt", "r+b", buffering=0)


def mapped(tmp, root):
    handle = open(root / "pkg/a.txt", "r+b")
    return handle, mmap.mmap(handle.fileno(), 0)


def mapped_write(sync):
    def change(tmp, root, held):
        held[1][0:3] = b"TWO"
        if sync:
            held[1].flush()
    return change


def mapped_closed(tmp, root, held):
    held[1][0:3] = b"TWO"
    held[1].close()
    held[0].close()


def hard_link(tmp, root):
    os.link(root / "pkg/a.txt", tmp / "outside/alias")


def dir_link(tmp, root):
    (root / "linked").symlink_to("pkg")


def mount_inside(tmp, root, held):
    image = str(tmp / "image.dmg")
    (root / "mnt").mkdir()
    subprocess.run(["hdiutil", "create", "-quiet", "-size", "4m", "-fs", "HFS+", "-volname", "spike", image], check=True)
    subprocess.run(["hdiutil", "attach", "-quiet", "-nobrowse", "-mountpoint", str(root / "mnt"), image], check=True)
    write(root / "mnt/inside.txt")
    return root / "mnt"


def unmount(tmp, root, mount):
    subprocess.run(["hdiutil", "detach", "-quiet", "-force", str(mount)])


def from_container(tmp, root, held):
    subprocess.run(["docker", "run", "--rm", "--platform", "linux/amd64", "-v", f"{root}:/w", "alpine", "sh", "-c", "echo vm > /w/pkg/a.txt"],
                   check=True)


def coverage(binary):
    print("| change | events |\n|---|---|")
    one = lambda title, change, **kw: case(binary, title, change, **kw)
    one("overwrite a file", lambda t, r, h: write(r / "pkg/a.txt"))
    one("rewrite the same content", lambda t, r, h: write(r / "pkg/a.txt", "one\n"))
    one("write, descriptor still open", lambda t, r, h: h.write(b"TWO") and None, prepare=open_for_write,
        cleanup=lambda t, r, h: h.close())
    def held_then_closed(tmp, root, held):
        held.write(b"TWO")
        time.sleep(30.0)
        watcher_note = root / "pkg/marker-before-close"
        write(watcher_note)
        held.close()

    one("write, 30 s with the descriptor open, then close", held_then_closed, prepare=open_for_write)
    one("mmap write, still mapped", mapped_write(False), prepare=mapped)
    one("mmap write + msync, still mapped", mapped_write(True), prepare=mapped)
    one("mmap write, unmapped and closed", mapped_closed, prepare=mapped)
    one("truncate", lambda t, r, h: os.truncate(r / "pkg/a.txt", 0))
    one("chmod +x", lambda t, r, h: os.chmod(r / "pkg/a.txt", 0o755))
    one("replace by rename", lambda t, r, h: (write(r / "pkg/new"), os.replace(r / "pkg/new", r / "pkg/a.txt")) and None)
    one("delete", lambda t, r, h: os.remove(r / "pkg/a.txt"))
    one("create a missing path", lambda t, r, h: write(r / "pkg/absent"))
    one("create below new directories", lambda t, r, h: ((r / "x/y/z").mkdir(parents=True), write(r / "x/y/z/f")) and None)
    one("move a full directory into the tree", lambda t, r, h: os.rename(t / "outside", r / "moved"),
        prepare=lambda t, r: write(t / "outside/f"))
    one("write through a directory symlink", lambda t, r, h: write(r / "linked/a.txt"), prepare=dir_link)
    one("write through a hard link outside the root", lambda t, r, h: write(t / "outside/alias"), prepare=hard_link)
    one("rename the root", lambda t, r, h: os.rename(r, r.with_name("moved")))
    one("rename a directory above the root", lambda t, r, h: os.rename(r.parent, t / "elsewhere"))
    one("mount a volume inside, write on it", mount_inside, cleanup=unmount)
    if subprocess.run(["docker", "info"], capture_output=True).returncode == 0:
        one("write from a colima VM (shared mount)", from_container)


def environment():
    daemon = subprocess.run("ps -Ao pcpu,comm | grep '/fseventsd$'", shell=True, capture_output=True, text=True).stdout
    return f"load average {os.getloadavg()[0]:.0f}, fseventsd {(daemon.split() or ['?'])[0]} % CPU"


def delay(binary, trials=500, limit=240):
    print(f"\n{environment()}\n")
    print("| how a write is awaited | trials | awaited, yet write not delivered | gave up after 60 s | never (120 s more) "
          "| wait median / p99 / max (ms) |\n|---|---|---|---|---|---|")
    for mode in ["no wait", "FlushSync", "cookie file"]:
        for held_open in [False, True]:
            with tree() as (tmp, root):
                dirs = [root / f"d{i}" for i in range(20)]
                for directory in dirs:
                    directory.mkdir()
                time.sleep(1.0)
                watcher = Watcher(binary, root)
                watcher.cookie()
                missed, timeouts, waits, open_files, paths = 0, 0, [], [], []
                began = time.monotonic()
                for i in range(trials):
                    if time.monotonic() - began > limit:
                        break
                    path = dirs[i % len(dirs)] / f"f{i}"
                    paths.append(str(path))
                    handle = open(path, "wb", buffering=0)
                    handle.write(b"x")
                    if held_open:
                        open_files.append(handle)
                    else:
                        handle.close()
                    start = time.monotonic()
                    arrived = True
                    if mode == "FlushSync":
                        watcher.flush()
                    elif mode == "cookie file":
                        arrived = watcher.cookie()
                    waits.append((time.monotonic() - start) * 1000)
                    timeouts += not arrived
                    missed += arrived and str(path) not in watcher.seen
                    if len(open_files) > 50:
                        open_files.pop(0).close()
                for handle in open_files:
                    handle.close()
                watcher.cookie(timeout=120)
                never = sum(1 for path in paths if path not in watcher.seen)
                watcher.close()
                waits.sort()
                label = mode + (", descriptor open" if held_open else "")
                print(f"| {label} | {len(paths)} | {missed} | {timeouts} | {never} | {statistics.median(waits):.2f} / "
                      f"{waits[int(len(waits) * 0.99)]:.2f} / {waits[-1]:.2f} |", flush=True)


def burst(binary, rounds=20, count=2000):
    """Another process writes many files, then the cookie is written: has everything before it arrived?"""
    print(f"\n{environment()}\n")
    print("| burst by another process, then | rounds | rounds with writes still missing | writes missing at most "
          "| wait median / max (ms) |\n|---|---|---|---|---|")
    script = "import sys\nfor i in range(int(sys.argv[2])): open(f'{sys.argv[1]}/d{i % 100}/r{sys.argv[3]}-{i}', 'w').write('x')"
    for mode in ["cookie file", "FlushSync and cookie file"]:
        with tree() as (tmp, root):
            for i in range(100):
                (root / f"d{i}").mkdir()
            time.sleep(1.0)
            watcher = Watcher(binary, root)
            watcher.cookie()
            late, worst, waits, done = 0, 0, [], 0
            began = time.monotonic()
            for r in range(rounds):
                if time.monotonic() - began > 240:
                    break
                subprocess.run([sys.executable, "-c", script, watcher.root, str(count), str(r)], check=True)
                start = time.monotonic()
                if mode != "cookie file":
                    watcher.flush()
                if not watcher.cookie():
                    continue
                waits.append((time.monotonic() - start) * 1000)
                done += 1
                with watcher.changed:
                    missing = sum(1 for i in range(count) if f"{watcher.root}/d{i % 100}/r{r}-{i}" not in watcher.seen)
                    scans = any(flags & SCAN for flags, _ in watcher.events)
                late += bool(missing) and not scans
                worst = max(worst, 0 if scans else missing)
            watcher.close()
            print(f"| {mode} | {done} | {late} | {worst} | {statistics.median(waits or [0]):.0f} / {max(waits or [0]):.0f} |",
                  flush=True)


def loss(binary):
    print("\n| consumer | files created | reported | rescan events (flags) | neither reported nor under a rescan | cookie |")
    print("|---|---|---|---|---|---|")
    for title, count, delay_ms, stop in [("normal", 20000, 0, False), ("50 ms per callback", 100000, 50, False),
                                         ("stopped during the burst", 100000, 0, True)]:
        with tree() as (tmp, root):
            dirs = [root / f"d{i}" for i in range(100)]
            for directory in dirs:
                directory.mkdir()
            time.sleep(2.0)
            watcher = Watcher(binary, root, delay_ms)
            if stop:
                watcher.process.send_signal(signal.SIGSTOP)
            paths = []
            for i in range(count):
                path = f"{dirs[i % 100]}/f{i}"
                os.close(os.open(path, os.O_CREAT | os.O_WRONLY))
                paths.append(path)
            if stop:
                watcher.process.send_signal(signal.SIGCONT)
            arrived = watcher.cookie(timeout=300)
            watcher.flush()
            time.sleep(2.0)
            with watcher.changed:
                events = list(watcher.events)
            scans = [(flags, path) for flags, path in events if flags & SCAN]
            roots = tuple(path.rstrip("/") + "/" for _, path in scans)
            reported = {path for _, path in events}
            silent = sum(1 for p in paths if p not in reported and not (roots and p.startswith(roots)))
            kinds = sorted({names(flags) for flags, _ in scans})
            print(f"| {title} | {count} | {sum(1 for p in paths if p in reported)} | {len(scans)} ({', '.join(kinds) or '-'})"
                  f" | {silent} | {'arrived' if arrived else 'not delivered'} |", flush=True)
            watcher.close()


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as build:
        binary = os.path.join(build, "fsevents_watch")
        subprocess.run(["/usr/bin/clang", "-O2", "-Wall", "-o", binary, str(HERE / "fsevents_watch.c"),
                        "-framework", "CoreServices"], check=True)
        parts = sys.argv[1:] or ["coverage", "delay", "burst", "loss"]
        for part in parts:
            {"coverage": coverage, "delay": delay, "burst": burst, "loss": loss}[part](binary)
    with contextlib.suppress(OSError):
        WORK.rmdir()
