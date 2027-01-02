// Novabench 5's own GPU memory tests, called straight from its library: on-device (b2) and host to device (b3) are one vkCmdFillBuffer of 512 MB each, the clock starting just before the command buffer is made.
// clang -O1 -o out/novabench-gpu g15/medir/novabench-gpu.c ; out/novabench-gpu [times] [device id] [vendor id]
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <dlfcn.h>
#include <time.h>
typedef struct { uint64_t st, bits; } R;   // MB/s in eax, vendor << 16 | device it used in rdx; the Intel GPU is ffff under MoltenVK
int main(int c, char **v) {
    void *h = dlopen("/Applications/Novabench.app/Contents/Resources/resources/nb.dll", RTLD_NOW | RTLD_LOCAL); if (!h) { puts(dlerror()); return 1; }
    char *(*c3)(void) = (char *(*)(void))dlsym(h, "c3"); if (c3 && c > 4) printf("%.1500s\n", c3());
    const uint64_t dev = strtoul(c > 2 ? v[2] : "ffff", 0, 16), ven = strtoul(c > 3 ? v[3] : "8086", 0, 16); const int n = c > 1 ? atoi(v[1]) : 3;
    for (int i = 0; i < n; i++) for (int k = 2; k < 4; k++) { char s[4] = { 'b', '0' + k, 0 }; R (*f)(uint64_t) = (R (*)(uint64_t))dlsym(h, s);
        const uint64_t t = clock_gettime_nsec_np(CLOCK_UPTIME_RAW); R r = f(ven << 16 | dev);
        printf("%-13s %6u MB/s on %llx  (whole call %.0f ms)\n", k == 2 ? "on-device" : "host->device", (uint32_t)r.st, r.bits, (clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - t) / 1e6); }
}
