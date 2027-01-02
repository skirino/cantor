#!/usr/bin/env bash
# `cantor volunteer start/status/stop` with real containers: they serve a build through a separately started
# broker, have the limits they were given, and finish the running Action when stopped. macOS with colima, or a
# Linux host with docker (the containers reach the broker and the store on this machine as
# host.docker.internal). Needs the images of tools/linux-worker/build.sh, or CANTOR_LINUX_BASE_IMAGE and
# CANTOR_LINUX_WORKER_IMAGE; part of tools/test/linux_ci.sh.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
export CANTOR_NO_RESIDENT=1
source "$ROOT/tools/lib/e2e_tree.sh"
source "$ROOT/tools/lib/proc.sh"
# bind: where the broker and the store listen. On Linux, host.docker.internal is the address of the bridge.
case "$(uname -s)-$(uname -m)" in
  Darwin-arm64) platform=linux-arm64; bind=127.0.0.1 ;;
  Linux-aarch64) platform=linux-arm64; bind="$(docker network inspect bridge --format '{{(index .IPAM.Config 0).Gateway}}')" ;;
  Linux-x86_64) platform=linux-x86_64; bind="$(docker network inspect bridge --format '{{(index .IPAM.Config 0).Gateway}}')" ;;
  *) echo "VOLUNTEER LINUX skipped (no volunteer workers on this host)"; exit 0 ;;
esac
"$ROOT/tools/dev.sh" build >/dev/null
DEV="${CANTOR_DEV:-$ROOT/.cantor-dev}"
export CANTOR_WORKER_BIN="$DEV/bin/cantor-worker"
export CANTOR_FRONTEND_CODEBASE="$DEV/codebase"
export CANTOR_LIB_DIR="$ROOT/packages"
export CANTOR_UCM="$(command -v ucm || mise which ucm)"
CANTOR_UCM_RELEASE="$(cat "$DEV/bin/.ucm-release")"
export CANTOR_UCM_RELEASE

fail() { echo "FAIL: $1" >&2; [ -z "${2:-}" ] || cat "$2" >&2; exit 1; }
volunteers() { docker ps -a --filter label=cantor.volunteer=true --format '{{.Names}}'; }
[ -z "$(volunteers)" ] || fail "this machine has volunteer containers: the test would remove them"
new_volumes=()
for v in cantor-volunteer-1 cantor-volunteer-2; do docker volume inspect "$v" >/dev/null 2>&1 || new_volumes+=("$v"); done

work="$(mktemp -d)"
pids=()
cleanup() {
  for p in ${pids[@]+"${pids[@]}"}; do kill_tree "$p"; done
  for c in $(volunteers); do docker rm -f "$c" >/dev/null; done
  for v in ${new_volumes[@]+"${new_volumes[@]}"}; do docker volume rm "$v" >/dev/null 2>&1 || true; done
  remove_tree "$work"
}
trap cleanup EXIT

S3_TEST_BIND="$bind" python3 "$ROOT/tools/test/s3_test_server.py" cantor AKIATESTKEY testsecret >"$work/s3.log" 2>&1 &
pids+=($!)
for _ in $(seq 1 600); do grep -q listening "$work/s3.log" 2>/dev/null && break; sleep 0.1; done
s3port="$(awk '/listening/ {print $2}' "$work/s3.log")"
[ -n "$s3port" ] || fail "the test server did not start" "$work/s3.log"
export CANTOR_S3_ACCESS_KEY=AKIATESTKEY CANTOR_S3_SECRET_KEY=testsecret

port="$(python3 -c 'import socket,sys; s=socket.socket(); s.bind((sys.argv[1],0)); print(s.getsockname()[1]); s.close()' "$bind")"
( sleep 3600 | CANTOR_BROKER_CLIENT_TOKENS=client-secret CANTOR_BROKER_WORKER_TOKENS=worker-secret \
  CANTOR_BROKER_VOLUNTEER_TOKENS=alice=alice-secret CANTOR_BROKER_OBSERVER_TOKENS=watch \
  "$DEV/bin/cantor-broker" "$bind" "$port" 20 >"$work/broker.out" 2>&1 ) &
pids+=($!)
for _ in $(seq 1 600); do grep -q listening "$work/broker.out" 2>/dev/null && break; sleep 0.1; done

