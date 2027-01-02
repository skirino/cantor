#!/usr/bin/env bash
# The remote object store (CANTOR_REMOTE_STORE): a build uploads its objects, and a second build with an
# empty local store gets everything from the bucket (a cache hit, the output restored from there).
# The server is tools/test/s3_test_server.py; it verifies the request signatures.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
export CANTOR_NO_RESIDENT=1
source "$ROOT/tools/lib/e2e_tree.sh"
source "$ROOT/tools/lib/proc.sh"
"$ROOT/tools/dev.sh" build >/dev/null
DEV="${CANTOR_DEV:-$ROOT/.cantor-dev}"
export CANTOR_WORKER_BIN="$DEV/bin/cantor-worker"
export CANTOR_FRONTEND_CODEBASE="$DEV/codebase"
export CANTOR_LIB_DIR="$ROOT/packages"
export CANTOR_UCM="$(command -v ucm || mise which ucm)"
CANTOR_UCM_RELEASE="$(cat "$DEV/bin/.ucm-release")"
export CANTOR_UCM_RELEASE

work="$(mktemp -d)"
pids=()
cleanup() { for p in ${pids[@]+"${pids[@]}"}; do kill_tree "$p"; done; remove_tree "$work"; }
trap cleanup EXIT
cp -R "$ROOT/test/e2e/hello-basic/01-first-build/tree/." "$work/"
add_shell_tools hello-basic "$work"

python3 "$ROOT/tools/test/s3_test_server.py" cantor AKIATESTKEY testsecret >"$work/s3.log" 2>&1 &
pids+=($!)
for _ in $(seq 1 600); do grep -q listening "$work/s3.log" 2>/dev/null && break; sleep 0.1; done
port="$(awk '/listening/ {print $2}' "$work/s3.log")"
[ -n "$port" ] || { echo "FAIL: the test server did not start" >&2; exit 1; }
export CANTOR_REMOTE_STORE="http://127.0.0.1:$port/cantor"
export CANTOR_S3_ACCESS_KEY=AKIATESTKEY CANTOR_S3_SECRET_KEY=testsecret

cd "$work"
CANTOR_STORE="$work/store-a" "$DEV/bin/cantor" build //hello:shout >"$work/a.out" 2>&1 || { echo "FAIL: first build"; cat "$work/a.out"; exit 1; }
grep -q "\[ran\]     //hello:greeting" "$work/a.out" || { echo "FAIL: first build did not run"; cat "$work/a.out"; exit 1; }
grep -q "^PUT cas/" "$work/s3.log" || { echo "FAIL: no object was uploaded"; cat "$work/s3.log"; exit 1; }
# a small object is uploaded with one create-only PUT, without a HEAD first (the input and the output of
# hello; the files of the shell tool bundle are large and are looked for)
for f in "$work/hello/input.txt" "$work/cantor-out/hello/shout/shout.txt"; do
  digest="$(sha256sum "$f" | cut -d' ' -f1)"
  grep -q "^PUT cas/../$digest" "$work/s3.log" || { echo "FAIL: $f was not uploaded"; cat "$work/s3.log"; exit 1; }
  ! grep -q "^HEAD cas/../$digest" "$work/s3.log" || { echo "FAIL: a small object was looked for before it was uploaded"; grep "^HEAD cas/" "$work/s3.log"; exit 1; }
done
grep -q "^PUT action-cache/" "$work/s3.log" || { echo "FAIL: no Action result was uploaded"; cat "$work/s3.log"; exit 1; }

# a second build with an empty local store: nothing runs, the result comes from the bucket
rm -rf cantor-out
CANTOR_STORE="$work/store-b" "$DEV/bin/cantor" build //hello:shout >"$work/b.out" 2>&1 || { echo "FAIL: second build"; cat "$work/b.out"; exit 1; }
grep -q "\[cached\]  //hello:greeting" "$work/b.out" || { echo "FAIL: the second build did not hit the cache"; cat "$work/b.out"; exit 1; }
grep -q "HELLO" cantor-out/hello/shout/shout.txt || { echo "FAIL: output not restored from the bucket"; cat "$work/b.out"; exit 1; }

