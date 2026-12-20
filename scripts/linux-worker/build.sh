#!/usr/bin/env bash
# Builds the Linux worker images for macOS (Apple silicon) hosts with docker (colima):
#   cantor-linux-base:current    the base environment: pinned Debian + bubblewrap + ucm. Its image id
#                                is part of the platform id (rebuilt only when this directory changes).
#   cantor-linux-worker:current  the base plus the Linux cantor-worker, bundled from the dev codebase
#                                (rebuild after every change of src/).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
"$ROOT/scripts/dev.sh" sync >/dev/null
DEV="${CANTOR_DEV:-$ROOT/.cantor-dev}"
BASE="${CANTOR_LINUX_BASE_IMAGE:-cantor-linux-base:current}"
WORKER="${CANTOR_LINUX_WORKER_IMAGE:-cantor-linux-worker:current}"

# The base image is rebuilt only when the Dockerfile changes. Its id is part of the platform id (the base
# environment of the worker), and BuildKit gives an image a new id on every build even when every layer is
# cached (the config has the time of the build), so building it again would make every Linux result of the
# Action Cache a miss. The Dockerfile's hash is kept as a label to tell.
dockerfile_hash="$(sha256sum "$ROOT/scripts/linux-worker/Dockerfile" | cut -d' ' -f1)"
have="$(docker image inspect --format '{{index .Config.Labels "cantor.dockerfile"}}' "$BASE" 2>/dev/null || true)"
if [ "$have" != "$dockerfile_hash" ]; then
  docker build -q --label "cantor.dockerfile=$dockerfile_hash" -t "$BASE" "$ROOT/scripts/linux-worker" >/dev/null
fi
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/ctx"
# UCM on Linux bundles a Linux executable from the same codebase. The codebase goes in as a tar
# stream and the executable comes out on stdout: a bind mount is not used because a directory just
# written on the host is not reliably visible in the VM (virtiofs), and SQLite dislikes it anyway.
# (from a copy: other stages of ci.sh use the codebase at the same time, and tar fails on a file that changes)
snap="$work/snapshot"
mkdir -p "$snap"
cp -R "$DEV/codebase" "$snap/codebase"
rm -f "$snap/codebase/.unison/v2/unison.lockfile"
tar -C "$snap" -cf - codebase | docker run --rm -i "$BASE" sh -c \
  'tar -C /tmp -xf - && ucm -C /tmp/codebase bundle cantor/main:cantor.worker.main /tmp/cantor-worker >&2 && cat /tmp/cantor-worker' \
  > "$work/ctx/cantor-worker"
chmod +x "$work/ctx/cantor-worker"
printf 'FROM %s\nCOPY cantor-worker /cantor/cantor-worker\n' "$BASE" > "$work/ctx/Dockerfile"
docker build -q -t "$WORKER" "$work/ctx" >/dev/null
echo "built: $BASE ($(docker image inspect --format '{{.Id}}' "$BASE")) and $WORKER"
