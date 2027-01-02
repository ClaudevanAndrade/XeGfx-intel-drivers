#!/bin/bash
# A no-copy buffer whose memory the program unmapped before the GPU saw it (issues 35 and 54): the object gets empty pages of its
# own and the execbuffer goes on; every other failure stays one. The code itself, over a small model. g15/medir/pagina-solta.m
# does the same on a real Mac.
set -euo pipefail
R="$(cd "$(dirname "$0")/../.." && pwd)"; T=$(mktemp -d); trap 'rm -r "$T"' EXIT; U="$R/xkpi/src/i915/i915_gem_userptr.c"
fn() { awk -v f="$2" 'index($0, f) && /\(/ && !p && $0 !~ /;$/ && $0 ~ /^[a-z]/ {p=1} p{print} p&&/^}/{exit}' "$1" > "$T/one"; [ -s "$T/one" ] || { echo "not found: $2" >&2; exit 1; }; cat "$T/one"; }
{ fn "$U" 'xg_userptr_stand_in('; fn "$U" 'int i915_gem_object_userptr_submit_init('; } > "$T/real.c"
sed -n 's/^\treturn (count == -2.*$/&/p' "$R/xkpi/src/lkpi/linux_page.c" > "$T/errno.h"; [ -s "$T/errno.h" ] || { echo "not found: the error numbers"; exit 1; }
F="-std=gnu11 -g -w -fsanitize=address,undefined -fno-sanitize-recover=all"; C="$R/tools/tests/host/xg_gone_test.c"
cc $F -I"$T" "$C" -o "$T/a"; "$T/a"
: > "$T/n"; k=0; mut() { k=$((k+1)); local D="$T/m$k"; mkdir -p "$D"; cp "$T/real.c" "$T/errno.h" "$D/"; perl -0pi -e "$3" "$D/$2"; cmp -s "$T/$2" "$D/$2" && { echo "the mistake did not go in: $1"; exit 1; }
  { if ! cc $F -I"$D" "$C" -o "$D/o" 2> "$D/e"; then echo "DOES NOT BUILD: $1"; elif ( perl -e 'alarm 20; exec @ARGV or die' "$D/o" ) > "$D/l" 2>&1; then echo "NOT CAUGHT: $1"; else echo "caught: $1"; fi >> "$T/n"; } & }
mut "0.3.2-beta.2: gone is a failure" real.c 's/ret == -ENXIO/0/'
mut "any failure gets empty pages" real.c 's/ret == -ENXIO/ret < 0/'
mut "not told apart" errno.h 's/count == -2 \? -ENXIO : //'
mut "the pages are not zeroed" real.c 's/ \| __GFP_ZERO//'
mut "one page for all" real.c 's/pvec\[i\] = alloc_page\([^;]*;/pvec[i] = i ? pvec[0] : alloc_page(GFP_KERNEL | __GFP_ZERO);/'
mut "no memory: the pages taken so far are lost" real.c 's/while \(i--\)\s*__free_page\(pvec\[i\]\);//'
mut "no memory is taken for success" real.c 's/return -ENOMEM;\n\t\t\}\n\t\}/return 0;\n\t\t}\n\t}/'
mut "the loop does not end" real.c 's/ret = num_pages;/ret = 0;/'
mut "not counted" real.c 's/__atomic_fetch_add\(&xg_userptr_gone_count[^;]*;//'
wait; sort "$T/n" | /usr/bin/grep -v '^caught' && exit 1; n=$(/usr/bin/grep -c '^caught' "$T/n"); [ "$n" = $k ] || { echo "only $n of $k ran"; exit 1; }; echo "ok: $n mistakes put in on purpose, all caught"
