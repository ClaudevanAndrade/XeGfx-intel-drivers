#!/bin/bash
# The whole of XeGfxIntelFB, run as an ordinary program on six simulated laptops (display 12 and 13, with their own registers and
# panels), through what macOS does with it: start, cursor and flips, every mode, brightness, the panel off and on, display sleep, a
# sleep that keeps the power, a dark wake, S3 with the power cut. After each step there must be a picture on the panel, nothing the
# hardware forbids, and the settings as before. Then bugs we had are put back one by one, and each must be noticed.
#   tools/tests/test_xifb_sim.sh            all of it
#   tools/tests/test_xifb_sim.sh <machine> <scenario> [-v] [boot-arg=value ...]     one run, to look into (KEXT=<folder>: another version of the kext)
cd "$(dirname "$0")/../.." || exit 1
K=${KEXT:-kexts/XeGfxIntelFB}; S=tools/tests/host/fbsim; T=$(mktemp -d "${TMPDIR:-/tmp}/xifbsim.XXXXXX") || exit 1; trap 'rm -rf "$T"' EXIT
# macOS's kernel headers, empty: kernel.h has what the kext uses of them
for h in IOKit/{IOBufferMemoryDescriptor,IODeviceTreeSupport,IOLib,IOLocks,IORegistryEntry,IOService}.h IOKit/acpi/IOACPIPlatformDevice.h IOKit/ndrvsupport/IONDRVFramebuffer.h IOKit/pci/IOPCIDevice.h \
         kern/{clock,thread_call}.h libkern/c++/{OSData,OSString}.h libkern/libkern.h mach/kmod.h pexpert/pexpert.h; do
    mkdir -p "$T/inc/$(dirname "$h")"; echo '#pragma once' > "$T/inc/$h"
