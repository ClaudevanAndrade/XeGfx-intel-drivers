// 16 bit numbers that are the same for every pixel (half, short, ushort in constant buffers), in compute and in a fragment shader, against the same
// arithmetic on the CPU. Mesa may now drop the copies of such numbers (XEGFX_FULL_SCALAR_HF, on unless 0), and each must still be the right one.
//   PLUGIN=... out/meia-uniforme         clang -fobjc-arc -O1 -framework Metal -framework Foundation -framework IOKit g15/medir/meia-uniforme.m -o out/meia-uniforme
#import <Metal/Metal.h>
#import <IOKit/IOKitLib.h>
#include <dlfcn.h>
@interface NSObject (I) - (instancetype)initWithAcceleratorPort:(mach_port_t)p; @end
static NSString *src = @"#include <metal_stdlib>\nusing namespace metal;\n"
 "struct C { half4 a; half2 b; half c, d; ushort4 u; short2 s; ushort p, q; half4 t[8]; float f; uint n; };\n"
 "static void all(constant C &c, uint i, thread float *o) {\n"
 "  half x = half(i & 63) * 0.25h; o[0] = c.a.x; o[1] = c.a.w; o[2] = c.b.y; o[3] = c.d; o[4] = float(c.a.y * x + c.b.x); o[5] = float(dot(c.a, half4(x, 1, 2, x)));\n"
 "  o[6] = float(c.a.zyxw.x - c.b.yx.x); o[7] = float(uint(c.u.x) + uint(c.u.w) * (i & 7)); o[8] = float(int(c.s.y) - int(c.s.x)); o[9] = float(c.p >> (c.q & 3)); o[10] = float(as_type<half>(c.u.y)); \n"
 "  half4 t = c.t[i & 7]; o[11] = float(t.x + t.w); o[12] = float(c.t[3].y * c.t[5].z); o[13] = float(-c.a.x + fabs(c.t[1].x) - x); o[14] = (i & 1) ? float(c.c * x) : float(c.c + c.d); o[15] = float(as_type<uint>(half2(c.a.w, c.b.x)) & 0xffff) + c.f;\n"
 "  if (c.n > 3) { half s = 0; for (uint k = 0; k < c.n; k++) s += c.t[k & 7].y * c.b.y; o[13] += float(s); } }\n"
 "kernel void k8(constant C &c [[buffer(0)]], device float *o [[buffer(1)]], uint i [[thread_position_in_grid]]) { float r[16]; all(c, i, r); for (int j = 0; j < 16; j++) o[i * 16 + j] = r[j]; }\n"
 "struct V { float4 p [[position]]; }; vertex V v(uint i [[vertex_id]]) { V o; o.p = float4(float(i & 1) * 4 - 1, float(i >> 1) * 4 - 1, 0, 1); return o; }\n"
 "struct O { float4 a [[color(0)]], b [[color(1)]], c [[color(2)]], d [[color(3)]]; };\n"
 "fragment O f(V in [[stage_in]], constant C &c [[buffer(0)]]) { float r[16]; all(c, uint(in.p.x) + uint(in.p.y) * 64, r); O o; o.a = float4(r[0], r[1], r[2], r[3]); o.b = float4(r[4], r[5], r[6], r[7]); o.c = float4(r[8], r[9], r[10], r[11]); o.d = float4(r[12], r[13], r[14], r[15]); return o; }\n";
