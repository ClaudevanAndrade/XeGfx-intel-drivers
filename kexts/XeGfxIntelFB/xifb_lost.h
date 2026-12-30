// What a system sleep that cuts the power (ACPI S3) takes from the built-in panel's side of the display, besides the pipe:
// the set-up of port A's combo PHY, the panel power sequencer's delays and the period of the backlight's PWM. Seen on a
// display 13 laptop (issue 15): all of them came back zero and the screen stayed dark, with the link trained. Everything here
// is saved on the way down, compared on the way up and written only where it differs.
// A sleep that keeps the power (S0 idle, Deep Idle) must get no write at all, also when it goes through DC9. On a Raptor Lake-S
// eight such sleeps, with 19 exits from DC9 in them, kept COMP_INIT, the delays and the period. DC9 may still take the PHY on
// another machine, and there the way up works today without this. So the PHY goes back only after a power cut, and a power cut
// is one the south display saw too: the sequencer's delays are gone.
// A register that reads as all ones is a device that does not answer: it is neither saved nor taken for a loss.
// The values are the ones the firmware left, not i915's own: on a Raptor Lake-S TX_DW8 differs from what i915 would choose, and
// works. Registers, fields and order are i915's, named at each step.
// H gives rd(reg) and wr(reg, value), so tools/tests/test_xifb_lost.sh can run this against a model.
#ifndef XIFB_LOST_H
#define XIFB_LOST_H
#include <stdint.h>
#define XIFB_LOST_N(a) (sizeof(a) / sizeof((a)[0]))

// Panel power sequencer 0 (PP_CONTROL 0xc7204, PP_ON_DELAYS 0xc7208, PP_OFF_DELAYS 0xc720c) and the PWM's FREQ, which is its period.
// None of the four is zero on a machine that uses it, so a zero never replaces a value already held.
static constexpr uint32_t kXifbPpCycle = 0x1f0;                      // PP_CONTROL 8:4, the power cycle delay
struct XifbPwrSeq { uint32_t on, off, cycle, period; };
#define XIFB_LOST_PPS 7u                                             // xifbPpsRestore(): 1 on delays, 2 off delays, 4 cycle delay
#define XIFB_LOST_PWM 8u

template <class H> static void xifbSeqSave(H &h, XifbPwrSeq &s, uint32_t pwm) {
    const uint32_t on = h.rd(0xc7208), off = h.rd(0xc720c), c = h.rd(0xc7204), period = pwm ? h.rd(pwm + 4) : 0;
    if (on == ~0u || off == ~0u || c == ~0u || period == ~0u) return;
    if (on) s.on = on;
    if (off) s.off = off;
    if (c & kXifbPpCycle) s.cycle = c & kXifbPpCycle;
    if (period) s.period = period;
}
// Reads only: did the power go away? To be asked before xifbPpsRestore(), which takes the sign of it away
template <class H> static bool xifbPowerCut(H &h, const XifbPwrSeq &s) {
    const uint32_t c = h.rd(0xc7204);
    return c != ~0u && ((s.on && h.rd(0xc7208) != s.on) || (s.off && h.rd(0xc720c) != s.off) || (s.cycle && (c & kXifbPpCycle) != s.cycle));
}

// i915 icl_combo_phys_init(), for PHY A. The lane registers are read from lane 0 and written to all lanes at once.
static constexpr struct { uint32_t from, to, mask; } kXifbPhy[] = {
    { 0x064c00, 0x064c00, 1u << 23 },                                // PHY_MISC: compensation powered down
    { 0x1628a0, 0x1626a0, 7u << 29 },                                // TX_DW8: ODCC clock select and divider
    { 0x162804, 0x162604, 3u << 20 },                                // PCS_DW1: DCC mode
    { 0x162104, 0x162104, 0x00ff00ffu },                             // COMP_DW1, 9, 10: process monitor references
    { 0x162124, 0x162124, ~0u }, { 0x162128, 0x162128, ~0u },
    { 0x162120, 0x162120, 1u << 24 },                                // COMP_DW8: IREFGEN, PHY A feeds the others
    { 0x162100, 0x162100, 1u << 31 },                                // COMP_DW0: COMP_INIT, after all of the above
    { 0x162014, 0x162014, 1u << 4 },                                 // CL_DW5: power down enable
};
static constexpr uint32_t kXifbPhyInit = 0x162100, kXifbPhyMisc = 0x64c00;
struct XifbPhy { uint32_t v[XIFB_LOST_N(kXifbPhy)]; bool held; };

