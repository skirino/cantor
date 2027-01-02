#!/usr/bin/env bash
# Tree packs against the signature-verifying S3 test server: replacement upload/download, legacy fallback,
# small-tree threshold, file/directory subpaths, and a worker with its own empty local store.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
export CANTOR_NO_RESIDENT=1
source "$ROOT/tools/lib/proc.sh"
"$ROOT/tools/dev.sh" build >/dev/null
DEV="${CANTOR_DEV:-$ROOT/.cantor-dev}"
export CANTOR_WORKER_BIN="$DEV/bin/cantor-worker"
export CANTOR_FRONTEND_CODEBASE="$DEV/codebase"
export CANTOR_LIB_DIR="$ROOT/packages"
export CANTOR_UCM="$(command -v ucm || mise which ucm)"
CANTOR_UCM_RELEASE="$(cat "$DEV/bin/.ucm-release")"
export CANTOR_UCM_RELEASE
case "$(uname -sm)" in "Darwin arm64") platform=macos-arm64 ;; "Linux aarch64") platform=linux-arm64 ;; *) platform=linux-x86_64 ;; esac

work="$(mktemp -d)"
pids=()
cleanup() { for p in ${pids[@]+"${pids[@]}"}; do kill_tree "$p"; done; remove_tree "$work"; }
trap cleanup EXIT
mkdir -p "$work/pack"
echo "# remote tree packs" > "$work/cantor.toml"
# A sibling that sorts before a same-named directory distinguishes global manifest order from walk order.
cat > "$work/pack/BUILD.u" <<'XEOF'
use lib.base
use cantor Label.Label ArtifactRef.OutputRef ArtifactRef.SubpathRef ActionSpec.command TargetSpec.ofAction

treeTarget : cantor.Label -> Text -> Text -> cantor.TargetSpec
treeTarget label name format =
  output = name ++ "-tree"
  root = "pack/" ++ output
  ofAction
    label
    []
    (cantor.ActionSpec.requiring ["host-commands"] (command
      [ "/bin/sh"
      , "-c"
      , "mkdir -p " ++ root ++ "/lib/deep " ++ root ++ "/small && i=0 && while [ $i -lt 40 ]; do echo $i > " ++ root ++ "/lib/deep/f$i.txt; i=$((i+1)); done && : > " ++ root ++ "/lib/deep.html && echo a > " ++ root ++ "/small/a.txt && echo b > " ++ root ++ "/small/b.txt && ln -s a.txt " ++ root ++ "/small/alias && echo tool > " ++ root ++ "/run.sh && chmod +x " ++ root ++ "/run.sh"
      ]
      []
      [cantor.OutputDecl.OutputDecl output cantor.ArtifactForm.Tree]
      [("format", format)]
      cantor.platform
      false
      60))
    [output]
    None

consumer : cantor.Label -> cantor.Label -> cantor.ArtifactRef -> Text -> Text -> cantor.TargetSpec
consumer label upstream input script output =
  ofAction
    label
    [upstream]
    (cantor.ActionSpec.requiring ["host-commands"] (command ["/bin/sh", "-c", script] [input] [cantor.OutputDecl.OutputDecl output cantor.ArtifactForm.RegularFile] [] cantor.platform false 60))
    [output]
    None

packed : cantor.TargetSpec
packed = treeTarget (Label "//pack:packed") "packed" "packed"

legacy : cantor.TargetSpec
legacy = treeTarget (Label "//pack:legacy") "legacy" "legacy"

legacyPack : cantor.TargetSpec
legacyPack = treeTarget (Label "//pack:legacy-pack") "legacy-pack" "legacy-pack"

tiny : cantor.TargetSpec
tiny =
  ofAction
    (Label "//pack:tiny")
    []
    (cantor.ActionSpec.requiring ["host-commands"] (command ["/bin/sh", "-c", "mkdir pack/tiny-tree && echo one > pack/tiny-tree/one && echo two > pack/tiny-tree/two"] [] [cantor.OutputDecl.OutputDecl "tiny-tree" cantor.ArtifactForm.Tree] [] cantor.platform false 60))
    ["tiny-tree"]
    None

