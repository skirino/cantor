#!/usr/bin/env bash
# The Linux checks: the Linux worker image, the unit tests of tree/mode/worker/sandbox on Linux (in the
# container) and the end-to-end case hello-linux (a container worker runs the Actions under bubblewrap).
# They need docker (colima on macOS) and take a few minutes, so scripts/ci.sh runs them only with
# CANTOR_CI_LINUX=1. On a native Linux x86_64 host this is also where the Linux sandbox is verified
# (docs/design/hermeticity/sandbox.md); the container route (a Linux arm64 worker on Apple silicon) is
# what runs today. In addition to hello-linux, the sparse canonical/early acceptance case runs here.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
command -v docker >/dev/null 2>&1 || { echo "linux_ci: docker is not installed" >&2; exit 1; }
docker info >/dev/null 2>&1 || { echo "linux_ci: the docker daemon is not running (colima start)" >&2; exit 1; }
"$ROOT/scripts/linux-worker/build.sh"
"$ROOT/scripts/test/linux_worker_test.sh"
CANTOR_E2E_LINUX=1 "$ROOT/scripts/test/e2e.sh" hello-linux hello-linux-sparse-canonical
echo "LINUX CI OK"
