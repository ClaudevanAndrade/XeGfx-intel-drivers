// The brightness macOS starts with next time (issue 41). AppleBacklightExpert writes the level it sets into NVRAM
// ("backlight-level", two bytes, low one first) and takes it back as the slider's at the next start. But Night Shift makes
// WindowServer send more light than the slider asks for ("linear-brightness-probe"; 1.54 times on the G15), so what is
// kept is already raised, and it is raised again: the screen gets brighter with every restart. At the shutdown the level that was
// asked for is put back in its place. Apart from the kernel so that the simulator can run it.
#pragma once
#define XIFB_BL_KEPT "backlight-level"
// what to write instead of kept, 0: leave it
static inline unsigned xifbBlKeep(unsigned kept, unsigned asked, unsigned max) { return asked && asked <= max && kept <= max && kept > asked ? asked : 0; }