template <class H> static void xifbPhySave(H &h, XifbPhy &p) {
    // icl_combo_phy_enabled(); a PHY that is not set up keeps what an earlier sleep saved
    const uint32_t c = h.rd(kXifbPhyInit), m = h.rd(kXifbPhyMisc);
    if (c == ~0u || !(c & (1u << 31)) || (m & (1u << 23))) return;
    for (unsigned i = 0; i < XIFB_LOST_N(kXifbPhy); i++) p.v[i] = h.rd(kXifbPhy[i].from) & kXifbPhy[i].mask;
    p.held = true;
}
// bit i: entry i is not as it was saved
template <class H> static uint32_t xifbPhyLost(H &h, const XifbPhy &p) {
    uint32_t m = 0;
    if (p.held) for (unsigned i = 0; i < XIFB_LOST_N(kXifbPhy); i++) if ((h.rd(kXifbPhy[i].from) & kXifbPhy[i].mask) != p.v[i]) m |= 1u << i;
    return m;
}
template <class H> static bool xifbPhyGone(H &h, const XifbPhy &p) { return p.held && !(h.rd(kXifbPhyInit) & (1u << 31)); }
// Only after a power cut, and only where COMP_INIT itself is gone. Before power well 1, as icl_display_core_init() does, or at least
// before the port's PLL and lanes are used. Gives what was lost.
template <class H> static uint32_t xifbPhyRestore(H &h, const XifbPhy &p, const XifbPwrSeq &s) {
    if (!xifbPowerCut(h, s)) return 0;
    if (!xifbPhyGone(h, p)) return 0;
    const uint32_t lost = xifbPhyLost(h, p);
    for (unsigned i = 0; i < XIFB_LOST_N(kXifbPhy); i++)
        if (lost & (1u << i)) h.wr(kXifbPhy[i].to, (h.rd(kXifbPhy[i].from) & ~kXifbPhy[i].mask) | p.v[i]);
    return lost;
}

// i915 pps_init_registers(), from intel_pps_encoder_reset() on resume: before the panel's power goes on
template <class H> static uint32_t xifbPpsRestore(H &h, const XifbPwrSeq &s) {
    uint32_t lost = 0;
    if (!xifbPowerCut(h, s)) return 0;
    if (s.on && h.rd(0xc7208) != s.on) { h.wr(0xc7208, s.on); lost |= 1; }
    if (s.off && h.rd(0xc720c) != s.off) { h.wr(0xc720c, s.off); lost |= 2; }
    const uint32_t c = h.rd(0xc7204);
    if (s.cycle && (c & kXifbPpCycle) != s.cycle) { h.wr(0xc7204, (c & ~kXifbPpCycle) | s.cycle); lost |= 4; }
    return lost;
}
// i915 cnp_enable_backlight(): a running PWM is stopped, then the period; the caller goes on with the duty and the enable
template <class H> static uint32_t xifbPwmRestore(H &h, const XifbPwrSeq &s, uint32_t pwm) {
    const uint32_t now = h.rd(pwm + 4);
    if (!s.period || now == s.period || now == ~0u) return 0;
    const uint32_t c = h.rd(pwm);
    if (c & (1u << 31)) h.wr(pwm, c & ~(1u << 31));
    h.wr(pwm + 4, s.period);
    if (c & (1u << 31)) h.wr(pwm, c);
    return XIFB_LOST_PWM;
}

