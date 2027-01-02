// pontos <caso> <n> [float|float2|float4]: point_coord e primitive_id no fragmento, na UHD, com n entradas. Um processo por caso, porque o defeito derruba o processo.
// Defeitos do Mesa corrigidos em 0672281a5 (sujo, pc) e 711d016b5 (pr).
//  ref  = n entradas, sem point_coord nem primitive_id      sujo = pontos COM point_coord e depois pontos SEM, no mesmo encoder
//  sujot = o mesmo, mas o segundo desenho e de triangulos
//  ambos = point_coord e primitive_id + n entradas, em pontos
//  pc   = point_coord + n entradas                          pr   = primitive_id + n entradas
// PLUGIN=<caminho> usa o plugin de desenvolvimento; sem PLUGIN, o instalado. Saida 0 = certo, 1 = errado, 2 = nao criou.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <dlfcn.h>
#define N 256
static int longe(const float *p, float r, float g, float b) { return !(fabsf(p[0] - r) <= 0.02f && fabsf(p[1] - g) <= 0.02f && fabsf(p[2] - b) <= 0.02f); }
int main(int c, char **v) { @autoreleasepool {
    setvbuf(stdout, NULL, _IONBF, 0);
    if (c < 3) { puts("uso: pontos ref|sujo|sujot|pc|pr|ambos <n> [float|float2|float4]"); return 2; }
    const char *caso = v[1], *tipo = c > 3 ? v[3] : "float4"; int n = atoi(v[2]), pc = !strcmp(caso, "pc"), pr = !strcmp(caso, "pr"), amb = !strcmp(caso, "ambos"), sujot = !strcmp(caso, "sujot"), sujo = sujot || !strcmp(caso, "sujo");
    const char *plug = getenv("PLUGIN"); if (plug && !dlopen(plug, RTLD_NOW | RTLD_GLOBAL)) { puts(dlerror()); return 2; }
    id<MTLDevice> d = nil; for (id<MTLDevice> x in MTLCopyAllDevices()) if ([x.name containsString:@"Intel"]) d = x;
    if (!d) { puts("sem UHD"); return 2; }
    int pula = getenv("PULA") != NULL, st = 0;   // PULA=1: o fragmento deixa de ler uma entrada em cada cinco
    const char *comp = strcmp(tipo, "float") ? ".x" : "";   // so a 1a componente entra na soma
    NSMutableString *s = [NSMutableString stringWithString:@"#include <metal_stdlib>\nusing namespace metal;\nstruct M { float4 p [[position]]; float s [[point_size]];"];
    for (int i = 0; i < n; i++) [s appendFormat:@" %s v%d;", tipo, i];
    [s appendString:@" };\nvertex M vm(uint i [[vertex_id]], constant int &tri [[buffer(0)]], device const float *w [[buffer(1)]]) { M o; o.s = 64;\n"
        " if (tri) { uint q = i / 6, k = i % 6; float2 c = float2(k == 1 || k == 2 || k == 4, k == 2 || k == 4 || k == 5); o.p = float4(-1 + (float(q) + c.x) * 0.25, -1 + 2 * c.y, 0, 1); }\n"
        " else o.p = float4(-0.5 + float(i), 0, 0, 1);\n"];
    for (int i = 0; i < n; i++) [s appendFormat:@" o.v%d = %s(w[i * 32 + %d]);", i, tipo, i];
    [s appendString:@" return o; }\nstatic float soma(M i) { return (0"]; for (int i = 0; i < n; i++) if (!pula || i % 5) { [s appendFormat:@" + i.v%d%s", i, comp]; st += i + 1; }
    [s appendString:@") / 4; }\nfragment float4 fref(M i [[stage_in]]) { return float4(0.25, 0.5, soma(i), 1); }\n"
        "fragment float4 fpc(M i [[stage_in]], float2 c [[point_coord]]) { return float4(c, soma(i), 1); }\n"
        "fragment float4 fpr(M i [[stage_in]], uint q [[primitive_id]]) { return float4(float(q) / 16, 0, soma(i), 1); }\n"
        "fragment float4 fam(M i [[stage_in]], float2 c [[point_coord]], uint q [[primitive_id]]) { return float4(c + float2(q), soma(i), 1); }\n"
        "fragment float4 fco(M i [[stage_in]]) { return float4(i.p.xy / 256, 0, 1); }\nfragment float4 fv0(M i [[stage_in]]) { return float4(i.v0) + float4(0, 0, 0, 0); }\n"
        "fragment float4 fso(float2 c [[point_coord]]) { return float4(c, 0, 1); }\n"];
    NSError *e = nil; id<MTLLibrary> l = [d newLibraryWithSource:s options:nil error:&e]; if (!l) { puts(e.description.UTF8String); return 2; }
    id<MTLRenderPipelineState> (^cano)(NSString *) = ^id<MTLRenderPipelineState>(NSString *f) {
        MTLRenderPipelineDescriptor *p = [MTLRenderPipelineDescriptor new]; p.vertexFunction = [l newFunctionWithName:@"vm"]; p.fragmentFunction = [l newFunctionWithName:f];
        p.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA32Float; p.inputPrimitiveTopology = pr || (sujot && ![f isEqual:@"fso"]) ? MTLPrimitiveTopologyClassTriangle : MTLPrimitiveTopologyClassPoint; NSError *e = nil;
        id<MTLRenderPipelineState> r = [d newRenderPipelineStateWithDescriptor:p error:&e]; if (!r) { printf("cano %s: %s\n", f.UTF8String, e.description.UTF8String); exit(2); } return r; };
    printf("%-4s %2d %-6s ", caso, n, tipo);
    id<MTLRenderPipelineState> p1 = cano(amb ? @"fam" : pc ? @"fpc" : pr ? @"fpr" : getenv("V0") ? @"fv0" : @"fref"), p0 = sujo ? cano(getenv("CTL") ? @"fco" : @"fso") : nil; printf("canos ok; ");
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA32Float width:N height:N mipmapped:NO];
    td.usage = MTLTextureUsageRenderTarget; td.storageMode = MTLStorageModePrivate; id<MTLTexture> t = [d newTextureWithDescriptor:td];
    id<MTLBuffer> b = [d newBufferWithLength:N * N * 16 options:MTLResourceStorageModeShared], w = [d newBufferWithLength:48 * 32 * 4 options:MTLResourceStorageModeShared];
    float *wf = w.contents; for (int i = 0; i < 48; i++) for (int k = 0; k < 32; k++) wf[i * 32 + k] = (k + 1) / 64.0f;
    id<MTLCommandBuffer> cb = [[d newCommandQueue] commandBuffer]; MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor];
    rp.colorAttachments[0].texture = t; rp.colorAttachments[0].loadAction = MTLLoadActionClear; rp.colorAttachments[0].storeAction = MTLStoreActionStore;
    rp.colorAttachments[0].clearColor = MTLClearColorMake(-1, -1, -1, -1); id<MTLRenderCommandEncoder> r = [cb renderCommandEncoderWithDescriptor:rp];
    int tri = 0; [r setVertexBytes:&tri length:4 atIndex:0]; [r setVertexBuffer:w offset:0 atIndex:1];
    if (sujo) { [r setRenderPipelineState:p0]; [r drawPrimitives:MTLPrimitiveTypePoint vertexStart:0 vertexCount:1]; }          // com point_coord, na esquerda
    [r setRenderPipelineState:p1]; tri = pr || sujot; [r setVertexBytes:&tri length:4 atIndex:0];
    if (pr || sujot) [r drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:48]; else [r drawPrimitives:MTLPrimitiveTypePoint vertexStart:sujo vertexCount:2 - sujo];
    [r endEncoding]; id<MTLBlitCommandEncoder> bl = [cb blitCommandEncoder];
    [bl copyFromTexture:t sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(N, N, 1) toBuffer:b destinationOffset:0 destinationBytesPerRow:N * 16 destinationBytesPerImage:N * N * 16];
    [bl endEncoding]; [cb commit]; [cb waitUntilCompleted]; if (cb.error) printf("erro %s ", cb.error.description.UTF8String);
    const float *p = b.contents, sm = st / 256.0f; int cob = 0, err = 0; float ex[4] = {0}; const int esp = pr || sujot ? N * N : 2 * 64 * 64;
    for (int y = 0; y < N; y++) for (int x = 0; x < N; x++, p += 4) { if (p[3] == -1) continue; cob++; int m, dir = x >= N / 2;
        float cx = (x + 0.5f - ((dir ? N * 3 / 4 : N / 4) - 32)) / 64, cy = (y + 0.5f - (N / 2 - 32)) / 64;
        if (pr) { int q = x / 32 * 2; float a = p[0] * 16; m = !(fabsf(a - q) < 0.02f || fabsf(a - q - 1) < 0.02f) || !(fabsf(p[2] - sm) <= 0.02f); }
        else m = amb ? longe(p, cx + dir, cy + dir, sm) : pc ? longe(p, cx, cy, sm) : sujot ? longe(p, 0.25f, 0.5f, sm) : sujo && !dir ? longe(p, cx, cy, 0) : longe(p, 0.25f, 0.5f, sm);
        if (m) { if (!err) memcpy(ex, p, 16); err++; } }
    printf("cobertos %5d/%5d errados %5d", cob, esp, err); if (err) printf("  ex. %.3f %.3f %.3f (soma certa %.3f)", ex[0], ex[1], ex[2], sm);
    if (getenv("VER")) { const float *o = b.contents; for (int y = 97; y < 160; y += 20) { puts(""); for (int x = 161; x < 224; x += 20) { const float *k = o + (y * N + x) * 4; printf(" (%.3f %.3f %.3f %.3f)", k[0], k[1], k[2], k[3]); } } puts("  <- cor vista na direita"); }
    int ruim = err || cob != esp; puts(ruim ? "  ERRADO" : "  ok"); return ruim; } }
