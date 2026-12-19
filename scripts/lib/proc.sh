# Process helpers for the test scripts (source this file).

# Kills a process and all its descendants (children first). `kill $!` is not enough for a background
# pipeline or a subshell: its children (a `sleep 3600 |` that keeps a server's stdin open, a node process and
# the workerd under it) would be left running until they time out.
kill_tree() {
  local p
  for p in $(pgrep -P "$1" 2>/dev/null); do kill_tree "$p"; done
  kill -TERM "$1" 2>/dev/null || true
}
