#!/bin/bash
# Prova do modo -xegfxvmtrace (issue 32) neste Mac: liga, cria e solta imagens por ~25 s (nao pode achar nada), escreve de proposito
# numa memoria ja devolvida (tem de achar 1) e desliga. ~45 s. No fim, ou com Ctrl+C, o modo volta a ficar desligado.
#   sudo bash g15/medir/prova-tardia.sh        ENSAIO=1 bash ... : sem sudo, nao troca nada
set -u; export LC_ALL=C; cd "$(dirname "$0")/../.." || exit 1
K=debug.xegfx_vm_trace; E=${ENSAIO:-}; [ -n "$E" ] || [ "$(id -u)" = 0 ] || { echo "rode com sudo"; exit 1; }
v() { sysctl -n "$1" 2>/dev/null; }; [ -n "$(v $K)" ] || { echo "este kext nao tem o modo: instale o pacote novo e reinicie"; exit 1; }
[ "$(v $K)" = 0 ] || { echo "o modo ja esta ligado: nada foi trocado"; exit 1; }
poe() { [ -n "$E" ] && return 0; sysctl $K="$1" >/dev/null 2>&1; }
usr() { if [ -n "$E" ]; then "$@"; else launchctl asuser "$(id -u "$SUDO_USER")" sudo -u "$SUDO_USER" "$@"; fi; }
R=out/prova-tardia-$(date +%d-%H%M%S).txt; T0=$(date '+%F %T'); trap 'poe 0' EXIT; trap 'exit 130' INT TERM
imagens() { for t in "1 1920 1080" "4 3840 2160"; do usr out/memoria-nova $t 6 150 >/dev/null 2>&1; done; }
l() { echo "$1: blocos vistos $(v ${K}_seen), escritos fora de hora $(v ${K}_bad), falhas da GPU $(v debug.xeaccel_iop_fail)/$(v debug.xeaccel_iop_xe_async_lost), livre $(memory_pressure -Q 2>/dev/null | awk '/percentage/{print $NF}')"; }
{ echo "$T0"; b0=$(v ${K}_bad); s0=$(v ${K}_seen); l antes
  poe 1 || { echo "nao ligou"; exit 1; }
  f=$((SECONDS + 25)); while [ $SECONDS -lt $f ]; do imagens; done; sleep 2; l "uso, ligado"; b1=$(v ${K}_bad); s1=$(v ${K}_seen)
  ok=; for _ in 1 2 3 4 5; do imagens; poe 2 && { ok=1; break; }; done; [ -n "$ok" ] || echo "nao havia memoria segura para a escrita de proposito"
  sleep 4; l "escrita de proposito"; b2=$(v ${K}_bad); poe 0; sleep 2; l desligado
  [ -n "$E" ] && { echo "ensaio: nada foi trocado"; exit 0; }
  [ "$s1" -gt "$s0" ] && echo "ok   o modo segurou e olhou $((s1 - s0)) blocos" || echo "ERRO nenhum bloco passou pelo modo"
  [ "$b1" = "$b0" ] && echo "ok   nenhuma escrita fora de hora no uso" || echo "ACHOU $((b1 - b0)) escritas fora de hora de verdade"
  [ "$b2" -eq $((b1 + 1)) ] && echo "ok   achou a escrita de proposito" || echo "ERRO escrita de proposito: contou $((b2 - b1)), devia 1"
  perl -e 'alarm 25; exec @ARGV' /usr/bin/log show --start "$T0" --predicate 'process == "kernel" AND eventMessage CONTAINS "xegfx: vm:"' 2>/dev/null | grep -oE 'xegfx: vm: .*' | tail -6
} 2>&1 | tee "$R"; [ -n "$E" ] || chown "$SUDO_USER" "$R"