# tree and executable outputs restored from the bucket, and --digest-only on a store that has nothing
mkdir "$work/outputs"
cp -R "$ROOT/test/e2e/hello-outputs/01-digest-only/tree/." "$work/outputs/"
add_shell_tools hello-outputs "$work/outputs"
(
  cd "$work/outputs"
  CANTOR_STORE="$work/store-o1" "$DEV/bin/cantor" build //o:app >o1.out 2>&1 || { echo "FAIL: build of the outputs"; cat o1.out; exit 1; }
  rm -rf cantor-out
  CANTOR_STORE="$work/store-o2" "$DEV/bin/cantor" build --digest-only //o:app >o2.out 2>&1 || { echo "FAIL: remote digest-only"; cat o2.out; exit 1; }
  grep -q "^  tree app.runtime sha256:" o2.out && [ ! -e cantor-out ] || { echo "FAIL: digest-only report"; cat o2.out; exit 1; }
  CANTOR_STORE="$work/store-o3" "$DEV/bin/cantor" build //o:app >o3.out 2>&1 || { echo "FAIL: restoring build"; cat o3.out; exit 1; }
  grep -q "\[cached\]  //o:app" o3.out && [ -x cantor-out/o/app/app ] && grep -q from-lib cantor-out/o/app/app.runtime/env/data.txt \
    || { echo "FAIL: outputs not restored from the bucket"; cat o3.out; exit 1; }
) || exit 1

