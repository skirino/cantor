#!/usr/bin/env bash
# Signs what the launcher verifies of a release: the closure records and the archive checksums that
# tools/package.sh wrote. Run by the owner of the key; see docs/development/releasing-cantor.md.
#   tools/release_sign.sh <private key (or its .pub, with the key in ssh-agent)> <version> [dist directory]
set -euo pipefail
[ $# -ge 2 ] || { echo "usage: tools/release_sign.sh <key> <version> [dist directory]" >&2; exit 2; }
key="$1" version="$2"
dist="${3:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/dist}"
signed=0
# the platforms are listed: a pattern for 1.0 would also take the files of 1.0-rc1
for name in {macos-arm64,linux-arm64,linux-x86_64}.closure {darwin-arm64,linux-aarch64,linux-x86_64}.tar.gz.sha256; do
  file="$dist/cantor-$version-$name"
  [ -f "$file" ] || continue
  rm -f "$file.sig"
  ssh-keygen -Y sign -f "$key" -n cantor-release "$file"
  signed=$((signed + 1))
done
[ "$signed" -gt 0 ] || { echo "release_sign.sh: nothing of cantor $version in $dist" >&2; exit 1; }
