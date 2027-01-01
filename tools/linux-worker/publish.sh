#!/usr/bin/env bash
# Builds the Linux worker images for arm64 and amd64, pushes each pair under one name, then prints the lines of
# cantor.toml that name them (docs/design/execution/volunteer-workers.md). `docker login` to the registry first.
# The Docker must run both architectures (tools/linux-worker/build.sh). With a self-built UCM, set both
# CANTOR_LINUX_UCM_DIR and CANTOR_LINUX_X86_64_UCM_DIR.
# usage: tools/linux-worker/publish.sh <prefix, such as ghcr.io/<owner>>
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
prefix="${1:-}"
[ -n "$prefix" ] && [ "$#" -eq 1 ] || { echo "usage: tools/linux-worker/publish.sh <prefix, such as ghcr.io/<owner>>" >&2; exit 2; }
if [ -n "${CANTOR_LINUX_UCM_DIR:-}" ] && [ -z "${CANTOR_LINUX_X86_64_UCM_DIR:-}" ] ||
   [ -z "${CANTOR_LINUX_UCM_DIR:-}" ] && [ -n "${CANTOR_LINUX_X86_64_UCM_DIR:-}" ]; then
  echo "set both CANTOR_LINUX_UCM_DIR and CANTOR_LINUX_X86_64_UCM_DIR, or neither" >&2
  exit 2
fi
# (a tag only keeps the image from being collected; builds name it by digest)
tag="${CANTOR_PUBLISH_TAG:-$(git -C "$ROOT" rev-parse --short HEAD)}"

for arch in arm64 amd64; do
  CANTOR_LINUX_ARCH="$arch" CANTOR_LINUX_BASE_IMAGE="cantor-base:publish-$arch" CANTOR_LINUX_WORKER_IMAGE="cantor-worker:publish-$arch" \
    "$ROOT/tools/linux-worker/build.sh"
done

# push <name>: pushes both architectures and prints <prefix>/<name>@sha256:... of the index of the two
push() {
  local repository="$prefix/$1" arch digest
  for arch in arm64 amd64; do
    docker tag "$1:publish-$arch" "$repository:$tag-$arch"
    docker push --quiet "$repository:$tag-$arch" >&2
  done
  docker buildx imagetools create --tag "$repository:$tag" "$repository:$tag-arm64" "$repository:$tag-amd64" >&2
  digest="$(docker buildx imagetools inspect "$repository:$tag" --format '{{.Manifest.Digest}}')"
  case "$digest" in sha256:*) ;; *) echo "no digest for $repository after the push" >&2; exit 1 ;; esac
  echo "$repository@$digest"
}
base="$(push cantor-base)"
worker="$(push cantor-worker)"

echo
echo "# in cantor.toml:"
echo "linux-base-image = \"$base\""
echo "linux-worker-image = \"$worker\""
echo
echo "# and, to build for linux-x86_64 through a broker that volunteers serve:"
echo "[base-environments]"
echo "linux-x86_64 = \"${base##*@}\""
case "$prefix" in
  ghcr.io/*) echo; echo "A new package of ghcr.io is private: make both public in their settings on GitHub (once)." >&2 ;;
esac