# a large file is sent and received without being held in memory: it arrives whole, keeps its mode, and is verified
mkdir -p "$work/large/r"
(
  cd "$work/large"
  echo '# repo' >cantor.toml
  cat >r/BUILD.u <<'BUILD'
use lib.base
use cantor Label.Label ActionSpec.command TargetSpec.ofAction

targets : cantor.Configuration -> [cantor.TargetSpec]
targets _ =
  script = "/bin/cat r/big.bin r/big.bin > r/out && /bin/chmod 755 r/out"
  [ofAction (Label "//r:copy") [] (cantor.ActionSpec.requiring ["host-commands"] (command ["/bin/sh", "-c", script] [cantor.ArtifactRef.SourceRef "r/big.bin"] [cantor.OutputDecl.OutputDecl "out" cantor.ArtifactForm.RegularFile] [] cantor.platform false 300)) ["out"] None]
BUILD
  head -c 9437184 /dev/urandom >r/big.bin
  cat r/big.bin r/big.bin >expected
  # of the output: the input is in every store that builds, from the source file
  digest="$(sha256sum expected | cut -d' ' -f1)"
  restore() { rm -rf cantor-out; CANTOR_STORE="$work/$1" "$DEV/bin/cantor" build //r:copy >large.out 2>&1; }
  restore store-l1 || { echo "FAIL: build with a large file"; cat large.out; exit 1; }
  grep -q "^PUT cas/../$digest 200" "$work/s3.log" || { echo "FAIL: the large file was not uploaded"; cat "$work/s3.log"; exit 1; }
  restore store-l2 || { echo "FAIL: restoring a large file"; cat large.out; exit 1; }
  grep -q "\[cached\]  //r:copy" large.out && cmp -s expected cantor-out/r/copy/out && [ -x cantor-out/r/copy/out ] \
    || { echo "FAIL: the large file was not restored from the bucket"; cat large.out; exit 1; }
  curl -fsS -X POST "$CANTOR_REMOTE_STORE/__test-corrupt/cas/${digest:0:2}/$digest" >/dev/null
  if restore store-l3; then echo "FAIL: a corrupt large object was accepted"; cat large.out; exit 1; fi
  grep -q "content does not match digest" large.out || { echo "FAIL: expected the digest error"; cat large.out; exit 1; }
  [ ! -e "$work/store-l3/cas/${digest:0:2}/$digest" ] || { echo "FAIL: the corrupt object was kept"; exit 1; }
) || exit 1

# Early publication uses the same synchronous shared-store visibility contract. The proof target checks that
# the dependent consumed the uploaded snapshot while its producer was still running.
mkdir "$work/early"
cp -R "$ROOT/test/e2e/hello-early/01-overlap/tree/." "$work/early/"
add_shell_tools hello-early "$work/early"
early_puts_before="$(grep -c '^PUT cas/' "$work/s3.log" || true)"
(
  cd "$work/early"
  CANTOR_STORE="$work/store-early" "$DEV/bin/cantor" build //early:proof >"$work/early.out" 2>&1
) || { echo "FAIL: early outputs through the remote store"; cat "$work/early.out"; exit 1; }
early_puts_after="$(grep -c '^PUT cas/' "$work/s3.log" || true)"
[ "$early_puts_after" -gt "$early_puts_before" ] || { echo "FAIL: no early Action object was uploaded"; cat "$work/s3.log"; exit 1; }
grep -q "dependent started before producer completion" "$work/early/cantor-out/early/proof/proof.txt" || {
  echo "FAIL: remote early output did not overlap correctly"; cat "$work/early.out"; exit 1;
}

# a bucket that deletes old objects: what is used is rewritten, and what was deleted comes back from the
# local store of a build that still has it
# what a build has sent is not sent again, whether it found the bucket empty or not
rm -rf cantor-out
CANTOR_STORE="$work/store-b" "$DEV/bin/cantor" build //hello:shout >"$work/w.out" 2>&1 || { echo "FAIL: warm build"; cat "$work/w.out"; exit 1; }
puts() { grep -cE '^PUT (cas|unison-objects|packs|pack-indexes|pack-chunks)/' "$work/s3.log" || true; }
before="$(puts)"
CANTOR_STORE="$work/store-b" "$DEV/bin/cantor" build //hello:shout >"$work/w.out" 2>&1 || { echo "FAIL: second warm build"; cat "$work/w.out"; exit 1; }
[ "$(puts)" = "$before" ] || { echo "FAIL: a warm build sent objects again"; cat "$work/s3.log"; exit 1; }
# a bucket that was emptied or replaced is noticed, and gets the objects again
curl -fsS -X POST "$CANTOR_REMOTE_STORE/__test-expire/" >/dev/null
CANTOR_STORE="$work/store-b" "$DEV/bin/cantor" build //hello:shout >"$work/w.out" 2>&1 || { echo "FAIL: build with an emptied bucket"; cat "$work/w.out"; exit 1; }
[ "$(puts)" -gt "$before" ] || { echo "FAIL: nothing was sent to the emptied bucket"; cat "$work/s3.log"; exit 1; }

refresh() { CANTOR_REMOTE_REFRESH_DAYS="$1" CANTOR_STORE="$work/store-b" "$DEV/bin/cantor" build //hello:shout >"$work/r.out" 2>&1 || { echo "FAIL: build with refresh"; cat "$work/r.out"; exit 1; }; }
old() { find "$work/store-b/action-cache" -type f -exec touch -t 202001010000 {} +; }
old; refresh 15
! grep -q "^COPY " "$work/s3.log" || { echo "FAIL: a new object was rewritten"; exit 1; }
old; refresh 0
grep -q "^COPY cas/" "$work/s3.log" && grep -q "^COPY action-cache/" "$work/s3.log" || { echo "FAIL: nothing was rewritten"; cat "$work/s3.log"; exit 1; }
# a copy refused because the object is being written is not a failure of the build
curl -fsS -X POST "$CANTOR_REMOTE_STORE/__test-busy/on" >/dev/null
old; refresh 0
curl -fsS -X POST "$CANTOR_REMOTE_STORE/__test-busy/off" >/dev/null
curl -fsS -X POST "$CANTOR_REMOTE_STORE/__test-expire/cas/" >/dev/null
curl -fsS -X POST "$CANTOR_REMOTE_STORE/__test-expire/action-cache/" >/dev/null
old; refresh 15
grep -q "\[cached\]  //hello:shout" "$work/r.out" || { echo "FAIL: the local result was not used"; cat "$work/r.out"; exit 1; }
rm -rf cantor-out
CANTOR_STORE="$work/store-r" "$DEV/bin/cantor" build //hello:shout >"$work/r2.out" 2>&1 || { echo "FAIL: build after the repair"; cat "$work/r2.out"; exit 1; }
grep -q "\[cached\]  //hello:shout" "$work/r2.out" && grep -q "HELLO" cantor-out/hello/shout/shout.txt || { echo "FAIL: the deleted objects were not uploaded again"; cat "$work/r2.out"; exit 1; }

# the local and the remote Action Cache are chosen separately; objects go to the store whatever is chosen
entries() { grep -c '^PUT action-cache/' "$work/s3.log" || true; }
sides() { local store="$1"; shift; rm -rf cantor-out; CANTOR_STORE="$work/$store" "$DEV/bin/cantor" build "$@" //hello:shout >"$work/s.out" 2>&1 || { echo "FAIL: build $*"; cat "$work/s.out"; exit 1; }; }
curl -fsS -X POST "$CANTOR_REMOTE_STORE/__test-expire/action-cache/" >/dev/null
before="$(entries)"
sides store-e --remote-cache=ro
grep -q "\[ran\]     //hello:shout" "$work/s.out" && [ "$(entries)" = "$before" ] || { echo "FAIL: remote-cache=ro added an entry"; cat "$work/s.out"; exit 1; }
find "$work/store-e/action-cache" -type f -exec touch -t 202001010000 {} +
CANTOR_REMOTE_REFRESH_DAYS=0 sides store-e --remote-cache=ro
[ "$(entries)" = "$before" ] || { echo "FAIL: a local hit added a remote entry with remote-cache=ro"; exit 1; }
sides store-f
[ "$(entries)" -gt "$before" ] || { echo "FAIL: nothing was added with the default usage"; exit 1; }
printf 'remote-cache = "off"\n' > cantor.user.toml
sides store-g
grep -q "\[ran\]     //hello:shout" "$work/s.out" || { echo "FAIL: remote-cache = off in the settings read the bucket"; cat "$work/s.out"; exit 1; }
sides store-g
grep -q "\[cached\]  //hello:shout" "$work/s.out" || { echo "FAIL: the local cache was not used"; cat "$work/s.out"; exit 1; }
rm cantor.user.toml
sides store-h --local-cache=off
grep -q "\[cached\]  //hello:shout" "$work/s.out" || { echo "FAIL: local-cache=off did not use the remote cache"; cat "$work/s.out"; exit 1; }
[ -z "$(find "$work/store-h/action-cache" -type f 2>/dev/null)" ] || { echo "FAIL: local-cache=off wrote local entries"; exit 1; }
sides store-a --cache=off --remote-cache=ro
grep -q "\[cached\]  //hello:shout" "$work/s.out" || { echo "FAIL: the option of one side did not win over --cache"; cat "$work/s.out"; exit 1; }

# the remote store, the store, the parallelism and "no broker" from the settings files
(
  url="$CANTOR_REMOTE_STORE"
  unset CANTOR_REMOTE_STORE CANTOR_STORE
  rm -rf cantor-out
  cp cantor.toml cantor.toml.orig
  printf 'broker = "127.0.0.1:1"\nremote-store = "%s"\n' "$url" >>cantor.toml
  printf 'broker = "local"\nstore = "%s"\njobs = "2"\n' "$work/store-settings" >cantor.user.toml
  "$DEV/bin/cantor" build //hello:shout >"$work/t.out" 2>&1 || { echo "FAIL: build with settings"; cat "$work/t.out"; exit 1; }
  grep -q "\[cached\]  //hello:shout" "$work/t.out" || { echo "FAIL: remote-store of the settings was not used"; cat "$work/t.out"; exit 1; }
  [ -d "$work/store-settings/cas" ] || { echo "FAIL: store of the settings was not used"; exit 1; }
  # a build that runs: the local workers get the remote store of the settings too
  before="$(grep -c '^PUT cas/' "$work/s3.log" || true)"
  "$DEV/bin/cantor" build --cache=off //hello:shout >"$work/t.out" 2>&1 || { echo "FAIL: build that runs, with settings"; cat "$work/t.out"; exit 1; }
  [ "$(grep -c '^PUT cas/' "$work/s3.log" || true)" -ge "$before" ] || exit 1
  printf 'remote-store = "off"\nbroker = "local"\nstore = "%s"\n' "$work/store-off" >cantor.user.toml
  "$DEV/bin/cantor" build //hello:shout >"$work/t.out" 2>&1 || { echo "FAIL: build with remote-store = off"; cat "$work/t.out"; exit 1; }
  grep -q "\[ran\]     //hello:shout" "$work/t.out" || { echo "FAIL: remote-store = off still used the bucket"; cat "$work/t.out"; exit 1; }
  mv cantor.toml.orig cantor.toml; rm cantor.user.toml
) || exit 1

# failures of the store: a failure that passes is retried, one that stays fails the build in bounded time
(
  export CANTOR_REMOTE_TIMEOUT_SECONDS=3
  faulty() { curl -fsS -X POST "$CANTOR_REMOTE_STORE/__test-fault/$1/$2" >/dev/null; }
  for kind in 500 drop cut hang; do
    rm -rf cantor-out "$work/store-fault"
    faulty "$kind" 1
    CANTOR_STORE="$work/store-fault" "$DEV/bin/cantor" build //hello:shout >"$work/fault.out" 2>&1 \
      || { echo "FAIL: one '$kind' failure of the store failed the build"; cat "$work/fault.out"; exit 1; }
    grep -q "\[cached\]  //hello:shout" "$work/fault.out" && grep -q HELLO cantor-out/hello/shout/shout.txt \
      || { echo "FAIL: after a '$kind' failure the result did not come from the store"; cat "$work/fault.out"; exit 1; }
  done
  grep -q "^\[remote\] .*trying again" "$work/fault.out" || { echo "FAIL: a retry was not reported"; cat "$work/fault.out"; exit 1; }
  grep -q "^FAULT hang " "$work/s3.log" || { echo "FAIL: no fault was injected"; exit 1; }
  rm -rf cantor-out "$work/store-fault"
  faulty drop 1000
  if CANTOR_STORE="$work/store-fault" "$DEV/bin/cantor" build //hello:shout >"$work/fault.out" 2>&1; then
    echo "FAIL: built although the store does not answer"; cat "$work/fault.out"; exit 1
  fi
  faulty drop 0
  grep -q "the object store .* failed" "$work/fault.out" || { echo "FAIL: the failure does not name the store"; cat "$work/fault.out"; exit 1; }
) || exit 1

# an Action result that cannot be written is a warning: the outputs are stored and the build succeeds
curl -fsS -X POST "$CANTOR_REMOTE_STORE/__test-expire/action-cache/" >/dev/null
curl -fsS -X POST "$CANTOR_REMOTE_STORE/__test-deny/action-cache/" >/dev/null
rm -rf cantor-out "$work/store-deny"
CANTOR_STORE="$work/store-deny" "$DEV/bin/cantor" build //hello:shout >"$work/deny.out" 2>&1 \
  || { echo "FAIL: a refused Action result failed the build"; cat "$work/deny.out"; exit 1; }
grep -q "^warning: the Action result was not written to the remote cache: .*answered 403" "$work/deny.out" && grep -q HELLO cantor-out/hello/shout/shout.txt \
  || { echo "FAIL: expected a warning about the Action result"; cat "$work/deny.out"; exit 1; }
curl -fsS -X POST "$CANTOR_REMOTE_STORE/__test-deny/off" >/dev/null

# wrong credentials are an error that names the store, not a silent miss
if CANTOR_STORE="$work/store-c" CANTOR_S3_SECRET_KEY=wrong "$DEV/bin/cantor" build //hello:shout >"$work/c.out" 2>&1; then echo "FAIL: built with wrong credentials"; cat "$work/c.out"; exit 1; fi
grep -q "answered 403" "$work/c.out" || { echo "FAIL: expected the 403 error"; cat "$work/c.out"; exit 1; }

# an endpoint without credentials is a usage error
if CANTOR_STORE="$work/store-d" CANTOR_S3_ACCESS_KEY= "$DEV/bin/cantor" build //hello:shout >"$work/d.out" 2>&1; then echo "FAIL"; exit 1; fi
grep -q "CANTOR_S3_ACCESS_KEY must be set" "$work/d.out" || { echo "FAIL: expected the credentials error"; cat "$work/d.out"; exit 1; }
# a dependent does not wait for the Action result of what it consumes to reach the store: with slow uploads of
# results, //hello:shout looks for its own before the one of //hello:greeting has arrived
S3_TEST_SLOW_ENTRY_MS=5000 python3 "$ROOT/tools/test/s3_test_server.py" cantor AKIATESTKEY testsecret >"$work/slow.log" 2>&1 &
pids+=($!)
for _ in $(seq 1 600); do grep -q listening "$work/slow.log" 2>/dev/null && break; sleep 0.1; done
port="$(awk '/listening/ {print $2}' "$work/slow.log")"
[ -n "$port" ] || { echo "FAIL: the slow test server did not start" >&2; exit 1; }
# (host commands: the shell tool bundle would add Actions of its own to the count)
mkdir "$work/chain"
cp -R "$ROOT/test/e2e/hello-basic/01-first-build/tree/." "$work/chain/"
cd "$work/chain"
sed -i -e 's|\["\./shell-tools/bin/cp", |["/bin/cp", |' -e 's|\["\./shell-tools/bin/sh", "-c", "[^"]*"\]|["/bin/sh", "-c", "/bin/cat hello/greeting.txt > hello/shout.txt"]|' \
  -e 's|^    (command$|    (cantor.ActionSpec.requiring ["host-commands"] (command|' -e 's|^      60)$|      60))|' \
  -e 's|^targets _ = .*|targets _ = [greeting, shout]|' hello/BUILD.u
CANTOR_REMOTE_STORE="http://127.0.0.1:$port/cantor" CANTOR_STORE="$work/store-slow" "$DEV/bin/cantor" build //hello:shout >"$work/slow.out" 2>&1 \
  || { echo "FAIL: build with slow result uploads"; cat "$work/slow.out"; exit 1; }
looked="$(sed '/^PUT action-cache\//q' "$work/slow.log" | awk '$1 == "GET" && $2 ~ /^action-cache\// {print $2}' | sort -u | wc -l | tr -d ' ')"
[ "$looked" = 2 ] || { echo "FAIL: the dependent waited for the upstream Action result ($looked looked up)"; cat "$work/slow.log"; exit 1; }
[ "$(grep -c '^PUT action-cache/.* 200$' "$work/slow.log")" = 2 ] || { echo "FAIL: the build ended before its results were stored"; cat "$work/slow.log"; exit 1; }
echo "REMOTE STORE OK"
