#!/bin/sh
# A discovery runs no program of the host but the /bin/sh of its #! line.
if /usr/bin/id >/dev/null 2>&1; then echo "a command of the host ran" >&2; exit 1; fi
tools='{"target": "//:shell-tools", "output": "shell-tools"}'
argv='["./shell-tools/bin/sh", "-c", "echo hello > p/out.txt"]'
printf '{"protocol_version": 1, "targets": [{"label": "//p:hello", "kind": "cantor.command", "kind_version": 2, "attributes": {"argv": %s, "inputs": [%s], "outputs": [{"path": "out.txt", "form": "file"}]}}], "read_set": {}}\n' "$argv" "$tools"
