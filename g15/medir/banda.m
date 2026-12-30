// Memory speed of the Intel GPU: the copies a program asks for (blit), a kernel's copy, reading only and writing only. GB/s of data copied, by GPU time and by wall time.
// clang -fobjc-arc -O1 -framework Foundation -framework Metal -o out/banda g15/medir/banda.m ; out/banda [MB] [copies back to back] ; NVMTL_FAST_COPY=0 : Vulkan's own copy
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <sys/sysctl.h>
static NSString *src = @"#include <metal_stdlib>\nusing namespace metal;\n"
"kernel void copy(const device uint4 *s [[buffer(0)]], device uint4 *d [[buffer(1)]], uint i [[thread_position_in_grid]]) { d[i] = s[i]; }\n"
"kernel void rd(const device uint4 *s [[buffer(0)]], device atomic_uint *d [[buffer(1)]], uint g [[thread_position_in_grid]]) { uint4 a = 0; for (uint k = 0; k < 64; k++) a ^= s[g * 64 + k]; if (all(a == uint4(1, 2, 3, 4))) atomic_store_explicit(d, 1, memory_order_relaxed); }\n"
"kernel void wr(const device uint4 *s [[buffer(0)]], device uint4 *d [[buffer(1)]], uint i [[thread_position_in_grid]]) { d[i] = uint4(i); }\n";
int main(int c, char **v) { @autoreleasepool {
    const size_t mb = c > 1 ? atoi(v[1]) : 128, n = mb << 20; const int seguidas = c > 2 ? atoi(v[2]) : 1;
    id<MTLDevice> d = nil; for (id<MTLDevice> x in MTLCopyAllDevices()) if (x.lowPower || MTLCopyAllDevices().count == 1) d = x;
    if (!d) { puts("no Intel GPU"); return 1; }
    NSError *e = nil; id<MTLLibrary> l = [d newLibraryWithSource:src options:nil error:&e]; if (!l) { NSLog(@"%@", e); return 1; }
    id<MTLCommandQueue> q = [d newCommandQueue]; id<MTLComputePipelineState> p[3]; NSArray *k = @[ @"copy", @"rd", @"wr" ];
    for (int i = 0; i < 3; i++) p[i] = [d newComputePipelineStateWithFunction:[l newFunctionWithName:k[i]] error:&e];
    id<MTLBuffer> sh = [d newBufferWithLength:n options:MTLResourceStorageModeShared], sh2 = [d newBufferWithLength:n options:MTLResourceStorageModeShared],
                  a = [d newBufferWithLength:n options:MTLResourceStorageModePrivate], b = [d newBufferWithLength:n options:MTLResourceStorageModePrivate];
    memset(sh.contents, 0x5a, n); memset(sh2.contents, 1, n);
    struct { const char *nome; int modo; id<MTLBuffer> s, d; } t[] = { { "blit  shared -> private", -1, sh, a }, { "blit  private -> private", -1, a, b }, { "blit  private -> shared", -1, b, sh2 },
        { "kernel shared -> private", 0, sh, a }, { "kernel private -> private", 0, a, b }, { "read only, private", 1, a, sh2 }, { "write only, private", 2, a, b } };
    printf("%s, %zu MB, %d back to back\n%-28s %8s %8s   (best of 6, median)\n", d.name.UTF8String, mb, seguidas, "", "GPU", "wall");
    for (int i = 0; i < 7; i++) { double g[6], w[6];
        for (int r = 0; r < 6; r++) { @autoreleasepool {
            id<MTLCommandBuffer> cb = [q commandBuffer];
            for (int z = 0; z < seguidas; z++) {
                if (t[i].modo < 0) { id<MTLBlitCommandEncoder> x = [cb blitCommandEncoder]; [x copyFromBuffer:t[i].s sourceOffset:0 toBuffer:t[i].d destinationOffset:0 size:n]; [x endEncoding]; }
                else { id<MTLComputeCommandEncoder> x = [cb computeCommandEncoder]; [x setComputePipelineState:p[t[i].modo]]; [x setBuffer:t[i].s offset:0 atIndex:0]; [x setBuffer:t[i].d offset:0 atIndex:1];
                    [x dispatchThreads:MTLSizeMake(n / (t[i].modo == 1 ? 1024 : 16), 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)]; [x endEncoding]; } }
            const double t0 = CFAbsoluteTimeGetCurrent(); [cb commit]; [cb waitUntilCompleted]; w[r] = CFAbsoluteTimeGetCurrent() - t0; g[r] = cb.GPUEndTime - cb.GPUStartTime; if (cb.error) NSLog(@"%@", cb.error); usleep(60000); } }
        for (int x = 0; x < 6; x++) for (int y = x + 1; y < 6; y++) { if (g[y] < g[x]) { double s = g[x]; g[x] = g[y]; g[y] = s; } if (w[y] < w[x]) { double s = w[x]; w[x] = w[y]; w[y] = s; } }
        const double B = (double)n * seguidas / 1e9; printf("%-28s %5.1f/%-5.1f %5.1f/%-5.1f\n", t[i].nome, B / g[0], B / g[3], B / w[0], B / w[3]); }
    { const double t0 = CFAbsoluteTimeGetCurrent(); for (int r = 0; r < 4; r++) memcpy(sh2.contents, sh.contents, n); printf("%-28s %17.1f\n", "CPU memcpy, one core", 4.0 * n / 1e9 / (CFAbsoluteTimeGetCurrent() - t0)); }
    if (memcmp(sh.contents, sh2.contents, n)) puts("WRONG BYTES"); } }
