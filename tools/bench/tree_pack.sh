#!/usr/bin/env bash
# Store-only tree-pack measurements: no Rust archive download/install and no Action execution.
# usage: BENCH_TREE_DIR=/path/to/rust-toolchain tools/bench/tree_pack.sh
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
export CANTOR_NO_RESIDENT=1
source "$ROOT/tools/lib/proc.sh"
fixture="${BENCH_TREE_DIR:-}"
if [ -z "$fixture" ] || [ ! -d "$fixture" ]; then
  echo "BENCH_TREE_DIR must name an existing real toolchain directory (not a Rust source checkout)" >&2
  exit 2
fi
source_dir="$(cd "$fixture" && pwd)"
"$ROOT/tools/dev.sh" build >/dev/null
DEV="${CANTOR_DEV:-$ROOT/.cantor-dev}"
if command -v ucm >/dev/null 2>&1; then UCM=(ucm); else UCM=(mise exec -- ucm); fi
export CANTOR_UCM="$(command -v ucm || mise which ucm)"
export CANTOR_IO_JOBS="${CANTOR_IO_JOBS:-1}"
case "$(uname -s)" in
  Darwin) time_format=(-l) ;;
  Linux) time_format=(-v) ;;
  *) echo "unsupported benchmark host: $(uname -s)" >&2; exit 2 ;;
esac
work="$(mktemp -d)"
"${UCM[@]}" -C "$DEV/codebase" bundle cantor/main:cantor.internal.bench.treePack "$work/tree-pack-bench" >/dev/null
pids=()
cleanup() {
  for p in ${pids[@]+"${pids[@]}"}; do kill_tree "$p"; done
  printf 'CANTOR_TREE_PACKS=1 CANTOR_TREE_PACK_CHUNK_BYTES=%s CANTOR_IO_JOBS=%s BENCH_LATENCY_MS=%s \\\n  BENCH_TREE_DIR=%q tools/bench/tree_pack.sh | tee measurement.txt\n' \
    "${CANTOR_TREE_PACK_CHUNK_BYTES:-16777216}" "$CANTOR_IO_JOBS" "${BENCH_LATENCY_MS:-0}" "$source_dir"
  echo "entry/bytewise source: $source_dir"
  find "$source_dir" \( -type f -o -type l \) -print0 | python3 -c 'import os,sys
paths=sys.stdin.buffer.read().split(b"\0")[:-1]
size=sum(os.lstat(p).st_size if not os.path.islink(p) else len(os.readlink(p)) for p in paths)
print(f"entries {len(paths)}, content bytes {size}")'
  rm -rf "$work"
}
trap cleanup EXIT
S3_TEST_LATENCY_MS="${BENCH_LATENCY_MS:-0}" python3 "$ROOT/tools/test/s3_test_server.py" cantor AKIATESTKEY testsecret >"$work/s3.log" 2>&1 &
pids+=($!)
for _ in $(seq 1 50); do grep -q listening "$work/s3.log" 2>/dev/null && break; sleep 0.1; done
export CANTOR_REMOTE_STORE="http://127.0.0.1:$(awk '/listening/ {print $2}' "$work/s3.log")/cantor"
export CANTOR_S3_ACCESS_KEY=AKIATESTKEY CANTOR_S3_SECRET_KEY=testsecret
export CANTOR_TREE_PACK_CHUNK_BYTES="${CANTOR_TREE_PACK_CHUNK_BYTES:-16777216}"
export CANTOR_TREE_PACKS=1
summary="$work/summary"
: >"$summary"
measure() { # name format command...
  local name="$1" format="$2" before after started ended rc peak chunk_puts
  shift 2
  before="$(wc -l <"$work/s3.log")"
  started="$(date +%s.%N)"
  rc=0
  CANTOR_TREE_PACK_FORMAT="$format" /usr/bin/time "${time_format[@]}" -o "$work/time" \
    "$work/tree-pack-bench" "$@" >"$work/$name.out" 2>"$work/$name.err" || rc=$?
  ended="$(date +%s.%N)"
  if [ "$rc" -ne 0 ]; then cat "$work/$name.err" >&2; return "$rc"; fi
  after="$(wc -l <"$work/s3.log")"
  tail -n +$((before + 1)) "$work/s3.log" >"$work/$name.requests"
  case "$(uname -s)" in
    Darwin) peak="$(awk '/maximum resident/ {print $1}' "$work/time")" ;;
    Linux) peak="$(( $(awk '/Maximum resident set size/ {print $NF}' "$work/time") * 1024 ))" ;;
  esac
  chunk_puts="$(grep -c '^PUT pack-chunks/' "$work/$name.requests" || true)"
  printf '%-18s %7.2f s  requests %4d  chunk PUTs %4d  peak %6d MiB\n' \
    "$name" "$(awk -v a="$started" -v b="$ended" 'BEGIN{print b-a}')" "$((after - before))" "$chunk_puts" "$((peak / 1048576))" | tee -a "$summary"
}
measure v1-put 1 put "$work/store-v1-put" "$source_dir"
v1_digest="$(grep -Eo '[0-9a-f]{66}' "$work/v1-put.out" | tail -1)"
measure v1-get 1 get "$work/store-v1-get" "$v1_digest" "$work/restored-v1"
diff -qr "$source_dir" "$work/restored-v1" >/dev/null
rm -rf "$work/restored-v1"
measure v2-put 2 put "$work/store-v2-put" "$source_dir"
v2_digest="$(grep -Eo '[0-9a-f]{66}' "$work/v2-put.out" | tail -1)"
[ "$v1_digest" = "$v2_digest" ] || { echo "FAIL: pack representation changed the tree digest" >&2; exit 1; }
measure v2-get 2 get "$work/store-v2-get" "$v2_digest" "$work/restored-v2"
grep -q '^GET pack-indexes/.* 200$' "$work/v2-get.requests" || { echo "FAIL: v2 fell back to the v1 pack for the same tree" >&2; exit 1; }
grep -q '^GET pack-chunks/.* 200$' "$work/v2-get.requests" || { echo "FAIL: v2 restore did not transfer chunks" >&2; exit 1; }
diff -qr "$source_dir" "$work/restored-v2" >/dev/null
rm -rf "$work/restored-v2"
# A same-length edit isolates chunk reuse from re-chunking every later file.
if ! cp -R -c "$source_dir" "$work/changed" 2>/dev/null; then
  rm -rf "$work/changed"
  cp -a --reflink=auto "$source_dir" "$work/changed"
fi
python3 - "$work/changed" <<'PY'
import os, sys
for root, dirs, files in os.walk(sys.argv[1]):
    dirs.sort(); files.sort()
    for name in files:
        path = os.path.join(root, name)
        if not os.path.islink(path) and os.path.getsize(path):
            with open(path, "r+b") as f:
                b = f.read(1)
                f.seek(0)
                f.write(bytes([b[0] ^ 1]))
            print("one-byte same-length edit:", os.path.relpath(path, sys.argv[1]))
            raise SystemExit
raise SystemExit("the fixture has no non-empty regular file")
PY
measure v2-edit-put 2 put "$work/store-v2-edit" "$work/changed"
original_chunks="$(grep -c '^PUT pack-chunks/' "$work/v2-put.requests" || true)"
replacement_chunks="$(grep -c '^PUT pack-chunks/' "$work/v2-edit-put.requests" || true)"
[ "$replacement_chunks" -gt 0 ] && [ "$replacement_chunks" -lt "$original_chunks" ] || {
  echo "FAIL: a same-length edit did not reuse any unchanged chunks" >&2; exit 1;
}
echo "TREE PACK BENCH OK"
