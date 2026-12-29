#!/usr/bin/env bash
# Builds the Linux worker images for macOS (Apple silicon) hosts with docker (colima):
#   cantor-linux-base:current    the base environment: pinned Debian + bubblewrap + ucm. Its image id
#                                is part of the platform id (rebuilt only when this directory changes).
#   cantor-linux-worker:current  the base plus the Linux cantor-worker, bundled from the dev codebase
#                                (rebuild after every change of packages/).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
"$ROOT/tools/dev.sh" sync >/dev/null
DEV="${CANTOR_DEV:-$ROOT/.cantor-dev}"
BASE="${CANTOR_LINUX_BASE_IMAGE:-cantor-linux-base:current}"
WORKER="${CANTOR_LINUX_WORKER_IMAGE:-cantor-linux-worker:current}"

# The base image is rebuilt only when the Dockerfile changes. Its id is part of the platform id (the base
# environment of the worker), and BuildKit gives an image a new id on every build even when every layer is
# cached (the config has the time of the build), so building it again would make every Linux result of the
# Action Cache a miss. The Dockerfile's hash is kept as a label to tell.
# CANTOR_LINUX_UCM_DIR: a self-built linux-arm64 UCM (`ucm` with `unison/` beside it) that replaces the
# release in the base image, so that a self-built UCM on the host and the Linux worker name the same runtime.
UCM_DIR="${CANTOR_LINUX_UCM_DIR:-}"
dockerfile_hash="$(sha256sum "$ROOT/tools/linux-worker/Dockerfile" | cut -d' ' -f1)"
if [ -n "$UCM_DIR" ]; then
  [ -x "$UCM_DIR/ucm" ] && [ -x "$UCM_DIR/unison/unison" ] || { echo "CANTOR_LINUX_UCM_DIR: no ucm and unison/unison in $UCM_DIR" >&2; exit 1; }
  dockerfile_hash="$dockerfile_hash-$(cd "$UCM_DIR" && find . -type f -print0 | sort -z | xargs -0 sha256sum | sha256sum | cut -d' ' -f1)"
fi
have="$(docker image inspect --format '{{index .Config.Labels "cantor.dockerfile"}}' "$BASE" 2>/dev/null || true)"
if [ "$have" != "$dockerfile_hash" ]; then
  if [ -z "$UCM_DIR" ]; then
    docker build -q --label "cantor.dockerfile=$dockerfile_hash" -t "$BASE" "$ROOT/tools/linux-worker" >/dev/null
  else
    docker build -q -t cantor-linux-base:release "$ROOT/tools/linux-worker" >/dev/null
    ucm_ctx="$(mktemp -d)"
    cp -R "$UCM_DIR/." "$ucm_ctx/ucm"
    # the image runs ucm through a link in /usr/local/bin, which a launcher that goes by $0 does not survive
    cat >"$ucm_ctx/Dockerfile" <<'DOCKERFILE'
FROM cantor-linux-base:release
RUN rm -rf /opt/ucm
COPY ucm /opt/ucm
RUN printf '#!/bin/sh\nexec /opt/ucm/unison/unison "$@"\n' > /opt/ucm/ucm && chmod +x /opt/ucm/ucm
DOCKERFILE
    docker build -q -t cantor-linux-base:self-built "$ucm_ctx" >/dev/null
    release="$(docker run --rm cantor-linux-base:self-built ucm version | sed -n 's/^ucm version: \([^ ]*\).*/\1/p')"
    [ -n "$release" ] || { echo "CANTOR_LINUX_UCM_DIR: ucm in $UCM_DIR does not run in the base image" >&2; exit 1; }
    printf 'FROM cantor-linux-base:self-built\nENV CANTOR_UCM_RELEASE=%s\n' "$release" |
      docker build -q --label "cantor.dockerfile=$dockerfile_hash" -t "$BASE" - >/dev/null
    rm -rf "$ucm_ctx"
  fi
fi
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/ctx"
# UCM on Linux bundles a Linux executable from the same codebase. The codebase goes in as a tar
# stream and the executable comes out on stdout: a bind mount is not used because a directory just
# written on the host is not reliably visible in the VM (virtiofs), and SQLite dislikes it anyway.
# (from a snapshot: other stages of ci.sh use the codebase at the same time)
snap="$work/snapshot"
mkdir -p "$snap"
"$ROOT/tools/codebase_snapshot.sh" "$DEV/codebase" "$snap/codebase"
tar -C "$snap" -cf - codebase | docker run --rm -i "$BASE" sh -c \
  'tar -C /tmp -xf - && ucm -C /tmp/codebase bundle cantor/main:cantor.internal.worker.main /tmp/cantor-worker >&2 && cat /tmp/cantor-worker' \
  > "$work/ctx/cantor-worker"
chmod +x "$work/ctx/cantor-worker"
printf 'FROM %s\nCOPY cantor-worker /cantor/cantor-worker\n' "$BASE" > "$work/ctx/Dockerfile"
docker build -q -t "$WORKER" "$work/ctx" >/dev/null
echo "built: $BASE ($(docker image inspect --format '{{.Id}}' "$BASE")) and $WORKER"
