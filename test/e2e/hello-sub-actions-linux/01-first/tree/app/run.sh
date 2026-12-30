# Stands for a shim: asks for one Action per "compilation" and uses what it gives.
set -e
export PATH="$PWD/shell-tools/bin"
helper=$CANTOR_SUB_ACTION
printf 'generated\n' > app/gen.txt
printf 'temporary\n' > "$TMPDIR/part.txt"

ask() {
  "$helper" --sub-action "$TMPDIR/request.json" "$TMPDIR/status"
  return "$(cat "$TMPDIR/status")"
}

cat > "$TMPDIR/request.json" <<JSON
{ "argv": ["./shell-tools/bin/sh", "-c", "cat app/in.txt app/gen.txt \"\$PART\" > app/joined.txt; echo from-the-sub-action"],
  "env": { "PATH": "$PATH", "PART": "$TMPDIR/part.txt" },
  "inputs": ["shell-tools", "app/in.txt", "app/gen.txt", "$TMPDIR/part.txt"],
  "outputs": ["app/joined.txt"] }
JSON
ask > "$TMPDIR/sub.out"

# a compilation that fails is returned to the one who asked
cat > "$TMPDIR/request.json" <<JSON
{ "argv": ["./shell-tools/bin/sh", "-c", "echo no-such-thing >&2; exit 3"],
  "env": { "PATH": "$PATH" },
  "inputs": ["shell-tools"] }
JSON
status=0
ask 2> "$TMPDIR/sub.err" || status=$?

# from a directory below the root, with an output in the temporary directory
cd app
cat > "$TMPDIR/request.json" <<JSON
{ "argv": ["../shell-tools/bin/sh", "-c", "cat in.txt > \"\$OUT\""],
  "env": { "PATH": "$PATH", "OUT": "$TMPDIR/below.txt" },
  "inputs": ["../shell-tools", "in.txt"],
  "outputs": ["$TMPDIR/below.txt"] }
JSON
ask
cd ..

cat app/joined.txt "$TMPDIR/sub.out" "$TMPDIR/sub.err" "$TMPDIR/below.txt" > app/result.txt
echo "status $status" >> app/result.txt