packedRef = OutputRef (Label "//pack:packed") "packed-tree"
fileSubpath path = SubpathRef packedRef path cantor.SubpathKind.FileSubpath
dirSubpath path = SubpathRef packedRef path cantor.SubpathKind.DirectorySubpath

whole : cantor.TargetSpec
whole = consumer (Label "//pack:whole") (Label "//pack:packed") packedRef "cat pack/packed-tree/lib/deep/f5.txt > pack/whole-got.txt" "whole-got.txt"

file : cantor.TargetSpec
file = consumer (Label "//pack:file") (Label "//pack:packed") (fileSubpath "lib/deep/f3.txt") "cat pack/packed-tree/lib/deep/f3.txt > pack/file-got.txt" "file-got.txt"

dir : cantor.TargetSpec
dir = consumer (Label "//pack:dir") (Label "//pack:packed") (dirSubpath "lib") "cat pack/packed-tree/lib/deep/f4.txt > pack/dir-got.txt" "dir-got.txt"

small : cantor.TargetSpec
small = consumer (Label "//pack:small") (Label "//pack:packed") (dirSubpath "small") "cat pack/packed-tree/small/a.txt pack/packed-tree/small/b.txt pack/packed-tree/small/alias > pack/small-got.txt" "small-got.txt"

workerFile : cantor.TargetSpec
workerFile = consumer (Label "//pack:worker-file") (Label "//pack:packed") (fileSubpath "lib/deep/f6.txt") "cat pack/packed-tree/lib/deep/f6.txt > pack/worker-file-got.txt" "worker-file-got.txt"

workerWhole : cantor.TargetSpec
workerWhole = consumer (Label "//pack:worker-whole") (Label "//pack:packed") packedRef "cat pack/packed-tree/lib/deep/f7.txt > pack/worker-whole-got.txt" "worker-whole-got.txt"

workerOutput : cantor.TargetSpec
workerOutput = treeTarget (Label "//pack:worker-output") "worker-output" "worker-output"

targets : cantor.Configuration -> [cantor.TargetSpec]
targets _ = [packed, legacy, legacyPack, tiny, whole, file, dir, small, workerFile, workerWhole, workerOutput]
XEOF

python3 "$ROOT/tools/test/s3_test_server.py" cantor AKIATESTKEY testsecret > "$work/s3.log" 2>&1 &
pids+=($!)
for _ in $(seq 1 600); do grep -q listening "$work/s3.log" 2>/dev/null && break; sleep 0.1; done
port="$(awk '/listening/ {print $2}' "$work/s3.log")"
[ -n "$port" ] || { echo "FAIL: the test server did not start" >&2; exit 1; }
export CANTOR_REMOTE_STORE="http://127.0.0.1:$port/cantor"
export CANTOR_S3_ACCESS_KEY=AKIATESTKEY CANTOR_S3_SECRET_KEY=testsecret
# Exercise framing across many chunks, including length prefixes and members split at every boundary.
export CANTOR_TREE_PACK_CHUNK_BYTES=64

cd "$work"
# Compile outside the assertions; the old representation has no pack operations and remains readable.
CANTOR_STORE="$work/store-compile" "$DEV/bin/cantor" query validate //pack/... >/dev/null 2>&1 || true
CANTOR_TREE_PACKS=0 CANTOR_STORE="$work/store-legacy-a" "$DEV/bin/cantor" build //pack:legacy > "$work/legacy-a.out" 2>&1 || { cat "$work/legacy-a.out"; exit 1; }
! grep -q ' packs/' "$work/s3.log" || { echo "FAIL: packs disabled still used packs" >&2; exit 1; }
rm -rf cantor-out
CANTOR_TREE_PACKS=1 CANTOR_STORE="$work/store-legacy-b" "$DEV/bin/cantor" build //pack:legacy > "$work/legacy-b.out" 2>&1 || { cat "$work/legacy-b.out"; exit 1; }
grep -q '\[cached\]  //pack:legacy' "$work/legacy-b.out" || { echo "FAIL: old tree did not hit the cache" >&2; cat "$work/legacy-b.out"; exit 1; }
[ "$(cat cantor-out/pack/legacy/legacy-tree/lib/deep/f39.txt)" = 39 ] || { echo "FAIL: old tree was not restored" >&2; exit 1; }

