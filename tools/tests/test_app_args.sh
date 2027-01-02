#!/bin/bash
# The app's list of boot arguments (app/Sources/Args.swift) names only what the drivers read. Reads the sources, changes nothing.
cd "$(dirname "$0")/../.." || exit 1; bad=0
l=$(sed -n '/argInfos: \[ArgInfo\] = \[/,/^]/p' app/Sources/Args.swift | grep -v 'driver: \.\(cores\|nvidia\)' | grep -oE 'args: \["[^"]+"\]' | sed -E 's/args: \["(-?[A-Za-z0-9_]+).*/\1/' | sort -u)
[ "$(echo "$l" | wc -l)" -ge 20 ] || { echo "FAIL the list was not read"; exit 1; }
for a in $l; do
    if grep -rqE "\"$a(=[0-9]+)?\"" kexts/XeGfxIntelFB kexts/XeGfxAccel kexts/XeGfxAGDC kexts/XeGfxWebKit shim/src plugin --include='*.c' --include='*.cpp' --include='*.h' --include='*.m'; then echo "ok   $a"; else echo "FAIL $a: no driver reads it"; bad=1; fi
done
# the report's line for a dash too many or too few (issue 42)
eval "$(sed -n '/^dashes()/,/; }$/p' tools/report.sh)"
g=$(echo "-v keepsyms=1 -xegfxboot=1 xegfxvmloose -xefbsleep=1 -xefbsleep xegfxpm=1 -xegfxvmloose -hcoff hcmode=4 -foo=1" | dashes | sed 's/.*write //' | tr '\n' ' ')
[ "$g" = "xegfxboot=1 -xegfxvmloose -xefbsleep " ] && echo "ok the report names a wrong dash" || { echo "FAIL the report on dashes: $g"; bad=1; }
[ $bad = 0 ] && echo "all ok"; exit $bad
