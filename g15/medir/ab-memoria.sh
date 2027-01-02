#!/bin/bash
# As duas chaves da memoria das imagens novas, no mesmo boot: nenhuma, folhas (debug.xegfx_vm_kpages), blocos (xegfx_vm_stretch),
# todas, e as mesmas na ordem contraria. Para cada uma: 1 tela 1080p, 1 e 4 telas 4K novas (out/memoria-nova).
#   sudo bash g15/medir/ab-memoria.sh      ~1 minuto; nao mexa no Mac. No fim (ou com Ctrl+C) as chaves voltam ao que eram.
set -euo pipefail
R=$(cd "$(dirname "$0")/../.." && pwd); KS="debug.xegfx_vm_kpages debug.xegfx_vm_stretch"
[ "$(id -u)" = 0 ] || { echo "rode com sudo"; exit 1; }
ANTES=$(sysctl -n $KS 2>/dev/null | tr '\n' ' '); [ "$(echo $ANTES | wc -w)" -eq 2 ] || { echo "este kext nao tem as duas chaves: instale o pacote novo e reinicie"; exit 1; }
U=${SUDO_USER:?}; O=$R/out/ab-memoria-$(date +%d-%H%M%S).txt; usr() { launchctl asuser "$(id -u "$U")" sudo -u "$U" "$@"; }
liga() { sysctl debug.xegfx_vm_kpages="$1" debug.xegfx_vm_stretch="$2" >/dev/null; }
D=$(mktemp -d); fim() { liga $ANTES; echo "chaves: $(sysctl -n $KS | tr '\n' ' ')"; rm -r "$D"; }; trap fim EXIT
[ -x "$R/out/memoria-nova" ] || usr clang -fobjc-arc -O2 -framework Metal -framework Foundation "$R/g15/medir/memoria-nova.m" -o "$R/out/memoria-nova"
um() { local n=$1; liga $2 $3; sleep 0.5; echo "== $n"
  for t in "1 1920 1080" "1 3840 2160" "4 3840 2160"; do sysctl -n debug.xegfx_pages > "$D/a"; usr "$R/out/memoria-nova" $t 6 150; sysctl -n debug.xegfx_pages > "$D/b"; bash "$R/g15/medir/ab-trechos.sh" ler "$D/a" "$D/b"; done; }
{ um nenhuma 0 0; um folhas 256 0; um blocos 0 1; um todas 256 1; um todas 256 1; um blocos 0 1; um folhas 256 0; um nenhuma 0 0
  echo "falhas da GPU: $(sysctl -n debug.xeaccel_iop_fail)/$(sysctl -n debug.xeaccel_iop_xe_async_lost)"; } 2>&1 | tee "$O"; chown "$U" "$O"
python3 -I - "$O" <<'P'
import re,sys
r={}
for b in re.split(r'(?m)^== ',open(sys.argv[1]).read())[1:]:
    n,t=b.split('\n',1)
    for m in re.finditer(r'(?m)^(\d+ x \d+x\d+).*?memoria nova ([\d.]+) ms .*?pronta ([\d.]+)',t): r.setdefault(n,{}).setdefault(m[1],[]).append(float(m[2]))
print('\nprimeiro envio com memoria nova, ms (as duas passadas)')
for n in r: print('  %-8s'%n,'   '.join('%s: %s'%(k,' '.join('%5.1f'%x for x in v)) for k,v in r[n].items()))
P
