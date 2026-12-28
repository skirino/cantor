#!/bin/sh
# An external discovery process that declares a Provider for its one target. ext/info holds "name count";
# ext/mode asks for a bad answer (tests): other-type, bad-value, none.
mode=$(cat ext/mode 2>/dev/null || echo ok)
set -- $(cat ext/info)
name=$1
count=$2
ptype=demo.info
[ "$mode" = other-type ] && ptype=demo.other
value="{\"name\": \"$name\", \"count\": $count}"
[ "$mode" = bad-value ] && value="{\"name\": \"$name\", \"count\": \"many\"}"
provider=",
    \"provider\": {\"type\": \"$ptype\", \"version\": 1, \"value\": $value}"
[ "$mode" = none ] && provider=""
# (no here-document: macOS's sh writes its temporary file to /var/tmp, which the sandbox does not allow)
printf '{\n  "protocol_version": 1,\n  "targets": [\n'
printf '    {"label": "//ext:tool", "kind": "cantor.command", "kind_version": 2, "attributes": {"argv": ["./shell-tools/bin/true"], "inputs": [{"target": "//:shell-tools", "output": "shell-tools"}], "outputs": []}%s}\n' "$provider"
printf '  ],\n  "read_set": {"files": ["ext/info", "ext/mode"], "directories": [], "missing": []}\n}\n'
