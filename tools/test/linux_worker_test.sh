#!/usr/bin/env bash
# Runs the tests that depend on the file system and on process isolation inside the Linux image
# (the same unit tests as on macOS: tree digests with symlinks and modes, the worker, fetch and its sandbox).
# Needs tools/linux-worker/build.sh to have been run.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
"$ROOT/tools/dev.sh" sync >/dev/null
DEV="${CANTOR_DEV:-$ROOT/.cantor-dev}"
WORKER="${CANTOR_LINUX_WORKER_IMAGE:-cantor-linux-worker:current}"
TESTS="${*:-cantor.tests.tree cantor.tests.treeSubpath cantor.tests.treeGolden cantor.tests.mode cantor.tests.treeAction cantor.tests.worker cantor.tests.bwrap cantor.tests.sandboxProtectsInputs cantor.tests.sandboxHidesHostCommands cantor.tests.sandboxHostShell cantor.tests.fnAction cantor.tests.fetchHttp cantor.tests.fetchCancellation}"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
{ echo '```ucm'; for t in $TESTS; do echo "cantor/main> io.test $t"; done; echo '```'; } > "$tmp/t.md"
script='tar -C /tmp -xf - && ucm -C /tmp/codebase transcript.in-place /tmp/t.md >/dev/null 2>&1; sed "s/\x1b\[[0-9;]*m//g" /tmp/t.output.md'
# the sandbox of the Linux worker (bubblewrap) needs namespaces: the same options as the build tool gives
# (cantor.internal.container.sandboxOptions)
sandbox=(--cap-drop ALL --cap-add SYS_ADMIN --cap-add NET_ADMIN
  --cap-add CHOWN --cap-add DAC_OVERRIDE --cap-add FOWNER
  --security-opt "seccomp=$ROOT/packages/cantor-internal/linux-worker-seccomp.json" --security-opt apparmor=unconfined)
# (from a snapshot: other stages of ci.sh use the codebase at the same time)
mkdir -p "$tmp/snapshot"
"$ROOT/tools/codebase_snapshot.sh" "$DEV/codebase" "$tmp/snapshot/codebase"
out="$(tar -cf - -C "$tmp/snapshot" codebase -C "$tmp" t.md | docker run --rm -i "${sandbox[@]}" -e CANTOR_WORKER_BIN=/cantor/cantor-worker "$WORKER" sh -c "$script")"
echo "$out" | grep -E "◉|✗|✅|🚫|test\(s\)" || true
if echo "$out" | grep -qE "✗|🚫"; then echo "LINUX TESTS FAILED" >&2; exit 1; fi
if ! echo "$out" | grep -q "✅"; then echo "LINUX TESTS DID NOT RUN" >&2; echo "$out" | tail -20 >&2; exit 1; fi
echo "LINUX TESTS OK"
