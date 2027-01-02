// A program that keeps the address and the length of environ, and a library that changes the environment after it. -DOLD: with libc's own.
#include "../../../plugin/xg_env.h"
#include <malloc/malloc.h>
#include <pthread.h>
#include <stdio.h>
#ifdef OLD
#define xg_setenv setenv
#define xg_unsetenv unsetenv
#endif
static int bad; static void ck(int ok, const char *w) { printf("%s %s\n", ok ? "ok  " : "FAIL", w); bad += !ok; }
static _Atomic int go = 1; static _Atomic long reads, wrong;
static void *reader(void *a) { (void)a; while (go) { const char *v = getenv("KEEP"); if (!v || strcmp(v, "me")) wrong++; reads++; } return NULL; }
int main(void)
{
    setenv("KEEP", "me", 1); setenv("NVMTL_A", "1", 1); setenv("NVMTL_B", "2", 1); setenv("LAST", "z", 1);   // the array is libc's own now
    char **snap = *_NSGetEnviron(); size_t n = 0; while (snap[n]) n++;
    char **ptr = malloc(n * sizeof *ptr), **txt = malloc(n * sizeof *txt); for (size_t i = 0; i < n; i++) { ptr[i] = snap[i]; txt[i] = strdup(snap[i]); }
    ck(!xg_unsetenv("NVMTL_A") && !getenv("NVMTL_A"), "one taken out");
    ck(!xg_setenv("NMXVT", "1", 1) && !strcmp(getenv("NMXVT"), "1"), "one put in");
    ck(!xg_setenv("NMXVT", "2", 0) && !strcmp(getenv("NMXVT"), "1"), "kept without the overwrite flag");
    ck(!xg_setenv("NVMTL_B", "a much longer value than the one before it", 1) && !strncmp(getenv("NVMTL_B"), "a much", 6), "one replaced");
    char k[16]; for (int i = 0; i < 60; i++) { snprintf(k, sizeof k, "MORE%d", i); xg_setenv(k, "x", 1); }
    ck(getenv("MORE0") && getenv("MORE59") && !strcmp(getenv("LAST"), "z"), "sixty more, and the others still there");
    ck(xg_setenv("a=b", "1", 1) == -1 && xg_setenv("", "1", 1) == -1 && xg_unsetenv("a=b") == -1, "a wrong name is refused");
    { char **was = *_NSGetEnviron(); xg_setenv("NMXVT", "1", 1); xg_unsetenv("NOT_THERE"); ck(was == *_NSGetEnviron(), "nothing to change: the same array"); }
    int same = malloc_size(snap) >= (n + 1) * sizeof *snap; for (size_t i = 0; same && i < n; i++) same = snap[i] == ptr[i] && !strcmp(snap[i], txt[i]);
    ck(same && !snap[n], "what the program kept is as it was");
    { unsigned twice = 0; for (char **e = *_NSGetEnviron(); *e; e++) twice += !strncmp(*e, "NVMTL_B=", 8); ck(twice == 1, "no name twice"); }
    pthread_t t[3]; for (int i = 0; i < 3; i++) pthread_create(t + i, NULL, reader, NULL);
    for (int i = 0; i < 3000; i++) { snprintf(k, sizeof k, "T%d", i % 7); if (i & 1) xg_unsetenv(k); else xg_setenv(k, "y", 1); }
    go = 0; for (int i = 0; i < 3; i++) pthread_join(t[i], NULL);
    ck(reads > 0 && !wrong, "read by three threads meanwhile");
    setenv("AFTER", "1", 1); unsetenv("LAST"); ck(getenv("AFTER") && !getenv("LAST") && getenv("KEEP"), "libc's own calls work after it");
    return bad != 0;
}
