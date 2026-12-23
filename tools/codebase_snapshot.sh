#!/usr/bin/env bash
# Copies a UCM codebase as one consistent SQLite database, without its lock or transient sidecars.
set -euo pipefail
if [ "$#" -ne 2 ]; then
  echo "usage: $0 SOURCE_CODEBASE DESTINATION_CODEBASE" >&2
  exit 2
fi
source="$1/.unison/v2/unison.sqlite3"
destination="$2/.unison/v2/unison.sqlite3"
if [ ! -f "$source" ]; then
  echo "codebase snapshot: no SQLite database at $source" >&2
  exit 1
fi
if [ -e "$2" ]; then
  echo "codebase snapshot: destination already exists: $2" >&2
  exit 1
fi
command -v sqlite3 >/dev/null || { echo "codebase snapshot: sqlite3 is required" >&2; exit 1; }
mkdir -p "$(dirname "$destination")"
# .backup reads through SQLite's locks and includes committed WAL content. In contrast, recursively
# copying the directory can miss a transient -shm or combine pages of different live transactions.
quoted="${destination//\'/\'\'}"
if ! sqlite3 -bail "$source" '.timeout 30000' ".backup '$quoted'"; then
  rm -rf "$2"
  exit 1
fi
# The backup inherits WAL mode; make the finished, standalone snapshot rollback-journal based so
# opening it cannot leave a new -shm in the tar stream. Its committed WAL content is in the main file.
sqlite3 -bail "$destination" 'PRAGMA journal_mode = delete;' >/dev/null
# This sqlite3 version leaves an obsolete shared-memory file behind even after changing journal mode.
rm -f "${destination}-shm" "${destination}-wal" "${destination}-journal"
