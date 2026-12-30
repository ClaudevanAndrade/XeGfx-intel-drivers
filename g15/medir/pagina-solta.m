// Issues 35 and 54: a buffer over the caller's own pages (newBufferWithBytesNoCopy:, no deallocator) whose pages are
// unmapped while the buffer object is still alive, and which no command of the GPU ever uses. Mesa names every memory of
// the process in each submission; i915 takes the pages at the first one that names the import, does not find them, and the
// whole submission fails with EFAULT: the queue is lost, and in WindowServer the session ends.
//   pagina-solta [rounds] [pages] [alive|before|used] : prints how many rounds failed and the first error
// alive: the pages go before the buffer, with a submission in between (the case above). before: the buffer goes first (the
// right order, control). used: the GPU reads the buffer once before its pages go.
#import <Metal/Metal.h>
#include <stdio.h>
#include <sys/mman.h>
int main(int argc, char **argv) { @autoreleasepool {
    const int rounds = argc > 1 ? atoi(argv[1]) : 10; const size_t n = (size_t)(argc > 2 ? atoi(argv[2]) : 1) * 4096; const char how = argc > 3 ? argv[3][0] : 'a';
    id<MTLDevice> dev = nil;
    for (id<MTLDevice> d in MTLCopyAllDevices()) if ([d.name containsString:@"Intel"] || [d.name containsString:@"UHD"]) dev = d;
    if (!dev) { printf("no Intel GPU\n"); return 2; }
    id<MTLCommandQueue> q = [dev newCommandQueue]; int bad = 0, first = -1; NSString *why = nil;
    id<MTLBuffer> c = [dev newBufferWithLength:4096 options:MTLResourceStorageModeShared];
    for (int r = 0; r < rounds; r++) @autoreleasepool {
        void *p = mmap(NULL, n, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0); memset(p, 1, n);
        id<MTLBuffer> h = [dev newBufferWithBytesNoCopy:p length:n options:MTLResourceStorageModeShared deallocator:nil];
        if (!h) { printf("no buffer\n"); return 2; }
        if (how == 'u') {
            id<MTLCommandBuffer> a = [q commandBuffer]; id<MTLBlitCommandEncoder> l = [a blitCommandEncoder];
            [l copyFromBuffer:h sourceOffset:0 toBuffer:c destinationOffset:0 size:4096]; [l endEncoding]; [a commit]; [a waitUntilCompleted];
        }
        if (how == 'b') h = nil;
        munmap(p, n);
        id<MTLCommandBuffer> z = [q commandBuffer]; id<MTLBlitCommandEncoder> l = [z blitCommandEncoder];
        [l fillBuffer:c range:NSMakeRange(0, 4096) value:(r + 7) & 0xff]; [l endEncoding]; [z commit]; [z waitUntilCompleted];
        const int ok = z.status == MTLCommandBufferStatusCompleted && ((uint8_t *)c.contents)[99] == ((r + 7) & 0xff);
        if (!ok) { bad++; if (first < 0) { first = r; why = z.error.description ?: @"wrong bytes"; } }
        h = nil;
    }
    printf("%s: %s, %zu page(s), rounds %d, failed %d, first at %d %s\n", bad ? "FAILED" : "ok", how == 'u' ? "used" : how == 'b' ? "before" : "alive", n / 4096, rounds, bad, first, why.UTF8String ?: "");
    return bad != 0;
} }
