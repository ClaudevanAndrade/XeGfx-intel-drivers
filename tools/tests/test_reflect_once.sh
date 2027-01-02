#!/bin/bash
# One reflection per shader and set of constants, however many threads and copies ask, refused or not (issue 23, Discord).
# With a file as argument, runs against that NVMTLLibraryLoad.m instead (an older one, to see it fail).
set -u; cd "$(dirname "$0")/../.."; T=$(mktemp -d); trap '/bin/rm -rf "$T"' EXIT
python3 -I tools/tests/host/reflect_once.py "${1:-plugin/NVMTLLibraryLoad.m}" "$T/t.m" || exit 1
clang -fobjc-arc -w -framework Foundation -o "$T/t" "$T/t.m" || exit 1
"$T/t"
