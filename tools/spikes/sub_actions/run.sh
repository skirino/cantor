#!/usr/bin/env bash
# Spike (cantor-r2q0): records the probe projects and replays every adapter. Usage: run.sh <scratch-dir>
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
mkdir -p "$1/work"; S="$(cd "$1" && pwd -P)"
replay() { echo "=== $*"; python3 -I "$HERE/replay.py" "$S/$1/ws" "$S/$1/log" "$S/work" "${@:2}" | cut -c1-200; }
for profile in dev release; do
  "$HERE/probes/rust.sh" "$S/rust-$profile" "$profile" >"$S/rust-$profile.build.log" 2>&1
  for policy in coarse scan union; do replay "rust-$profile" rust "$policy" --remap; done
  replay "rust-$profile" rust union
  replay "rust-$profile" rust union --same-root
done
"$HERE/probes/c.sh" "$S/c"
for policy in coarse scan; do replay c c "$policy"; replay c c "$policy" --remap; done
replay c c scan --same-root
if [ "$(uname -s)" = Darwin ]; then replay c c scan --remap --zero-ar-date; fi

echo "=== the tools' own command lines from two places"
for profile in dev release; do
  "$HERE/probes/rust.sh" "$S/another-much-longer-place/rust-$profile" "$profile" >>"$S/rust-$profile.build.log" 2>&1
  python3 -I "$HERE/compare.py" "$S/rust-$profile" "$S/another-much-longer-place/rust-$profile" rust
done
"$HERE/probes/c.sh" "$S/another-much-longer-place/c"
python3 -I "$HERE/compare.py" "$S/c" "$S/another-much-longer-place/c" c
