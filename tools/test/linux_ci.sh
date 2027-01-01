#!/usr/bin/env bash
# The Linux checks: the Linux worker image, the unit tests of tree/mode/worker/sandbox on Linux (in the
# container) and the end-to-end case hello-linux (a container worker runs the Actions under bubblewrap).
# They need docker (colima on macOS) and take a few minutes, so tools/ci.sh runs them only with
# CANTOR_CI_LINUX=1. On a native Linux x86_64 host this is also where the Linux sandbox is verified
# (docs/design/hermeticity/sandbox.md); the container route (a Linux arm64 worker on Apple silicon) is
# what runs today. In addition to hello-linux, the sparse canonical/early acceptance and shell tool bundle
# cases run here.
set -euo pipefail
# every case runs worker containers of its own: in a small docker VM (2 GiB) cases run at once get killed
export E2E_JOBS="${E2E_JOBS:-1}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
command -v docker >/dev/null 2>&1 || { echo "linux_ci: docker is not installed" >&2; exit 1; }
docker info >/dev/null 2>&1 || { echo "linux_ci: the docker daemon is not running (colima start)" >&2; exit 1; }
"$ROOT/tools/linux-worker/build.sh"
"$ROOT/tools/test/linux_worker_test.sh"
"$ROOT/tools/test/volunteer_linux_test.sh"
CANTOR_E2E_LINUX=1 "$ROOT/tools/test/e2e.sh" hello-linux hello-linux-sparse-canonical hello-sub-actions-linux bound-inputs-linux shell-tools-linux
docker build -q -t cantor-linux-worker-cc:current "$ROOT/tools/linux-worker/cc" >/dev/null
CANTOR_E2E_LINUX=1 CANTOR_LINUX_WORKER_IMAGE=cantor-linux-worker-cc:current "$ROOT/tools/test/e2e.sh" cc-make-linux rust-cargo-linux rust-cargo-crates-linux
echo "LINUX CI OK"
