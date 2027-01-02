// The picture a shader draws when it reads a texture by pixel, as CoreDisplay's TextureCopy does (coord::pixel, linear, clamp to edge),
// with the plugin given in PLUGIN on the Intel GPU:
//   copia-pixel certo    a copy at the picture's own size must be the picture, bit for bit, in 3 formats and 7 sizes; a texture with
//                        mip levels of other colours must be read at level 0
//   copia-pixel grava F  moved and scaled copies, written to F, to compare two ways of doing it (NVMTL_PIXEL_EXACT=1 is the old one)
//   copia-pixel compara A B   largest difference of each, in steps of 1/255 (the half float in thousandths)
//   copia-pixel tempo    GPU time per pixel of a plain colour, a normalized read and this read
// clang -fobjc-arc -O1 -framework Metal -framework Foundation -framework IOKit g15/medir/copia-pixel.m -o out/copia-pixel
#import <Metal/Metal.h>
#import <IOKit/IOKitLib.h>
#include <dlfcn.h>
@interface NSObject (I) - (instancetype)initWithAcceleratorPort:(mach_port_t)p; @end
static NSString *src = @"#include <metal_stdlib>\nusing namespace metal; struct V { float4 p [[position]]; float2 uv, px; };\n"
 "vertex V v(uint i [[vertex_id]], constant float4 &t [[buffer(0)]]) { float2 c = float2(i & 1, i >> 1); V o; o.p = float4(c.x * 2 - 1, 1 - c.y * 2, 0, 1); o.uv = c; o.px = c * t.xy + t.zw; return o; }\n"
 "fragment float4 cor(V i [[stage_in]]) { return float4(.25, .5, .75, 1); }\n"
 "fragment float4 norm(V i [[stage_in]], texture2d<float> t [[texture(0)]]) { constexpr sampler s(coord::normalized, filter::linear); return t.sample(s, i.uv); }\n"
 "fragment float4 pixel(V i [[stage_in]], texture2d<float> t [[texture(0)]]) { constexpr sampler s(coord::pixel, filter::linear, address::clamp_to_edge); return t.sample(s, i.px); }\n";
