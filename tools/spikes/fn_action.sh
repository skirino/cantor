#!/usr/bin/env bash
# Spike cantor-olk: a Unison function as an Action across processes. Functions that exist only in a scratch
# codebase are published to a store; the cantor-worker process (whose bundle lacks them) loads and runs them.
# Prints the closure sizes and the times. usage: tools/spikes/fn_action.sh
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
"$ROOT/tools/dev.sh" build >/dev/null
DEV="${CANTOR_DEV:-$ROOT/.cantor-dev}"
UCM=(ucm); command -v ucm >/dev/null 2>&1 || UCM=(mise exec -- ucm)
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
cp -R "$DEV/codebase" "$work/cb"; rm -f "$work/cb/.unison/v2/unison.lockfile"
cp "$ROOT/tools/spikes/fn_action.u" "$work/fn_action.u"
printf 'hello world\nhello unison\n' > "$work/in.txt"
printf '{"b": 1, "a": [1, 2]}' > "$work/in.json"
now() { date +%s.%N; }
secs() { awk -v a="$1" -v b="$2" 'BEGIN { printf "%.2f", b - a }'; }
request() {
  python3 - "$1" "$2" <<'PY'
import pathlib, struct, sys
field = lambda b: struct.pack(">Q", len(b)) + b
source = pathlib.Path(sys.argv[1]).read_bytes()
pathlib.Path(sys.argv[2]).write_bytes(field(b"cantor-fn-byte-inputs-v2") + struct.pack(">Q", 1) + field(b"in") + field(source))
PY
}
collect_result() {
  python3 - "$1" "$2" <<'PY'
import pathlib, struct, sys
b = memoryview(pathlib.Path(sys.argv[1]).read_bytes())
pos = 0
def read(n):
    global pos
    value = b[pos:pos+n].tobytes(); pos += n
    if len(value) != n: raise ValueError("truncated function result")
    return value
def field():
    return read(struct.unpack(">Q", read(8))[0])
if field() != b"cantor-fn-byte-result-v2": raise ValueError("bad function result magic")
tag = field()
if tag == b"left": raise SystemExit(field().decode())
if tag != b"right": raise ValueError("bad function result tag")
outputs = {}
for _ in range(struct.unpack(">Q", read(8))[0]):
    name = field().decode()
    outputs[name] = field()
if pos != len(b): raise ValueError("trailing function result data")
pathlib.Path(sys.argv[2]).write_bytes(outputs["out"])
PY
}
for fn in upper words keys large; do
  store="$work/store-$fn"; mkdir -p "$store"
  case "$fn" in upper|words|large) input="$work/in.txt" ;; keys) input="$work/in.json" ;; esac
  cat > "$work/t-$fn.md" <<MD
\`\`\`ucm
cantor/main> load $work/fn_action.u
cantor/main> add
cantor/main> run spike.publish${fn^}
\`\`\`
MD
  s=$(now)
  (cd "$work" && SPIKE_STORE="$store" "${UCM[@]}" -C "$work/cb" transcript.in-place "$work/t-$fn.md" >/dev/null 2>&1) || true
  e=$(now)
  digest="$(sed 's/\x1b\[[0-9;]*m//g' "$work/t-$fn.output.md" | grep -o '"[0-9a-f]\{64\}"' | tail -1 | tr -d '"')"
  [ -n "$digest" ] || { echo "FAIL: $fn was not published"; sed 's/\x1b\[[0-9;]*m//g' "$work/t-$fn.output.md" | tail -15; exit 1; }
  count="$(find "$store/unison-objects" -type f | wc -l | tr -d ' ')"
  bytes="$(find "$store/unison-objects" -type f -exec cat {} + | wc -c | tr -d ' ')"
  request "$input" "$work/request-$fn"
  s2=$(now)
  # peak resident memory of the worker process that loads and runs it (BSD time)
  out="$(/usr/bin/time -l "$DEV/bin/cantor-worker" --run-fn "$store" "$digest" "$work/request-$fn" "$work/result-$fn" 2>"$work/time-$fn")" || { echo "FAIL: running $fn: $out $(cat "$work/time-$fn")"; exit 1; }
  rss="$(awk '/maximum resident set size/ { print int($1 / 1048576) }' "$work/time-$fn")"
  collect_result "$work/result-$fn" "$work/out-$fn.txt" || { echo "FAIL: collecting $fn output"; exit 1; }
  e2=$(now)
  echo "$fn: publish (UCM, includes its start) $(secs "$s" "$e") s; closure $count objects, $bytes bytes; run in the worker process $(secs "$s2" "$e2") s, peak $rss MiB; $out"
  head -n 3 "$work/out-$fn.txt" | sed 's/^/    /'
done
# the baseline: a process Action that does a comparable thing
s=$(now); /usr/bin/tr a-z A-Z < "$work/in.txt" > "$work/base.txt"; e=$(now)
echo "baseline: tr in a shell process: $(secs "$s" "$e") s"
s=$(now); "$DEV/bin/cantor-worker" --run-fn "$work/store-upper" "$(find "$work/store-upper/unison-objects" -type f | head -1 | xargs basename)" "$work/request-upper" "$work/result-x" >/dev/null 2>&1 || true; e=$(now)
echo "FN ACTION SPIKE DONE"
