set -eu
for path in shell-tools app/large app/small app/tool; do
  # the fourth field of a mount is where on its file system the content is: in the attempt's copy or not
  source=$(awk -v at="/sandbox/$path" '$5 == at { print $4 }' /proc/self/mountinfo)
  case $source in
    */repository/*) echo "$path is a copy" ;;
    ?*) echo "$path is mounted from the store" ;;
    *) echo "$path is not mounted" ;;
  esac
done > "$TMPDIR/mounts"
if (echo x >> app/large) 2>/dev/null || (echo x > app/tool/new) 2>/dev/null; then echo writable; else echo read-only; fi >> "$TMPDIR/mounts"

# a sub-Action sees the bound inputs, below them and around them
for input in app/tool/inside app; do
  cat > "$TMPDIR/request.json" <<JSON
{ "argv": ["./shell-tools/bin/sh", "-c", "cat app/tool/inside; if [ -e app/large ]; then wc -c < app/large; fi"],
  "env": { "PATH": "$PATH" },
  "inputs": ["shell-tools", "$input"] }
JSON
  sh "$CANTOR_SUB_ACTION" "$TMPDIR/request.json" >> "$TMPDIR/mounts"
done
cp "$TMPDIR/mounts" app/result.txt
