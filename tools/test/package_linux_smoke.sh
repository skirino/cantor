#!/usr/bin/env bash
# Installs the Linux archive of one architecture in a fresh container that has neither UCM nor a checkout,
# pins it and builds with it, verifying signatures made with a throwaway key. The sandbox does not work under
# x86_64 emulation on Apple silicon: check amd64 on an x86_64 host.
# usage: tools/test/package_linux_smoke.sh <dist directory> arm64|amd64
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
dist="${1:-}"
case "${2:-}" in
  arm64) arch=arm64 machine=aarch64 ;;
  amd64) arch=amd64 machine=x86_64 ;;
  *) echo "usage: tools/test/package_linux_smoke.sh <dist directory> arm64|amd64" >&2; exit 2 ;;
esac
version="$(sed -n 's/^cantor.internal.version = "\(.*\)"/\1/p' "$ROOT/packages/cantor-internal/00_smoke.u")"

work="$(mktemp -d)"
container=""
cleanup() {
  [ -z "$container" ] || docker rm -f "$container" >/dev/null 2>&1 || true
  rm -rf "$work"
}
trap cleanup EXIT

mkdir -p "$work/dist" "$work/smoke" "$work/image"
cp "$dist/cantor-$version-linux-$machine.tar.gz"* "$dist/cantor-$version-linux-"*.closure "$dist"/ucm-*-linux-* "$work/dist/"
ssh-keygen -q -t ed25519 -N "" -f "$work/key"
"$ROOT/tools/release_sign.sh" "$work/key" "$version" "$work/dist" >/dev/null 2>&1
cp "$work/key.pub" "$work/smoke/key.pub"
cat > "$work/smoke/BUILD.u" <<'BUILD'
use lib.base
use cantor.dsl

targets config =
  targetsOf [target here "hello" (cmd ["/bin/sh", "-c", "echo hello > hello.txt"] |> requires "host-shell" |> out "hello.txt")] config
BUILD

# the packages of the worker image are what a user's machine needs
docker build -q --platform "linux/$arch" --target host -t "cantor-package:host-$arch" "$ROOT/tools/linux-worker" >/dev/null
printf 'FROM cantor-package:host-%s\nRUN apt-get update && apt-get install -y --no-install-recommends openssh-client && rm -rf /var/lib/apt/lists/*\n' "$arch" \
  > "$work/image/Dockerfile"
docker build -q --platform "linux/$arch" -t "cantor-package:smoke-$arch" "$work/image" >/dev/null
container="$(docker create --platform "linux/$arch" --privileged "cantor-package:smoke-$arch" bash -c "set -e
  mkdir /install && tar -C /install -xzf /dist/cantor-$version-linux-$machine.tar.gz
  mkdir /repo && cp /smoke/BUILD.u /repo/ && touch /repo/cantor.toml && cd /repo
  export CANTOR_DIST_URL=file:///dist CANTOR_RELEASE_KEYS=/smoke/key.pub
  /install/cantor-$version/bin/cantor pin $version
  /install/cantor-$version/bin/cantor build //:hello
  grep -qx hello cantor-out/hello/hello.txt")"
docker cp "$work/dist" "$container:/dist"
docker cp "$work/smoke" "$container:/smoke"
docker start -a "$container"
echo "PACKAGE LINUX SMOKE OK ($arch)"
