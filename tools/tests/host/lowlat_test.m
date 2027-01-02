// Low-latency encoding sessions (video/vt/xelowlat.c). Run by tools/tests/test_lowlat.sh with libnmxvt inserted.
// One file, two programs: with -DMODULE it is the module an app loads late (as Discord does with its voice module).
#import <Foundation/Foundation.h>
#import <VideoToolbox/VideoToolbox.h>
#include <dlfcn.h>
#include <math.h>
typedef struct { OSStatus err; int ours, low, frames, wrong; double psnr; size_t bytes; } Res;
#define W 1280
#define H 720
__attribute__((unused)) static uint8_t luma(int x, int y, int i) { return (uint8_t)(16 + ((x / 4 + y / 3 + i * 5) % 200) + (((x / 64 + y / 48) & 1) ? 10 : 0)); }
#ifdef MODULE
static NSMutableArray *got;
static void encoded(void *r, void *f, OSStatus s, VTEncodeInfoFlags i, CMSampleBufferRef b) { if (!s && b) [got addObject:(__bridge id)b]; }
static double err2; static size_t pix; static int decodedN;
static void decoded(void *r, void *f, OSStatus s, VTDecodeInfoFlags i, CVImageBufferRef b, CMTime pts, CMTime d)
{
    if (s || !b) return;
    CVPixelBufferLockBaseAddress(b, kCVPixelBufferLock_ReadOnly);
    const uint8_t *p = CVPixelBufferGetBaseAddressOfPlane(b, 0); const size_t st = CVPixelBufferGetBytesPerRowOfPlane(b, 0);
    for (int y = 0; y < H; y++) for (int x = 0; x < W; x++) { const double e = (double)p[y * st + x] - luma(x, y, (int)pts.value); err2 += e * e; pix++; }
    CVPixelBufferUnlockBaseAddress(b, kCVPixelBufferLock_ReadOnly); decodedN++;
}
__attribute__((visibility("default"))) Res run(int codec, int w, int h, int low, int kbps)
{ @autoreleasepool {
    Res r = { 0 }; got = [NSMutableArray new]; err2 = 0; pix = 0; decodedN = 0;
    NSMutableDictionary *e = [@{ (id)kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder: @YES } mutableCopy];
    if (low >= 0) e[(id)kVTVideoEncoderSpecification_EnableLowLatencyRateControl] = low == 1 ? @YES : @NO;   // booleans: a number is another request to macOS
    NSDictionary *src = @{ (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange), (id)kCVPixelBufferIOSurfacePropertiesKey: @{} };
    VTCompressionSessionRef s = NULL;
    r.err = VTCompressionSessionCreate(NULL, w, h, codec ? kCMVideoCodecType_HEVC : kCMVideoCodecType_H264, (__bridge CFDictionaryRef)e, (__bridge CFDictionaryRef)src, NULL, encoded, NULL, &s);
    if (r.err) return r;
    CFTypeRef v = NULL;
    if (!VTSessionCopyProperty(s, kVTCompressionPropertyKey_EncoderID, NULL, &v) && v) { r.ours = CFStringHasPrefix(v, CFSTR("org.xegfx.")); CFRelease(v); v = NULL; }
    if (!VTSessionCopyProperty(s, kVTVideoEncoderSpecification_EnableLowLatencyRateControl, NULL, &v) && v) { r.low = CFEqual(v, kCFBooleanTrue); CFRelease(v); }
    // what Discord's encoder sets, in its order
    r.wrong += VTSessionSetProperty(s, kVTCompressionPropertyKey_RealTime, kCFBooleanTrue) != 0;
    r.wrong += VTSessionSetProperty(s, kVTCompressionPropertyKey_ProfileLevel, codec ? kVTProfileLevel_HEVC_Main_AutoLevel : kVTProfileLevel_H264_Main_5_1) != 0;
    r.wrong += VTSessionSetProperty(s, kVTCompressionPropertyKey_AllowFrameReordering, kCFBooleanFalse) != 0;
    r.wrong += VTSessionSetProperty(s, kVTCompressionPropertyKey_AverageBitRate, (__bridge CFNumberRef)@(kbps * 1000)) != 0;
    r.wrong += VTSessionSetProperty(s, kVTCompressionPropertyKey_DataRateLimits, (__bridge CFArrayRef)@[ @(kbps * 1000 * 3 / 2 / 8), @1 ]) != 0;
    r.wrong += VTSessionSetProperty(s, kVTCompressionPropertyKey_ExpectedFrameRate, (__bridge CFNumberRef)@30) != 0;
    r.wrong += VTSessionSetProperty(s, kVTCompressionPropertyKey_MaxKeyFrameInterval, (__bridge CFNumberRef)@7200) != 0;
    r.wrong += VTSessionSetProperty(s, kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration, (__bridge CFNumberRef)@240) != 0;
    for (int i = 0; i < 30 && w == W; i++) {
        CVPixelBufferRef b = NULL; r.wrong += CVPixelBufferPoolCreatePixelBuffer(NULL, VTCompressionSessionGetPixelBufferPool(s), &b) != 0; if (!b) break;
        CVPixelBufferLockBaseAddress(b, 0);
        for (int y = 0; y < H; y++) { uint8_t *p = (uint8_t *)CVPixelBufferGetBaseAddressOfPlane(b, 0) + y * CVPixelBufferGetBytesPerRowOfPlane(b, 0); for (int x = 0; x < W; x++) p[x] = luma(x, y, i); }
        memset(CVPixelBufferGetBaseAddressOfPlane(b, 1), 128, CVPixelBufferGetBytesPerRowOfPlane(b, 1) * H / 2);
        CVPixelBufferUnlockBaseAddress(b, 0);
        r.wrong += VTCompressionSessionEncodeFrame(s, b, CMTimeMake(i, 30), kCMTimeInvalid, NULL, NULL, NULL) != 0; CVPixelBufferRelease(b);
    }
    VTCompressionSessionCompleteFrames(s, kCMTimeInvalid); VTCompressionSessionInvalidate(s); CFRelease(s);
    r.frames = (int)got.count; VTDecompressionSessionRef d = NULL;
    for (id o in got) { CMSampleBufferRef b = (__bridge CMSampleBufferRef)o; r.bytes += CMSampleBufferGetTotalSampleSize(b);
        if (!d) { const VTDecompressionOutputCallbackRecord c = { decoded, NULL };
            r.wrong += VTDecompressionSessionCreate(NULL, CMSampleBufferGetFormatDescription(b), NULL, (__bridge CFDictionaryRef)@{ (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange) }, &c, &d) != 0; }
        if (d) r.wrong += VTDecompressionSessionDecodeFrame(d, b, 0, NULL, NULL) != 0; }
    if (d) { VTDecompressionSessionWaitForAsynchronousFrames(d); VTDecompressionSessionInvalidate(d); CFRelease(d); }
    r.wrong += decodedN != r.frames; r.psnr = pix ? 10 * log10(255.0 * 255.0 / (err2 / pix + 1e-9)) : 0; got = nil;
    return r;
} }
#else
int main(int c, char **v) { @autoreleasepool {
    const int on = atoi(v[1]); int bad = 0, n = 0; Res (*run)(int, int, int, int, int);
    void *h = dlopen(v[2], RTLD_NOW); if (!h || !(run = dlsym(h, "run"))) { printf("FAIL module: %s\n", dlerror()); return 1; }
    const Res p = run(0, W, H, -1, 4000);
    if (!p.ours) { printf("SKIP: no Intel encoder here (error %d)\n", (int)p.err); return 77; }
    #define T(what, ok, r) do { const int k_ = (ok); n++; bad += !k_; printf("%s %s: error %d, ours %d, low latency %d, %d pictures, %zu bytes, %.1f dB, %d wrong\n", k_ ? "ok  " : "FAIL", what, (int)(r).err, (r).ours, (r).low, (r).frames, (r).bytes, (r).psnr, (r).wrong); } while (0)
    T("plain session as before", !p.err && p.ours && !p.low && p.frames == 30 && !p.wrong && p.psnr > 30, p);
    for (int codec = 0; codec < 2; codec++) { const Res r = run(codec, W, H, 1, 4000);
        T(codec ? "HEVC, low latency" : "H.264, low latency", on ? !r.err && r.ours && r.low && r.frames == 30 && !r.wrong && r.psnr > 30 : r.err == -12902, r); }
    const Res no = run(0, W, H, 0, 4000); T("asked for with false: as before", !no.err && no.ours && !no.low && no.frames == 30, no);
    const Res tiny = run(0, 64, 64, 1, 500); T("a size we do not take keeps macOS's answer", tiny.err == -12902, tiny);
    const Res slow = run(0, W, H, 1, 1000); T("a low rate is kept", on ? !slow.err && slow.frames == 30 && slow.bytes < 1000 * 1000 / 8 * 2 : slow.err == -12902, slow);
    printf("%d of %d\n", n - bad, n); return bad != 0;
} }
#endif
