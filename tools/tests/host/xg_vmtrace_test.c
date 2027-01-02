/* Memory given back is held and looked at (shim/include/xg_vmtrace.h, the code itself): time and memory are made up. */
#include <errno.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
typedef unsigned int u_int; typedef unsigned long u_long;
#undef PAGE_SIZE
#define PAGE_SIZE 4096ul
#define ptoa(x) ((uint64_t)(x) << 12)
enum { XG_RUN_PAGES = 1, XG_RUN_KMEM };
#define atomic_load_int(p) __atomic_load_n(p, __ATOMIC_RELAXED)
#define atomic_load_acq_int(p) __atomic_load_n(p, __ATOMIC_ACQUIRE)
#define atomic_store_rel_int(p, v) __atomic_store_n(p, v, __ATOMIC_RELEASE)
#define atomic_fetchadd_long(p, v) __atomic_fetch_add(p, (u_long)(v), __ATOMIC_ACQ_REL)
static int atomic_cmpset_int(volatile u_int *p, u_int o, u_int n) { return __atomic_compare_exchange_n(p, &o, n, 0, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE); }
struct mtx { int held; };
#define MTX_DEF 0
#define mtx_init(m, a, b, c) ((m)->held = 0)
static void lk(struct mtx *m) { if (m->held++) { puts("FAIL deadlock"); exit(4); } }
#define mtx_lock(m) lk(m)
#define mtx_unlock(m) ((m)->held--)
struct task { void (*f)(void *, int); }; struct taskqueue { int queued; }; static struct taskqueue the_q; typedef void callout_func_t(void *); struct callout { callout_func_t *f; };
#define TASK_INIT(t, p, fn, a) ((t)->f = (fn))
#define M_WAITOK 1
#define PWAIT 0
#define taskqueue_thread_enqueue NULL
#define taskqueue_create(a, b, c, d) (&the_q)
#define taskqueue_start_threads(a, b, c, d) 0
#define taskqueue_enqueue(q, t) ((q)->queued = 1)
#define callout_init(c, x) ((c)->f = NULL)
#define SBT_1S (1ll << 32)
#define callout_reset_sbt(c, s, p, fn, arg, fl) ((c)->f = (fn))
typedef void *xg_vm_xmem_t; typedef struct vm_page { uint64_t phys_addr; } *vm_page_t;
struct xg_vm_run { uint64_t pa; u_long npages; int kind; xg_vm_xmem_t xm; char *kva; struct xg_vm_run *pnext; uint64_t tr_at; bool tr_bad; struct vm_page pages[]; };
static uint64_t now_ns = 1; static unsigned long long xg_pgstat_now(void) { return now_ns; }
static int released; static void xg_vm_x_release(xg_vm_xmem_t x) { released++; free(x); }
static char line[400]; static int lines;
#define printf(...) (snprintf(line, sizeof line, __VA_ARGS__), lines += !!strstr(line, "LATE"))
#define free(p, t) (free)(p)
#undef free
static void run_free(void *p) { (free)(p); }
#define free(p, ...) run_free(p)
#include "xg_vmtrace.h"
#undef printf
static int bad; static void ve(const char *n, bool ok) { printf("%s %s%s%s\n", ok ? "ok" : "FAIL", n, ok ? "" : ": ", ok ? "" : line); bad |= !ok; }
static uint64_t next_pa = 0x180000000ull;
static struct xg_vm_run *mk(u_long n, bool loose) { struct xg_vm_run *r = calloc(1, sizeof *r + n * sizeof r->pages[0]); r->npages = n; r->kind = XG_RUN_PAGES; r->xm = r->kva = aligned_alloc(4096, n * 4096); memset(r->kva, 7, n * 4096);
    for (u_long i = 0; i < n; i++) r->pages[i].phys_addr = next_pa + (loose ? (n - 1 - i) * 3 : i) * 4096; next_pa += n * 4096 * 4; r->pa = r->pages[0].phys_addr; return r; }
static void second(void) { now_ns += 1000000000ull; if (xg_tr_tick.f) { callout_func_t *f = xg_tr_tick.f; xg_tr_tick.f = NULL; f(NULL); } if (the_q.queued) { the_q.queued = 0; xg_tr_task.f(NULL, 1); } }
int main(void) {
    struct xg_vm_run *r = mk(16, false), *a, *b;
    ve("off: nothing is held", !xg_tr_put(r)); ve("a late write on purpose needs it on", xg_vm_trace_set(2) == EINVAL); ve("on", xg_vm_trace_set(1) == 0);
    r->kind = XG_RUN_KMEM; ve("only object memory", !xg_tr_put(r)); r->kind = XG_RUN_PAGES;
    for (int i = 0; i < 50; i++) xg_tr_put(mk(i % 2 ? 16 : 1, i % 3 == 0)); for (int i = 0; i < 9; i++) second();
    ve("held for ten seconds", released == 0 && xg_vm_trace_pages == 25 * 17); second(); second(); ve("then given back, all of it, none called written", released == 50 && xg_vm_trace_pages == 0 && xg_vm_trace_bad == 0);
    ve("the tick goes on while it is on", xg_tr_tick.f != NULL);
    released = 0; xg_tr_put(a = mk(16, false)); xg_tr_put(b = mk(16, true)); memset(b->kva + 5 * 4096 + 64, 0, 256); second(); second();
    ve("a write in the first second: found after one, with its physical address", lines == 1 && strstr(line, "32 words in 1 pages (32 of them zero)") && strtoull(strstr(line, "0x"), 0, 16) == b->pages[5].phys_addr + 64);
    for (int i = 0; i < 12; i++) second(); ve("said once, that memory is not given back, the other is", lines == 1 && released == 1 && xg_vm_trace_bad == 1);
    released = 0; xg_tr_put(a = mk(16, false)); for (int i = 0; i < 6; i++) second(); a->kva[4096 * 16 - 1] ^= 1; for (int i = 0; i < 6; i++) second();
    ve("one bit in the last byte, six seconds late", lines == 2 && released == 0 && xg_vm_trace_bad == 2 && strstr(line, "1 words in 1 pages (0 of them zero)"));
    xg_tr_put(mk(16, false)); ve("a late write on purpose", xg_vm_trace_set(2) == 0); second(); second(); ve("is found", lines == 3); for (int i = 0; i < 12; i++) second();
    released = 0; for (int i = 0; i < 9000; i++) xg_tr_put(mk(16, false)); second(); ve("above 512 MB the oldest go back sooner", released == 9000 - 8192 && xg_vm_trace_pages == 131072);
    xg_vm_trace_set(0); second(); ve("off again: all of it goes back at once and the tick ends", released == 9000 && xg_vm_trace_pages == 0 && !xg_tr_head && !xg_tr_tail && !xg_tr_new && !xg_tr_tick.f);
    return bad;
}
