// quadros <por segundo> <segundos>: janelinha no canto que muda de cor nesse ritmo; faz o macOS compor e trocar quadros sem Safari.
#import <Cocoa/Cocoa.h>
#import <QuartzCore/QuartzCore.h>
int main(int c, char **v) { @autoreleasepool {
  double f = c > 1 ? atof(v[1]) : 60, s = c > 2 ? atof(v[2]) : 5; [NSApplication sharedApplication]; [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
  NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(20, 20, 640, 360) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
  w.level = NSFloatingWindowLevel; w.ignoresMouseEvents = YES; NSView *x = w.contentView; x.wantsLayer = YES; [w orderFrontRegardless];
  __block int n = 0; dispatch_source_t t = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, DISPATCH_TIMER_STRICT, dispatch_get_main_queue());
  dispatch_source_set_timer(t, DISPATCH_TIME_NOW, (uint64_t)(NSEC_PER_SEC / f), 0);
  dispatch_source_set_event_handler(t, ^{ n++; [CATransaction begin]; [CATransaction setDisableActions:YES]; x.layer.backgroundColor = [NSColor colorWithHue:(n % 240) / 240.0 saturation:.5 brightness:.6 alpha:1].CGColor; [CATransaction commit]; });
  dispatch_resume(t); dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(s * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ exit(0); }); [NSApp run]; } return 0; }
