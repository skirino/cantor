#!/usr/bin/env bash
# Checks on the applied environment what the tokens may do: a worker must be able to write the data bucket
# and to read but not write the control bucket. Run it in the directory's checkout that holds the state.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"

out() { terraform output -raw "$1"; }
data="$(out CANTOR_REMOTE_STORE)"
control="$(out CANTOR_REMOTE_CONTROL_STORE)"
build="$(out CANTOR_S3_ACCESS_KEY):$(out CANTOR_S3_SECRET_KEY)"
worker="$(out CANTOR_WORKER_S3_ACCESS_KEY):$(out CANTOR_WORKER_S3_SECRET_KEY)"

# status <credential> <curl arguments>; the credential goes through a config file, not the command line
status() {
  local credential="$1"; shift
  curl -sS -o /dev/null -w '%{http_code}' --aws-sigv4 aws:amz:auto:s3 -K <(printf 'user = "%s"\n' "$credential") "$@"
}
failed=0
expect() {
  local want="$1" what="$2" got
  shift 2
  got="$(status "$@")"
  if [ "$got" = "$want" ]; then echo "ok    $what ($got)"; else echo "FAIL  $what: expected $want, got $got"; failed=1; fi
}

expect 200 "build tool writes control" "$build" -X PUT --data-binary x "$control/check/access"
expect 200 "build tool writes data" "$build" -X PUT --data-binary x "$data/check/access"
expect 200 "worker writes data" "$worker" -X PUT --data-binary y "$data/check/access"
expect 200 "worker reads control" "$worker" "$control/check/access"
expect 403 "worker cannot write control" "$worker" -X PUT --data-binary y "$control/check/access"
exit "$failed"