// The pipe's scaler, on in a desktop larger than the panel. It is not on the panel's side: DC9 takes it with power well 1, so
// it is lost in a sleep that keeps the power too (display 13 has it in xifb_dc13.h). Without it the pipe sends a picture larger
// than the panel's timing, and the picture shakes. Before the transcoder runs, as i915 skl_pfit_enable(); the size, last, arms it.
static constexpr uint32_t kXifbScaler[] = { 0x68180, 0x68188, 0x68194, 0x68170, 0x68174 };   // control, phases, position, size
struct XifbScaler { uint32_t v[XIFB_LOST_N(kXifbScaler)]; };
template <class H> static void xifbScalerSave(H &h, XifbScaler &p) {
    for (unsigned i = 0; i < XIFB_LOST_N(kXifbScaler); i++) p.v[i] = h.rd(kXifbScaler[i]);
    if (p.v[0] == ~0u) p = {};
}
// bit i: register i was not as saved. A scaler that was off is left alone
template <class H> static uint32_t xifbScalerRestore(H &h, const XifbScaler &p) {
    uint32_t lost = 0;
    if (!(p.v[0] >> 31) || h.rd(kXifbScaler[0]) == ~0u) return 0;
    for (unsigned i = 0; i < XIFB_LOST_N(kXifbScaler); i++) if (h.rd(kXifbScaler[i]) != p.v[i]) lost |= 1u << i;
    if (lost) for (unsigned i = 0; i < XIFB_LOST_N(kXifbScaler); i++) h.wr(kXifbScaler[i], p.v[i]);
    return lost;
}

// Two more of display 12's pipe that DC9 takes with power well 1, and i915 sets at every start of the pipe: its credits on the memory
// bus (MBUS_DBOX_CTL, intel_mbus_dbox_update(), before the planes) and the time of a line (WM_LINETIME, hsw_set_linetime_wm(), before
// the transcoder). A Raptor Lake-S came back with half the credits (b1038c02 to b1034602) and no line time (3b to 0). Display 13 has
// both in xifb_dc13.h. A value that was zero or all ones is not one to give back.
static constexpr uint32_t kXifbPipe12[] = { 0x7003c, 0x45270 };
struct XifbPipe12 { uint32_t v[XIFB_LOST_N(kXifbPipe12)]; };
template <class H> static void xifbPipe12Save(H &h, XifbPipe12 &p) {
    for (unsigned i = 0; i < XIFB_LOST_N(kXifbPipe12); i++) { p.v[i] = h.rd(kXifbPipe12[i]); if (p.v[i] == ~0u) p.v[i] = 0; }
}
// bit i: register i was not as saved
template <class H> static uint32_t xifbPipe12Restore(H &h, const XifbPipe12 &p) {
    uint32_t lost = 0;
    for (unsigned i = 0; i < XIFB_LOST_N(kXifbPipe12); i++) {
        const uint32_t now = h.rd(kXifbPipe12[i]);
        if (!p.v[i] || now == p.v[i] || now == ~0u) continue;
        h.wr(kXifbPipe12[i], p.v[i]); lost |= 1u << i;
    }
    return lost;
}

// The panel's own brightness settings, which it forgets with its power (not a register of ours: DPCD, over the display cable): bits
// and frequency of its dimming, who sets the level (0x721: 0 the PWM signal, 1 a fixed level, 2 the AUX channel, 3 both), the level,
// the enable. A firmware that changes who sets it does so once, at the start of the machine; a panel that starts up otherwise then
// ignores the PWM from the first time it is turned off (a Tiger Lake laptop stuck at full brightness, issue 43). i915 writes them
// at every enable, for a panel whose brightness it drives this way (drm_edp_backlight_enable()).
// What the firmware left is read once, before the panel is first turned off. A gives get(address, byte) and put(address, byte).
static constexpr uint32_t kXifbPnlBl[] = { 0x724, 0x728, 0x721, 0x722, 0x723, 0x720 };
struct XifbPnlBl { uint8_t v[XIFB_LOST_N(kXifbPnlBl)], now[XIFB_LOST_N(kXifbPnlBl)]; uint32_t valid; };   // valid: one bit each
template <class A> static void xifbPnlBlSave(A &a, XifbPnlBl &p) {
    for (unsigned i = 0; i < XIFB_LOST_N(kXifbPnlBl); i++) if (!(p.valid & (1u << i)) && a.get(kXifbPnlBl[i], &p.v[i])) p.valid |= 1u << i;
}
// bit i: setting i was not as the firmware left it (now[] is what was there). With the panel powered, before the backlight goes on
template <class A> static uint32_t xifbPnlBlRestore(A &a, XifbPnlBl &p) {
    uint32_t lost = 0;
    for (unsigned i = 0; i < XIFB_LOST_N(kXifbPnlBl); i++) {
        p.now[i] = p.v[i];
        if ((p.valid & (1u << i)) && a.get(kXifbPnlBl[i], &p.now[i]) && p.now[i] != p.v[i]) { a.put(kXifbPnlBl[i], p.v[i]); lost |= 1u << i; }
    }
    return lost;
}
#endif
