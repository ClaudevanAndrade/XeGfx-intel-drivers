#!/bin/bash
# CPU de um app inteiro (todos os processos dele e os do VideoToolbox) segundo a segundo. Sem sudo.
#   bash g15/medir/cpu-app.sh Discord 120   -> out/cpu-Discord-<hora>.txt   colunas: hora, CPU de cada processo com mais de 5 %
cd "$(dirname "$0")/../.." || exit 1; A=${1:?app}; N=${2:-120}; S=out/cpu-$A-$(date +%d-%H%M%S).txt
echo "$S"; top -l "$N" -s 1 -o cpu -n 14 -stats pid,cpu,command 2>/dev/null | awk -v a="$A" '
 /^[0-9][0-9][0-9][0-9]\//{ if (h) print h, "app", t, "|", l; h=$2; t=0; l=""; next }
 $1 ~ /^[0-9]+$/ && $2+0 >= 5 { c=$3; for(i=4;i<=NF;i++) c=c" "$i; if (index(c,a)||c ~ /VTEncoder|VTDecoder|videocodecd|WindowServer|replayd/) { if (index(c,a)) t+=$2; l=l" "c"("$1")="$2 } }
 END { print h, "app", t, "|", l }' > "$S"
