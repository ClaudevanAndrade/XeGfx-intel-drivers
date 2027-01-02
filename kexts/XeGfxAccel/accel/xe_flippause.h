// A frame handed to the panel inside the vblank lands at the start of the NEXT vblank, not of this one. At 60 Hz on a 120 Hz panel the
// vblank is more than half of the frame, so nearly every frame is handed over there. Sleep up to that point in one go, instead of
// spinning and then waking every millisecond. Outside the kernel: tools/tests/test_xe_flippause.sh
#pragma once
#include <stdint.h>
// us to sleep; 0 = not in the vblank, or too close to it. The slack is nvXeWaitVblank's: a timer may fire 1/8 of its interval late.
static inline uint32_t xe_flippause_us(unsigned line, unsigned active, unsigned total, unsigned lineNs)
{
    if (!lineNs || !active || total <= active || line < active || line >= total) return 0;
    uint64_t us = (uint64_t)(total - line + active) * lineNs / 1000;
    if (us > 50000) us = 50000;
    return us > 250 ? (uint32_t)((us - 120) * 7 / 8) : 0;
}
// D: line(), live(), delay(us) which spins, sleep(us). True: the frame is on the panel. False: go on as without it, which waits for
// what is left of the frame's visible part. `slept` counts the sleeps, `late` those that ended with the frame already shown.
template <class D> static inline bool xe_flippause(D &d, unsigned active, unsigned total, unsigned lineNs, unsigned &slept, unsigned &late)
{
    slept = late = 0;
    const unsigned first = d.line();
    if (first < active) return false;
    bool live = d.live();                                   // handed over just before the vblank: it is landing now
    for (int i = 0; i < 5 && !live; i++) { d.delay(20); live = d.live(); }
    if (!live && d.line() == first) return false;           // the counter stands still (panel in self refresh): it says nothing about when
    for (int i = 0; i < 4 && !live; i++) {
        const uint32_t us = xe_flippause_us(d.line(), active, total, lineNs);
        if (!us) break;
        d.sleep(us); slept++;
        if ((live = d.live())) late++;
    }
    return live;
}
