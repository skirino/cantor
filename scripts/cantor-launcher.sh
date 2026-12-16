#!/usr/bin/env bash
# Launcher of `cantor`. The Unison runtime cannot choose the process exit status, so the program
# (cantor-bin) writes its status to $CANTOR_EXIT_FILE and this launcher exits with it.
#   0 success, 1 build failure, 2 usage error, 3 test failure, 4 interrupted
set -u
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
status_file="$(mktemp)"
trap 'rm -f "$status_file"' EXIT
CANTOR_EXIT_FILE="$status_file" "$here/cantor-bin" "$@"
rc=$?
if [ -s "$status_file" ]; then exit "$(cat "$status_file")"; fi
# No status was written: the program was killed or crashed.
if [ "$rc" -gt 128 ]; then exit 4; fi
exit "$rc"
