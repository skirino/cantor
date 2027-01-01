#!/usr/bin/env bash
# Builds the Linux worker images and pushes them to a registry, then prints the lines of cantor.toml that name
# them (docs/design/execution/volunteer-workers.md). `docker login` to the registry first.
# usage: tools/linux-worker/publish.sh <prefix, such as ghcr.io/<owner>>
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
prefix="${1:-}"
[ -n "$prefix" ] && [ "$#" -eq 1 ] || { echo "usage: tools/linux-worker/publish.sh <prefix, such as ghcr.io/<owner>>" >&2; exit 2; }
# (a tag only keeps the image from being collected; builds name it by digest)
tag="${CANTOR_PUBLISH_TAG:-$(git -C "$ROOT" rev-parse --short HEAD)}"
export CANTOR_LINUX_BASE_IMAGE=cantor-linux-base:current CANTOR_LINUX_WORKER_IMAGE=cantor-linux-worker:current
"$ROOT/tools/linux-worker/build.sh"

# push <local image> <name>: prints <prefix>/<name>@sha256:...
push() {
  local repository="$prefix/$2" digest
  docker tag "$1" "$repository:$tag"
  docker push --quiet "$repository:$tag" >&2
  digest="$(docker image inspect --format '{{range .RepoDigests}}{{println .}}{{end}}' "$repository:$tag" | grep -F "$repository@sha256:" | head -n 1)"
  [ -n "$digest" ] || { echo "no digest for $repository after the push" >&2; exit 1; }
  echo "$digest"
}
base="$(push "$CANTOR_LINUX_BASE_IMAGE" cantor-linux-base)"
worker="$(push "$CANTOR_LINUX_WORKER_IMAGE" cantor-linux-worker)"

echo
echo "# in cantor.toml:"
echo "linux-base-image = \"$base\""
echo "linux-worker-image = \"$worker\""
case "$prefix" in
  ghcr.io/*) echo; echo "A new package of ghcr.io is private: make both public in their settings on GitHub (once)." >&2 ;;
esac
