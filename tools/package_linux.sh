#!/usr/bin/env bash
# Builds the Linux archives (tools/package.sh) in containers and adds them to dist/ (CANTOR_DIST), then checks
# each with tools/test/package_linux_smoke.sh (except under x86_64 emulation). What is committed at HEAD is packaged.
# UCM: the directory of CANTOR_LINUX_UCM_DIR (arm64) and CANTOR_LINUX_X86_64_UCM_DIR (amd64), laid out as the
# official releases are. The Docker must run both architectures, with memory for UCM (docs/development/releasing-cantor.md).
# usage: tools/package_linux.sh [arm64|amd64]...     (default: both)
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
dist="${CANTOR_DIST:-$ROOT/dist}"
arches=("$@")
[ ${#arches[@]} -gt 0 ] || arches=(arm64 amd64)
version="$(sed -n 's/^cantor.internal.version = "\(.*\)"/\1/p' "$ROOT/packages/cantor-internal/00_smoke.u")"

for arch in "${arches[@]}"; do
  case "$arch" in
    arm64) ucm_dir="${CANTOR_LINUX_UCM_DIR:-}" variable=CANTOR_LINUX_UCM_DIR platform=linux-arm64 ;;
    amd64) ucm_dir="${CANTOR_LINUX_X86_64_UCM_DIR:-}" variable=CANTOR_LINUX_X86_64_UCM_DIR platform=linux-x86_64 ;;
    *) echo "usage: tools/package_linux.sh [arm64|amd64]..." >&2; exit 2 ;;
  esac
  [ -x "$ucm_dir/ucm" ] || { echo "package_linux.sh: set $variable to the UCM directory for $arch" >&2; exit 2; }
done

commit="$(git -C "$ROOT" rev-parse HEAD)"
work="$(mktemp -d)"
containers=()
cleanup() {
  [ ${#containers[@]} -eq 0 ] || docker rm -f "${containers[@]}" >/dev/null 2>&1 || true
  rm -rf "$work"
}
trap cleanup EXIT
mkdir -p "$dist" "$work/builder"

for arch in "${arches[@]}"; do
  case "$arch" in
    arm64) ucm_dir="$CANTOR_LINUX_UCM_DIR" platform=linux-arm64 ;;
    amd64) ucm_dir="$CANTOR_LINUX_X86_64_UCM_DIR" platform=linux-x86_64 ;;
  esac
  # the packages of the worker image (what a user's machine needs), and what packaging needs on top
  docker build -q --platform "linux/$arch" --target host -t "cantor-package:host-$arch" "$ROOT/tools/linux-worker" >/dev/null
  printf 'FROM cantor-package:host-%s\nRUN apt-get update && apt-get install -y --no-install-recommends perl python3 sqlite3 && rm -rf /var/lib/apt/lists/*\n' "$arch" \
    > "$work/builder/Dockerfile"
  docker build -q --platform "linux/$arch" -t "cantor-package:builder-$arch" "$work/builder" >/dev/null

  echo "== $platform: package"
  build="$(docker create --platform "linux/$arch" -e CANTOR_UCM=/opt/ucm/ucm "cantor-package:builder-$arch" \
    bash -c 'export PATH="/opt/ucm:$PATH"; /src/tools/package.sh')"
  containers+=("$build")
  git -C "$ROOT" archive --prefix=src/ "$commit" | docker cp - "$build:/"
  docker cp "$ucm_dir/." "$build:/opt/ucm"
  docker start -a "$build"
  rm -rf "$work/out"
  docker cp "$build:/src/dist" "$work/out"

  cp "$work/out"/* "$dist/"
  if [ "$arch" = amd64 ] && [ "$(docker version --format '{{.Server.Arch}}')" != amd64 ]; then
    echo "== $platform: not checked (emulated): run tools/test/package_linux_smoke.sh on an x86_64 host" >&2
  else
    echo "== $platform: install, pin and build"
    "$ROOT/tools/test/package_linux_smoke.sh" "$dist" "$arch"
  fi
done
echo "written to $dist:"
ls "$dist" | grep -E "cantor-$version-linux|^ucm-.*-linux"