# The new reader retains the v1 whole-pack compatibility path as well as unpacked fallback.
rm -rf cantor-out
CANTOR_TREE_PACK_FORMAT=1 CANTOR_TREE_PACKS=1 CANTOR_STORE="$work/store-v1-a" "$DEV/bin/cantor" build //pack:legacy-pack > "$work/v1-a.out" 2>&1 || { cat "$work/v1-a.out"; exit 1; }
rm -rf cantor-out
before=$(wc -l < "$work/s3.log")
CANTOR_TREE_PACKS=1 CANTOR_STORE="$work/store-v1-b" "$DEV/bin/cantor" build //pack:legacy-pack > "$work/v1-b.out" 2>&1 || { cat "$work/v1-b.out"; exit 1; }
tail -n "+$((before + 1))" "$work/s3.log" > "$work/v1-b.requests"
grep -q '\[cached\]  //pack:legacy-pack' "$work/v1-b.out" || { echo "FAIL: v1 pack did not hit the cache" >&2; cat "$work/v1-b.out"; exit 1; }
[ "$(cat cantor-out/pack/legacy-pack/legacy-pack-tree/lib/deep/f39.txt)" = 39 ] && [ -f cantor-out/pack/legacy-pack/legacy-pack-tree/lib/deep.html ] && [ ! -s cantor-out/pack/legacy-pack/legacy-pack-tree/lib/deep.html ] || { echo "FAIL: v1 pack was not restored" >&2; exit 1; }
! grep -q ' pack-chunks/' "$work/v1-b.requests" || { echo "FAIL: v1 restore unexpectedly fetched chunks" >&2; exit 1; }

# A packed parent, packed child and unpacked tiny/small trees.
native_targets='//pack:packed //pack:whole //pack:file //pack:dir //pack:small //pack:tiny'
before=$(wc -l < "$work/s3.log")
CANTOR_TREE_PACKS=1 CANTOR_STORE="$work/store-pack-a" "$DEV/bin/cantor" build $native_targets > "$work/pack-a.out" 2>&1 || { cat "$work/pack-a.out"; exit 1; }
tail -n "+$((before + 1))" "$work/s3.log" > "$work/pack-a.requests"
[ "$(grep -c '^PUT pack-indexes/' "$work/pack-a.requests")" = 2 ] || { echo "FAIL: expected pack indexes only for the parent and large child" >&2; cat "$work/pack-a.requests"; exit 1; }
[ "$(grep -c '^PUT pack-chunks/' "$work/pack-a.requests")" -ge 4 ] || { echo "FAIL: large trees were not split into multiple chunks" >&2; cat "$work/pack-a.requests"; exit 1; }
python3 - <<'PYEOF' > "$work/blob.keys"
import hashlib
for i in (3, 7, 10):
    h = hashlib.sha256(f"{i}\n".encode()).hexdigest()
    print(i, f"cas/{h[:2]}/{h}")
PYEOF
blob7=$(awk '$1 == 7 {print $2}' "$work/blob.keys")
blob10=$(awk '$1 == 10 {print $2}' "$work/blob.keys")
blob3=$(awk '$1 == 3 {print $2}' "$work/blob.keys")
! grep -E "^(PUT|GET|HEAD) $blob10 " "$work/pack-a.requests" && ! grep -E "^(PUT|GET|HEAD) $blob7 " "$work/pack-a.requests" || { echo "FAIL: packed members were transferred as individual CAS objects" >&2; exit 1; }
grep -E "^PUT $blob3 " "$work/pack-a.requests" >/dev/null || { echo "FAIL: a file subpath was not promoted" >&2; exit 1; }

