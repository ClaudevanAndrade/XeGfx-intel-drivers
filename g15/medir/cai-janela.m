// Issues 35, 54 and 21: a window that gives WindowServer as much short-lived memory as it can: pictures of one page (32x32)
// and up, over memory of the program that is unmapped as soon as macOS lets go of it, and IOSurfaces freed at once. Some of
// the layers are never drawn (off the window, removed one frame later), so WindowServer may take their memory without the
// GPU ever using it. Run by cai-tela.sh, which kills it in the middle of a frame.
//   cai-janela [seconds] [place 0-5] [layers]
// clang -fobjc-arc -O1 -framework Cocoa -framework QuartzCore -framework IOSurface g15/medir/cai-janela.m -o out/cai-janela
#import <Cocoa/Cocoa.h>
#import <QuartzCore/QuartzCore.h>
#import <IOSurface/IOSurface.h>
#include <sys/mman.h>
static uint32_t gSeed; static uint64_t gMade;
static uint32_t rnd(uint32_t n) { gSeed = gSeed * 1664525u + 1013904223u; return (gSeed >> 8) % n; }
static void gone(void *i, const void *p, size_t n) { (void)i; munmap((void *)p, n); }
static size_t side(void) { static const size_t s[] = { 32, 32, 32, 64, 128, 256 }; return s[rnd(6)]; }
static id picture(void) {
	const size_t w = side(), n = w * w * 4; gMade++;
	uint8_t *p = mmap(NULL, n, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0); if (p == MAP_FAILED) return nil;
	const uint32_t c = 0xff000000u | rnd(1 << 24); for (size_t i = 0; i < n / 4; i++) ((uint32_t *)p)[i] = c;
	CGDataProviderRef d = CGDataProviderCreateWithData(NULL, p, n, gone); static CGColorSpaceRef s; if (!s) s = CGColorSpaceCreateDeviceRGB();
	CGImageRef m = CGImageCreate(w, w, 8, 32, w * 4, s, kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little, d, NULL, NO, kCGRenderingIntentDefault);
	CGDataProviderRelease(d); return CFBridgingRelease(m);
}
static id surface(void) {
	const size_t w = side(); gMade++;
	IOSurfaceRef s = IOSurfaceCreate((CFDictionaryRef)@{ (id)kIOSurfaceWidth: @(w), (id)kIOSurfaceHeight: @(w), (id)kIOSurfaceBytesPerElement: @4,
		(id)kIOSurfaceBytesPerRow: @(w * 4), (id)kIOSurfacePixelFormat: @((uint32_t)'BGRA') }); if (!s) return nil;
	IOSurfaceLock(s, 0, NULL); memset(IOSurfaceGetBaseAddress(s), (int)rnd(256), IOSurfaceGetAllocSize(s)); IOSurfaceUnlock(s, 0, NULL);
	return CFBridgingRelease(s);
}
int main(int c, char **v) { @autoreleasepool {
	const double secs = c > 1 ? atof(v[1]) : 3; const int at = c > 2 ? atoi(v[2]) % 6 : 0, many = c > 3 ? atoi(v[3]) : 60; gSeed = (uint32_t)getpid() * 2654435761u;
	[NSApplication sharedApplication]; [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];	/* no Dock icon, takes no focus */
	NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(40 + (at % 3) * 380, 80 + (at / 3) * 280, 360, 260) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
	w.opaque = NO; w.backgroundColor = NSColor.clearColor; w.ignoresMouseEvents = YES;
	NSVisualEffectView *g = [[NSVisualEffectView alloc] initWithFrame:NSMakeRect(0, 0, 360, 260)]; g.state = NSVisualEffectStateActive; g.wantsLayer = YES; w.contentView = g;	/* what is behind the window is read too */
	CALayer *root = [CALayer layer]; root.frame = g.bounds; [g.layer addSublayer:root]; NSMutableArray<CALayer *> *fixed = [NSMutableArray array]; __block NSArray<CALayer *> *brief = nil;
	for (int i = 0; i < many; i++) { CALayer *l = [CALayer layer]; l.frame = CGRectMake((i % 10) * 36, (i / 10) * 36, 32, 32); if (i % 7 == 6) l.frame = CGRectMake(5000, 5000, 32, 32); [root addSublayer:l]; [fixed addObject:l]; }
	[w orderFrontRegardless];
	NSTimer *t = [NSTimer timerWithTimeInterval:1 / 120. repeats:YES block:^(NSTimer *z) { (void)z; @autoreleasepool {
		[CATransaction begin]; [CATransaction setDisableActions:YES];
		for (CALayer *l in brief) [l removeFromSuperlayer];
		NSMutableArray *n = [NSMutableArray array];
		for (int i = 0; i < 6; i++) { CALayer *l = [CALayer layer]; l.frame = CGRectMake(rnd(340), rnd(240), 20, 20); l.contents = i & 1 ? surface() : picture(); [root addSublayer:l]; [n addObject:l]; }
		brief = n;
		for (int i = 0; i < 12; i++) fixed[rnd((uint32_t)fixed.count)].contents = rnd(3) ? picture() : surface();
		[CATransaction commit]; } }];
	[NSRunLoop.mainRunLoop addTimer:t forMode:NSRunLoopCommonModes];
	[NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:secs]];
	printf("janela %d: %llu imagens em %.1f s\n", at, gMade, secs); return 0;
} }
