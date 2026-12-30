// xifb_lost.h against a model of the registers it names: port A's PHY (lane registers readable by lane, written as a group), the
// panel power sequencer and the backlight's PWM. The values are what two machines showed: a Raptor Lake-S (awake) and the
// display 13 laptop of issue 15 (before and after a sleep with the power cut).
#include "xifb_lost.h"
#include <cstdio>
#include <cstring>
#include <map>
#include <set>
#include <utility>
#include <vector>
struct Regs {
    std::map<uint32_t, uint32_t> r; std::vector<std::pair<uint32_t, uint32_t>> log; std::set<uint32_t> stuck; int bad = 0;
    uint32_t rd(uint32_t a) {
        if (a == 0x1626a0 || a == 0x162604) { bad++; printf("   read of the group register %x\n", a); return 0; }
        return r[a];
    }
    void wr(uint32_t a, uint32_t v) {
        log.push_back({ a, v });
        if (a == 0x1628a0 || a == 0x162804) { bad++; printf("   one lane written alone: %x\n", a); }
        if (a == 0x1626a0) a = 0x1628a0;                             // all lanes
        if (a == 0x162604) a = 0x162804;
        if (a == 0xc8254 && (r[0xc8250] >> 31)) { bad++; printf("   period changed while the PWM runs\n"); }
        if (a == 0x162100 && (v >> 31) && !(r[a] >> 31))             // COMP_INIT starts the compensation: what it uses must be there
            if (r[0x162124] != want[0x162124] || r[0x162128] != want[0x162128] || !(r[0x162120] & (1u << 24)) || (r[0x64c00] & (1u << 23))) { bad++; printf("   COMP_INIT before its references\n"); }
        if (!stuck.count(a)) r[a] = v;
    }
    std::map<uint32_t, uint32_t> want;
    int at(uint32_t a) const { for (size_t i = 0; i < log.size(); i++) if (log[i].first == a) return (int)i; return -1; }
    void cut() {                                                     // the power gone: issue 15's second dump
        for (uint32_t a : { 0x162104, 0x162120, 0x162124, 0x162128, 0x162014, 0x162804, 0x1628a0 }) r[a] = 0;
        r[0x162100] = 0x00005f28; r[0xc7204] = 0; r[0xc7208] = r[0xc720c] = 0; r[0xc8250] = r[0xc8254] = r[0xc8258] = 0;
    }
};
static Regs machine() {
    Regs g;
    g.r = { { 0x64c00, 0x23000000 }, { 0x162014, 0x1204045b }, { 0x162100, 0x80005f29 }, { 0x162104, 0 }, { 0x162120, 0x010d0280 }, { 0x162124, 0x62ab67bb },
            { 0x162128, 0x51914f96 }, { 0x162804, 0x1c000004 }, { 0x1628a0, 0x90033bfc }, { 0xc7204, 0x67 }, { 0xc7208, 0x00010001 }, { 0xc720c, 0x01f40001 },
            { 0xc8250, 0x80000000 }, { 0xc8254, 0x00017700 }, { 0xc8258, 0xe686 } };
    g.want = g.r; return g;
}
static int bad; static bool ok(bool c, const char *w) { printf("%s %s\n", c ? "ok  " : "FAIL", w); if (!c) bad++; return c; }
static bool phySame(Regs &g) { bool s = true; for (auto &e : kXifbPhy) if ((g.r[e.from] ^ g.want[e.from]) & e.mask) { s = false; printf("   %x: %08x, was %08x\n", e.from, g.r[e.from], g.want[e.from]); } return s; }
int main() {
    const uint32_t pwm = 0xc8250;
    { Regs g = machine(); XifbPhy p = {}; XifbPwrSeq s = {}; xifbPhySave(g, p); xifbSeqSave(g, s, pwm);
      ok(p.held && g.log.empty(), "saving writes nothing");
      const auto was = g.r;
      ok(!xifbPhyRestore(g, p, s) && !xifbPpsRestore(g, s) && !xifbPwmRestore(g, s, pwm) && g.log.empty() && g.r == was, "a sleep that keeps the power: not one write"); }
    // Deep Idle on the Raptor Lake-S, eight sleeps with DC9 in its log: only COMP_DW0's low bits move (5f23, 5f24). The duty is 0 both times
    // and the pipe's registers, cursor too, may be gone; none of that is a power cut. The last rounds change what was not in that log
    for (int k = 0; k < 5; k++) {
        Regs g = machine(); g.r[0x162100] = 0x80005f24; g.r[0xc720c] = 0x09c40001; g.r[0xc8258] = 0; g.r[0x70080] = 0x23;
        XifbPhy p = {}; XifbPwrSeq s = {}; xifbPhySave(g, p); xifbSeqSave(g, s, pwm);
        g.r[0x162100] = 0x80005f23; g.r[0x70080] = 0;
        if (k == 1) g.r[0x1628a0] ^= 3u << 29;
        if (k == 2) g.r[0x162124] = g.r[0x162128] = 0;
        if (k == 3) { g.r[0x162014] = 0; g.r[0x162120] = 0; g.r[0x162804] ^= 1u << 20; }
        if (k == 4) for (auto &e : kXifbPhy) if (e.from != kXifbPhyMisc) g.r[e.from] &= ~e.mask;
        const auto was = g.r; static const char *w[5] = { "Deep Idle: no power cut, not one write", "  nor if the lanes' clock select moved", "  nor if the references did", "  nor any other field but COMP_INIT", "  nor if DC9 took the whole PHY: left as it is, as before" };
        const bool none = !xifbPowerCut(g, s) && !xifbPhyRestore(g, p, s) && !xifbPpsRestore(g, s) && !xifbPwmRestore(g, s, pwm);
        ok(none && g.log.empty() && g.r == was && xifbPhyGone(g, p) == (k == 4), w[k]);
    }
    { Regs g = machine(); XifbPhy p = {}; XifbPwrSeq s = {}; xifbPhySave(g, p); xifbSeqSave(g, s, pwm); bool all = !xifbPowerCut(g, s);
      for (uint32_t a : { 0xc7208u, 0xc720cu, 0xc7204u }) { Regs c = g; c.r[a] = 0; all &= xifbPowerCut(c, s) && c.log.empty(); }
      ok(all, "a power cut shows in any of the sequencer's three registers, and is only read"); }
    { Regs g = machine(); XifbPhy p = {}; XifbPwrSeq s = {}; xifbPhySave(g, p); xifbSeqSave(g, s, pwm); g.cut();
      ok(xifbPowerCut(g, s) && g.log.empty(), "issue 15's S3 is one");
      const uint32_t l = xifbPhyRestore(g, p, s);
      ok(l && !xifbPhyLost(g, p) && phySame(g), "power cut: the PHY's set-up is back");
      ok(g.at(0x162100) > g.at(0x162124) && g.at(0x162100) > g.at(0x162120) && g.at(0x162100) > g.at(0x1626a0) && g.at(0x162014) > g.at(0x162100), "in i915's order: references, COMP_INIT, power down enable");
      ok((g.r[0x162100] & ~(1u << 31)) == 0x5f28, "the other bits of COMP_DW0 as the hardware has them now"); g.log.clear();
      g.r[0xc7204] = 0; ok(xifbPpsRestore(g, s) == XIFB_LOST_PPS && g.r[0xc7208] == 0x00010001 && g.r[0xc720c] == 0x01f40001 && g.r[0xc7204] == 0x60, "power sequencer: delays back, the panel's power not touched");
      ok(xifbPwmRestore(g, s, pwm) == XIFB_LOST_PWM && g.r[0xc8254] == 96000 && !(g.r[0xc8250] >> 31), "backlight: the period back, the PWM still off");
      g.log.clear(); ok(!xifbPhyRestore(g, p, s) && !xifbPpsRestore(g, s) && !xifbPwmRestore(g, s, pwm) && g.log.empty(), "asked again: nothing more to do"); ok(!g.bad, "no bad access"); }
    { Regs g = machine(); XifbPwrSeq s = {}; xifbSeqSave(g, s, pwm); g.r[0xc8254] = 0;
      ok(xifbPwmRestore(g, s, pwm) && g.r[0xc8254] == 96000 && g.r[0xc8250] == 0x80000000 && !g.bad, "only the period lost, PWM running: stopped, changed, running again"); }
    { Regs g = machine(); XifbPwrSeq s = {}; xifbSeqSave(g, s, pwm); g.r[0xc7204] = 0x0f;
      ok(xifbPpsRestore(g, s) == 4 && g.r[0xc7204] == 0x6f, "only the cycle delay lost, panel on: its four switches stay"); }
    { Regs g = machine(); XifbPhy p = {}; XifbPwrSeq s = {}; xifbPhySave(g, p); xifbSeqSave(g, s, pwm); g.cut(); xifbPhySave(g, p); xifbSeqSave(g, s, pwm);
      xifbPhyRestore(g, p, s); xifbPpsRestore(g, s); xifbPwmRestore(g, s, pwm);
      ok(phySame(g) && g.r[0xc7208] == 0x00010001 && g.r[0xc720c] == 0x01f40001 && g.r[0xc8254] == 96000, "a second sleep before anything was given back: the first values are kept"); }
    // a bad read while saving never replaces what is held, and one on the way up is not a loss
    for (uint32_t v : { ~0u, 0u }) {
        Regs g = machine(); XifbPhy p = {}; XifbPwrSeq s = {}; xifbPhySave(g, p); xifbSeqSave(g, s, pwm); bool all = true;
        for (int k = 0; k < 8; k++) {
            static const uint32_t reg[6] = { 0x162100, 0x64c00, 0xc7204, 0xc7208, 0xc720c, 0xc8254 };
            Regs c = g; XifbPhy q = p; XifbPwrSeq t = s; for (auto &e : c.r) if (k == 6 || (k == 7 && e.first >> 12 == 0x162) || (k < 6 && e.first == reg[k])) e.second = v;
            if (k != 1 || v) xifbPhySave(c, q);       // PHY_MISC zero is a good value
            xifbSeqSave(c, t, pwm); all &= !memcmp(q.v, p.v, sizeof p.v) && !memcmp(&t, &s, sizeof s);
            if (v && k == 6) all &= !xifbPowerCut(c, s) && !xifbPhyRestore(c, p, s) && !xifbPpsRestore(c, s) && !xifbPwmRestore(c, s, pwm) && c.log.empty();
        }
        ok(all, v ? "all ones, one register or all of them: nothing saved, nothing written" : "zeros, one register or all of them: the good values are kept"); }
    { Regs g = machine(); XifbPwrSeq s = {}; xifbSeqSave(g, s, pwm); g.r[0x162100] = 0x5f28; XifbPhy p = {}; xifbPhySave(g, p); g.r[0x162124] = 0; g.r[0xc7208] = 0;
      ok(!p.held && !xifbPhyLost(g, p) && !xifbPhyRestore(g, p, s) && g.log.empty(), "a PHY the firmware never set up: left alone"); }
    { Regs g = machine(); g.r[0x64c00] |= 1u << 23; XifbPhy p = {}; xifbPhySave(g, p); ok(!p.held, "nor one with its compensation powered down"); }
    { Regs g = machine(); XifbPwrSeq s = {}; xifbSeqSave(g, s, 0); g.cut(); ok(!s.period && !xifbPwmRestore(g, s, pwm) && !g.r[0xc8254], "brightness over AUX: the PWM is never touched"); }
    { Regs g = machine(); XifbPhy p = {}; XifbPwrSeq s = {}; xifbPhySave(g, p); xifbSeqSave(g, s, pwm); g.cut(); g.stuck.insert(0x162014); xifbPhyRestore(g, p, s); ok(xifbPhyLost(g, p) == 1u << 8, "a register that does not take its value: still reported as lost"); }
    { Regs g = machine(); XifbPhy p = {}; XifbPwrSeq s = {}; xifbPhySave(g, p); xifbSeqSave(g, s, pwm); g.r[0xc7208] = 0; g.r[0x162124] ^= 1;
      ok(xifbPowerCut(g, s) && !xifbPhyRestore(g, p, s) && g.log.empty(), "power cut, but the firmware set the PHY up again its own way: left alone"); }
    { Regs g = machine(); XifbPhy p = {}; XifbPwrSeq s = {}; xifbPhySave(g, p); xifbSeqSave(g, s, pwm); g.r[0x162100] = 0x5f28; g.r[0x162124] = 0; g.r[0xc7208] = 0; ok(xifbPhyRestore(g, p, s) == (1u << 4 | 1u << 7) && g.log.size() == 2, "power cut, COMP_INIT and one reference lost: two writes"); }
    // the scaler of a 3840x2160 desktop on the G15's panel, and one that is off
    { Regs g = machine(); g.r[0x68180] = 0x80000000; g.r[0x68188] = 0x4000400; g.r[0x68194] = 0x4000400; g.r[0x68170] = 0; g.r[0x68174] = 0x07800438; const auto was = g.r;
      XifbScaler p = {}; xifbScalerSave(g, p); ok(g.log.empty() && !xifbScalerRestore(g, p) && g.log.empty(), "scaler kept by the sleep: not one write");
      for (uint32_t a : kXifbScaler) g.r[a] = 0;
      ok(xifbScalerRestore(g, p) == 0x17 && g.r == was, "scaler lost in DC9: all of it back");
      ok(!g.log.empty() && g.log.back().first == 0x68174 && g.log.front().first == 0x68180, "  the control first, and the size, which arms it, last");
      g.log.clear(); g.r[0x68174] = 0; ok(xifbScalerRestore(g, p) == 0x10 && g.r == was && g.log.back().first == 0x68174, "  only the size lost: back too");
      g.log.clear(); g.r[0x68180] = ~0u; ok(!xifbScalerRestore(g, p) && g.log.empty(), "  a device that does not answer: no write");
      XifbScaler q = p; xifbScalerSave(g, q); g.r[0x68180] = 0; g.log.clear(); ok(!q.v[0] && !xifbScalerRestore(g, q) && g.log.empty(), "  nor is that saved"); }
    { Regs g = machine(); g.r[0x7003c] = 0xb1038c02; g.r[0x45270] = 0x3b; const auto was = g.r; XifbPipe12 p = {}; xifbPipe12Save(g, p);
      ok(g.log.empty() && !xifbPipe12Restore(g, p) && g.log.empty(), "bus credits and line time kept by the sleep: not one write");
      g.r[0x7003c] = 0xb1034602; g.r[0x45270] = 0; ok(xifbPipe12Restore(g, p) == 3 && g.r == was && g.log.size() == 2, "  lost in DC9, as seen on 25/12: both back");
      g.log.clear(); g.r[0x45270] = 0; ok(xifbPipe12Restore(g, p) == 2 && g.r == was && g.log.size() == 1, "  only the line time lost: only that written");
      g.log.clear(); g.r[0x7003c] = ~0u; g.r[0x45270] = ~0u; ok(!xifbPipe12Restore(g, p) && g.log.empty(), "  a device that does not answer: no write");
      XifbPipe12 q = p; xifbPipe12Save(g, q); g.r[0x7003c] = 0xb1034602; g.r[0x45270] = 0; g.log.clear(); ok(!xifbPipe12Restore(g, q) && g.log.empty(), "  nor is that saved");
      g.r[0x45270] = 0; q = {}; xifbPipe12Save(g, q); g.r[0x45270] = 5; g.log.clear(); ok(!xifbPipe12Restore(g, q) && g.log.empty(), "  a zero before the sleep is not given back"); }
    { Regs g = machine(); XifbScaler p = {}; g.r[0x68174] = 0x07800438; xifbScalerSave(g, p); g.r[0x68174] = 0; ok(!xifbScalerRestore(g, p) && g.log.empty(), "scaler off, the panel's own size: left alone"); }
    // the panel's own brightness settings (issue 43): what the firmware left, forgotten with the power
    { struct Sink { std::map<uint32_t, uint8_t> d; bool deaf = false; int puts = 0; bool get(uint32_t a, uint8_t *v) { if (deaf) return false; *v = d[a]; return true; } void put(uint32_t a, uint8_t v) { d[a] = v; puts++; } } k;
      k.d = { { 0x720, 1 }, { 0x721, 0 }, { 0x722, 0 }, { 0x723, 0 }, { 0x724, 16 }, { 0x728, 0 } }; const auto was = k.d; XifbPnlBl p = {}; xifbPnlBlSave(k, p);
      ok(p.valid == 0x3f && !xifbPnlBlRestore(k, p) && !k.puts, "a panel that keeps its brightness settings: not one write");
      k.d[0x721] = 2; k.d[0x722] = k.d[0x723] = 0xff; ok(xifbPnlBlRestore(k, p) == 0x1c && k.d == was && k.puts == 3 && p.now[2] == 2, "  one that forgets them: those back, and only those");
      k.d[0x721] = 2; xifbPnlBlSave(k, p); ok(p.v[2] == 0 && xifbPnlBlRestore(k, p) == 4 && k.d == was, "  what the firmware left is read once, not again after a sleep");
      k.puts = 0; k.deaf = true; ok(!xifbPnlBlRestore(k, p) && !k.puts, "  a panel that does not answer: no write");
      XifbPnlBl q = {}; xifbPnlBlSave(k, q); k.deaf = false; ok(!q.valid && !xifbPnlBlRestore(k, q) && !k.puts, "  nor is that saved"); }
    puts(bad ? "xifb_lost: FAILED" : "xifb_lost: ok"); return bad != 0;
}