rm -rf cantor-out
before=$(wc -l < "$work/s3.log")
CANTOR_TREE_PACKS=1 CANTOR_STORE="$work/store-pack-b" "$DEV/bin/cantor" build $native_targets > "$work/pack-b.out" 2>&1 || { cat "$work/pack-b.out"; exit 1; }
tail -n "+$((before + 1))" "$work/s3.log" > "$work/pack-b.requests"
grep -q '\[cached\]  //pack:whole' "$work/pack-b.out" && grep -q '\[cached\]  //pack:dir' "$work/pack-b.out" || { echo "FAIL: packed trees did not hit the cache" >&2; cat "$work/pack-b.out"; exit 1; }
grep -q '^GET pack-indexes/.* 200$' "$work/pack-b.requests" || { echo "FAIL: no pack index was downloaded" >&2; exit 1; }
grep -q '^GET pack-chunks/.* 200$' "$work/pack-b.requests" || { echo "FAIL: no pack chunk was downloaded" >&2; exit 1; }
! grep -E "^(PUT|GET|HEAD) $blob10 " "$work/pack-b.requests" && ! grep -E "^(PUT|GET|HEAD) $blob7 " "$work/pack-b.requests" || { echo "FAIL: pack restore fetched individual members" >&2; exit 1; }
[ "$(cat cantor-out/pack/file/file-got.txt)" = 3 ] && [ "$(cat cantor-out/pack/dir/dir-got.txt)" = 4 ] && [ "$(cat cantor-out/pack/whole/whole-got.txt)" = 5 ] || { echo "FAIL: wrong whole/subpath outputs" >&2; exit 1; }
printf 'a\nb\na\n' | cmp -s - cantor-out/pack/small/small-got.txt || { echo "FAIL: wrong small-subpath output" >&2; exit 1; }
[ "$(cat cantor-out/pack/packed/packed-tree/lib/deep/f39.txt)" = 39 ] && [ -f cantor-out/pack/packed/packed-tree/lib/deep.html ] && [ ! -s cantor-out/pack/packed/packed-tree/lib/deep.html ] && [ -x cantor-out/pack/packed/packed-tree/run.sh ] && [ "$(readlink cantor-out/pack/packed/packed-tree/small/alias)" = a.txt ] || { echo "FAIL: packed tree round trip changed contents/mode/link" >&2; exit 1; }
[ "$(cat cantor-out/pack/tiny/tiny-tree/two)" = two ] || { echo "FAIL: tiny tree did not round trip" >&2; exit 1; }

# Even a correctly content-addressed chunk must not bypass the manifest's per-member verification.
index_key="$(awk '/^GET pack-indexes\/.* 200$/ {print $2; exit}' "$work/pack-b.requests")"
/usr/bin/curl -fsS -X POST "$CANTOR_REMOTE_STORE/__test-corrupt-member/$index_key" >/dev/null
rm -rf cantor-out
if CANTOR_TREE_PACKS=1 CANTOR_STORE="$work/store-corrupt-member" "$DEV/bin/cantor" build //pack:packed > "$work/corrupt-member.out" 2>&1; then
  echo "FAIL: a corrupt member with a valid replacement chunk digest was accepted" >&2; exit 1
fi
grep -q 'restored content does not match digest' "$work/corrupt-member.out" || { echo "FAIL: member-digest diagnostic missing" >&2; cat "$work/corrupt-member.out"; exit 1; }
/usr/bin/curl -fsS -X POST "$CANTOR_REMOTE_STORE/__test-restore/$index_key" >/dev/null

# A corrupt stream length must be rejected from the fixed-size magic header without reading later chunks.
/usr/bin/curl -fsS -X POST "$CANTOR_REMOTE_STORE/__test-oversized-magic/$index_key" >/dev/null
rm -rf cantor-out
before=$(wc -l < "$work/s3.log")
if CANTOR_TREE_PACKS=1 CANTOR_STORE="$work/store-oversized-magic" "$DEV/bin/cantor" build //pack:packed > "$work/oversized-magic.out" 2>&1; then
  echo "FAIL: an oversized stream-magic length was accepted" >&2; exit 1