typedef _Float16 H; typedef struct { H a[4], b[2], c, d; uint16_t u[4]; int16_t s[2]; uint16_t p, q; H t[8][4]; float f; uint32_t n; uint32_t pad[2]; } C;
static void cpu(const C *c, uint32_t i, float *o) {
    H x = (H)(i & 63) * (H)0.25; o[0] = c->a[0]; o[1] = c->a[3]; o[2] = c->b[1]; o[3] = c->d; o[4] = (H)((H)(c->a[1] * x) + c->b[0]); o[5] = (float)c->a[0] * x + (float)c->a[1] + (float)c->a[2] * 2 + (float)c->a[3] * x;
    o[6] = (H)(c->a[2] - c->b[1]); o[7] = (uint32_t)c->u[0] + (uint32_t)c->u[3] * (i & 7); o[8] = (int)c->s[1] - (int)c->s[0]; o[9] = c->p >> (c->q & 3); H h; memcpy(&h, &c->u[1], 2); o[10] = h;
    o[11] = (H)(c->t[i & 7][0] + c->t[i & 7][3]); o[12] = (H)(c->t[3][1] * c->t[5][2]); float m = -(float)c->a[0] + fabsf((float)c->t[1][0]) - (float)x; o[14] = i & 1 ? (H)(c->c * x) : (H)(c->c + c->d); uint16_t w; memcpy(&w, &c->a[3], 2); o[15] = w + c->f;
    if (c->n > 3) { float s = 0; for (uint32_t k = 0; k < c->n; k++) s += (float)c->t[k & 7][1] * (float)c->b[1]; m += s; } o[13] = m;
}
int main(void) { @autoreleasepool {
    const char *pl = getenv("PLUGIN") ?: "/Library/GPUBundles/NVMTLDriverXe.bundle/Contents/MacOS/NVMTLDriverXe"; if (!dlopen(pl, RTLD_NOW | RTLD_GLOBAL)) return puts(dlerror()), 1;
    io_service_t s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("NMXAccel")); id<MTLDevice> d = s ? [[NSClassFromString(@"XeMTLDevice") alloc] initWithAcceleratorPort:s] : nil; if (!d) return puts("no Intel GPU"), 1;
    NSError *e = nil; id<MTLLibrary> l = [d newLibraryWithSource:src options:nil error:&e]; if (!l) return puts(e.description.UTF8String), 1; id<MTLCommandQueue> q = [d newCommandQueue];
    id<MTLComputePipelineState> k = [d newComputePipelineStateWithFunction:[l newFunctionWithName:@"k8"] error:&e]; MTLRenderPipelineDescriptor *p = [MTLRenderPipelineDescriptor new]; p.vertexFunction = [l newFunctionWithName:@"v"]; p.fragmentFunction = [l newFunctionWithName:@"f"]; for (int i = 0; i < 4; i++) p.colorAttachments[i].pixelFormat = MTLPixelFormatRGBA32Float;
    id<MTLRenderPipelineState> r = [d newRenderPipelineStateWithDescriptor:p error:&e]; if (!k || !r) return puts(e.description.UTF8String), 1;
    enum { N = 64 * 64, R = 200 }; id<MTLBuffer> o = [d newBufferWithLength:N * 64 options:0], back = [d newBufferWithLength:N * 64 options:0]; id<MTLTexture> t[4]; MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA32Float width:64 height:64 mipmapped:NO]; td.usage = MTLTextureUsageRenderTarget; td.storageMode = MTLStorageModePrivate; for (int i = 0; i < 4; i++) t[i] = [d newTextureWithDescriptor:td];
    uint32_t x = 12345; size_t bad = 0, n = 0; double worst = 0; uint64_t sum = 1469598103934665603ull;
    for (int round = 0; round < R; round++) @autoreleasepool {
        C c; memset(&c, 0, sizeof c); H *h = (H *)&c; for (size_t i = 0; i < sizeof c / 2; i++) { x ^= x << 13; x ^= x >> 17; x ^= x << 5; h[i] = (H)((int)(x % 4001) - 2000) / (H)256; }
        for (int i = 0; i < 4; i++) c.u[i] = i == 1 ? 0x3800 + (x >> 7 & 0x3ff) : (x >> 3 * i) & 0xffff; c.s[0] = (int16_t)(x >> 5); c.s[1] = (int16_t)(x >> 11); c.p = x >> 9; c.q = x >> 4; c.f = (x & 255) / 4.f; c.n = x % 9;
        id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> ce = [cb computeCommandEncoder]; [ce setComputePipelineState:k]; if (round & 1) [ce setBytes:&c length:sizeof c atIndex:0]; else [ce setBuffer:[d newBufferWithBytes:&c length:sizeof c options:0] offset:0 atIndex:0]; [ce setBuffer:o offset:0 atIndex:1]; [ce dispatchThreads:MTLSizeMake(N, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)]; [ce endEncoding];
        MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor]; for (int i = 0; i < 4; i++) { rp.colorAttachments[i].texture = t[i]; rp.colorAttachments[i].loadAction = MTLLoadActionClear; rp.colorAttachments[i].storeAction = MTLStoreActionStore; }
        id<MTLRenderCommandEncoder> re = [cb renderCommandEncoderWithDescriptor:rp]; [re setRenderPipelineState:r]; [re setFragmentBytes:&c length:sizeof c atIndex:0]; [re drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [re endEncoding];
        id<MTLBlitCommandEncoder> b = [cb blitCommandEncoder]; for (int i = 0; i < 4; i++) [b copyFromTexture:t[i] sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(64, 64, 1) toBuffer:back destinationOffset:i * N * 16 destinationBytesPerRow:1024 destinationBytesPerImage:N * 16]; [b endEncoding];
        [cb commit]; [cb waitUntilCompleted]; if (cb.status != MTLCommandBufferStatusCompleted) return puts(cb.error.description.UTF8String), 1;
        const float *co = o.contents, *fo = back.contents;
        for (uint32_t i = 0; i < N; i++) { float w[16]; cpu(&c, i, w); for (int j = 0; j < 16; j++) for (int side = 0; side < 2; side++) {
            const float g = side ? fo[(j / 4) * N * 4 + i * 4 + (j & 3)] : co[i * 16 + j], tol = j == 5 || j == 13 ? .25f : j == 4 || j == 6 || j == 11 || j == 12 || j == 14 ? .02f + fabsf(w[j]) / 1000 : 0; uint32_t bits; memcpy(&bits, &g, 4); sum = (sum ^ bits) * 1099511628211ull; n++;
            const double off = fabs(g - w[j]); if (!(off <= tol)) { if (bad++ < 5) printf("WRONG %s, value %d at %u: %g, the CPU has %g\n", side ? "fragment" : "compute", j, i, g, w[j]); } else if (off > worst) worst = off; } }
    }
    printf("%s: %zu of %zu values right (furthest %.4f), sum %016llx\n", bad ? "FAILED" : "ok", n - bad, n, worst, sum); return bad != 0; } }
