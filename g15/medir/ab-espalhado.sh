#!/bin/bash
# Memoria das imagens em blocos colados (debug.xegfx_vm_loose=0, como hoje) ou espalhados (=1, como a Apple faz), no mesmo boot e em pares alternados.
# Mede: imagem nova (tempo do 1o envio e custo por pagina no kext), velocidade da GPU em 4K (out/gpu-paginas) e quadros da area de trabalho (out/compor).
#   sudo bash g15/medir/ab-espalhado.sh [pares=3]     ~1min30; nao mexa no Mac. No fim (ou com Ctrl+C) a chave volta ao que era.
#   ENSAIO=1 bash g15/medir/ab-espalhado.sh 1         sem senha e sem trocar a chave: so prova o script
set -euo pipefail; export LC_ALL=C
R=$(cd "$(dirname "$0")/../.." && pwd); K=debug.xegfx_vm_loose; P=${1:-3}; E=${ENSAIO:-}
[ -n "$E" ] || [ "$(id -u)" = 0 ] || { echo "rode com sudo"; exit 1; }
ANTES=$(sysctl -n $K 2>/dev/null || true); [ -n "$ANTES$E" ] || { echo "este kext nao tem $K: instale o pacote novo e reinicie"; exit 1; }
U=${SUDO_USER:-$(id -un)}; O=$R/out/ab-espalhado-$(date +%d-%H%M%S).txt; usr() { if [ -n "$E" ]; then "$@"; else launchctl asuser "$(id -u "$U")" sudo -u "$U" "$@"; fi; }
liga() { [ -n "$E" ] || sysctl $K="$1" > /dev/null; }; D=$(mktemp -d); fim() { liga "$ANTES"; echo "chave: $(sysctl -n $K 2>/dev/null || echo ensaio)"; rm -r "$D"; }; trap fim EXIT
for f in memoria-nova gpu-paginas compor; do [ -x "$R/out/$f" ] || { echo "falta out/$f"; exit 1; }; done
um() { liga "$1"; sleep 1.5; echo "== $1"; sysctl -n debug.xegfx_pages > "$D/a"
  for t in "1 1920 1080" "1 3840 2160" "4 3840 2160"; do usr "$R/out/memoria-nova" $t 5 120; done
  sysctl -n debug.xegfx_pages > "$D/b"; python3 -I "$R/g15/medir/ab-espalhado.py" kext "$D/a" "$D/b"
  usr "$R/out/gpu-paginas" 60; usr "$R/out/compor" 3 2>&1 | /usr/bin/grep -E 'por quadro' ; }
{ for ((i = 0; i < P; i++)); do if ((i % 2)); then um 1; um 0; else um 0; um 1; fi; done
  echo "falhas da GPU: $(sysctl -n debug.xeaccel_iop_fail)"; } > "$O" 2>&1; [ -n "$E" ] || chown "$U" "$O"
python3 -I "$R/g15/medir/ab-espalhado.py" soma "$O"; echo "gravado em $O"
