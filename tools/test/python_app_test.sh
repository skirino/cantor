#!/usr/bin/env bash
# cantor.python.application: the packaged outputs run after they were moved away from every build path,
# and an incomplete copy says what is missing (docs/design/execution/direct-execution.md, test matrix).
# The layout is checked with a stand-in interpreter; with CANTOR_E2E_SLOW the same application is also
# built with the real locked CPython of test/e2e/python-uv-env (needs the network).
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

work="$(cd "$(mktemp -d)" && pwd -P)"
pids=()
cleanup() { for p in ${pids[@]+"${pids[@]}"}; do kill_tree "$p"; done; remove_tree "$work"; }
trap cleanup EXIT
fail() { echo "FAIL: $1" >&2; [ $# -lt 2 ] || cat "$2" >&2; exit 1; }

sources() { # sources <package dir>
  cat >"$1/main.py" <<'PY'
import json
import os
import sys
from pathlib import Path

import sibling
import six

resources = Path(__file__).resolve().parent.parent / "resources"
print(sibling.VALUE, six.__version__, json.loads((resources / "messages.json").read_text())["greeting"])
print("argv0", sys.argv[0] == str(Path(__file__).resolve()), "args", sys.argv[1:])
print("path0", sys.path[0] == str(Path(__file__).resolve().parent))
print("cwd", os.getcwd())
print("env", os.environ.get("APP_ONLY"), os.environ.get("BUILD_ONLY"))
if sys.argv[1:] == ["exit-3"]:
    sys.exit(3)
PY
  echo 'VALUE = "from-packaged-sibling"' >"$1/sibling.py"
  echo '{"greeting": "from-resource"}' >"$1/messages.json"
}

application='
app : cantor.Target cantor.python.EnvironmentInfo ->{cantor.Build} cantor.TargetSpec
app env =
  cantor.Target.erase (cantor.python.application rootTools here "hello" env (src here "main.py")
    [("sibling.py", src here "sibling.py")] [("messages.json", src here "messages.json")])
'

build() { "$DEV/bin/cantor" build "$@" >"$work/build.out" 2>&1 || fail "build $*" "$work/build.out"; }

# relocate <materialized target directory> <name>: a copy of the outputs under a path with a space
relocate() {
  mkdir -p "$work/moved to/$2"
  cp -R "$1/hello" "$1/hello.runtime" "$work/moved to/$2/"
  echo "$work/moved to/$2"
}

# missing <copy> <path to remove> <text of the diagnostic>
missing() {
  local d="$work/broken"
  rm -rf "$d"; cp -R "$1" "$d"; rm -rf "${d:?}/$2"
  local code=0
  "$d/hello" >"$work/broken.out" 2>&1 || code=$?
  [ "$code" = 126 ] && grep -qF "$3" "$work/broken.out" || fail "without $2: exit $code" "$work/broken.out"
}

structural() { # structural <copy>
  missing "$1" hello.runtime "missing hello.runtime/"
  missing "$1" hello.runtime/env/bin/python3 "missing or non-executable hello.runtime/env/bin/python3"
  missing "$1" hello.runtime/bootstrap/entry.py "missing hello.runtime/bootstrap/entry.py"
  missing "$1" hello.runtime/app/main.py "missing hello.runtime/app/main.py"
}

# 1. the layout, with an interpreter that only reports how it was started
repo="$work/fake"
mkdir -p "$repo/app"
# the Python rules are a library of the repository
rules() {
  mkdir -p "$1/rules"
  cp -R "$ROOT/packages/cantor-python-types" "$ROOT/packages/cantor-python-rules" "$1/rules/"
  printf '[libs]\n"cantor-python-types" = "path:rules/cantor-python-types"\n"cantor-python-rules" = "path:rules/cantor-python-rules"\n' >>"$1/cantor.toml"
}
# the root package: the shell tool bundle
root_build() {
  cat >"$1/BUILD.u" <<'EOF_ROOT'
use lib.base
use cantor.dsl

targets : cantor.Configuration ->{cantor.Build} [cantor.TargetSpec]
targets config = match cantor.dsl.shellTools config here with (specs, _) -> specs
EOF_ROOT
}
echo "# repo" >"$repo/cantor.toml"
rules "$repo"
sources "$repo/app"
cp "$ROOT/test/e2e/shell-tools.mise.lock" "$repo/mise.lock"
export CANTOR_FETCH_CACHE="${CANTOR_FETCH_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/cantor-dev/fetch}"
root_build "$repo"
cat >"$repo/app/BUILD.u" <<EOF_BUILD
use lib.base
use cantor.dsl

interpreter : cantor.TargetSpec
interpreter =
  target here "interpreter"
    (sh rootTools "set -eu; mkdir -p app/env/bin; printf '#!/bin/sh\\\\necho fake \"\$@\"\\\\n' > app/env/bin/python3; chmod 755 app/env/bin/python3"
      |> outTree "env")
$application
targets : cantor.Configuration ->{cantor.Build} [cantor.TargetSpec]
targets config =
  env = cantor.python.environment (cantor.Target.Target interpreter ()) "env" "bin/python3" (cantor.Configuration.platform config) "test-base"
  [interpreter, app env]
EOF_BUILD
(cd "$repo" && build //app:hello)
grep -qF "  file hello -> $repo/cantor-out/app/hello/hello" "$work/build.out" || fail "launcher not reported" "$work/build.out"
grep -qF "  tree hello.runtime -> $repo/cantor-out/app/hello/hello.runtime/" "$work/build.out" || fail "runtime not reported" "$work/build.out"
[ ! -e "$repo/cantor-out/app/interpreter" ] || fail "the dependency's output was retrieved"
copy="$(relocate "$repo/cantor-out/app/hello" fake)"
rm -rf "$repo"
(cd "$work" && "$copy/hello" "Alice Smith" >"$work/run.out" 2>&1) || fail "run" "$work/run.out"
grep -qxF "fake -I $copy/hello.runtime/bootstrap/entry.py Alice Smith" "$work/run.out" || fail "interpreter arguments" "$work/run.out"
[ "$(cat "$copy/hello.runtime/app/sibling.py")" = 'VALUE = "from-packaged-sibling"' ] || fail "sibling module not packaged"
[ -f "$copy/hello.runtime/resources/messages.json" ] || fail "resource not packaged"
! grep -rqF "$repo" "$copy" || fail "a build path is embedded in the outputs"
structural "$copy"

if [ -z "${CANTOR_E2E_SLOW:-}" ]; then echo "PYTHON APP OK (stand-in interpreter only; set CANTOR_E2E_SLOW for CPython)"; exit 0; fi

# 2. the real interpreter
python3 "$ROOT/tools/test/s3_test_server.py" cantor AKIATESTKEY testsecret >"$work/s3.log" 2>&1 &
pids+=($!)
for _ in $(seq 1 600); do grep -q listening "$work/s3.log" 2>/dev/null && break; sleep 0.1; done
port="$(awk '/listening/ {print $2}' "$work/s3.log")"
[ -n "$port" ] || fail "the test server did not start" "$work/s3.log"

repo="$work/real"
mkdir -p "$repo"
cp -R "$ROOT/test/e2e/python-uv-env/01-build/tree/." "$repo/"
sources "$repo/python"
rules "$repo"
sed -n '/^\[/,$p' "$ROOT/test/e2e/shell-tools.mise.lock" >>"$repo/mise.lock"
root_build "$repo"
python3 - "$repo/python/BUILD.u" "$application" <<'PY'
import pathlib, sys
path = pathlib.Path(sys.argv[1])
text = path.read_text()
text = text[:text.index("targets : ")]
text += sys.argv[2] + '''
checked : cantor.TargetSpec
checked =
  target here "checked"
    (sh rootTools "echo ok > python/checked.txt" |> out "checked.txt"
      |> testedBy (sh rootTools "python/hello one > python/run.txt && [[ $(< python/run.txt) == *from-packaged-sibling* ]]"
                    |> reads (outputOf here "hello" "hello") |> reads (outputOf here "hello" "hello.runtime")))

targets : cantor.Configuration ->{cantor.Build} [cantor.TargetSpec]
targets config =
  platform = cantor.Configuration.platform config
  archive = uvArchive platform
  tool = uvTool archive()
  interpreter = environment tool
  env = cantor.python.environment (cantor.Target.Target interpreter ()) "python" "bin/python3" platform "test-base"
  [archive(), tool, interpreter, app env, checked]
'''
path.write_text(text)
PY
export CANTOR_REMOTE_STORE="http://127.0.0.1:$port/cantor" CANTOR_S3_ACCESS_KEY=AKIATESTKEY CANTOR_S3_SECRET_KEY=testsecret
cd "$repo"
CANTOR_STORE="$work/store-a" build --env BUILD_ONLY=secret //python:hello
[ ! -e cantor-out/python/environment ] || fail "the environment was retrieved as a separate output"
rm -rf cantor-out
CANTOR_STORE="$work/store-a" build --env BUILD_ONLY=secret //python:hello
grep -qF "[cached]  //python:hello" "$work/build.out" || fail "not a cache hit" "$work/build.out"
rm -rf cantor-out
CANTOR_STORE="$work/store-b" build --env BUILD_ONLY=secret //python:hello
grep -qF "[cached]  //python:hello" "$work/build.out" || fail "not retrieved from the remote store" "$work/build.out"
for run in 1 2; do
  CANTOR_STORE="$work/store-a" "$DEV/bin/cantor" test //python:checked >"$work/test.out" 2>&1 || fail "hermetic test" "$work/test.out"
done
grep -qF "[passed]  //python:checked (cached)" "$work/test.out" || fail "the test result was not cached" "$work/test.out"
copy="$(relocate "$repo/cantor-out/python/hello" real)"
cd "$work"
unset CANTOR_REMOTE_STORE
chmod -R u+w "$repo" "$work"/store-*; rm -rf "$repo" "$work"/store-*

mkdir "$work/elsewhere"
echo 'VALUE = "from-the-wrong-sibling"' >"$work/elsewhere/sibling.py"
run() { # run <copy> args...
  local d="$1"; shift
  (cd "$work/elsewhere" && env -i PATH=/usr/bin:/bin HOME="$work/elsewhere" PYTHONPATH="$work/elsewhere" APP_ONLY=yes "$d/hello" "$@")
}
run "$copy" "Alice Smith" two >"$work/run.out" 2>&1 || fail "run of the relocated application" "$work/run.out"
diff - "$work/run.out" <<EXPECTED || fail "unexpected output"
from-packaged-sibling 1.17.0 from-resource
argv0 True args ['Alice Smith', 'two']
path0 True
cwd $work/elsewhere
env yes None
EXPECTED
code=0; run "$copy" exit-3 >/dev/null 2>&1 || code=$?
[ "$code" = 3 ] || fail "the exit status is not the application's: $code"
structural "$copy"

# broken <path to remove> <text of the failure>: beyond the launcher's checks, Python names what is missing
broken() {
  rm -rf "$work/broken"; cp -R "$copy" "$work/broken"; rm -rf "${work:?}/broken/$1"
  local code=0
  run "$work/broken" >"$work/broken.out" 2>&1 || code=$?
  [ "$code" != 0 ] && grep -qF "$2" "$work/broken.out" || fail "without $1: exit $code" "$work/broken.out"
}
broken hello.runtime/app/sibling.py "No module named 'sibling'"
broken "hello.runtime/env/lib/python3.13/site-packages/six.py" "No module named 'six'"
broken hello.runtime/resources "messages.json"
echo "PYTHON APP OK"
