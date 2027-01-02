#!/bin/bash
# Chunks of pages from anywhere in memory (debug.xegfx_vm_loose; shim/include/xg_loose.h and shim/src/fbsd/xg_vm.c, the code itself, with
# threads): every page found by its address, nothing left when something fails, memory given back once and only after its last page.
set -euo pipefail
R="$(cd "$(dirname "$0")/../.." && pwd)"; T=$(mktemp -d); trap 'rm -r "$T"' EXIT; V=${1:-$R/shim/src/fbsd/xg_vm.c}; C="$R/tools/tests/host/xg_loose_test.c"
fn() { awk -v f="$1" 'index($0, f "(") == 1 && !p {if ($0 ~ /;$/) next; print prev; p=1} p{print} p&&/^}/{exit} {prev=$0}' "$V" > "$T/one"; [ -s "$T/one" ] || { echo "not found: $1"; exit 1; }; cat "$T/one"; }
awk '/^struct xg_vm_run \{/{p=1} p{print} p&&/^};/{exit}' "$V" > "$T/run.h"; grep -q 'whole' "$T/run.h" || { echo "the run was not found"; exit 1; }
{ echo 'u_int xg_vm_kept_n; u_long xg_vm_kept_made, xg_vm_kept_back, xg_vm_kept_over, xg_vm_kept_other;'
  for f in xg_vm_kept_take xg_vm_kept_release xg_vm_run_enter xg_vm_run_insert xg_vm_run_find; do fn $f; done; cat "$R/shim/include/xg_loose.h"; echo 'static bool xg_vm_pool_put(struct xg_vm_run *r);'
  for f in xg_vm_run_destroy_now xg_vm_run_destroy xg_vm_page_release PHYS_TO_VM_PAGE xg_vm_phys_to_kva pmap_kextract; do fn $f; done
  awk '/^static struct mtx xg_pool_mtx;/{p=1} /^int$/{h=$0; next} /^xg_vm_pool_set\(/{exit} h!=""{if(p)print h; h=""} p{print}' "$V"; fn xg_vm_loose_set; } | sed 's/^void \*$/static void */' > "$T/real.c"
F="-std=gnu11 -O1 -g -Wall -Wno-unused-function -I$R/shim/include -fno-sanitize-recover=all"
echo "race:xg_vm_pool_take" > "$T/s"
cc $F -fsanitize=thread -I"$T" "$C" -o "$T/t" & a=$!; cc $F -fsanitize=address,undefined -I"$T" "$C" -o "$T/a" & b=$!; wait $a; wait $b
TSAN_OPTIONS="suppressions=$T/s print_suppressions=0" "$T/t" & a=$!; "$T/a" > "$T/a.txt" 2>&1 & b=$!; wait $a; wait $b || { tail -20 "$T/a.txt"; exit 1; }
k=0; p=(); mut() { k=$((k+1)); one $k "$1" "$2" & p+=($!); [ $((k % 5)) != 0 ] || all; }; all() { for i in ${p[@]+"${p[@]}"}; do wait "$i"; done; p=(); }
one() { local d="$T/m$1"; mkdir -p "$d"; cp "$T/run.h" "$d/"; perl -0pe "$3" "$T/real.c" > "$d/real.c"; if cmp -s "$T/real.c" "$d/real.c"; then echo "the mistake did not go in: $2"; return 1; fi
  cc $F -w -fsanitize=address -I"$d" "$C" -o "$d/o"; if ( perl -e 'alarm 40; exec @ARGV or die' "$d/o" || exit 1 ) > /dev/null 2>&1; then echo "NOT CAUGHT: $2"; return 1; fi; }
mut "pages taken for neighbours" 's/if \(p != NULL && pa\[i\] == p->pa \+ ptoa\(p->npages\)\)/if (p != NULL)/'
mut "the page is looked for from the start of the chunk" 's/atop\(r->kva - r->whole->kva\) \+ i\]/i]/'
mut "a failed insert leaves the first ones in" 's/\t\t\txg_vm_loose_remove\(r, i\);\n//'
mut "a failed insert takes out one too many" 's/xg_vm_loose_remove\(r, i\);/xg_vm_loose_remove(r, i + 1);/'
mut "without its address record the stretches stay" 's/\t\tmtx_lock\(&xg_vm_mtx\);\n\t\txg_vm_loose_remove\(r, n\);\n\t\tmtx_unlock\(&xg_vm_mtx\);\n//'
mut "a freed page counts on its stretch" 's/xg_vm_run_whole\(xg_vm_run_find\(m->phys_addr\)\)/xg_vm_run_find(m->phys_addr)/'
mut "the chunk goes and one stretch stays" 's/xg_vm_loose_remove\(r, r->npages\);/xg_vm_loose_remove(r, r->npages - 1);/'
mut "addresses counted from the first page" 's/\t\telse if \(k->kind == XG_KM_PAGES && xg_vm_run_loose\(k->run\)\)\n[^\n]*\n//'
mut "a used chunk gets the addresses of a contiguous one" 's/xg_vm_page_init\(m, pa, VM_MEMATTR_DEFAULT\);\n\t\tm->flags/xg_vm_page_init(m, r->pages[0].phys_addr + ptoa(i), VM_MEMATTR_DEFAULT);\n\t\tm->flags/'
mut "the store keeps the other kind" 's/ && xg_vm_run_loose\(r\) == xg_pool_loose//'
mut "the store hands out the other kind" 's/ && xg_pool_loose == \(atomic_load_int\(&xg_vm_loose\) != 0\)//'
mut "the store does not change its kind" 's/ \|\| loose != xg_pool_loose;/;/'
mut "old data" 's/\tmemset\(r->kva, 0, ptoa\(r->npages\)\);\n\tfor \(u_long i/\tfor (u_long i/'
mut "old mappings of the pages stay" 's/for \(p = xg_vm_kept_take\(r->pa, r->npages\);/for (p = NULL;/'
mut "the memory of a refused chunk is lost" 's/\t\txg_vm_x_release\(r->xm\);\n\tfree\(r, M_XGVM\);\n\tfree\(k/\t\t;\n\tfree(r, M_XGVM);\n\tfree(k/'
all; echo "ok: $k mistakes put in on purpose, all caught"
