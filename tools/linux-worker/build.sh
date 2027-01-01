#!/usr/bin/env bash
# Builds the Linux worker images with docker (on macOS: colima), for one architecture:
#   cantor-base:current    the base environment: pinned Debian + bubblewrap + ucm. Its image id
#                                is part of the platform id (rebuilt only when this directory changes).
#   cantor-worker:current  the base plus the Linux cantor-worker, bundled from the dev codebase
#                                (rebuild after every change of packages/).
# CANTOR_LINUX_ARCH: arm64 or amd64 (default: that of the Docker host). Another one than the host's needs a
# Docker that can run it (on Apple silicon, colima with --vz-rosetta: UCM does not run under QEMU there), and
# its images get the tags cantor-base:<arch> and cantor-worker:<arch>.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
"$ROOT/tools/dev.sh" sync >/dev/null
DEV="${CANTOR_DEV:-$ROOT/.cantor-dev}"
native="$(docker version --format '{{.Server.Arch}}')"
ARCH="${CANTOR_LINUX_ARCH:-$native}"
case "$ARCH" in arm64|amd64) ;; *) echo "CANTOR_LINUX_ARCH: arm64 or amd64, not $ARCH" >&2; exit 2 ;; esac
platform="linux/$ARCH"
if [ "$ARCH" = "$native" ]; then tag=current; suffix=; else tag="$ARCH"; suffix="-$ARCH"; fi
BASE="${CANTOR_LINUX_BASE_IMAGE:-cantor-base:$tag}"
WORKER="${CANTOR_LINUX_WORKER_IMAGE:-cantor-worker:$tag}"

# The base image is rebuilt only when the Dockerfile changes. Its id is part of the platform id (the base
# environment of the worker), and BuildKit gives an image a new id on every build even when every layer is
# cached (the config has the time of the build), so building it again would make every Linux result of the
# Action Cache a miss. The Dockerfile's hash is kept as a label to tell.
# CANTOR_LINUX_UCM_DIR (arm64), CANTOR_LINUX_X86_64_UCM_DIR (amd64): a self-built UCM (`ucm` with `unison/` beside it) that the base image
# has instead of the release, so that a self-built UCM on the host and the Linux worker name the same runtime.
if [ "$ARCH" = arm64 ]; then UCM_DIR="${CANTOR_LINUX_UCM_DIR:-}"; else UCM_DIR="${CANTOR_LINUX_X86_64_UCM_DIR:-}"; fi
dockerfile_hash="$(sha256sum "$ROOT/tools/linux-worker/Dockerfile" | cut -d' ' -f1)"
if [ -n "$UCM_DIR" ]; then
  [ -x "$UCM_DIR/ucm" ] && [ -x "$UCM_DIR/unison/unison" ] || { echo "self-built UCM: no ucm and unison/unison in $UCM_DIR" >&2; exit 1; }
  dockerfile_hash="$dockerfile_hash-$(cd "$UCM_DIR" && find . -type f -print0 | sort -z | xargs -0 sha256sum | sha256sum | cut -d' ' -f1)"
fi
have="$(docker image inspect --format '{{index .Config.Labels "cantor.dockerfile"}}' "$BASE" 2>/dev/null || true)"
if [ "$have" != "$dockerfile_hash" ]; then
  if [ -z "$UCM_DIR" ]; then
    docker build -q --platform "$platform" --label "cantor.dockerfile=$dockerfile_hash" -t "$BASE" "$ROOT/tools/linux-worker" >/dev/null
  else
    docker build -q --platform "$platform" --target host -t "cantor-base:host$suffix" "$ROOT/tools/linux-worker" >/dev/null
    ucm_ctx="$(mktemp -d)"
    cp -R "$UCM_DIR/." "$ucm_ctx/ucm"
    # the image runs ucm through a link in /usr/local/bin, which a launcher that goes by $0 does not survive
    cat >"$ucm_ctx/Dockerfile" <<DOCKERFILE
FROM cantor-base:host$suffix
COPY ucm /opt/ucm
RUN printf '#!/bin/sh\nexec /opt/ucm/unison/unison "\$@"\n' > /opt/ucm/ucm && chmod +x /opt/ucm/ucm && ln -s /opt/ucm/ucm /usr/local/bin/ucm
DOCKERFILE
    docker build -q --platform "$platform" -t "cantor-base:self-built$suffix" "$ucm_ctx" >/dev/null
    release="$(docker run --rm --platform "$platform" "cantor-base:self-built$suffix" ucm version | sed -n 's/^ucm version: \([^ ]*\).*/\1/p')"
    [ -n "$release" ] || { echo "self-built UCM: ucm in $UCM_DIR does not run in the base image" >&2; exit 1; }
    printf 'FROM cantor-base:self-built%s\nENV CANTOR_UCM_RELEASE=%s\n' "$suffix" "$release" |
      docker build -q --platform "$platform" --label "cantor.dockerfile=$dockerfile_hash" -t "$BASE" - >/dev/null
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
tar -C "$snap" -cf - codebase | docker run --rm -i --platform "$platform" "$BASE" sh -c \
  'tar -C /tmp -xf - && ucm -C /tmp/codebase bundle cantor/main:cantor.internal.worker.main /tmp/cantor-worker >&2 && cat /tmp/cantor-worker' \
  > "$work/ctx/cantor-worker"
chmod +x "$work/ctx/cantor-worker"
cp "$ROOT/LICENSE" "$work/ctx/LICENSE"
printf 'FROM %s\nCOPY cantor-worker LICENSE /cantor/\n' "$BASE" > "$work/ctx/Dockerfile"
docker build -q --platform "$platform" -t "$WORKER" "$work/ctx" >/dev/null
echo "built: $BASE ($(docker image inspect --format '{{.Id}}' "$BASE")) and $WORKER"
