// O que o Discord pede ao comecar uma transmissao: sessao H.264 1280x720 com controle de taxa de baixa latencia. Diz o erro, o codificador e se saiu quadro.
//   clang -fobjc-arc -O1 -framework Foundation -framework Metal -framework VideoToolbox -framework CoreMedia -framework CoreVideo g15/medir/enc-baixa-latencia.m -o out/enc-baixa-latencia
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <VideoToolbox/VideoToolbox.h>
static int sai; static size_t bytes;
static void cb(void *r, void *f, OSStatus s, VTEncodeInfoFlags i, CMSampleBufferRef b) { if (!s && b) { sai++; bytes += CMSampleBufferGetTotalSampleSize(b); } }
int main(int c, char **v) { @autoreleasepool { setbuf(stdout, NULL); NSArray *d = MTLCopyAllDevices(); printf("Metal: %lu placas\n", (unsigned long)d.count);
  const struct { const char *n; BOOL baixa, hw; } p[] = { { "comum", NO, NO }, { "comum, exige hardware", NO, YES }, { "baixa latencia", YES, NO }, { "baixa latencia, exige hardware", YES, YES } };
  for (int k = 0; k < 4; k++) for (int h = 0; h < 2; h++) { NSMutableDictionary *e = [NSMutableDictionary new]; if (p[k].baixa) e[(id)kVTVideoEncoderSpecification_EnableLowLatencyRateControl] = @YES;
    if (p[k].hw) e[(id)kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder] = @YES;
    VTCompressionSessionRef s = NULL; sai = 0; bytes = 0; OSStatus r = VTCompressionSessionCreate(NULL, 1280, 720, h ? kCMVideoCodecType_HEVC : kCMVideoCodecType_H264, (__bridge CFDictionaryRef)e, NULL, NULL, cb, NULL, &s); CFStringRef id_ = NULL;
    if (!r) { VTSessionCopyProperty(s, kVTCompressionPropertyKey_EncoderID, NULL, &id_); VTSessionSetProperty(s, kVTCompressionPropertyKey_RealTime, kCFBooleanTrue);
      for (int i = 0; i < 10; i++) { CVPixelBufferRef b = NULL; CVPixelBufferCreate(NULL, 1280, 720, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, (__bridge CFDictionaryRef)@{ (id)kCVPixelBufferIOSurfacePropertiesKey: @{} }, &b);
        VTCompressionSessionEncodeFrame(s, b, CMTimeMake(i, 30), kCMTimeInvalid, NULL, NULL, NULL); CVPixelBufferRelease(b); }
      VTCompressionSessionCompleteFrames(s, kCMTimeInvalid); VTCompressionSessionInvalidate(s); CFRelease(s); }
    printf("%-5s %-32s erro %6d  codificador %s  quadros %d (%zu bytes)\n", h ? "HEVC" : "H.264", p[k].n, (int)r, id_ ? [(__bridge NSString *)id_ UTF8String] : "-", sai, bytes); }
} return 0; }
