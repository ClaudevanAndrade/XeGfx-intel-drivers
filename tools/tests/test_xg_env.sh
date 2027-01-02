#!/bin/bash
# The plugin and the video library never change the environment array of the program they are in (issue 47): plugin/xg_env.h, against libc's own.
set -u; cd "$(dirname "$0")/../.."; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; n=0
clang -O1 -Wall -Wextra -fsanitize=address,undefined tools/tests/host/xg_env_test.c -o "$T/n" && "$T/n" || n=1
clang -O1 -DOLD -Wno-unused-function tools/tests/host/xg_env_test.c -o "$T/o" || n=1
if MallocScribble=1 MallocPreScribble=1 "$T/o" > "$T/o.txt" 2>&1; then echo "FAIL libc's own passes: the test sees nothing"; n=1
else echo "ok   libc's own: $(grep -c FAIL "$T/o.txt") wrong"; fi
l=$(grep -rnE '(^|[^_[:alnum:]])(setenv|unsetenv|putenv)\(' plugin video/src video/vt --include='*.[mch]' | grep -vE '^[^:]*:[0-9]*: *(//|\*|/\*)'); [ -z "$l" ] && echo "ok   no bare setenv in what runs inside programs" || { echo "FAIL bare: $l"; n=1; }
exit $n
