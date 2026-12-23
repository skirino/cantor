#!/bin/sh
# An external discovery process: one target per file in hello/items/ that copies it, and one that
# concatenates them. Reports what it read. `hello/mode` can ask for a bad answer (tests).
mode=$(cat hello/mode 2>/dev/null || echo ok)
version=1
[ "$mode" = bad-version ] && version=3
kind=cantor.command
[ "$mode" = bad-kind ] && kind=cantor.unknown
files=""
parts=""
inputs=""
first=1
for f in $(ls hello/items); do
  name="copy-$f"
  [ $first = 1 ] || { parts="$parts,"; inputs="$inputs,"; }
  first=0
  files="$files\"hello/items/$f\","
  parts="$parts
    {\"label\": \"//hello:$name\", \"kind\": \"$kind\", \"kind_version\": 2, \"attributes\": {
      \"argv\": [\"/bin/cp\", \"hello/items/$f\", \"hello/part-$f.txt\"], \"inputs\": [{\"source\": \"hello/items/$f\"}], \"outputs\": [{\"path\": \"part-$f.txt\", \"form\": \"file\"}]}}"
  inputs="$inputs{\"target\": \"//hello:$name\", \"output\": \"part-$f.txt\"}"
done
# (no here-document: macOS's sh writes its temporary file to /var/tmp, which the sandbox does not allow)
printf '{\n  "protocol_version": %s,\n  "targets": [%s,\n' "$version" "$parts"
printf '    {"label": "//hello:combined", "kind": "%s", "kind_version": 2, "attributes": {\n' "$kind"
printf '      "argv": ["/bin/sh", "-c", "/bin/cat hello/part-*.txt > hello/all.txt"], "inputs": [%s], "outputs": [{"path": "all.txt", "form": "file"}]}}\n  ],\n' "$inputs"
printf '  "read_set": {"files": [%s], "directories": ["hello/items"], "missing": ["hello/mode"]}\n}\n' "${files%,}"
