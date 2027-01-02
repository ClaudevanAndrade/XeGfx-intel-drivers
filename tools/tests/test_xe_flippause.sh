#!/bin/bash
# The wait for a frame handed to the panel inside the vblank (xe_flippause.h), on a simulated display. "old" is the wait of 0.3.1 and must fail.
set -u; cd "$(dirname "$0")/../.."; T=$(mktemp -d); trap '/bin/rm -rf "$T"' EXIT
clang++ -std=c++17 -Wall -Wextra -Werror -I kexts/XeGfxAccel/accel -o "$T/t" tools/tests/host/xe_flippause_test.cpp || exit 1
"$T/t"; rc=$?
if "$T/t" old > "$T/old"; then echo "BAD the wait of 0.3.1 passes too: the test shows nothing"; rc=1; else echo "ok  the wait of 0.3.1 fails: $(grep -c ^BAD "$T/old") cases"; fi
exit $rc
