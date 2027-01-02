#!/bin/bash
# Issues 35, 54 e 21: tenta derrubar o WindowServer pelo defeito da memoria que some debaixo de um buffer, e diz se ele passou por isso.
#   bash g15/medir/cai-tela.sh            pergunta antes; 60 s. Se o WindowServer cair, a sessao fecha e volta para a tela de login
#   bash g15/medir/cai-tela.sh 120        por mais tempo
#   bash g15/medir/cai-tela.sh leve       ensaio: uma janela por 4 s, sem matar apps e sem capturas
#   bash g15/medir/cai-tela.sh ver        o resultado da ultima vez (depois de uma queda)
# Parte 1: o defeito num programa so nosso. Parte 2: janelas trocando imagens pequenas sem parar, apps mortos no meio do quadro e capturas de
# tela (gravadas numa pasta temporaria e apagadas na hora). Tudo o que abre e dele, e fecha no fim ou com Ctrl-C. Nao mexe em nada do sistema.
cd "$(dirname "$0")/../.." || exit 1
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
L=out/cai-tela.log; T=""; F=(); LEVE=0; S=60
[ "${1:-}" = ver ] && { cat "$L" 2>/dev/null || echo "ainda nao rodou"; exit; }
case "${1:-60}" in leve) LEVE=1; S=4;; *[!0-9]*) sed -n 3,6p "$0"; exit 2;; *) S=${1:-60};; esac
diz() { echo "$*"; echo "$*" >> "$L"; sync -f "$L" 2>/dev/null || sync; }
conta() { sysctl -n debug.xegfx_userptr_gone 2>/dev/null || echo -1; }
fecha() { trap - INT TERM EXIT; for p in "${F[@]}"; do kill -9 "$p" 2>/dev/null; done; [ -n "$T" ] && rm -rf "$T"; }
for p in cai-janela pagina-solta; do [ -x out/$p ] || { echo "falta out/$p"; exit 2; }; done
G=$(conta); [ "$G" = -1 ] && echo "AVISO: este driver nao tem o conserto. A tela pode cair de verdade."
if [ $LEVE = 0 ]; then
  echo "Isto tenta derrubar a tela. Se cair, TODOS os apps fecham e o que nao foi salvo se perde."
  read -r -p "Salve tudo. Para rodar, digite sim e aperte Enter: " R; [ "$R" = sim ] || { echo cancelado; exit 3; }
fi
: > "$L"; W=$(pgrep -x WindowServer); I=$(date '+%Y-%m-%d %H:%M:%S'); FALHA=$(sysctl -n debug.xeaccel_iop_fail 2>/dev/null)
diz "$I  WindowServer $W, contador $G, tempo $S s"
diz "1) num programa nosso: $(out/pagina-solta 20 2>/dev/null | tail -1)"
G=$(conta); T=$(mktemp -d) || exit 1; trap 'fecha; exit 130' INT TERM; trap fecha EXIT
diz "2) na tela: comecou (se esta for a ultima linha, a tela caiu aqui)"
if [ $LEVE = 1 ]; then out/cai-janela $S 0 | tee -a "$L"
else
  FIM=$((SECONDS + S)); n=0; mortos=0; fotos=0
  while [ $SECONDS -lt $FIM ]; do
    while [ ${#F[@]} -lt 5 ]; do out/cai-janela 30 $n >/dev/null 2>&1 & disown $!; F+=($!); n=$((n + 1)); done
    sleep 0.$((RANDOM % 5 + 2)); kill -9 "${F[0]}" 2>/dev/null; F=("${F[@]:1}"); mortos=$((mortos + 1))
    [ $((mortos % 4)) = 0 ] && { screencapture -x -t jpg "$T/f.jpg" 2>/dev/null && fotos=$((fotos + 1)); rm -f "$T/f.jpg"; }
    [ "$(pgrep -x WindowServer)" = "$W" ] || break
  done
  diz "   apps mortos no meio do quadro: $mortos, capturas de tela: $fotos"
fi
fecha; sleep 2; W2=$(pgrep -x WindowServer); D=$(($(conta) - G))
Q=$(log show --start "$I" --style compact --predicate "process == \"kernel\" AND (eventMessage CONTAINS \"userptr hold\" OR eventMessage CONTAINS \"errno 14\") AND eventMessage CONTAINS \"pid $W\"" 2>/dev/null | grep -c "pid $W\b")
diz "   WindowServer $W -> $W2, memoria sumida na parte 2: $D, linhas do kernel sobre ele: $Q, envios perdidos: $FALHA -> $(sysctl -n debug.xeaccel_iop_fail 2>/dev/null)"
if [ "$W" != "$W2" ]; then diz "RESULTADO: o WindowServer CAIU."
elif [ "$Q" -gt 0 ]; then diz "RESULTADO: o WindowServer passou pelo defeito e NAO caiu. O conserto segurou a tela."
elif [ "$D" -gt 0 ]; then diz "RESULTADO: a memoria sumiu $D vezes na parte 2, em outro processo; o WindowServer nao caiu."
else diz "RESULTADO: nao caiu, e o defeito nao apareceu no WindowServer desta vez."; fi
