#!/bin/bash
# Paginas das imagens da GPU: uma a uma (0) contra em blocos (1), chave debug.xegfx_vm_stretch, no mesmo boot. Cria telas 4K novas
# (out/memoria-nova) na ordem 0 1 1 0 e mostra o tempo do 1o envio e o custo de cada etapa por pagina.
#   sudo bash g15/medir/ab-trechos.sh      ~40 segundos; nao mexa no Mac. No fim (ou com Ctrl+C) a chave volta ao que era.
set -euo pipefail
R=$(cd "$(dirname "$0")/../.." && pwd); K=debug.xegfx_vm_stretch; T="1 2"; D="em blocos"
[ "${1:-}" = ler ] || { [ "$(id -u)" = 0 ] || { echo "rode com sudo"; exit 1; }; ANTES=$(sysctl -n $K 2>/dev/null) || { echo "este kext nao tem a chave $K: instale o pacote novo e reinicie"; exit 1; }; }
conta() { sysctl -n debug.xegfx_pages; }
dif() { python3 -I - "$1" "$2" <<'P'
import sys,re
def le(t): return {n:(int(c),int(u),int(p)) for n,c,u,p in re.findall(r'(\w+) calls (\d+) us (\d+) pages (\d+)',t)}
a,b=map(le,sys.argv[1:3]); nome=dict(vp_shmem='total',obj_alloc='pagina nova',sg_table='lista',sg_pages='pegar as paginas',sg_trim='encolher a lista',sg_map='entregar a lista',sg_free='soltar',obj_free='apagar',pool_dirty='zerar bloco usado',pool_wait='espera pela reserva',page_single='avulsas')
o=[]
for k,n in nome.items():
    if k not in b: continue
    c,u,p=[y-x for x,y in zip(a.get(k,(0,0,0)),b[k])]
    if c: o.append('%s %.1f ms%s'%(n,u/1000,' (%.2f us/pag)'%(u/p) if p and k not in('sg_trim','sg_table','sg_map') else ''))
print('   '+' | '.join(o))
P
}
[ "${1:-}" = ler ] && { dif "$(cat "$2")" "$(cat "$3")"; exit; }
U=${SUDO_USER:?}; O=$R/out/ab-trechos-$(date +%H%M%S).txt; usr() { launchctl asuser "$(id -u "$U")" sudo -u "$U" "$@"; }
[ -x "$R/out/memoria-nova" ] || usr clang -fobjc-arc -O2 -framework Metal -framework Foundation "$R/g15/medir/memoria-nova.m" -o "$R/out/memoria-nova"
fim() { sysctl -n $K="$ANTES" >/dev/null; echo "chave: $(sysctl -n $K)"; }; trap fim EXIT
for v in 0 1 1 0; do
  sysctl -n $K=$v >/dev/null; sleep 1; echo "== $D: $v"
  for n in $T; do c0=$(conta); usr "$R/out/memoria-nova" $n 3840 2160 8 300; dif "$c0" "$(conta)"; done
  echo "   falhas da GPU: $(sysctl -n debug.xeaccel_iop_fail)/$(sysctl -n debug.xeaccel_iop_xe_async_lost)"
done 2>&1 | tee "$O"; chown "$U" "$O"
