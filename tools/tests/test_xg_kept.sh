#!/bin/bash
# The kernel's mappings of a process's pages (shim/src/fbsd/xg_vm.c, shim/include/xg_hold.h, the code itself, with threads): none is left
# when the page goes back to its process or becomes part of a new block. Before 0.3.1 they stayed for good.
set -euo pipefail
R="$(cd "$(dirname "$0")/../.." && pwd)"; T=$(mktemp -d); trap 'rm -r "$T"' EXIT; V=${1:-$R/shim/src/fbsd/xg_vm.c}; C="$R/tools/tests/host/xg_kept_test.c"
fn() { awk -v f="$1" 'index($0, f "(") == 1 && !p {if ($0 ~ /;$/) next; print prev; p=1} p{print} p&&/^}/{exit} {prev=$0}' "$V" > "$T/one"; [ -s "$T/one" ] || { echo "not found: $1"; exit 1; }; cat "$T/one"; }
{ echo 'static u_int xg_vm_kept_n; static u_long xg_vm_kept_made, xg_vm_kept_back, xg_vm_kept_over, xg_vm_kept_other;'
  for f in xg_vm_kept_take xg_vm_kept_release xg_vm_run_enter xg_vm_run_insert xg_vm_run_find xg_vm_hold_put; do fn $f; done; cat "$R/shim/include/xg_hold.h"
  for f in xg_vm_run_destroy_now xg_vm_phys_to_kva; do fn $f; done; } | sed 's/^void \*$/static void */' > "$T/real.c"
F="-std=gnu11 -O1 -g -Wall -Wno-unused-function -fno-sanitize-recover=all"
cc $F -fsanitize=thread -I"$T" "$C" -o "$T/t"; "$T/t"; cc $F -fsanitize=address,undefined -I"$T" "$C" -o "$T/a"; "$T/a" > /dev/null
n=0; mut() { mkdir -p "$T/m"; perl -0pe "$2" "$T/real.c" > "$T/m/real.c"; cmp -s "$T/real.c" "$T/m/real.c" && { echo "the mistake did not go in: $1"; exit 1; }
  cc $F -w -fsanitize=address -I"$T/m" "$C" -o "$T/m/o"; if ( perl -e 'alarm 20; exec @ARGV or die' "$T/m/o" || exit 1 ) > /dev/null 2>&1; then echo "NOT CAUGHT: $1"; exit 1; fi; n=$((n+1)); }
mut "0.3.0: the mappings stay for good" 's/while \(xg_vm_kept_n != 0 &&/while (0 \&\&/'
mut "blocks keep theirs" 's/\t\tkept = xg_vm_kept_take\(r->pa, r->npages\);\n\t\tlast = true;/\t\tlast = true;/'
mut "single pages keep theirs" 's/\tif \(r->kind == XG_RUN_USER\)\n\t\tkept = xg_vm_kept_take\(r->pa, r->npages\);\n//'
mut "released after the wiring" 's/\txg_vm_kept_release\(kept\);[^\n]*\n\tif \(last\)\n\t\txg_vm_slab_put\(r->slab\);/\tif (last)\n\t\txg_vm_slab_put(r->slab);\n\txg_vm_kept_release(kept);/'
mut "only the first page of a run" 's/p->pa < pa \+ ptoa\(npages\)/p->pa == pa/'
mut "one page too many" 's/p->pa < pa \+ ptoa\(npages\)/p->pa <= pa + ptoa(npages + 24)/'
mut "a new block does not look" 's/for \(p = xg_vm_kept_take\(r->pa, r->npages\);/for (p = NULL;/'
mut "its address stays in the table" 's/\t\tif \(p->km != NULL\)\n\t\t\tXG_VM_KMAP_PCTRIE_REMOVE[^\n]*\n//'
mut "its address record is lost" 's/\t\tfree\(p->km, M_XGVM\);\n//'
echo "ok: $n mistakes put in on purpose, all caught"