static id<MTLDevice> d; static id<MTLCommandQueue> q; static id<MTLLibrary> lib;
static const struct { MTLPixelFormat f; const char *n; unsigned bpp; } F[] = { { MTLPixelFormatBGRA8Unorm, "BGRA8", 4 }, { MTLPixelFormatBGR10A2Unorm, "BGR10A2", 4 }, { MTLPixelFormatRGBA16Float, "RGBA16F", 8 } };
static id<MTLRenderPipelineState> pipeFor(NSString *f, MTLPixelFormat pf) {
    MTLRenderPipelineDescriptor *p = [MTLRenderPipelineDescriptor new]; p.vertexFunction = [lib newFunctionWithName:@"v"]; p.fragmentFunction = [lib newFunctionWithName:f]; p.colorAttachments[0].pixelFormat = pf;
    NSError *e = nil; id<MTLRenderPipelineState> s = [d newRenderPipelineStateWithDescriptor:p error:&e]; if (!s) { printf("no pipeline %s: %s\n", f.UTF8String, e.description.UTF8String); exit(1); } return s;
}
static id<MTLTexture> tex(MTLPixelFormat f, unsigned w, unsigned h, bool mips) {
    MTLTextureDescriptor *t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:f width:w height:h mipmapped:mips]; t.usage = MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget; t.storageMode = MTLStorageModePrivate; return [d newTextureWithDescriptor:t];
}
static id<MTLBuffer> noise(int k, unsigned w, unsigned h, unsigned seed) {
    id<MTLBuffer> b = [d newBufferWithLength:(NSUInteger)w * h * F[k].bpp options:0]; uint32_t x = seed * 2654435761u | 1; uint32_t *p = b.contents; const size_t n = b.length / 4;
    for (size_t i = 0; i < n; i++) { x ^= x << 13; x ^= x >> 17; x ^= x << 5; p[i] = k == 2 ? (x & 0x3bff3bff) : x; } return b;   // half floats from 0 to 1
}
static double draw(id<MTLRenderPipelineState> ps, id<MTLTexture> from, id<MTLTexture> to, const float t[4], id<MTLBuffer> up, id<MTLBuffer> back, unsigned bpp, int times) {
    id<MTLCommandBuffer> cb = [q commandBuffer];
    if (up) { id<MTLBlitCommandEncoder> b = [cb blitCommandEncoder]; [b copyFromBuffer:up sourceOffset:0 sourceBytesPerRow:from.width * bpp sourceBytesPerImage:from.width * from.height * bpp sourceSize:MTLSizeMake(from.width, from.height, 1) toTexture:from destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0)]; [b endEncoding]; }
    for (int i = 0; i < times; i++) {
        MTLRenderPassDescriptor *r = [MTLRenderPassDescriptor renderPassDescriptor]; r.colorAttachments[0].texture = to; r.colorAttachments[0].loadAction = MTLLoadActionDontCare; r.colorAttachments[0].storeAction = MTLStoreActionStore;
        id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:r]; [e setRenderPipelineState:ps]; [e setVertexBytes:t length:16 atIndex:0]; [e setFragmentTexture:from atIndex:0]; [e drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4]; [e endEncoding];
    }
    if (back) { id<MTLBlitCommandEncoder> b = [cb blitCommandEncoder]; [b copyFromTexture:to sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(to.width, to.height, 1) toBuffer:back destinationOffset:0 destinationBytesPerRow:to.width * bpp destinationBytesPerImage:to.width * to.height * bpp]; [b endEncoding]; }
    [cb commit]; [cb waitUntilCompleted]; if (cb.status != MTLCommandBufferStatusCompleted) { printf("the GPU refused it: %s\n", cb.error.description.UTF8String); exit(1); }
    return (cb.GPUEndTime - cb.GPUStartTime) / times;
}
static float half(uint16_t h) { const int e = h >> 10 & 31, m = h & 1023; return (h >> 15 ? -1 : 1) * (e ? ldexpf(1024 + m, e - 25) : ldexpf(m, -24)); }
static int compare(const char *a, const char *b) {
    NSData *x = [NSData dataWithContentsOfFile:@(a)], *y = [NSData dataWithContentsOfFile:@(b)]; if (!x.length || x.length != y.length) { puts("the files do not match"); return 1; }
    const uint8_t *p = x.bytes, *r = y.bytes; size_t o = 0; int bad = 0;
    while (o < x.length) {
        uint32_t h[4]; memcpy(h, p + o, 16); char name[48]; memcpy(name, p + o + 16, 48); o += 64; const size_t n = (size_t)h[1] * h[2] * F[h[0]].bpp; size_t dif = 0; double most = 0;
        for (size_t i = 0; i < n; i += h[0] == 0 ? 1 : h[0] == 1 ? 4 : 2) {
            if (h[0] == 0) { int v = abs(p[o + i] - r[o + i]); if (v) dif++; if (v > most) most = v; }
            else if (h[0] == 1) { uint32_t u, w; memcpy(&u, p + o + i, 4); memcpy(&w, r + o + i, 4); for (int c = 0; c < 3; c++) { double v = fabs((double)(u >> 10 * c & 1023) - (double)(w >> 10 * c & 1023)) * 255 / 1023; if (v) dif++; if (v > most) most = v; } }
            else { uint16_t u, w; memcpy(&u, p + o + i, 2); memcpy(&w, r + o + i, 2); double v = fabs(half(u) - half(w)) * 255; if (v) dif++; if (v > most) most = v; }
        }
        printf("%-8s %-28s largest difference %.2f of 255, in %.2f %% of the values\n", F[h[0]].n, name, most, 100. * dif / (n / (h[0] == 0 ? 1 : h[0] == 1 ? 4. / 3 : 2))); if (most > 1.01) bad = 1; o += n;
    }
    puts(bad ? "FAILED: more than one step apart" : "ok: never more than one step of 255 apart"); return bad;
}
int main(int c, char **v) { @autoreleasepool {
    setvbuf(stdout, NULL, _IOLBF, 0); if (c == 4 && !strcmp(v[1], "compara")) return compare(v[2], v[3]); if (c < 2) return 2;
    const char *pl = getenv("PLUGIN") ?: "/Library/GPUBundles/NVMTLDriverXe.bundle/Contents/MacOS/NVMTLDriverXe"; if (!dlopen(pl, RTLD_NOW | RTLD_GLOBAL)) return puts(dlerror()), 1;
    io_service_t s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("NMXAccel")); d = s ? [[NSClassFromString(@"XeMTLDevice") alloc] initWithAcceleratorPort:s] : nil; if (!d) return puts("no Intel GPU"), 1;
    NSError *e = nil; q = [d newCommandQueue]; lib = [d newLibraryWithSource:src options:nil error:&e]; if (!lib) return puts(e.description.UTF8String), 1;
    if (!strcmp(v[1], "certo")) {
        static const unsigned S[][2] = { { 1920, 1080 }, { 3840, 2160 }, { 2880, 1800 }, { 1366, 768 }, { 5120, 2880 }, { 1513, 983 }, { 333, 17 } }; int bad = 0, n = 0;
        for (int k = 0; k < 3; k++) { id<MTLRenderPipelineState> ps = pipeFor(@"pixel", F[k].f); for (int i = 0; i < 7; i++) @autoreleasepool {
            const unsigned w = S[i][0], h = S[i][1]; id<MTLBuffer> up = noise(k, w, h, 7 * k + i + 1), back = [d newBufferWithLength:up.length options:0]; const float t[4] = { w, h, 0, 0 };
            draw(ps, tex(F[k].f, w, h, false), tex(F[k].f, w, h, false), t, up, back, F[k].bpp, 1); size_t wrong = 0; const uint32_t *a = up.contents, *b = back.contents; for (size_t j = 0; j < up.length / 4; j++) wrong += a[j] != b[j];
            n++; if (wrong) { bad++; printf("WRONG %s %ux%u: %zu of %zu words\n", F[k].n, w, h, wrong, (size_t)up.length / 4); } } }
        // level 0 is noise, the others are cleared to one colour: a read of the wrong level shows it
        id<MTLTexture> m = tex(F[0].f, 1024, 1024, true), small = tex(F[0].f, 256, 256, false); id<MTLCommandBuffer> cb = [q commandBuffer];
        for (unsigned l = 0; l < m.mipmapLevelCount; l++) { MTLRenderPassDescriptor *r = [MTLRenderPassDescriptor renderPassDescriptor]; r.colorAttachments[0].texture = m; r.colorAttachments[0].level = l; r.colorAttachments[0].loadAction = MTLLoadActionClear; r.colorAttachments[0].clearColor = l ? MTLClearColorMake(1, 0, 0, 1) : MTLClearColorMake(0, 1, 0, 1); r.colorAttachments[0].storeAction = MTLStoreActionStore; [[cb renderCommandEncoderWithDescriptor:r] endEncoding]; }
        [cb commit]; [cb waitUntilCompleted]; id<MTLBuffer> back = [d newBufferWithLength:256 * 256 * 4 options:0]; const float t[4] = { 1024, 1024, 0, 0 }; draw(pipeFor(@"pixel", F[0].f), m, small, t, nil, back, 4, 1);
        size_t wrong = 0; for (size_t j = 0; j < 65536; j++) wrong += ((uint32_t *)back.contents)[j] != 0xff00ff00; n++; if (wrong) { bad++; printf("WRONG a quarter of the size: %zu of 65536 pixels from another level (%08x)\n", wrong, ((uint32_t *)back.contents)[0]); }
        printf("%s: %d of %d copies are the picture itself\n", bad ? "FAILED" : "ok", n - bad, n); return bad != 0;
    }
    if (!strcmp(v[1], "grava") && c == 3) {
        static const struct { const char *n; float sx, sy, ox, oy; } C[] = { { "same size", 1, 1, 0, 0 }, { "half a pixel to the side", 1, 1, .5, 0 }, { "a third of a pixel", 1, 1, .3333, -.3333 }, { "larger, 1.5", .6667, .6667, 0, 0 }, { "smaller, 0.75", 1.3333, 1.3333, 0, 0 }, { "past the edges", 1.2, 1.2, -90, -40 }, { "upside down", 1, -1, 0, 700 } };
        NSMutableData *out = [NSMutableData new];
        for (int k = 0; k < 3; k++) { id<MTLRenderPipelineState> ps = pipeFor(@"pixel", F[k].f); const unsigned w = 1200, h = 700; id<MTLBuffer> up = noise(k, w, h, 99 + k), back = [d newBufferWithLength:up.length options:0]; id<MTLTexture> a = tex(F[k].f, w, h, false), b = tex(F[k].f, w, h, false);
            for (int i = 0; i < 7; i++) { const float t[4] = { C[i].sx * w, C[i].sy * h, C[i].ox, C[i].oy }; draw(ps, a, b, t, i ? nil : up, back, F[k].bpp, 1); uint32_t head[4] = { k, w, h, 0 }; char name[48] = ""; strlcpy(name, C[i].n, sizeof name); [out appendBytes:head length:16]; [out appendBytes:name length:48]; [out appendBytes:back.contents length:back.length]; } }
        return ![out writeToFile:@(v[2]) atomically:YES];
    }
    if (!strcmp(v[1], "tempo")) {
        id<MTLTexture> a = tex(F[0].f, 1920, 1080, false), b = tex(F[0].f, 1920, 1080, false); const float t[4] = { 1920, 1080, 0, 0 }; draw(pipeFor(@"cor", F[0].f), a, b, t, noise(0, 1920, 1080, 3), nil, 4, 1);
        NSArray *n = @[@"cor", @"norm", @"pixel"]; id<MTLRenderPipelineState> ps[3]; for (int i = 0; i < 3; i++) ps[i] = pipeFor(n[i], F[0].f); double r[3][9]; for (int j = -1; j < 9; j++) for (int k = 0; k < 3; k++) { const int i = j & 1 ? 2 - k : k; const double x = draw(ps[i], a, b, t, nil, nil, 4, 60); if (j >= 0) r[i][j] = x * 1e9 / (1920. * 1080); }
        for (int i = 0; i < 3; i++) { qsort_b(r[i], 9, 8, ^(const void *x, const void *y) { return *(double *)x < *(double *)y ? -1 : 1; }); printf("%-6s %.3f ns a pixel (%.3f to %.3f)\n", [n[i] UTF8String], r[i][4], r[i][0], r[i][8]); } return 0;
    }
    return 2; } }
