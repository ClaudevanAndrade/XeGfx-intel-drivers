// tela-hz agora: diz a taxa da tela interna. tela-hz [-n] <hz>: passa a essa taxa, na mesma resolucao, e fica assim ate a entrada fechar
// ou levar um sinal; ai volta sozinho ao modo de antes (a troca e so deste programa). -n: so confere se o modo existe, nao troca.
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
#include <signal.h>
#include <unistd.h>
static void nada(int s) {}
static double taxa(CGDirectDisplayID d) { CGDisplayModeRef m = CGDisplayCopyDisplayMode(d); double h = m ? CGDisplayModeGetRefreshRate(m) : 0; if (m) CGDisplayModeRelease(m); return h; }
int main(int c, char **v) { @autoreleasepool {
  int so = c > 2 && !strcmp(v[1], "-n"); if (c < 2) return 1;
  CGDirectDisplayID d = 0, l[8]; uint32_t n = 0; CGGetActiveDisplayList(8, l, &n);
  for (uint32_t i = 0; i < n; i++) if (CGDisplayIsBuiltin(l[i])) d = l[i];
  if (!d || n != 1) { puts("PAREI: deixe so a tela do notebook ligada"); return 1; }
  if (!strcmp(v[1], "agora")) { printf("%.0f\n", taxa(d)); return 0; }
  double hz = atof(v[c - 1]); CGDisplayModeRef a = CGDisplayCopyDisplayMode(d), q = NULL;
  NSArray *t = CFBridgingRelease(CGDisplayCopyAllDisplayModes(d, (__bridge CFDictionaryRef)@{(__bridge id)kCGDisplayShowDuplicateLowResolutionModes: @YES}));
  for (id o in t) { CGDisplayModeRef m = (__bridge CGDisplayModeRef)o;
    if (CGDisplayModeGetPixelWidth(m) == CGDisplayModeGetPixelWidth(a) && CGDisplayModeGetPixelHeight(m) == CGDisplayModeGetPixelHeight(a) && CGDisplayModeGetWidth(m) == CGDisplayModeGetWidth(a)
        && fabs(CGDisplayModeGetRefreshRate(m) - hz) < 1) { q = CGDisplayModeRetain(m); break; } }
  if (!q) { printf("PAREI: a tela nao oferece %.0f Hz nesta resolucao\n", hz); return 1; }
  if (so) { printf("ok %.0f (so conferi)\n", hz); fflush(stdout); char b; while (read(0, &b, 1) > 0); return 0; }
  struct sigaction s = {0}; s.sa_handler = nada; sigaction(SIGTERM, &s, 0); sigaction(SIGINT, &s, 0); sigaction(SIGHUP, &s, 0);   // sem SA_RESTART: o read abaixo solta
  CGDisplayConfigRef cf; CGError e = CGBeginDisplayConfiguration(&cf);
  if (!e) { e = CGConfigureDisplayWithDisplayMode(cf, d, q, NULL); if (e) CGCancelDisplayConfiguration(cf); else e = CGCompleteDisplayConfiguration(cf, kCGConfigureForAppOnly); }
  if (e) { printf("PAREI: a troca falhou (%d)\n", e); return 1; }
  for (int i = 0; i < 20 && fabs(taxa(d) - hz) > 1; i++) usleep(200000);
  if (fabs(taxa(d) - hz) > 1) { puts("PAREI: pedi a troca e a tela nao mudou"); return 1; }
  printf("ok %.0f\n", hz); fflush(stdout);
  char b; while (read(0, &b, 1) > 0);
  CGRestorePermanentDisplayConfiguration(); return 0; } }