fi
tail -n "+$((before + 1))" "$work/s3.log" > "$work/oversized-magic.requests"
grep -q 'tree pack: not a tree pack' "$work/oversized-magic.out" || { echo "FAIL: oversized-magic diagnostic missing" >&2; cat "$work/oversized-magic.out"; exit 1; }
chunk_reads="$(awk '/^GET pack-chunks\/.* 200$/ {n++} END {print n+0}' "$work/oversized-magic.requests")"
[ "$chunk_reads" = 1 ] || { echo "FAIL: oversized magic caused $chunk_reads chunk reads instead of 1" >&2; cat "$work/oversized-magic.requests"; exit 1; }
/usr/bin/curl -fsS -X POST "$CANTOR_REMOTE_STORE/__test-restore/$index_key" >/dev/null

# A syntactically valid stream with trailing data must not become a hit after its members were staged.
/usr/bin/curl -fsS -X POST "$CANTOR_REMOTE_STORE/__test-trailing/$index_key" >/dev/null
rm -rf cantor-out
if CANTOR_TREE_PACKS=1 CANTOR_STORE="$work/store-trailing" "$DEV/bin/cantor" build //pack:packed > "$work/trailing-first.out" 2>&1; then
  echo "FAIL: trailing pack data was accepted" >&2; exit 1
fi
grep -q 'tree pack: trailing bytes' "$work/trailing-first.out" || { echo "FAIL: trailing-data diagnostic missing" >&2; cat "$work/trailing-first.out"; exit 1; }
if CANTOR_TREE_PACKS=1 CANTOR_STORE="$work/store-trailing" "$DEV/bin/cantor" build //pack:packed > "$work/trailing-second.out" 2>&1; then
  echo "FAIL: a rejected pack became a local hit on the second restore" >&2; exit 1
fi
grep -q 'tree pack: trailing bytes' "$work/trailing-second.out" || { echo "FAIL: the second restore did not revalidate the pack" >&2; cat "$work/trailing-second.out"; exit 1; }
/usr/bin/curl -fsS -X POST "$CANTOR_REMOTE_STORE/__test-restore/$index_key" >/dev/null

# A corrupt committed chunk is an error, not a signal to reinterpret data as an unpacked tree.
chunk_key="$(awk '/^GET pack-chunks\/.* 200$/ {print $2; exit}' "$work/pack-b.requests")"
[ -n "$chunk_key" ] || { echo "FAIL: no chunk key for fault injection" >&2; exit 1; }
/usr/bin/curl -fsS -X POST "$CANTOR_REMOTE_STORE/__test-corrupt/$chunk_key" >/dev/null || { echo "FAIL: could not corrupt $chunk_key" >&2; tail -n 20 "$work/s3.log"; exit 1; }
rm -rf cantor-out
if CANTOR_TREE_PACKS=1 CANTOR_STORE="$work/store-corrupt" "$DEV/bin/cantor" build //pack:packed > "$work/corrupt.out" 2>&1; then
  echo "FAIL: a corrupt chunk was accepted" >&2; exit 1
