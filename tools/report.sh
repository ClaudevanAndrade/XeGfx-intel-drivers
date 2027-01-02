#!/bin/bash
# bash tools/report.sh > report.txt: data for a test report. No sudo, changes nothing.
# Only named fields are printed, and the result is filtered for UUIDs, MAC addresses, the user and the host name.
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
s() { sysctl -n "$1" 2>/dev/null; }
# As in the app: a name goes out as a whole word only, in any case, and not at all when it has less than 3 letters (a Mac called "Mac" is not MacBookPro16,1).
# Twice, because two names in a row share the character between them.
name() { [ ${#1} -gt 2 ] || return 0; local n; n=$(printf %s "$1" | sed 's/[^A-Za-z0-9-]/./g'); n="s/(^|[^A-Za-z0-9])$n([^A-Za-z0-9]|\$)/\\1<$2>\\2/gI"; echo "$n;$n"; }
G=$(ioreg -r -k NVRMGC6Status -d1 -w0 2>/dev/null | sed -n 's/.*"NVRMGC6Status" = {\(.*\)}.*/\1/p' | head -1)   # first of all: system_profiler below can wake the NVIDIA GPU
{
echo "model    $(s hw.model) | $(s machdep.cpu.brand_string)"
echo "macOS    $(sw_vers -productVersion) ($(sw_vers -buildVersion))"
echo "GPUs"; ioreg -r -c IOPCIDevice -d1 -w0 2>/dev/null | awk '/<class IOPCIDevice/{v=d=c=""} /"vendor-id" =/{v=$NF} /"device-id" =/{d=$NF} /"class-code" =/{c=$NF}
  /^[ |]*}$/{ if (c ~ /^<0000(03|38)/ || c ~ /^<00[0-9a-f][0-9a-f]03/) print "  vendor " v " device " d " class " c }' | sort -u
echo "screens"; system_profiler SPDisplaysDataType 2>/dev/null | grep -E '^ +(Resolution|UI Looks like|Connection Type|Metal Support|Metal|Chipset Model|Device ID):' | sed 's/^ */  /'
echo "panel"; ioreg -lw0 -r -c XeGfxIntelFramebuffer -d1 2>/dev/null | grep -oE '"XeFB[A-Za-z]+" = "[^"]*"' | sed 's/^/  /'
ioreg -rc AppleIntelPanelA -d1 2>/dev/null | grep -q AppleIntelPanelA && echo "  PNLF backlight device: yes" || echo "  PNLF backlight device: no"
echo "boot args (xegfx only): $(s kern.bootargs | tr ' ' '\n' | grep -E '^-?xe(gfx|intelfb)' | tr '\n' ' ')"
# macOS reads -name as a switch and name=value as a value: a dash too many or too few, and nobody sees the argument
dashes() { tr ' ' '\n' | sed -nE -e 's/^-((xegfx|xeintelfb|nvrm|nvreg|hc)[A-Za-z0-9_]*=.*)$/  -\1 is read by nobody: write \1/p' -e 's/^-(xefbsleep)=.*$/  -\1= is read by nobody: write -\1/p' \
  -e 's/^(xefbsleep|xegfx(off|no[a-z0-9]+|vm[a-z]+|airplay|chunk)|xeintelfb(off|nobl|nomodes)|hc(off|tput|lpe|schedoff|perfoff)|nvoff)$/  \1 is read by nobody: write -\1/p'; }
s kern.bootargs | dashes
nv() { nvram "$1" 2>/dev/null | awk -F'\t' '{print $2}'; }
L=$(ls -d /Library/XeGfx-G15/logs/*/guarda.log 2>/dev/null | tail -3 | tr '\n' ' ')
echo "start guard: xegfx-boot-starts $(nv xegfx-boot-starts), xeintelfb-starts $(nv xeintelfb-starts) | last word: $([ -z "$L" ] || grep -hE '[0-9] (NAO )?CONFIRMADO' $L 2>/dev/null | tail -1)"
echo "kexts"; kmutil showloaded 2>/dev/null | grep -oE '(org\.watchthelight|com\.nullmoth)\.[A-Za-z.]+ \([^)]*\)' | sed 's/^/  /'
# GC6 of a laptop's NVIDIA GPU: what NVRM says as it is, with its counters, the reason of a refusal and the power resource it found.
if ioreg -r -c IOPCIDevice -d1 -w0 2>/dev/null | grep '"vendor-id" = <de100000>' >/dev/null; then echo "GC6 of the NVIDIA GPU"
  echo "  status: ${G:-none}"
  has() { grep -q "$2" "$1" 2>/dev/null && echo yes || echo no; }
  echo "  NVRM with GC6: $(has /Library/Extensions/NVRM.kext/Contents/MacOS/NVRM NVRMGC6Status) | start guard: $(has /Library/XeGfx-G15/guarda.sh nvrm-gc6-starts) | nvrm-gc6-starts: $(nvram nvrm-gc6-starts 2>/dev/null | awk -F'\t' '{print $2}')"
  echo "  boot args: $(s kern.bootargs | tr ' ' '\n' | grep -E '^-?nv(rm|reg|rtd3|off|fbstandby)' | tr '\n' ' ')"
  P=$(ioreg -r -k NVRMGpuPowerProvider -d1 -w0 2>/dev/null | sed -n 's/^+-o .*<class \([A-Za-z0-9_]*\).*/\1/p' | tr '\n' ' '); [ -z "$P" ] || echo "  power switched by: $P"
  L=$(ls -d /Library/XeGfx-G15/logs/*/guarda.log 2>/dev/null | tail -3 | tr '\n' ' '); [ -z "$L" ] || grep -h '[0-9] GC6' $L 2>/dev/null | tail -5 | sed 's/^/  guard: /'
fi
echo "counters"; sysctl -a 2>/dev/null | grep -E '^debug\.(xegfx|nvaccel|nvrm)_' | grep -vE '^debug\.xegfx_log' | awk '{ print substr($0, 1, /^debug\.xegfx_(eb|pages):/ ? 2200 : 200) }' | sed 's/^/  /'
echo "log (last 150 lines)"; sysctl -b debug.xegfx_log 2>/dev/null | tr -d '\000' | tail -150 | sed 's/^/  /'
} | sed -E -e "$(name "$(id -un)" user)" -e "$(name "$(hostname -s)" host)" \
  -e 's/[0-9A-Fa-f]{8}-([0-9A-Fa-f]{4}-){3}[0-9A-Fa-f]{12}/<uuid>/g' -e 's/([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}/<mac>/g' -e 's#/Users/[^/ ]+#/Users/<user>#g'
