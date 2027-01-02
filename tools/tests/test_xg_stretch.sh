#!/bin/bash
# The pages of a GEM object in stretches (shim/include/xg_stretch.h) with the page loop of i915_gem_shmem.c, both the real
# code: the same list in both modes, no page lost, held twice or freed early, with the switch changing at any time.
set -euo pipefail
R="$(cd "$(dirname "$0")/../.." && pwd)"; T=$(mktemp -d); trap 'rm -r "$T"' EXIT
awk '/^#ifdef __FreeBSD__$/&&!p{h=1; next} h&&/^void shmem_sg_free_table/{p=1; print "#ifdef __FreeBSD__"} {h=0} /^static int shmem_get_pages/{exit} p{print}' \
    "$R/xkpi/src/i915/i915_gem_shmem.c" > "$T/laco.h"
grep -q '^int shmem_sg_alloc_table' "$T/laco.h" && grep -q 'xg_vm_obj_stretches' "$T/laco.h"
F="-std=gnu11 -O1 -g -Wall -Wextra -Wno-unused-parameter -Wno-sign-compare -I$T"
cc ${F/-O1/-O2} "$R/g15/teste_trechos.c" -o "$T/o"
cc $F -fsanitize=address,undefined -fno-sanitize-recover=all "$R/g15/teste_trechos.c" -o "$T/a" & cc $F -fsanitize=thread "$R/g15/teste_trechos.c" -o "$T/t" & wait
"$T/a" 1500 > "$T/a.txt" 2>&1 & A=$!; "$T/t" 600 > "$T/t.txt" 2>&1 & B=$!; s=0
wait $A || { s=1; echo "ASan/UBSan:"; tail -30 "$T/a.txt"; }; wait $B || { s=1; echo "TSan:"; head -60 "$T/t.txt"; }
[ $s = 0 ] && "$T/o" 6000 && echo "ok: also with the address, undefined-behaviour and thread sanitizers"
exit $s