fi
grep -q 'content does not match digest' "$work/corrupt.out" || { echo "FAIL: corrupt-chunk diagnostic missing" >&2; cat "$work/corrupt.out"; exit 1; }
/usr/bin/curl -fsS -X POST "$CANTOR_REMOTE_STORE/__test-restore/$chunk_key" >/dev/null
/usr/bin/curl -fsS -X POST "$CANTOR_REMOTE_STORE/__test-remove/$chunk_key" >/dev/null
# A pack whose chunk was deleted (an expiry) is not used. The members that //pack:legacy uploaded one by one
# still make the result available; without one of them it is no hit, and the Action uploads the chunk again.
rm -rf cantor-out
CANTOR_TREE_PACKS=1 CANTOR_STORE="$work/store-chunkless" "$DEV/bin/cantor" build //pack:packed > "$work/chunkless.out" 2>&1 || { echo "FAIL: no restore from the members" >&2; cat "$work/chunkless.out"; exit 1; }
grep -q '\[cached\]  //pack:packed' "$work/chunkless.out" && [ "$(cat cantor-out/pack/packed/packed-tree/lib/deep/f39.txt)" = 39 ] || { echo "FAIL: wrong restore from the members" >&2; cat "$work/chunkless.out"; exit 1; }
/usr/bin/curl -fsS -X POST "$CANTOR_REMOTE_STORE/__test-remove/$blob7" >/dev/null
CANTOR_TREE_PACKS=1 CANTOR_STORE="$work/store-missing-chunk" "$DEV/bin/cantor" build //pack:packed > "$work/missing-chunk.out" 2>&1 || { echo "FAIL: a missing chunk was not rebuilt" >&2; cat "$work/missing-chunk.out"; exit 1; }
grep -q '\[ran\]     //pack:packed' "$work/missing-chunk.out" || { echo "FAIL: a pack with a missing chunk was a hit" >&2; cat "$work/missing-chunk.out"; exit 1; }
/usr/bin/curl -fsS -X POST "$CANTOR_REMOTE_STORE/__test-restore/$blob7" >/dev/null
/usr/bin/curl -fsS -X POST "$CANTOR_REMOTE_STORE/__test-restore/$chunk_key" >/dev/null

for store in store-corrupt-member store-oversized-magic store-trailing store-corrupt store-chunkless; do
  [ -d "$work/$store/pack-staging" ] || continue
  leftovers="$(find "$work/$store/pack-staging" -mindepth 1 -print -quit)"
  [ -z "$leftovers" ] || { echo "FAIL: rejected restore left staged data in $store: $leftovers" >&2; exit 1; }
done

# A separate worker starts without any local objects. It consumes a promoted file and a whole pack and
# publishes another large tree; the client then restores that output from its pack.
port="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1]); s.close()')"
( sleep 3600 | "$DEV/bin/cantor-broker" 127.0.0.1 "$port" 3 > "$work/broker.out" 2>&1 ) &
pids+=($!)
for _ in $(seq 1 600); do grep -q listening "$work/broker.out" 2>/dev/null && break; sleep 0.1; done
CANTOR_TREE_PACKS=1 "$DEV/bin/cantor-worker" "$work/store-worker" "127.0.0.1:$port" "$platform" > "$work/worker.out" 2>&1 &
pids+=($!)
sleep 1
worker_targets='//pack:worker-file //pack:worker-whole //pack:worker-output'
before=$(wc -l < "$work/s3.log")
CANTOR_TREE_PACKS=1 CANTOR_STORE="$work/store-worker-client" "$DEV/bin/cantor" build --broker "127.0.0.1:$port" $worker_targets > "$work/worker-client.out" 2>&1 || { cat "$work/worker-client.out"; cat "$work/worker.out"; exit 1; }
tail -n "+$((before + 1))" "$work/s3.log" > "$work/worker.requests"
for target in worker-file worker-whole worker-output; do grep -q "\[ran\]     //pack:$target" "$work/worker-client.out" || { echo "FAIL: $target did not run on the external worker" >&2; cat "$work/worker-client.out"; exit 1; }; done
[ "$(cat cantor-out/pack/worker-file/worker-file-got.txt)" = 6 ] && [ "$(cat cantor-out/pack/worker-whole/worker-whole-got.txt)" = 7 ] && [ "$(cat cantor-out/pack/worker-output/worker-output-tree/lib/deep/f39.txt)" = 39 ] || { echo "FAIL: external worker I/O was incorrect" >&2; exit 1; }
! grep -E "^GET $blob7 " "$work/worker.requests" || { echo "FAIL: the worker fetched a whole-tree member separately" >&2; exit 1; }

echo "REMOTE TREE PACKS OK"
