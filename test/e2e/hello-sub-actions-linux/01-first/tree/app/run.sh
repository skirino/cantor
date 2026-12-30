# Stands for a shim: asks for one Action per "compilation" and uses what it gives.
set -e
export PATH="$PWD/shell-tools/bin"
helper=$CANTOR_SUB_ACTION
printf 'generated\n' > app/gen.txt
printf 'temporary\n' > "$TMPDIR/part.txt"

ask() {
  sh "$helper" "$TMPDIR/request.json"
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

# an early output is in place while the one that made it still runs
cat > "$TMPDIR/request.json" <<JSON
{ "argv": ["./shell-tools/bin/sh", "-c", "echo published-early > app/early.txt; \"\$CANTOR_EARLY_OUTPUT_PUBLISHER\" --publish-early \"\$CANTOR_EARLY_OUTPUT_CONTROL\" app/early.txt && sleep 3"],
  "env": { "PATH": "$PATH" },
  "inputs": ["shell-tools"],
  "outputs": ["app/early.txt"],
  "earlyOutputs": ["app/early.txt"] }
JSON
sh "$helper" "$TMPDIR/request.json" "$TMPDIR/marker" &
asked=$!
while [ ! -e "$TMPDIR/marker" ] && kill -0 $asked 2>/dev/null; do sleep 0.05; done
if [ -e "$TMPDIR/marker" ] && kill -0 $asked 2>/dev/null; then when=while-running; else when=with-the-result; fi
echo "$when $(cat app/early.txt)" > "$TMPDIR/early.out"
wait $asked

cat app/joined.txt "$TMPDIR/sub.out" "$TMPDIR/sub.err" "$TMPDIR/below.txt" "$TMPDIR/early.out" > app/result.txt
echo "status $status" >> app/result.txt
