// SPDX-License-Identifier: MIT
// What the port, its PHY and the panel say when the link does not train on the way back (issue 46: every lane with its clock and
// equalisation, none with symbol lock, on a panel that works until the first time it is turned off). The same registers are kept
// on the way down, with the picture on, so that the log can name the ones that differ. Reads only: nothing here changes the link.
// Each line starts with "why", for grep, and stays under what one kernel message holds.
#pragma once
#include <stdint.h>
// the port's power, its PLL, its clock, the panel's power, the common lane and the compensation; then, for each lane, PCS_DW1,
// TX_DW2, 4, 5, 6, 7 and 8 (i915 intel_combo_phy_regs.h)
static constexpr uint32_t kXifbWhy[] = {
    0x45404, 0x45444, 0x45454, 0x46010, 0x46014, 0x164280, 0x164284, 0x164288, 0x16428c, 0x164290, 0x46140, 0x60400, 0x60404, 0x60410, 0x60540, 0x60544,
    0x64000, 0x64010, 0x64c00, 0xc2000, 0xc2020, 0xc7200, 0xc7204, 0x162014, 0x162028, 0x162030, 0x162100, 0x162104, 0x162120, 0x162124, 0x162128,
};
static constexpr uint8_t kXifbWhyLane[] = { 0x04, 0x88, 0x90, 0x94, 0x98, 0x9c, 0xa0 };
// link settings, training pattern and levels, coding, the table's entry; then the status the panel gives, and its power
static constexpr uint16_t kXifbWhySink[] = { 0x100, 0x101, 0x102, 0x103, 0x104, 0x105, 0x106, 0x107, 0x108, 0x10a, 0x115, 0x170, 0x200, 0x202, 0x203, 0x204, 0x205, 0x206, 0x207, 0x600 };
#define XIFB_WHY_R (sizeof kXifbWhy / sizeof kXifbWhy[0])
#define XIFB_WHY_L (sizeof kXifbWhyLane)
#define XIFB_WHY_S (sizeof kXifbWhySink / sizeof kXifbWhySink[0])
struct XifbWhy { uint32_t r[XIFB_WHY_R], lane[4][XIFB_WHY_L]; uint8_t s[XIFB_WHY_S]; uint32_t heard; bool held; };   // heard: one bit for each byte the panel answered

static inline uint32_t xifbWhyLaneReg(unsigned l, unsigned i) { return 0x162800u + l * 0x100u + kXifbWhyLane[i]; }
// H gives rd(register) and dpcd(address, &byte). phy: this display has the combo PHY of these addresses
template <class H> static void xifbWhyRead(H &h, XifbWhy &w, bool phy) {
    for (unsigned i = 0; i < XIFB_WHY_R; i++) w.r[i] = phy || kXifbWhy[i] < 0x162000 || kXifbWhy[i] >= 0x163000 ? h.rd(kXifbWhy[i]) : 0;
    for (unsigned l = 0; l < 4; l++) for (unsigned i = 0; i < XIFB_WHY_L; i++) w.lane[l][i] = phy ? h.rd(xifbWhyLaneReg(l, i)) : 0;
    w.heard = 0;
    for (unsigned i = 0; i < XIFB_WHY_S; i++) {
        w.s[i] = 0; if (h.dpcd(kXifbWhySink[i], &w.s[i])) w.heard |= 1u << i;
        else if (!i) break;                                          // a panel that is mute costs a long wait for each byte
    }
    w.held = true;
}
// H also gives line(text) and put(buffer, size, format, ...), which returns what it wrote
template <class H> static void xifbWhySay(H &h, const XifbWhy &was, const XifbWhy &now) {
    char b[256]; unsigned o = 0, n = 0;
    o = (unsigned)h.put(b, sizeof b, "why: panel now");
    for (unsigned i = 0; i < XIFB_WHY_S; i++) {
        if (now.heard >> i & 1) o += (unsigned)h.put(b + o, sizeof b - o, " %03x=%02x", kXifbWhySink[i], now.s[i]);
        if (was.held && (was.heard & now.heard) >> i & 1 && was.s[i] != now.s[i]) o += (unsigned)h.put(b + o, sizeof b - o, "(%02x)", was.s[i]);
    }
    h.line(now.heard ? b : "why: the panel does not answer over AUX");
    auto item = [&](uint32_t reg, uint32_t a, uint32_t v) {          // six to a line
        if (was.held && a == v) return;
        if (!(n % 6)) { if (n) h.line(b); o = (unsigned)h.put(b, sizeof b, "why: %s", was.held ? "now (with the picture)" : "now"); }
        o += (unsigned)h.put(b + o, sizeof b - o, " %05x=%08x", reg, v);
        if (was.held) o += (unsigned)h.put(b + o, sizeof b - o, "(%08x)", a);
        n++;
    };
    for (unsigned i = 0; i < XIFB_WHY_R; i++) item(kXifbWhy[i], was.r[i], now.r[i]);
    for (unsigned l = 0; l < 4; l++) for (unsigned i = 0; i < XIFB_WHY_L; i++) item(xifbWhyLaneReg(l, i), was.lane[l][i], now.lane[l][i]);
    if (n) h.line(b); else h.line("why: port, PLL and PHY are as with the picture");
}
