// O tamanho das paginas muda a velocidade da GPU? Com blocos colados (debug.xegfx_vm_loose=0) as imagens usam paginas de 64 KB na GPU; com blocos
// espalhados, de 4 KB. Imagens novas de 3840x2160, lidas e escritas de quatro jeitos, com ruido dentro (vazias, a GPU as comprime): reto, deitado (linha vira coluna: troca de pagina a cada ponto),
// borrao de 13 pontos largo, e copia. Tempo da GPU por passada: mediana e a faixa do meio.
//   clang -fobjc-arc -O2 -framework Metal -framework Foundation g15/medir/gpu-paginas.m -o out/gpu-paginas ; out/gpu-paginas [passadas=40]
#import <Metal/Metal.h>
static int cmp(const void *a, const void *b) { double x = *(double *)a, y = *(double *)b; return x < y ? -1 : x > y; }
static NSString *src = @"#include <metal_stdlib>\nusing namespace metal; struct V { float4 p [[position]]; float2 t; };"
"vertex V v(uint i [[vertex_id]]) { float2 q = float2((i << 1) & 2, i & 2); return { float4(q * 2 - 1, 0, 1), q }; }"
"constexpr sampler s(filter::linear, address::clamp_to_edge);"
"fragment half4 reto(V i [[stage_in]], texture2d<half> a [[texture(0)]]) { return a.sample(s, i.t); }"
"fragment half4 ruido(V i [[stage_in]]) { uint2 q = uint2(i.p.xy); uint h = q.x * 374761393u + q.y * 668265263u; h = (h ^ (h >> 13)) * 1274126177u; h ^= h >> 16; return half4(unpack_unorm4x8_to_half(h)); }"
"fragment half4 deitado(V i [[stage_in]], texture2d<half> a [[texture(0)]]) { return a.sample(s, i.t.yx); }"
"fragment half4 borrao(V i [[stage_in]], texture2d<half> a [[texture(0)]]) { half4 c = 0; for (int k = -6; k <= 6; k++) c += a.sample(s, i.t + float2(0, k * 9) / float2(a.get_width(), a.get_height())); return c / 13; }";
int main(int c, char **v) { @autoreleasepool { int n = c > 1 ? atoi(v[1]) : 40; if (n < 4 || n > 400) n = 40; id<MTLDevice> d = nil; NSError *e = nil;
  for (id<MTLDevice> x in MTLCopyAllDevices()) if (x.lowPower || [x.name containsString:@"Intel"]) d = x;
  if (!d) return puts("sem GPU da Intel"), 1;
  id<MTLLibrary> l = [d newLibraryWithSource:src options:nil error:&e]; if (!l) return printf("%s\n", e.description.UTF8String), 1;
  MTLTextureDescriptor *t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:3840 height:2160 mipmapped:NO]; t.storageMode = MTLStorageModePrivate; t.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
  id<MTLTexture> a[4]; for (int i = 0; i < 4; i++) a[i] = [d newTextureWithDescriptor:t]; id<MTLCommandQueue> q = [d newCommandQueue]; double g[400];
  NSArray *nome = @[@"ruido", @"reto", @"deitado", @"borrao", @"copia"];
  for (NSString *f in nome) { id<MTLRenderPipelineState> p = nil; if (![f isEqual:@"copia"]) { MTLRenderPipelineDescriptor *r = [MTLRenderPipelineDescriptor new]; r.vertexFunction = [l newFunctionWithName:@"v"]; r.fragmentFunction = [l newFunctionWithName:f]; r.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm; p = [d newRenderPipelineStateWithDescriptor:r error:&e]; if (!p) return printf("%s\n", e.description.UTF8String), 1; }
    for (int k = -4; k < n; k++) { @autoreleasepool { id<MTLCommandBuffer> b = [q commandBuffer]; id<MTLTexture> de = a[(k + 4) % 4], para = a[(k + 5) % 4];
      if (!p) { id<MTLBlitCommandEncoder> x = [b blitCommandEncoder]; [x copyFromTexture:de toTexture:para]; [x endEncoding]; }
      else { MTLRenderPassDescriptor *r = [MTLRenderPassDescriptor new]; r.colorAttachments[0].texture = para; r.colorAttachments[0].loadAction = MTLLoadActionDontCare; r.colorAttachments[0].storeAction = MTLStoreActionStore; id<MTLRenderCommandEncoder> x = [b renderCommandEncoderWithDescriptor:r]; [x setRenderPipelineState:p]; [x setFragmentTexture:de atIndex:0]; [x drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [x endEncoding]; }
      [b commit]; [b waitUntilCompleted]; if (b.error) return printf("erro %s\n", b.error.description.UTF8String), 1; if (k >= 0) g[k] = (b.GPUEndTime - b.GPUStartTime) * 1e3; } }
    qsort(g, n, 8, cmp); if (![f isEqual:@"ruido"]) printf("%s %.3f ms (%.3f-%.3f)  ", f.UTF8String, g[n / 2], g[n / 4], g[n * 3 / 4]); }
  puts(""); } }
