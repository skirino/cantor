#!/usr/bin/env bash
# Spike (cantor-r2q0): a C project under make whose compiler is the shim. Usage: c.sh <dir>
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
dir="$1"
rm -rf "$dir"; mkdir -p "$dir/log" "$dir/ws/include" "$dir/ws/src" "$dir/ws/data"
cd "$dir/ws"
cat >include/a.h <<'C'
#pragma once
#if __has_include("opt.h")
#include "opt.h"
#else
#define OPT 1
#endif
int a(void);
C
printf '#include <assert.h>\n#include "a.h"\n#include "gen.h"\nint a(void) { assert(OPT); return GEN; }\n' >src/a.c
printf '#include <stdio.h>\n#include "a.h"\n#include "../data/table.inc"\nint main(void) { printf("%%d %%s\\n", a() + table[0], __FILE__); return 0; }\n' >src/main.c
echo 'static const int table[] = {41};' >data/table.inc
printf 'CFLAGS = -g -O1 -I$(CURDIR)/include -Igenerated\nall: app\ngenerated/gen.h:\n\tmkdir -p generated && echo "#define GEN 1" >$@\nsrc/%%.o: src/%%.c generated/gen.h\n\t$(CC) $(CFLAGS) -c $< -o $@\napp: src/a.o src/main.o\n\t$(CC) -g $^ -o $@\n' >Makefile
SHIM_LOG="$dir/log" make -s CC="$HERE/../shim.py cc"
