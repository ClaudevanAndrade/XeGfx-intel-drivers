// Issue 47: a program that keeps the address and the length of `environ` before Metal loads the driver, as Zig's do (Ghostty 1.4.0).
// clang -fobjc-arc -framework Metal -framework Foundation g15/medir/ambiente.m -o out/ambiente ; env -i HOME=$HOME MallocScribble=1 out/ambiente
#import <Metal/Metal.h>
#include <crt_externs.h>
int main(void) { @autoreleasepool {
    setenv("GHOSTTY_LIKE", "1", 1);
    char **a = *_NSGetEnviron(); size_t n = 0; while (a[n]) n++;
    char **p = malloc(n * sizeof *p), **t = malloc(n * sizeof *t); for (size_t i = 0; i < n; i++) { p[i] = a[i]; t[i] = strdup(a[i]); }
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; id<MTLCommandBuffer> c = [q commandBuffer];
    id<MTLBuffer> b = [d newBufferWithLength:4096 options:0]; id<MTLBlitCommandEncoder> e = [c blitCommandEncoder]; [e fillBuffer:b range:NSMakeRange(0, 4096) value:7]; [e endEncoding];
    [c commit]; [c waitUntilCompleted];
    unsigned bad = 0; for (size_t i = 0; i < n; i++) if (a[i] != p[i]) bad++;
    if (!bad) for (size_t i = 0; i < n; i++) if (strcmp(a[i], t[i])) bad++;
    size_t now = 0; while ((*_NSGetEnviron())[now]) now++;
    printf("%s | %zu names kept, %u of them changed under the program | now %zu%s | GPU %d\n", d.name.UTF8String ?: "no device", n, bad, now, a == *_NSGetEnviron() ? ", same array" : "", ((uint8_t *)b.contents)[9]);
    return bad != 0; } }