done
# the four functions through which the kext reaches the registers; nothing else is changed
cat > "$T/regs.sed" <<'S'
s/^(static uint32_t xr\(uint32_t o\)) \{ .*\}$/\1 { return hwRead(o); }/
s/^(static void xw\(uint32_t o, uint32_t v\)) \{ .*\}$/\1 { hwWrite(o, v); }/
s/^(    uint32_t rd\(uint32_t o\)) \{ .*\}$/\1 { return hwRead(o); }/
s/^(    void wr\(uint32_t o, uint32_t v\)) \{ .*\}$/\1 { hwWrite(o, v); }/
S
build() {                                                              # build <folder> <sed or nothing> <flags>
    mkdir -p "$1"; cp "$K"/*.h "$1/"; sed -E -f "$T/regs.sed" "$K/intelfb.cpp" > "$1/intelfb.sim.cpp"
    [ "$(diff "$K/intelfb.cpp" "$1/intelfb.sim.cpp" | grep -c '^>')" = 4 ] || { echo "the register functions of intelfb.cpp are not where they were"; return 1; }
    if [ -n "$2" ]; then
        cat "$1"/intelfb.sim.cpp "$1"/*.h > "$1/was"
        for f in "$1"/intelfb.sim.cpp "$1"/*.h; do sed -E "$2" "$f" > "$1/x" && mv "$1/x" "$f"; done
        cat "$1"/intelfb.sim.cpp "$1"/*.h | cmp -s - "$1/was" && { echo "the mistake changes nothing"; return 1; }
    fi
    /usr/bin/clang++ -std=c++17 -O1 -g $3 -w -DMODULE_VERSION='"sim"' -I "$1" -I "$T/inc" -I "$S" -I "$K" -I "$K/dmc" -o "$1/sim" "$S/sim.cpp" > "$1/log" 2>&1 ||
        { echo "does not build: $(grep -m1 error "$1/log")"; return 1; }
}
run() { perl -e 'alarm 90; exec @ARGV or die' "$@"; }
build "$T/main" "" "-fsanitize=address,undefined -fno-sanitize-recover=undefined" || exit 1
if [ $# -gt 0 ]; then run "$T/main/sim" "$@"; exit; fi

P=xeintelfbpower; ALL=$P=0x38000; bad=0; N=0
one() { local o="$T/o.$N"; run "$T/main/sim" "$@" > "$o" 2>&1 || echo "$*" > "$o.bad"; }
for m in g15 xps9320 lat7430 legion46a6 aspire46a6 lat3450; do
    for c in start modes light panel sleep; do one $m $c & N=$((N + 1)); done; wait
    for v in 0x8000 0x18000 0x38000; do for c in sleep light; do one $m $c $P=$v & N=$((N + 1)); done; done; wait
    one $m start +nolatency=1 & N=$((N + 1)); one $m s3 $ALL & N=$((N + 1)); one $m modes $ALL +modesleep=3 & N=$((N + 1)); one $m modes $ALL +modesleep=2 & N=$((N + 1)); one $m modes $P=0x8000 +modesleep=1 & N=$((N + 1)); wait
done
# this project's own laptop, as it runs: self refresh, DC6, DC9, 4K scaled down
G=$P=0x3d019
for c in sleep light s3 panel "modes xeintelfbhidpi=1" "modes xeintelfbhidpi=1 +modesleep=2" "modes +modesleep=1" "sleep -xefbsleep xeintelfbhidpi=1"; do one g15 $c $G & N=$((N + 1)); done; wait
# a panel that forgets who sets its brightness (issue 43), given it back, and the same one driven over AUX from the start
for m in g15 xps9320 legion46a6; do for a in "" xeintelfbaux=9; do for c in "sleep $ALL" "light $P=0x8000" "s3 $ALL" panel; do one $m $c +forgets=1 $a & N=$((N + 1)); done; done; wait; done
for b in "$T"/o.*.bad; do [ -e "$b" ] || continue; bad=$((bad + 1)); echo "FAIL $(cat "$b")"; head -4 "${b%.bad}"; done
echo "$((N - bad)) of $N runs without a fault"
# a panel that does not get symbol lock (issue 46): dark, and the log says what the panel, the port and the PHY show
run "$T/main/sim" legion46a6 panel +nolock=1 -v > "$T/why" 2>&1
if grep -q 'training FAILED (cr 0 eq 6, lanes 33 33' "$T/why" && grep -q 'why: panel now 100=14 101=84 102=2[23]' "$T/why" && grep -q 'why: now (with the picture).* 60540=' "$T/why" &&
   grep -q 'why: lanes 33 33 align 80, 20 ms later 33 33 align 80' "$T/why" && ! grep -qiE 'sanitizer|runtime error' "$T/why"; then echo "ok   a link that does not train is explained in the log"
else echo "FAIL a link that does not train is not explained"; grep -E 'why|training|error' "$T/why" | head -5; bad=$((bad + 1)); fi

plant() {                                                              # plant <name> <sed> <machine> <scenario> [args]: must be noticed
    local n=$1 e=$2 d="$T/p.$1" w; shift 2
    w=$(build "$d" "$e" "") || { echo "FAIL $n: $w"; touch "$d.bad"; return; }
    run "$d/sim" "$@" > "$d/out" 2>&1; [ $? = 1 ] && echo "ok   caught: $n:$(head -1 "$d/out" | cut -c1-120)" || { echo "FAIL not caught: $n"; touch "$d.bad"; }
}
plant cmtg-left-on 's/if \(const uint32_t c2 = xifbCmtgLeave\(io\)\)/if (const uint32_t c2 = 0)/' xps9320 s3 $ALL &                         # issue 39
plant coding-read-back 's/b = 1; xifbDpcd\(0x108/b = fPnlDpcd[3]; xifbDpcd(0x108/' legion46a6 panel &                                    # 46
plant level-asleep 's/blLevel\(fBlDark \? fBlSaved\[2\] : fPanelOff \? fPnl\.blduty : blNow\(\)\)/blLevel(blNow())/' xps9320 light $P=0x8000 &   # 41
plant tiles-on-13 's/return isDisplay12\(\) && !isMtl\(\);/return true;/' xps9320 start &
plant dark-wake 's/if \(!d\.owed\) for/for/' xps9320 sleep $ALL &                                                                         # 17
plant nothing-given-back 's/gRestore = 47/gRestore = 0/' xps9320 s3 $ALL & wait                                                         # 15
plant scaler 's/xifbScalerRestore\(lost, s\.sc\)/0u/' g15 modes +modesleep=2 $ALL &                                                       # 6
plant bus-credits 's/gRestore & 8 \?/false ?/' g15 sleep $ALL &
plant power-cycle-delay 's/if \(off < 500\) IOSleep\(500 - off\);//' xps9320 sleep $P=0x8000 &
plant aux-in-dc6 's/if \(fPower & XIFB_PW_DC\) dcSet\(0\); +\/\/ out of DC5.*$//' g15 sleep $G &
plant pll-choice 's/if \(\(rd\(0x164280\) & 3u\) != s\.dpll\).*$//' lat7430 s3 $ALL &
plant cursor 's/const bool cur = \(gRestore/const bool cur = cut \&\& (gRestore/' legion46a6 sleep $ALL & wait
plant cursor-short 's/xifbWmReg\(s\) : /0x80018010u : /' aspire46a6 start &                                                                  # 50
plant cursor-share 's/^( +)curShare\(\);$/\1;/' legion46a6 start +nolatency=1 &                                                                         # 50
plant own-recovery 's/recoveryOff\("from the start"\);//' aspire46a6 start &                                                             # 50
plant own-recovery-s3 's/recoveryOff\("(before|again)[^"]*"\);//; s/0x7002c, 0x70028, 0x70038, 0x7003c, +\/\//0x7002c, 0x70028, 0x7003c, \/\//' aspire46a6 s3 $ALL & wait
plant wells-at-once 's/for \(unsigned i = 4; i > 0; i--\) \{/for (unsigned i = 0; i > 0; i--) {/' g15 sleep $ALL &
plant no-training 's/const bool trained = linkTrain\(\);/const bool trained = true;/' g15 panel &
plant panel-forgets 's/gRestore = 47/gRestore = 15/' g15 sleep $P=0x8000 +forgets=1 &                                                        # 43
plant pwm-period 's/xifbPwmRestore\(lost, fSeqKept, fBlCtl\)/0u/' xps9320 s3 $ALL &
plant no-backlight 's/wr\(0xc7204, rd\(0xc7204\) \| 4u\);$/;/' xps9320 sleep $P=0x8000 & wait
ls "$T"/p.*.bad > /dev/null 2>&1 && bad=$((bad + 1))
[ $bad = 0 ] && echo "all ok" || { echo FAILED; exit 1; }
