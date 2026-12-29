#!/usr/bin/env python3
"""Spike (cantor-ig6e): the cases of watch_events_macos.py asked of Watchman.

usage: watch_events_watchman.py [coverage] [burst] [large]     (macOS or Linux, watchman on PATH; default: all)

Runs a server of its own (socket, state and log in a temporary directory), so that no other watch is touched.
"""

import json
import os
import signal
import socket
import statistics
import subprocess
import sys
import tempfile
import time

sys.dont_write_bytecode = True
import watch_events_macos as cases  # noqa: E402  (the trees and the changes are the same)


class Server:
    def __init__(self, state):
        self.socket_path = os.path.join(state, "sock")
        self.log = os.path.join(state, "log")
        self.process = subprocess.Popen(
            ["watchman", "--foreground", f"--unix-listener-path={self.socket_path}", f"--logfile={self.log}",
             f"--statefile={state}/state", f"--pidfile={state}/pid"],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        deadline = time.monotonic() + 30
        while True:
            try:
                self.connection = socket.socket(socket.AF_UNIX)
                self.connection.connect(self.socket_path)
                break
            except OSError:
                if time.monotonic() > deadline or self.process.poll() is not None:
                    raise
                time.sleep(0.1)
        self.lines = self.connection.makefile("r")

    def ask(self, *command):
        self.connection.sendall((json.dumps(command) + "\n").encode())
        while True:
            answer = json.loads(self.lines.readline())
            if not answer.get("unilateral"):
                return answer

    def close(self):
        self.process.terminate()
        self.process.wait()


class Watch:
    def __init__(self, server, root):
        self.server = server
        self.root = os.path.realpath(root)
        self.check(server.ask("watch", self.root))
        self.clock = self.check(server.ask("clock", self.root, {"sync_timeout": 60000}))["clock"]

    def check(self, answer):
        if "error" in answer:
            raise RuntimeError(answer["error"])
        return answer

    def since(self, fields=("name", "exists")):
        return self.server.ask("query", self.root,
                               {"since": self.clock, "fields": list(fields), "sync_timeout": 60000})

    def close(self):
        self.server.ask("watch-del", self.root)


def show(answer):
    if "error" in answer:
        return f"error: {answer['error'][:90]}"
    found = [f"`{f['name']}`" + ("" if f["exists"] else " (gone)") for f in answer["files"]
             if ".watchman-cookie" not in f["name"]]
    text = ", ".join(found[:6]) if found else "**nothing**"
    return text + (" (fresh instance)" if answer.get("is_fresh_instance") else "")


def case(server, title, change, prepare=None, cleanup=None):
    with cases.tree() as (tmp, root):
        held = prepare(tmp, root) if prepare else None
        time.sleep(1.0)
        watch = Watch(server, root)
        keep = change(tmp, root, held)
        time.sleep(1.0)
        print(f"| {title} | {show(watch.since())} |", flush=True)
        watch.close()
        if cleanup:
            cleanup(tmp, root, keep or held)


def coverage(server):
    write = cases.write
    print("| change | files of a since query |\n|---|---|")
    one = lambda title, change, **kw: case(server, title, change, **kw)
    one("overwrite a file", lambda t, r, h: write(r / "pkg/a.txt"))
    one("write, descriptor still open", lambda t, r, h: h.write(b"TWO") and None, prepare=cases.open_for_write,
        cleanup=lambda t, r, h: h.close())
    one("mmap write + msync, still mapped", cases.mapped_write(True), prepare=cases.mapped)
    one("mmap write, unmapped and closed", cases.mapped_closed, prepare=cases.mapped)
    one("delete", lambda t, r, h: os.remove(r / "pkg/a.txt"))
    one("create below new directories", lambda t, r, h: ((r / "x/y/z").mkdir(parents=True), write(r / "x/y/z/f")) and None)
    one("move a full directory into the tree", lambda t, r, h: os.rename(t / "outside", r / "moved"),
        prepare=lambda t, r: write(t / "outside/f"))
    one("write through a directory symlink", lambda t, r, h: write(r / "linked/a.txt"), prepare=cases.dir_link)
    one("write through a hard link outside the root", lambda t, r, h: write(t / "outside/alias"),
        prepare=cases.hard_link)
    one("rename the root", lambda t, r, h: os.rename(r, r.with_name("moved")))
    one("rename a directory above the root", lambda t, r, h: os.rename(r.parent, t / "elsewhere"))
    one("mount a volume inside, write on it", cases.mount_inside, cleanup=cases.unmount)


def burst(server, rounds=20, count=2000):
    print(f"\n{cases.environment()}\n")
    print("| burst by another process, then a since query | rounds | rounds with files missing | files missing at most "
          "| errors | fresh instance | wait median / max (ms) |\n|---|---|---|---|---|---|---|")
    script = ("import sys\nfor i in range(int(sys.argv[2])): "
              "open(f'{sys.argv[1]}/d{i % 100}/r{sys.argv[3]}-{i}', 'w').write('x')")
    with cases.tree() as (tmp, root):
        for i in range(100):
            (root / f"d{i}").mkdir()
        time.sleep(1.0)
        watch = Watch(server, root)
        late, worst, errors, fresh, waits, done = 0, 0, 0, 0, [], 0
        began = time.monotonic()
        for r in range(rounds):
            if time.monotonic() - began > 300:
                break
            subprocess.run([sys.executable, "-c", script, watch.root, str(count), str(r)], check=True)
            start = time.monotonic()
            answer = watch.since()
            waits.append((time.monotonic() - start) * 1000)
            done += 1
            if "error" in answer:
                errors += 1
                continue
            got = {f["name"] for f in answer["files"]}
            missing = sum(1 for i in range(count) if f"d{i % 100}/r{r}-{i}" not in got)
            fresh += bool(answer.get("is_fresh_instance"))
            late += bool(missing)
            worst = max(worst, missing)
            watch.clock = answer["clock"]
        watch.close()
        print(f"| {count} files a round | {done} | {late} | {worst} | {errors} | {fresh} | "
              f"{statistics.median(waits):.0f} / {max(waits):.0f} |", flush=True)


def large(server, count=100000):
    """Enough changes to make the system drop events: is the answer still complete, and what does it say?"""
    with cases.tree() as (tmp, root):
        for i in range(100):
            (root / f"d{i}").mkdir()
        time.sleep(1.0)
        watch = Watch(server, root)
        server.process.send_signal(signal.SIGSTOP)  # a consumer that lags
        for i in range(count):
            os.close(os.open(f"{watch.root}/d{i % 100}/f{i}", os.O_CREAT | os.O_WRONLY))
        server.process.send_signal(signal.SIGCONT)
        answer = watch.since()
        if "error" in answer:
            print(f"\n{count} files while the server was stopped: error: {answer['error']}")
        else:
            got = {f["name"] for f in answer["files"]}
            print(f"\n{count} files while the server was stopped: "
                  f"{sum(1 for i in range(count) if f'd{i % 100}/f{i}' not in got)} missing from the answer, "
                  f"fresh instance: {answer.get('is_fresh_instance')}, warning: {answer.get('warning', '-')[:300]}")
        watch.close()


if __name__ == "__main__":
    print(subprocess.run(["watchman", "--version"], capture_output=True, text=True).stdout.strip(), end="\n\n")
    with tempfile.TemporaryDirectory(prefix="wm") as state:
        server = Server(state)
        try:
            for part in sys.argv[1:] or ["coverage", "burst", "large"]:
                {"coverage": coverage, "burst": burst, "large": large}[part](server)
        finally:
            server.close()
    try:
        cases.WORK.rmdir()
    except OSError:
        pass
