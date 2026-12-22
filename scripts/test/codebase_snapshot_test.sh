#!/usr/bin/env bash
# Snapshot absent/transient SQLite sidecars and an active WAL database without copying sidecars.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
tmp="$(mktemp -d)"
writer=""
case_no=0
cleanup() {
  if [ -n "$writer" ]; then kill "$writer" 2>/dev/null || true; wait "$writer" 2>/dev/null || true; fi
  rm -rf "$tmp"
}
trap cleanup EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
check_snapshot() {
  local db="$1/.unison/v2/unison.sqlite3"
  [ "$(sqlite3 "$db" 'PRAGMA integrity_check;')" = "ok" ] || fail "snapshot is corrupt: $1"
  [ "$(sqlite3 "$db" 'SELECT MIN(n) = MAX(n) FROM state;')" = "1" ] || fail "torn transaction in $1"
  [ ! -e "${db}-shm" ] && [ ! -e "${db}-wal" ] || fail "live sidecars were copied: $1"
}

# In a closed WAL database neither sidecar is needed; no placeholder or -shm copy is permissible.
mkdir -p "$tmp/absent/.unison/v2"
sqlite3 "$tmp/absent/.unison/v2/unison.sqlite3" <<'SQL' >/dev/null
PRAGMA journal_mode = wal;
CREATE TABLE state(id INTEGER PRIMARY KEY, n INTEGER NOT NULL);
INSERT INTO state VALUES (0, 0), (1, 0);
SQL
"$ROOT/scripts/codebase_snapshot.sh" "$tmp/absent" "$tmp/snapshot-absent"
check_snapshot "$tmp/snapshot-absent"

# Both rows change in one transaction, so torn database/WAL copies fail this check. The writer
# repeatedly recreates its -shm, including while a backup is opening and reading the source.
mkdir -p "$tmp/live/.unison/v2"
db="$tmp/live/.unison/v2/unison.sqlite3"
sqlite3 "$db" <<'SQL' >/dev/null
PRAGMA journal_mode = wal;
PRAGMA wal_autocheckpoint = 0;
CREATE TABLE state(id INTEGER PRIMARY KEY, n INTEGER NOT NULL);
INSERT INTO state VALUES (0, 0), (1, 0);
SQL
(
  trap 'exit 0' TERM INT
  while sqlite3 "$db" 'BEGIN IMMEDIATE; UPDATE state SET n = n + 1; COMMIT;' >/dev/null 2>&1; do
    sleep 0.001
  done
) &
writer=$!
for ((case_no = 1; case_no <= 8; case_no++)); do
  "$ROOT/scripts/codebase_snapshot.sh" "$tmp/live" "$tmp/live-snapshot-$case_no"
  check_snapshot "$tmp/live-snapshot-$case_no"
done
kill "$writer" 2>/dev/null || true
wait "$writer" 2>/dev/null || true
writer=""
end="$(sqlite3 "$db" 'SELECT n FROM state WHERE id = 0;')"
[ "$end" -gt 0 ] || fail "the concurrent writer did not commit a transaction"
echo "CODEBASE SNAPSHOT OK ($end concurrent commits)"
