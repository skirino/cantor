#!/usr/bin/env bash
# Tests of the exit status mapping of the launcher, with a fake cantor-bin.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
dir="$(mktemp -d)"
trap 'rm -rf "$dir"' EXIT
cp "$ROOT/scripts/cantor-launcher.sh" "$dir/cantor"

check() { # name expected-status script
  printf '#!/usr/bin/env bash\n%s\n' "$3" > "$dir/cantor-bin"; chmod +x "$dir/cantor-bin"
  local code=0; "$dir/cantor" || code=$?
  if [ "$code" -ne "$2" ]; then echo "FAIL: $1: exit $code, expected $2" >&2; exit 1; fi
  echo "ok: $1"
}

check "status file wins"            3 'printf 3 > "$CANTOR_EXIT_FILE"'
check "status 0 from the file"      0 'printf 0 > "$CANTOR_EXIT_FILE"; exit 7'
# (SIGINT is ignored by processes started in the background of a non-interactive shell, e.g. CI,
# so the signal cases use HUP/TERM/KILL; the launcher treats every status above 128 the same way)
check "killed by SIGHUP"            4 'kill -HUP $$'
check "killed by SIGTERM"           4 'kill -TERM $$'
check "killed by SIGKILL"           4 'kill -KILL $$'
check "crash without status is 1"   1 'exit 1'
check "clean exit without status"   0 'exit 0'
echo "LAUNCHER OK"
