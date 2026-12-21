#!/usr/bin/env bash
# Standalone spike for cantor-m1z5, not a cantor worker/engine integration. One logical producer Action
# publishes liba.rmeta early, while liba.rlib and producer completion remain pending. The dependent
# compiles its own metadata from the immutable early object, never from the producer's mutable path.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
for tool in rustc python3 sha256sum; do
  command -v "$tool" >/dev/null 2>&1 || { echo "SKIP: $tool is required" >&2; exit 77; }
done
work="$(mktemp -d)"
action_pid=""
rustc_pid=""
cleanup() {
  for pid in "$action_pid" "$rustc_pid"; do
    if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
      kill_tree "$pid" 2>/dev/null || kill "$pid" 2>/dev/null || true
    fi
  done
  rm -rf "$work"
}
source "$ROOT/scripts/lib/proc.sh"
trap cleanup EXIT
cd "$work"
mkdir objects
: >timeline

now() { python3 -c 'import time; print(time.time())'; }
event() { printf '%s %s\n' "$1" "$(now)" >>timeline; }
digest() { sha256sum "$1" | awk '{print $1}'; }

cat >liba.rs <<'EOF'
pub fn base(x: u64) -> u64 { x.wrapping_mul(109).wrapping_add(17) }
EOF
# Enough code generation to separate metadata publication from the final rlib on a fast machine.
for i in $(seq 1 400); do
  printf 'pub fn f%s(x: u64) -> u64 { base(x).wrapping_add(%s) }\n' "$i" "$i" >>liba.rs
done
cat >libb.rs <<'EOF'
pub fn dependent(x: u64) -> u64 { a::f1(a::f2(x)) }
EOF

rustc --crate-name a --crate-type rlib --edition=2021 liba.rs \
  --emit=metadata=liba.rmeta,link=liba.rlib -C codegen-units=4 &
rustc_pid=$!
event producer-start

producer() {
  # Wait for a non-empty rmeta across two polls. The final whole-file digest check below proves that
  # the published bytes were the immutable metadata, not an intermediate write. This is spike-only
  # discovery; a real worker needs a compiler-specific publication request or protocol.
  previous=""
  early_digest=""
  for _ in $(seq 1 2000); do
    if [ -s liba.rmeta ]; then
      current="$(digest liba.rmeta)"
      if [ "$current" = "$previous" ]; then
        early_digest="$current"
        cp liba.rmeta "objects/.liba-$early_digest.tmp"
        mv "objects/.liba-$early_digest.tmp" "objects/lib$early_digest.rmeta"
        event early-ready
        printf '%s\n' "$early_digest" >ready.tmp
        mv ready.tmp ready
        break
      fi
      previous="$current"
    fi
    if ! kill -0 "$rustc_pid" 2>/dev/null; then break; fi
    sleep 0.005
  done
  if [ -z "$early_digest" ]; then return 1; fi
  # A late Action phase keeps Action completion pending independently of rustc timing. The original
  # rustc still owns rlib completion; no final Action result is sent until this returns.
  sleep 2
  event producer-exit
}

producer &
publisher_pid=$!
action_pid=$publisher_pid
ready_file=""
for _ in $(seq 1 400); do
  if [ -f ready ]; then ready_file=ready; break; fi
  if ! kill -0 "$publisher_pid" 2>/dev/null; then break; fi
  sleep 0.005
done
[ -n "$ready_file" ] || { echo "FAIL: no early metadata was published" >&2; cat timeline >&2; wait "$rustc_pid" || true; wait "$publisher_pid" || true; exit 1; }
early_digest="$(cat ready)"
event dependent-start
rustc --crate-name b --crate-type rlib --edition=2021 libb.rs \
  --emit=metadata=libb.rmeta --extern "a=$work/objects/lib$early_digest.rmeta"
event dependent-finished
wait "$rustc_pid"
rustc_pid=""
event rustc-finished
wait "$publisher_pid"
action_pid=""

[ -s liba.rlib ] || { echo "FAIL: the producer did not finish its final rlib" >&2; exit 1; }
[ -s libb.rmeta ] || { echo "FAIL: the dependent did not produce metadata" >&2; exit 1; }
[ "$(digest liba.rmeta)" = "$early_digest" ] || { echo "FAIL: the supposedly early rmeta changed after publication" >&2; exit 1; }
[ "$(digest "objects/lib$early_digest.rmeta")" = "$early_digest" ] || { echo "FAIL: the published object does not match its digest" >&2; exit 1; }
python3 - <<'PY'
from pathlib import Path
events = {}
for line in Path('timeline').read_text().splitlines():
    name, timestamp = line.split()
    assert name not in events, f'duplicate event: {name}'
    events[name] = float(timestamp)
required = {'producer-start', 'early-ready', 'rustc-finished', 'dependent-start', 'dependent-finished', 'producer-exit'}
missing = required - events.keys()
assert not missing, f'missing events: {sorted(missing)}'
assert events['producer-start'] <= events['early-ready'] <= events['dependent-start'], events
assert events['dependent-start'] < events['producer-exit'], f'dependent did not start before Action completion: {events}'
assert events['dependent-finished'] < events['producer-exit'], f'dependent did not finish before Action completion: {events}'
for name in ['producer-start', 'early-ready', 'dependent-start', 'rustc-finished', 'dependent-finished', 'producer-exit']:
    print(f'{name} {events[name]:.6f}')
print(f"dependent started {events['rustc-finished'] - events['dependent-start']:.3f}s before rustc completion")
print(f"dependent finished {events['producer-exit'] - events['dependent-finished']:.3f}s before Action completion")
PY
echo "EARLY OUTPUT SPIKE OK: the dependent used only the published rmeta; the final rlib was not its input"
