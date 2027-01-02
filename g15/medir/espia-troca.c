// espia <segundos>: le os contadores da troca de quadro a cada 4 ms; por quadro novo, quanto levou da ordem a tela e quanto disso foi a espera normal.
#include <stdio.h>
#include <stdlib.h>
#include <sys/sysctl.h>
#include <time.h>
#include <unistd.h>
static long long g(const char *n) { char b[16] = {0}; size_t l = sizeof b; if (sysctlbyname(n, b, &l, 0, 0)) return -1; return l == 8 ? *(long long *)b : *(int *)b; }
static int cmp(const void *a, const void *b) { return *(int *)a - *(int *)b; }
int main(int c, char **v) { double s = c > 1 ? atof(v[1]) : 5; struct timespec t0, t; clock_gettime(CLOCK_MONOTONIC, &t0); static int F[9000], X[9000]; int n = 0, m = 0, curto = 0; long long u = g("debug.xeaccel_iop_xe_flip_ok"), u0 = u, spin = 0;
  do { long long k = g("debug.xeaccel_iop_xe_flip_ok"); if (k != u && n < 9000) { u = k; int f = (int)g("debug.xeaccel_iop_xe_flip_us"), w = (int)g("debug.xeaccel_iop_vbl_wait_us"); spin += g("debug.xeaccel_iop_vbl_spin_us"); F[n] = f; X[n] = f - w; if (f - w > 200) m++; if (w < 20) curto++; n++; }
    usleep(4000); clock_gettime(CLOCK_MONOTONIC, &t); } while (t.tv_sec - t0.tv_sec + (t.tv_nsec - t0.tv_nsec) / 1e9 < s);
  if (!n) { puts("nenhum quadro"); return 1; } qsort(F, n, sizeof *F, cmp); qsort(X, n, sizeof *X, cmp);
  printf("%lld quadros | ordem -> tela: mediana %d us, p90 %d | alem da espera normal: mediana %d us, p90 %d, em %d%% dos quadros | espera voltou na hora em %d%% | giro na espera %lld us\n", u - u0, F[n/2], F[n*9/10], X[n/2], X[n*9/10], m*100/n, curto*100/n, spin/n); return 0; }
