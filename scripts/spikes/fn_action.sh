#!/usr/bin/env bash
# Spike cantor-olk: a Unison function as an Action across processes. Functions that exist only in a scratch
# codebase are published to a store; the cantor-worker process (whose bundle lacks them) loads and runs them.
# Prints the closure sizes and the times. usage: scripts/spikes/fn_action.sh
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
"$ROOT/scripts/dev.sh" build >/dev/null
DEV="${CANTOR_DEV:-$ROOT/.cantor-dev}"
UCM=(ucm); command -v ucm >/dev/null 2>&1 || UCM=(mise exec -- ucm)
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
cp -R "$DEV/codebase" "$work/cb"; rm -f "$work/cb/.unison/v2/unison.lockfile"
cp "$ROOT/scripts/spikes/fn_action.u" "$work/fn_action.u"
printf 'hello world\nhello unison\n' > "$work/in.txt"
printf '{"b": 1, "a": [1, 2]}' > "$work/in.json"
now() { date +%s.%N; }
secs() { awk -v a="$1" -v b="$2" 'BEGIN { printf "%.2f", b - a }'; }
for fn in upper words keys; do
  store="$work/store-$fn"; mkdir -p "$store"
  case "$fn" in upper|words) input="$work/in.txt" ;; keys) input="$work/in.json" ;; esac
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
  s2=$(now)
  out="$("$DEV/bin/cantor-worker" --run-fn "$store" "$digest" "$input" "$work/out-$fn.txt" 2>&1)" || { echo "FAIL: running $fn: $out"; exit 1; }
  e2=$(now)
  echo "$fn: publish (UCM, includes its start) $(secs "$s" "$e") s; closure $count objects, $bytes bytes; run in the worker process $(secs "$s2" "$e2") s; $out"
  head -n 3 "$work/out-$fn.txt" | sed 's/^/    /'
done
# the baseline: a process Action that does a comparable thing
s=$(now); /usr/bin/tr a-z A-Z < "$work/in.txt" > "$work/base.txt"; e=$(now)
echo "baseline: tr in a shell process: $(secs "$s" "$e") s"
s=$(now); "$DEV/bin/cantor-worker" --run-fn "$work/store-upper" "$(find "$work/store-upper/unison-objects" -type f | head -1 | xargs basename)" "$work/in.txt" "$work/out-x.txt" >/dev/null 2>&1 || true; e=$(now)
echo "FN ACTION SPIKE DONE"