mkdir -p "$work/repo/v"
cd "$work/repo"
# A client of the same platform as the workers (on Linux) would take its own host as the base environment.
base="${CANTOR_LINUX_BASE_IMAGE:-cantor-base:current}"
echo '# repo' >cantor.toml
if [ "$(uname -s)" = Linux ]; then
  case "$base" in *@sha256:*) base_id="${base##*@}" ;; *) base_id="$(docker image inspect --format '{{.Id}}' "$base")" ;; esac
  printf '[base-environments]\n%s = "%s"\n' "$platform" "$base_id" >>cantor.toml
fi
cat >v/BUILD.u <<'BUILD'
use lib.base
use cantor Label.Label ActionSpec.command TargetSpec.ofAction

sh : Text -> Text -> cantor.TargetSpec
sh name script =
  ofAction (Label ("//v:" ++ name)) [] (cantor.ActionSpec.requiring ["host-commands"] (command ["/bin/sh", "-c", script] [] [cantor.OutputDecl.OutputDecl (name ++ ".txt") cantor.ArtifactForm.RegularFile] [] cantor.platform false 120)) [name ++ ".txt"] None

targets : cantor.Configuration -> [cantor.TargetSpec]
targets _ = [sh "os" "uname -s > v/os.txt", sh "slow" "sleep 15; echo done > v/slow.txt"]
BUILD

# cantor volunteer ...: as the owner of the machine runs it
volunteer() {
  CANTOR_WORKER_TOKEN=alice-secret CANTOR_REMOTE_STORE="http://host.docker.internal:$s3port/cantor" \
    "$DEV/bin/cantor" volunteer "$@"
}
build() {
  CANTOR_BROKER_TOKEN=client-secret CANTOR_REMOTE_STORE="http://$bind:$s3port/cantor" CANTOR_STORE="$work/store" \
    "$DEV/bin/cantor" build --platform "$platform" --broker "$bind:$port" "$1"
}

volunteer start --jobs 2 --cpus 1 --memory 1g --broker "host.docker.internal:$port" >"$work/start.out" 2>&1 || fail "start" "$work/start.out"
[ "$(volunteers | wc -l | tr -d ' ')" = 2 ] || fail "expected two containers" "$work/start.out"
limits="$(docker inspect --format '{{.HostConfig.NanoCpus}} {{.HostConfig.Memory}} {{.HostConfig.Privileged}}' cantor-volunteer-1)"
[ "$limits" = "500000000 536870912 false" ] || fail "unexpected limits: $limits"
! docker inspect --format '{{json .Config.Cmd}}' cantor-volunteer-1 | grep -q secret || fail "a credential is on the command line"
if volunteer start --jobs 1 --cpus 1 --memory 1g --broker "host.docker.internal:$port" >"$work/again.out" 2>&1; then fail "started twice" "$work/again.out"; fi
grep -q "exist already" "$work/again.out" || fail "expected a refusal" "$work/again.out"
volunteer status >"$work/status.out" 2>&1 && [ "$(grep -c '^cantor-volunteer-[12]: Up' "$work/status.out")" = 2 ] || fail "status" "$work/status.out"

build //v:os >"$work/os.out" 2>&1 || fail "a build served by volunteers" "$work/os.out"
grep -q "\[ran\]     //v:os" "$work/os.out" && grep -q Linux cantor-out/v/os/os.txt || fail "not run by a Linux worker" "$work/os.out"

# stop while an Action runs: it finishes, and the containers are gone
build //v:slow >"$work/slow.out" 2>&1 &
slow=$!
pids+=($slow)
for _ in $(seq 1 180); do
  CANTOR_BROKER_OBSERVER_TOKEN=watch "$DEV/bin/cantor-broker" observe "$bind" "$port" | grep -q '"busy":1' && break
  sleep 1
done
volunteer stop --drain-seconds 90 >"$work/stop.out" 2>&1 || fail "stop" "$work/stop.out"
grep -qx "stopped 2 volunteer workers" "$work/stop.out" || fail "an Action was cut off" "$work/stop.out"
[ -z "$(volunteers)" ] || fail "containers remain"
wait "$slow" || fail "the running Action was lost" "$work/slow.out"
grep -q done cantor-out/v/slow/slow.txt || fail "wrong output" "$work/slow.out"
volunteer status | grep -qx "no volunteer workers" || fail "status after stop"
echo "VOLUNTEER LINUX OK"
