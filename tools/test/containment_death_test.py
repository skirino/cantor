#!/usr/bin/env python3
"""Exercise macOS containment recovery from outside the tested worker process."""

import os
import pathlib
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time


ROOT = pathlib.Path(sys.argv[1]).resolve() if len(sys.argv) == 2 else pathlib.Path(__file__).resolve().parents[2]
DEV = ROOT / ".cantor-dev"
HELPER = DEV / "bin/cantor-containment"
WORKER = DEV / "bin/cantor-worker"
FIXTURE = DEV / "test-bin/containment-fixture"
UCM = ["ucm"] if shutil.which("ucm") else ["mise", "exec", "--", "ucm"]


def run(*argv):
    return subprocess.run(argv, text=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)


def field(path, name):
    match = re.search(rf"^{re.escape(name)}=(.*)$", path.read_text(), re.MULTILINE)
    return match.group(1).strip() if match else None


def alive(pid):
    result = run(HELPER, "identity", str(pid))
    return result.returncode == 0, result.stdout


def wait_for(description, predicate, timeout=30):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        value = predicate()
        if value:
            return value
        time.sleep(0.025)
    raise AssertionError(f"timed out waiting for {description}")


class Scenario:
    def __init__(self, base, name):
        self.name = name
        self.root = base / name
        self.sandbox = self.root / "sandbox"
        self.sandbox.mkdir(parents=True)
        self.codebase = base / f"{name}-codebase"
        subprocess.run(
            [ROOT / "tools/codebase_snapshot.sh", DEV / "codebase", self.codebase],
            check=True,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
        )
        lock = self.codebase / ".unison/v2/unison.lockfile"
        lock.unlink(missing_ok=True)
        self.transcript = base / f"{name}.md"
        self.transcript.write_text(
            "```ucm\ncantor/main> io.test cantor.test.containmentDeathDriver\n```\n"
        )
        self.process = None
        self.log = None
        self.job = None
        self.label = None
        self.coalition = None
        self.supervisor = None
        self.worker = None
        self.pids = []

    def start(self):
        env = os.environ.copy()
        env.update(
            CANTOR_WORKER_BIN=str(WORKER),
            CANTOR_UCM_RELEASE=(DEV / "bin/.ucm-release").read_text().strip(),
            CANTOR_TEST_CONTAINMENT_FIXTURE=str(FIXTURE),
            CANTOR_TEST_CONTAINMENT_STORE=str(self.root),
            CANTOR_TEST_CONTAINMENT_SANDBOX=str(self.sandbox),
        )
        self.log = (self.root / "worker.log").open("w")
        self.process = subprocess.Popen(
            UCM + ["-C", str(self.codebase), "transcript.in-place", str(self.transcript)],
            cwd=ROOT,
            env=env,
            stdout=self.log,
            stderr=subprocess.STDOUT,
        )

        def registration():
            jobs = self.root / "containment-v1/jobs"
            candidates = [p for p in jobs.iterdir()] if jobs.exists() else []
            for candidate in candidates:
                ready = candidate / "ready"
                record = self.sandbox / "record"
                if ready.exists() and record.exists() and "idle " in record.read_text():
                    return candidate, ready, record
            return None

        self.job, ready, record = wait_for("an active detached Action", registration, 60)
        self.label = (self.job / "label").read_text().strip()
        self.coalition = int(field(ready, "coalition_id"))
        self.supervisor = int(field(ready, "pid"))
        supervisor_unique = field(ready, "unique_id")
        self.worker = int(field(self.job / "worker", "pid"))
        worker_unique = field(self.job / "worker", "unique_id")
        for pid, unique, owner in (
            (self.supervisor, supervisor_unique, "supervisor"),
            (self.worker, worker_unique, "worker"),
        ):
            present, identity = wait_for(f"live {owner}", lambda: (lambda result: result if result[0] else None)(alive(pid)), 10)
            assert present and f"unique_id={unique}" in identity, (owner, identity)
        for line in record.read_text().splitlines():
            parts = line.split()
            if parts[0] in ("main", "idle"):
                self.pids.append(int(parts[1]))
        assert self.members() > 1, self.members()
        wait_for(
            "a ready recovery service",
            lambda: self.service_file("ready").exists(),
            30,
        )
        return self

    def service_file(self, kind):
        # one service per installation: its files carry its launchd label
        found = sorted((self.root / "containment-v1").glob(f"local.cantor.recovery.*.{kind}"))
        return found[0] if found else self.root / f"containment-v1/missing.{kind}"

    def members(self):
        result = run(HELPER, "count", str(self.coalition))
        if result.returncode != 0:
            raise AssertionError(result.stderr)
        return int(result.stdout.strip())

    def service(self):
        ready = self.service_file("ready")
        if not ready.exists():
            return None
        pid_text = field(ready, "pid")
        unique = field(ready, "unique_id")
        if pid_text is None or unique is None:
            return None
        present, identity = alive(int(pid_text))
        return (int(pid_text), unique) if present and f"unique_id={unique}" in identity else None

    def kill(self, pid, expected=None, sig=signal.SIGKILL):
        # Avoid signalling a replacement if the test's selected process has already exited.
        if expected is not None:
            present, identity = alive(pid)
            assert present and f"unique_id={expected}" in identity, (pid, identity)
        os.kill(pid, sig)

    def finish_worker(self):
        assert self.process is not None
        try:
            self.process.wait(timeout=30)
        except subprocess.TimeoutExpired:
            self.process.kill()
            self.process.wait(timeout=10)
            raise AssertionError(f"{self.name}: UCM did not exit after its worker died")

    def assert_clean(self):
        wait_for("an empty coalition after recovery", lambda: self.members() == 0, 40)
        wait_for("removal of the recovered registration", lambda: not self.job.exists(), 40)
        loaded = run("launchctl", "print", f"gui/{os.getuid()}/{self.label}")
        assert loaded.returncode != 0, loaded.stdout
        service = wait_for("recovery service readiness", self.service, 40)
        assert service is not None

    def supervisor_death(self):
        self.kill(self.supervisor, field(self.job / "ready", "unique_id"))
        self.assert_clean()
        result = wait_for("the live worker's supervisor-death result", lambda: (lambda path: path if path.exists() else None)(self.root / "result"), 30)
        assert result.read_text().strip() == "1", result.read_text()
        self.finish_worker()

    def worker_death(self):
        self.kill(self.worker, field(self.job / "worker", "unique_id"))
        self.finish_worker()
        self.assert_clean()

    def service_death(self):
        old_service = wait_for("the original recovery service", self.service)
        self.kill(old_service[0], old_service[1], signal.SIGSTOP)
        self.kill(self.worker, field(self.job / "worker", "unique_id"))
        self.finish_worker()
        # The stopped service cannot replay the abandoned registration. The double-forked child must
        # still be present when launchd is asked to replace the killed service.
        time.sleep(0.25)
        assert self.members() > 0, self.members()
        self.kill(old_service[0], old_service[1])
        self.assert_clean()
        new_service = wait_for(
            "a distinct replacement recovery service",
            lambda: (lambda current: current if current and current != old_service else None)(self.service()),
            40,
        )
        assert new_service[0] != old_service[0]

    def freeze_owners(self):
        """Keeps the worker and the recovery service from reaping the coalition first."""
        service = wait_for("the recovery service", self.service)
        self.kill(service[0], service[1], signal.SIGSTOP)
        self.kill(self.worker, field(self.job / "worker", "unique_id"), signal.SIGSTOP)
        return service[0]

    def timed_reap(self, grace_seconds):
        ready = self.job / "ready"
        started = time.monotonic()
        result = run(
            HELPER, "reap", str(self.coalition), "--grace-nanoseconds", str(grace_seconds * 10**9),
            "--idle-member", field(ready, "pid"), field(ready, "unique_id"),
        )
        assert result.returncode == 0, result.stderr
        return time.monotonic() - started

    def thaw_owners(self, service):
        os.kill(self.worker, signal.SIGCONT)
        os.kill(service, signal.SIGCONT)
        self.finish_worker()
        self.assert_clean()

    def grace_for_descendants(self):
        service = self.freeze_owners()
        # a stopped process cannot act on SIGTERM, so it is still there when the grace ends
        for pid in self.pids:
            os.kill(pid, signal.SIGSTOP)
        elapsed = self.timed_reap(3)
        assert elapsed >= 3, elapsed
        self.thaw_owners(service)

    def no_grace_for_supervisor_alone(self):
        service = self.freeze_owners()
        for pid in self.pids:
            os.kill(pid, signal.SIGKILL)
        wait_for("only the supervisor to remain", lambda: self.members() == 1, 30)
        elapsed = self.timed_reap(60)
        assert elapsed < 30, elapsed
        self.thaw_owners(service)

    def close(self):
        if self.process is not None and self.process.poll() is None:
            self.process.kill()
            try:
                self.process.wait(timeout=10)
            except subprocess.TimeoutExpired:
                pass
        if self.log is not None:
            self.log.close()
        if self.coalition is not None:
            run(HELPER, "reap", str(self.coalition), "--grace-nanoseconds", "0")
        if self.label:
            run("launchctl", "remove", self.label)
        plist = self.service_file("plist")
        if plist.exists():
            match = re.search(r"<key>Label</key><string>([^<]+)</string>", plist.read_text())
            if match:
                run("launchctl", "remove", match.group(1))


def main():
    if sys.platform != "darwin":
        print("SKIP: macOS containment death tests require Darwin")
        return
    preflight = run(HELPER, "check")
    if preflight.returncode != 0:
        raise AssertionError(preflight.stdout + preflight.stderr)
    scenarios = []
    with tempfile.TemporaryDirectory(prefix="cantor-containment-death-") as temporary:
        base = pathlib.Path(temporary)
        try:
            for name, operation in (
                ("supervisor", Scenario.supervisor_death),
                ("worker", Scenario.worker_death),
                ("service", Scenario.service_death),
                ("grace", Scenario.grace_for_descendants),
                ("idle", Scenario.no_grace_for_supervisor_alone),
            ):
                scenario = Scenario(base, name)
                scenarios.append(scenario)
                scenario.start()
                operation(scenario)
                print(f"PASS: {name} death recovery reached an independent empty census")
        except Exception:
            for scenario in scenarios:
                log = scenario.root / "worker.log"
                if log.exists():
                    print(f"--- {scenario.name} worker log ---\n{log.read_text()}", file=sys.stderr)
            raise
        finally:
            for scenario in scenarios:
                scenario.close()


if __name__ == "__main__":
    main()
