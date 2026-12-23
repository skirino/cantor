#!/usr/bin/env bash
# Bundle cantor-broker inside linux/amd64, then make a small runtime image with only the broker and
# its process supervisor. The worker and all CAS/Action Cache storage stay outside this image.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
HERE="$ROOT/scripts/test/miniflare-container-broker"
IMAGE="${CANTOR_MINIFLARE_BROKER_IMAGE:-cantor-miniflare-broker:linux-amd64}"
command -v docker >/dev/null 2>&1 || { echo "miniflare container broker: docker is not installed" >&2; exit 1; }
docker info >/dev/null 2>&1 || { echo "miniflare container broker: the docker daemon is not running (colima start)" >&2; exit 1; }
# workerd expects its pinned egress sidecar to exist already; it does not pull missing images.
docker pull "${MINIFLARE_CONTAINER_EGRESS_IMAGE:-cloudflare/proxy-everything:3cb1195@sha256:0ef6716c52430096900b150d84a3302057d6cd2319dae7987128c85d0733e3c8}" >/dev/null
"$ROOT/scripts/dev.sh" sync >/dev/null
DEV="${CANTOR_DEV:-$ROOT/.cantor-dev}"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/ctx"
"$ROOT/scripts/codebase_snapshot.sh" "$DEV/codebase" "$work/ctx/codebase"
cp "$HERE/Dockerfile" "$HERE/entrypoint.py" "$work/ctx/"
docker build --platform linux/amd64 -t "$IMAGE" "$work/ctx"
actual="$(docker image inspect --format '{{.Os}}/{{.Architecture}}' "$IMAGE")"
[ "$actual" = linux/amd64 ] || { echo "miniflare container broker: built $actual instead of linux/amd64" >&2; exit 1; }
echo "built: $IMAGE ($actual, $(docker image inspect --format '{{.Id}}' "$IMAGE"))"
