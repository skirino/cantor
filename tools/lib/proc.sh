# Process helpers for the test scripts (source this file).

# Kills a process and all its descendants (children first). `kill $!` is not enough for a background
# pipeline or a subshell: its children (a `sleep 3600 |` that keeps a server's stdin open, a node process and
# the workerd under it) would be left running until they time out.
kill_tree() {
  local p signal="${2:-TERM}"
  for p in $(pgrep -P "$1" 2>/dev/null); do kill_tree "$p" "$signal"; done
  kill "-$signal" "$1" 2>/dev/null || true
}

# Prints a parent after all of its descendants, recorded before any signal makes orphan adoption lose them.
tree_pids() {
  local p
  for p in $(pgrep -P "$1" 2>/dev/null); do tree_pids "$p"; done
  printf '%s\n' "$1"
}

# usage: run_limited <seconds> <command> [argument...]; the exit status of the command, 124 on a timeout.
# `timeout` is not enough for wrapper scripts: SIGTERM must reach the descendants too, followed by a hard
# bound for TERM-resistant processes. The watcher is also stopped on normal completion.
run_limited() {
  local limit="$1" pid watcher flag rc
  shift
  flag="$(mktemp)"
  "$@" &
  pid=$!
  (
    sleep "$limit"
    echo timeout > "$flag"
    pids="$(tree_pids "$pid")"
    for p in $pids; do kill -TERM "$p" 2>/dev/null || true; done
    sleep 5
    for p in $pids; do kill -KILL "$p" 2>/dev/null || true; done
  ) &
  watcher=$!
  rc=0
  wait "$pid" || rc=$?
  if [ -s "$flag" ]; then
    # A parent can die on TERM while a resistant descendant still needs the hard-kill phase.
    wait "$watcher" 2>/dev/null || true
    rc=124
  else
    kill_tree "$watcher"
    wait "$watcher" 2>/dev/null || true
  fi
  rm -f "$flag"
  return "$rc"
}

# Removes a directory that held a store. The recovery service of macOS containment outlives `cantor` by a
# few seconds and writes its state into the store, which can make a removal fail with "Directory not empty".
remove_tree() {
  local i
  for i in 1 2 3 4 5 6 7 8 9; do
    rm -rf "$@" 2>/dev/null && return 0
    sleep 0.2
  done
  rm -rf "$@"
}
