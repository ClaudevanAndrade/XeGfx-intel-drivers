// The model for test_xg_gone.sh: i915_gem_object_userptr_submit_init() and the empty pages, as they are in the driver.
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#define PAGE_SHIFT 12
#define PAGE_SIZE 4096ul
#define EFAULT 14
#define ENOMEM 12
#define ENXIO 6
#define EAGAIN 35
#define GFP_KERNEL 1
#define __GFP_ZERO 2
#define FOLL_WRITE 1
#define ULONG_MAX (~0ul)
#define XG_PG_UP_HOLD 0
#define XG_PG_UP_SG 1
#define printk(...) ((void)0)
#define ATOMIC_INIT(x) { x }
typedef struct { int v; } atomic_t;
static int atomic_inc_return(atomic_t *a) { return ++a->v; }
struct page { bool own; char data[64]; };
struct note { void *mm; };
struct drm_i915_gem_object { struct { unsigned long size; } base; struct { unsigned long ptr; struct note notifier; unsigned long notifier_seq; struct page **pvec; int page_ref; } userptr; bool ro, has; };
static struct { void *mm; } *current = &(typeof(*current)){ (void *)1 };
static int xg_userptr_ro_count, xg_userptr_gone_count, live, budget, hold, asked;   // hold: what vm_fault_quick_hold_pages answers
static struct page user[64];
static unsigned long long xg_pgstat_now(void) { return 0; }
static void xg_pgstat_add(int a, unsigned long long b, unsigned long c) {}
static struct page *alloc_page(int f) { if (budget-- <= 0) return NULL; struct page *p = malloc(sizeof *p); memset(p->data, f & __GFP_ZERO ? 0 : 0xa5, sizeof p->data); p->own = true; live++; return p; }
static void __free_page(struct page *p) { if (p->own) { live--; free(p); } }
static void unpin_user_pages(struct page **v, long n) { for (long i = 0; i < n; i++) __free_page(v[i]); }
#define kvmalloc_array(n, s, f) malloc((n) * (s))
#define kvfree free
static unsigned long mmu_interval_read_begin(struct note *n) { return 7; }
static bool mmu_interval_read_retry(struct note *n, unsigned long s) { return false; }
static int i915_gem_object_lock_interruptible(struct drm_i915_gem_object *o, void *p) { return 0; }
static void i915_gem_object_unlock(struct drm_i915_gem_object *o) {}
static int i915_gem_object_userptr_unbind(struct drm_i915_gem_object *o) { return 0; }
static bool i915_gem_object_is_readonly(struct drm_i915_gem_object *o) { return o->ro; }
static void i915_gem_object_set_readonly(struct drm_i915_gem_object *o) { o->ro = true; }
static int xg_vm_x_user_ro(unsigned long a, unsigned long n) { return 0; }
static int ____i915_gem_object_get_pages(struct drm_i915_gem_object *o) { o->userptr.page_ref++; o->has = true; return 0; }
static int linux_errno(int count, int nr_pages) {
#include "errno.h"
}
static int pin_user_pages_fast(unsigned long a, int n, unsigned f, struct page **v) {
    if (++asked > 10) { printf("the loop does not end\n"); exit(1); }
    if (hold == 0) for (int i = 0; i < n; i++) v[i] = &user[i];
    return linux_errno(hold == 0 ? n : hold, n); }
#include "real.c"
static int bad;
#define T(c, ...) do { if (!(c)) { bad++; printf("wrong: " __VA_ARGS__); puts(""); } } while (0)
static int once(int answer, unsigned long pages, int memory, struct drm_i915_gem_object *o) {
    memset(o, 0, sizeof *o); o->base.size = pages << PAGE_SHIFT; o->userptr.ptr = 0x2fa20a000; o->userptr.notifier.mm = current->mm; o->userptr.notifier_seq = ULONG_MAX;
    hold = answer; budget = memory; asked = 0; return i915_gem_object_userptr_submit_init(o); }
static void drop(struct drm_i915_gem_object *o) { if (!o->userptr.pvec) return; unpin_user_pages(o->userptr.pvec, o->base.size >> PAGE_SHIFT); free(o->userptr.pvec); }
int main(void) {
    struct drm_i915_gem_object o; int r;
    r = once(0, 8, 99, &o); T(r == 0 && o.has && o.userptr.pvec[3] == &user[3] && !live && !xg_userptr_gone_count, "ordinary memory (%d)", r); drop(&o);
    for (int n = 1; n <= 40; n += 13) {
        const int was = xg_userptr_gone_count; r = once(-2, n, 99, &o); T(r == 0 && o.has, "%d pages gone: the execbuffer fails (%d)", n, r); if (r) continue;
        T(live == n, "%d pages of its own for %d", live, n); T(xg_userptr_gone_count == was + 1, "counted");
        for (int i = 0; i < n; i++) for (int j = 0; j < 64; j++) if (o.userptr.pvec[i]->data[j]) { T(0, "page %d is not empty", i); break; }
        T(i915_gem_object_userptr_submit_init(&o) == 0 && asked == 1, "the next execbuffer asks again"); drop(&o); T(live == 0, "%d pages left", live); live = 0; }
    r = once(-1, 4, 99, &o); T(r == -EFAULT && !o.has && !live && !o.userptr.pvec, "another failure stays one (%d)", r); drop(&o); live = 0;
    r = once(-2, 9, 5, &o); T(r == -ENOMEM && !o.has && !o.userptr.pvec, "no memory for the empty pages (%d)", r); T(live == 0, "%d pages lost with no memory", live);
    if (!bad) puts("ok: memory gone, another failure, no memory"); return bad != 0; }
