#!/bin/bash
# Uma chave do kext com e sem, no mesmo boot: 5 Visions rodando e um programa que cria uma imagem 1080p nova por volta.
#   CHAVE=debug.xegfx_aging bash g15/medir/ab-guarda.sh [valor=1] [copias=5] [pares=3]     pede a senha uma vez, so para trocar a chave; ~2 min; no fim a chave volta ao que era
# Resultado em out/ab-guarda-<dia-hora>.txt. ENSAIO=1: nao troca nada.
set -u; cd "$(dirname "$0")/../.." || exit 1
MB=${1:-1} N=${2:-5} K=${3:-3}; O=${CHAVE:?diga qual: CHAVE=debug.xegfx_...}; R=out/ab-${O##*_}-$(date +%d-%H%M%S).txt; pids=() S=${ENSAIO:+1}
s() { sysctl -n "$1" 2>/dev/null; }
livre() { memory_pressure -Q 2>/dev/null | awk '/free percentage/ {sub("%","",$NF); print $NF}'; }
falhas() { echo "$(s debug.xeaccel_iop_fail) $(s debug.xeaccel_iop_xe_async_lost) $(s debug.xeaccel_iop_xe_async_stuck)"; }
[ -n "$S" ] || { [ -n "$(s $O)" ] || { echo "este boot nao tem $O: instale o pacote novo e reinicie"; exit 1; }; sudo -v || exit 1; }
[ out/paradas-memoria -nt g15/medir/paradas-memoria.m ] || clang -fobjc-arc -O2 -framework Foundation -framework Metal g15/medir/paradas-memoria.m -o out/paradas-memoria || exit 1
[ -x out/visions ] || swiftc -O g15/medir/visions.swift -o out/visions || exit 1
antes=$(s $O); chave() { [ -n "$S" ] || sudo sysctl "$O=$1" > /dev/null; }
fim() { trap - INT TERM EXIT; [ ${#pids[@]} = 0 ] || kill "${pids[@]}" 2>/dev/null; wait 2>/dev/null; chave "${antes:-0}"; }
trap fim EXIT; trap 'echo parado; exit 130' INT TERM
f0=$(falhas); echo "$(date '+%F %T') $O=$MB, $N Visions, $K pares | falhas antes: $f0 | livre $(livre)%" | tee "$R"
echo "sem Visions: $(out/paradas-memoria 30 1 1920 1080 50 5 | head -1 | sed 's/.*so o envio/envio/')" | tee -a "$R"
for i in $(seq "$N"); do NVMTL_PROCESS_ENV=1 NVMTL_ML_ON_INTEL=1 out/visions 8 10 intel > /dev/null 2>&1 & pids+=($!); done
echo "abrindo os Visions: 25 s"; sleep 25
for i in $(seq "$K"); do for v in 0 "$MB"; do
  chave "$v"; sleep 4; o=$(perl -e 'alarm 40; exec @ARGV or die' out/paradas-memoria 400 1 1920 1080 50 12) || o="NAO TERMINOU em 40 s"
  p=$(s debug.xegfx_pages); echo "${O##*.} $v: $(echo "$o" | head -1 | sed 's/.*mediana \([^ ]*\) ms, p95 \([^,]*\), pior \([^,]*\), acima de 16 ms \(.*\), erradas \([0-9]*\) | so o envio (CPU): \(.*\)/imagem inteira pior \3 ms, >16 ms \4, erradas \5 | envio \6/') | livre $(livre)% | prontas $(echo "$p" | sed 's/.*clean_pages \([0-9]*\) .*/\1/') paginas" | tee -a "$R"
  f=$(falhas); [ "$f" = "$f0" ] || { echo "A GPU FALHOU ($f0 -> $f): paro aqui" | tee -a "$R"; exit 1; }
  [ "$(livre)" -ge 6 ] || { echo "memoria acabando: paro aqui" | tee -a "$R"; exit 1; }
done; done
echo "falhas depois: $(falhas) | resultado em $R" | tee -a "$R"
