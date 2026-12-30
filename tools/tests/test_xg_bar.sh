#!/bin/bash
# The GPU's BARs with VT-d on (issue 58): the address i915 maps is the BAR's own, never the one VT-d gives for DMA. Runs xg_pci_xnu_bar itself.
set -euo pipefail
R="$(cd "$(dirname "$0")/../.." && pwd)"; T=$(mktemp -d); trap 'rm -r "$T"' EXIT; S="$R/shim/src/xnu/xg_pci.cpp"
cat > "$T/h.h" <<'H'
#include <errno.h>
#include <stdio.h>
#include <stdint.h>
typedef uint8_t UInt8;
enum { kIOMemoryMapperNone = 0x800 };
/* as macOS does with a system mapper: no option means a DMA address, handed out one after the other from 4 GB up */
struct IODeviceMemory { uint64_t phys, dma, len; int asked;
  uint64_t getPhysicalSegment(uint64_t o, uint64_t *l, unsigned opt = 0) { if (l) *l = len - o; if (opt & kIOMemoryMapperNone) return phys + o; asked++; return dma + o; }
  uint64_t getPhysicalAddress() { return getPhysicalSegment(0, NULL); }
  uint64_t getLength() { return len; } };
struct Dev { IODeviceMemory b0, b2; IODeviceMemory *getDeviceMemoryWithRegister(UInt8 r) { return r == 0x10 ? &b0 : r == 0x18 ? &b2 : NULL; } };
struct xg_pci_xnu_t { Dev *pci; };
H
cat > "$T/m.cpp" <<'M'
#include "h.h"
#include "f.h"
int main() {
  /* the numbers of issue 58 */
  Dev d = { { 0x4010000000, 0x100000000, 0x1000000, 0 }, { 0x4000000000, 0x101000000, 0x10000000, 0 } }; xg_pci_xnu_t h = { &d }; unsigned long long b = 0, l = 0; int bad = 0;
#define T(c) do { if (!(c)) { printf("FAILED: %s\n", #c); bad = 1; } } while (0)
  T(xg_pci_xnu_bar(&h, 0x10, &b, &l) == 0 && b == 0x4010000000 && l == 0x1000000);
  T(xg_pci_xnu_bar(&h, 0x18, &b, &l) == 0 && b == 0x4000000000 && l == 0x10000000);
  T(xg_pci_xnu_bar(&h, 0x20, &b, &l) == ENOENT);
  T(d.b0.asked == 0 && d.b2.asked == 0);   /* asking is what makes macOS map the BAR for DMA */
  return bad; }
M
fn() { awk '/^xg_pci_xnu_bar\(/{p=1; print "extern \"C\" int"} p{print} p&&/^}/{exit}' "$1"; }
fn "$S" > "$T/f.h"; grep -q getDeviceMemoryWithRegister "$T/f.h" || { echo "xg_pci_xnu_bar was not found"; exit 1; }
c++ -std=gnu++17 -Wall -Wextra -Werror -fsanitize=address,undefined "$T/m.cpp" -o "$T/o"; "$T/o"
sed -E 's/getPhysicalSegment\(0, NULL, kIOMemoryMapperNone\)/getPhysicalAddress()/' "$S" > "$T/old.cpp"; cmp -s "$S" "$T/old.cpp" && { echo "the mistake did not go in"; exit 1; }
fn "$T/old.cpp" > "$T/f.h"; c++ -std=gnu++17 -w "$T/m.cpp" -o "$T/old"; if "$T/old" > /dev/null; then echo "NOT CAUGHT: the DMA address"; exit 1; fi
# nobody else in what we ship asks for the DMA address of a device's memory
asks() { grep -rn --include='*.cpp' --include='*.h' -e '->getPhysicalAddress()' "$@"; }
asks "$T/old.cpp" > /dev/null || { echo "the search finds nothing"; exit 1; }
if asks "$R/shim/src" "$R/kexts/XeGfxIntelFB" "$R/kexts/XeGfxAccel" "$R/kexts/XeGfxAGDC"; then echo "a DMA address is taken for a physical one"; exit 1; fi
echo "ok: the BARs' own addresses with VT-d on; the old code gives the DMA ones and is caught"
