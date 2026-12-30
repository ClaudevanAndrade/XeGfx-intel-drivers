// How fast the Intel GPU fills 512 MB: with the kernel MoltenVK uses for vkCmdFillBuffer (one uint per thread), wider writes, and Metal's own fillBuffer. What Novabench calls on-device and host to device is the first one.
// clang -O1 -fobjc-arc -framework Metal -framework Foundation -o out/preenche g15/medir/preenche.m ; out/preenche [MB] [fills per command buffer]
#import <Metal/Metal.h>
#include <time.h>
int main(int c, char **v) { @autoreleasepool {
    id<MTLDevice> d = nil; for (id<MTLDevice> x in MTLCopyAllDevices()) if ([x.name containsString:@"Intel"]) d = x; if (!d) { puts("no Intel GPU"); return 1; }
    const NSUInteger z = (NSUInteger)(c > 1 ? atoi(v[1]) : 512) << 20; const int n = c > 2 ? atoi(v[2]) : 2; NSError *e = nil; id<MTLCommandQueue> q = [d newCommandQueue];
    id<MTLLibrary> l = [d newLibraryWithSource:@"#include <metal_stdlib>\nusing namespace metal;\n"
        "kernel void f1(device uint *o [[buffer(0)]], constant uint &x [[buffer(1)]], uint p [[thread_position_in_grid]]) { o[p] = x; }\n"
        "kernel void f4(device uint4 *o [[buffer(0)]], constant uint &x [[buffer(1)]], uint p [[thread_position_in_grid]]) { o[p] = uint4(x); }\n"
        "kernel void f16(device uint4 *o [[buffer(0)]], constant uint &x [[buffer(1)]], uint p [[thread_position_in_grid]]) { for (uint i = 0; i < 4; i++) o[p * 4 + i] = uint4(x); }\n" options:nil error:&e]; if (!l) { puts(e.description.UTF8String); return 1; }
    id<MTLBuffer> b[2] = { [d newBufferWithLength:z options:MTLResourceStorageModePrivate], [d newBufferWithLength:z options:MTLResourceStorageModeShared] }; const uint32_t val = 0x01020304; int bad = 0;
    printf("%-34s %-8s %s\n", "GB/s, best / median of 4", "private", "shared");
    for (int k = 0; k < 7; k++) { static const char *nm[] = { "f1", "f1", "f1", "f4", "f16", "f16" }; static const int wd[] = { 4, 4, 4, 16, 64, 64 }, tg[] = { 0, 256, 64, 0, 0, 64 }; char t[80]; double r[2][2];
        id<MTLComputePipelineState> p = k < 6 ? [d newComputePipelineStateWithFunction:[l newFunctionWithName:@(nm[k])] error:&e] : nil; const NSUInteger g = k < 6 ? (tg[k] ? tg[k] : p.maxTotalThreadsPerThreadgroup) : 0;
        if (k < 6) snprintf(t, sizeof t, "%2d bytes a thread, group %lu, simd %lu", wd[k], (unsigned long)g, (unsigned long)p.threadExecutionWidth); else snprintf(t, sizeof t, "Metal's fillBuffer");
        for (int s = 0; s < 2; s++) { double a[4]; for (int i = 0; i < 5; i++) { id<MTLCommandBuffer> m = [q commandBuffer];
                for (int j = 0; j < n; j++) if (k < 6) { id<MTLComputeCommandEncoder> x = [m computeCommandEncoder]; [x setComputePipelineState:p]; [x setBuffer:b[s] offset:0 atIndex:0]; [x setBytes:&val length:4 atIndex:1]; [x dispatchThreadgroups:MTLSizeMake(z / wd[k] / g, 1, 1) threadsPerThreadgroup:MTLSizeMake(g, 1, 1)]; [x endEncoding]; }
                    else { id<MTLBlitCommandEncoder> x = [m blitCommandEncoder]; [x fillBuffer:b[s] range:NSMakeRange(0, z) value:7]; [x endEncoding]; }
                [m commit]; [m waitUntilCompleted]; if (m.error) { puts(m.error.description.UTF8String); return 1; } if (i) a[i - 1] = n * (double)z / 1e9 / (m.GPUEndTime - m.GPUStartTime); }
            for (int i = 0; i < 4; i++) for (int j = i + 1; j < 4; j++) if (a[j] > a[i]) { const double w = a[i]; a[i] = a[j]; a[j] = w; }
            r[s][0] = a[0]; r[s][1] = (a[1] + a[2]) / 2; if (s) { const uint32_t *w = b[1].contents, want = k < 6 ? val : 0x07070707; for (size_t i = 0; i < z / 4; i += 4099) bad += w[i] != want; } }
        printf("%-34s %4.1f/%-4.1f %4.1f/%-4.1f\n", t, r[0][0], r[0][1], r[1][0], r[1][1]); }
    printf("wrong words: %d\n", bad); return bad != 0; } }
