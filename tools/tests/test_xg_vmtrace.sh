#!/bin/bash
# -xegfxvmtrace (issue 32): object memory given back is held with a pattern for 10 s and a late write to it is reported.
set -eu; cd "$(dirname "$0")/../.."; T=$(mktemp -d); trap 'rm -r "$T"' EXIT
clang -O2 -Wall -Wno-unused -Wno-macro-redefined -Wno-format -fsanitize=address -g -I shim/include tools/tests/host/xg_vmtrace_test.c -o "$T/t"; ASAN_OPTIONS=detect_leaks=0 "$T/t"
