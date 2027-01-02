/*
 * The kernel's kept mappings of a process's pages (shim/src/fbsd/xg_vm.c and shim/include/xg_hold.h, the code itself).
 * The rule: when a page's wiring goes back to IOKit, or a page belongs to a new run, no kept mapping of it is left.
 */
#include <pthread.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
typedef unsigned int u_int; typedef unsigned long u_long; typedef uint64_t vm_paddr_t; typedef uint64_t vm_offset_t; typedef uint64_t vm_size_t;
#undef PAGE_SIZE
#undef PAGE_MASK
#define PAGE_SIZE 4096ul
#define PAGE_MASK 4095ul
#define trunc_page(x) ((x) & ~PAGE_MASK)
#define ptoa(x) ((uint64_t)(x) << 12)
#define atop(x) ((uint64_t)(x) >> 12)
#define MIN(a, b) ((a) < (b) ? (a) : (b))
#define VPRC_WIRE_COUNT(c) (c)
#define VM_MEMATTR_DEFAULT 0
#define XG_VM_CACHE_DEFAULT 0
#define XG_RUN_PAGES 1
#define XG_RUN_FICT 3
#define XG_RUN_USER 4
#define XG_RUN_PART 5
#define xg_vm_loose_remove(r, n) panic("a loose chunk")
#define xg_tr_put(r) false	/* xg_vmtrace.h has its own test */
#define XG_KM_PAGES 4
#define XG_KM_PMAP 5
#define XG_PG_RUN_FREE 0
#define EBUSY 16
#define M_WAITOK 1
#define M_ZERO 2
#define panic(...) do { fprintf(stderr, "PANIC " __VA_ARGS__); fputc('\n', stderr); _exit(3); } while (0)
#define pause(a, b) usleep(1)
#define atomic_fetchadd_int(p, v) __atomic_fetch_add(p, (u_int)(v), __ATOMIC_ACQ_REL)
#define atomic_fetchadd_long(p, v) __atomic_fetch_add(p, (u_long)(v), __ATOMIC_ACQ_REL)
#define atomic_add_int(p, v) ((void)atomic_fetchadd_int(p, v))
#define atomic_add_long(p, v) ((void)atomic_fetchadd_long(p, v))
#define atomic_subtract_long(p, v) ((void)__atomic_fetch_sub(p, (u_long)(v), __ATOMIC_ACQ_REL))
#define atomic_load_int(p) __atomic_load_n(p, __ATOMIC_ACQUIRE)
#define atomic_fcmpset_int(p, o, n) __atomic_compare_exchange_n(p, o, n, false, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE)
static struct { int td_critnest; } td0; 
#define curthread (&td0)
static unsigned long long xg_pgstat_now(void) { return 0; }
static void xg_pgstat_add(int k, unsigned long long t, u_long n) { (void)k; (void)t; (void)n; }
static pthread_mutex_t xg_vm_mtx = PTHREAD_MUTEX_INITIALIZER;
#define mtx_lock pthread_mutex_lock
#define mtx_unlock pthread_mutex_unlock
typedef struct vm_page { struct { struct { void *slab, *zone; } uma; } plinks; uint64_t phys_addr; volatile u_int ref_count; uint8_t pool; char rest[72]; } *vm_page_t;

/* the memory: which pages a process has wired, and how many kernel mappings each has */
#define NP 4096
static int wired[NP], mapped[NP]; static long live, maps, holds;
enum { X_MAP = 1, X_HOLD, X_RUN };
struct xmem { int what; u_long page, n; const unsigned long long *pa; };
typedef struct xmem *xg_vm_xmem_t;
struct xg_vm_hold { xg_vm_xmem_t xm; volatile u_int refs; };
struct xg_vm_run { uint64_t pa; u_long npages; volatile u_long nlive; int kind; xg_vm_xmem_t xm; char *kva; union { struct xg_vm_hold *hold; struct xg_vm_run *part, *whole; }; struct xg_vm_slab *slab; struct xg_vm_run *pnext; struct vm_page pages[]; };
struct xg_vm_kmap { uint64_t kva; vm_size_t size; int kind; vm_paddr_t pa; xg_vm_xmem_t xm; struct xg_vm_run *run; vm_paddr_t *pas; void *subs; };
static void *xmalloc(size_t n) { __atomic_fetch_add(&live, 1, __ATOMIC_RELAXED); return calloc(1, n); }
static void xfree(void *p) { if (p) __atomic_fetch_sub(&live, 1, __ATOMIC_RELAXED); free(p); }
static void xg_vm_x_release(xg_vm_xmem_t x) {
	if (x == NULL) return;
	if (x->what == X_MAP) { if (__atomic_fetch_sub(&mapped[x->page], 1, __ATOMIC_ACQ_REL) < 1) panic("a mapping released twice");	/* two may race to map a page: the loser gives its own back */ __atomic_fetch_sub(&maps, 1, __ATOMIC_RELAXED); }
	if (x->what == X_HOLD) for (u_long i = 0; i < x->n; i++) {
		if (__atomic_fetch_sub(&wired[atop(x->pa[i])], 1, __ATOMIC_ACQ_REL) == 1 && __atomic_load_n(&mapped[atop(x->pa[i])], __ATOMIC_ACQUIRE) != 0)
			panic("page %llu goes back to its process still mapped in the kernel", (unsigned long long)atop(x->pa[i])); }
	if (x->what == X_HOLD) { free((void *)x->pa); __atomic_fetch_sub(&holds, 1, __ATOMIC_RELAXED); }
	if (x->what == X_RUN) for (u_long i = 0; i < x->n; i++) if (mapped[x->page + i] != 0) panic("pmap_recycle_page: page %lu is referenced", x->page + i);
	free(x); }
#define KVA(page) (0x100000000ull + ptoa(page) * 16)
static xg_vm_xmem_t xg_vm_x_map_phys(uint64_t pa, uint64_t n, int c, void **kva) { (void)n; (void)c; xg_vm_xmem_t x = calloc(1, sizeof *x);
	static u_long at; x->what = X_MAP; x->page = atop(pa); __atomic_fetch_add(&mapped[x->page], 1, __ATOMIC_ACQ_REL); __atomic_fetch_add(&maps, 1, __ATOMIC_RELAXED);
	*kva = (void *)KVA(__atomic_fetch_add(&at, 1, __ATOMIC_RELAXED) % (NP * 4)); return x; }
#define malloc(n, t, f) xmalloc(n)
#define free(p, t) xfree(p)

/* the tables: arrays in place of the tries, with the same "no memory for a node" answer when asked */
static int nomem;
static struct xg_vm_run *tab[NP], *xg_vm_runs;
static struct xg_vm_run *le(uint64_t pa) { for (long i = (long)MIN(atop(pa), NP - 1); i >= 0; i--) if (tab[i]) return tab[i]; return NULL; }
static struct xg_vm_run *ge(uint64_t pa) { for (u_long i = atop(pa); i < NP; i++) if (tab[i]) return tab[i]; return NULL; }
#define XG_VM_RUN_PCTRIE_LOOKUP_LE(t, pa) ((void)(t), le(pa))
#define XG_VM_RUN_PCTRIE_LOOKUP_GE(t, pa) ((void)(t), ge(pa))
#define XG_VM_RUN_PCTRIE_INSERT(t, r) ((void)(t), tab[atop((r)->pa)] = (r), 0)
#define XG_VM_RUN_PCTRIE_REMOVE(t, pa) (tab[atop(pa)] = NULL)
struct xg_vm_pmap { uint64_t pa; void *kva; xg_vm_xmem_t xm; struct xg_vm_kmap *km; struct xg_vm_pmap *next; };
static struct xg_vm_pmap *pt[NP], *xg_vm_pmaps;
static struct xg_vm_pmap *pge(uint64_t pa) { for (u_long i = atop(pa); i < NP; i++) if (pt[i]) return pt[i]; return NULL; }
#define XG_VM_PMAP_PCTRIE_LOOKUP(t, pa) ((void)(t), pt[atop(pa)])
#define XG_VM_PMAP_PCTRIE_LOOKUP_GE(t, pa) ((void)(t), pge(pa))
#define XG_VM_PMAP_PCTRIE_INSERT(t, p) ((void)(t), pt[atop((p)->pa)] = (p), 0)
#define XG_VM_PMAP_PCTRIE_REMOVE(t, pa) (pt[atop(pa)] = NULL)
#define NK (NP * 4)
static struct xg_vm_kmap *kt[NK], *xg_vm_kmaps; static long kmaps;
static u_long ki(uint64_t kva) { return (kva - KVA(0)) / (PAGE_SIZE * 16); }
static int kins(struct xg_vm_kmap *k) { if (nomem && rand() % 4 == 0) return 12; if (kt[ki(k->kva)]) panic("two mappings at one address"); kt[ki(k->kva)] = k; kmaps++; return 0; }
#define XG_VM_KMAP_PCTRIE_INSERT(t, k) ((void)(t), kins(k))
#define XG_VM_KMAP_PCTRIE_REMOVE(t, kva) (kmaps--, kt[ki(kva)] = NULL)
static struct xg_vm_kmap *xg_vm_kmap_take(vm_offset_t kva, int kind) { (void)kva; (void)kind; return NULL; }
static void xg_vm_page_init(vm_page_t m, uint64_t pa, int ma) { (void)ma; m->phys_addr = pa; }
static volatile u_long xg_vm_npages; static void xg_vm_init(void) {}
#define XG_LOOSE_HELPERS_ONLY
#include "../../../shim/include/xg_loose.h"
#include "real.c"

static void drop(vm_page_t m) {
	if (xg_vm_page_is_userblk(m)) { xg_vm_user_unwire(m); return; }
	struct xg_vm_run *r = (void *)((char *)m - offsetof(struct xg_vm_run, pages));
	if (atomic_fetchadd_int(&m->ref_count, -1) == 1) xg_vm_run_destroy_now(r); }
/* one hold, as vm_fault_quick_hold_pages makes it: in blocks, or a run for each page */
static void hold(int block, const unsigned long long *pa, int n, vm_page_t *ma) {
	struct xg_vm_hold *h = malloc(sizeof *h, 0, 0); xg_vm_xmem_t x = calloc(1, sizeof *x); unsigned long long *c = calloc((size_t)n, sizeof *c); int other; u_long runs = 0;
	memcpy(c, pa, (size_t)n * sizeof *c); x->what = X_HOLD; x->n = (u_long)n; x->pa = c; h->refs = 1; h->xm = x; __atomic_fetch_add(&holds, 1, __ATOMIC_RELAXED);
	for (int i = 0; i < n; i++) __atomic_fetch_add(&wired[atop(pa[i])], 1, __ATOMIC_ACQ_REL);
	if (block) { if (xg_vm_hold_blocks(h, pa, n, ma, &other, &runs) != n) panic("a page is missing"); }
	else for (int i = 0; i < n;) { mtx_lock(&xg_vm_mtx); struct xg_vm_run *r = le(pa[i]); bool ok = false;
		if (r && pa[i] < r->pa + ptoa(r->npages)) { ma[i] = &r->pages[atop(pa[i] - r->pa)]; ok = xg_vm_user_rewire(r, ma[i]); mtx_unlock(&xg_vm_mtx); }
		else { mtx_unlock(&xg_vm_mtx); r = malloc(sizeof *r + sizeof(struct vm_page), 0, 0); r->pa = pa[i]; r->npages = r->nlive = 1; r->kind = XG_RUN_USER; r->hold = h;
			xg_vm_page_init(&r->pages[0], pa[i], 0); r->pages[0].ref_count = 1; atomic_add_int(&h->refs, 1);
			if (xg_vm_run_insert(r) == 0) { ma[i] = &r->pages[0]; ok = true; } else { atomic_fetchadd_int(&h->refs, -1); free(r, 0); } }
		if (ok) i++; else usleep(1); }
	xg_vm_hold_put(h); }
static void touch(uint64_t pa) { char *a = xg_vm_phys_to_kva(pa + 24), *b = xg_vm_phys_to_kva(pa);
	if (a != b + 24) panic("the same page at two addresses"); if (__atomic_load_n(&mapped[atop(pa)], __ATOMIC_ACQUIRE) < 1) panic("the page is not mapped"); }
static void *thread(void *a) {
	unsigned s = (unsigned)(uintptr_t)a * 7919 + 1; enum { V = 4, M = 200 }; static _Thread_local vm_page_t ma[V][M]; int nn[V] = {0}; unsigned long long pa[M];
	for (int t = 0; t < 1500; t++) { int v = rand_r(&s) % V;
		if (nn[v]) { for (int i = 0; i < nn[v]; i++) drop(ma[v][i]); nn[v] = 0; continue; }
		int n = 1 + (int)(rand_r(&s) % M); u_long base = 1 + rand_r(&s) % 900; for (int i = 0; i < n; i++) pa[i] = ptoa(base + (u_long)i);
		hold(rand_r(&s) % 3 != 0, pa, n, ma[v]); nn[v] = n;
		for (int k = 0; k < 6; k++) touch(ma[v][rand_r(&s) % (unsigned)n]->phys_addr); }
	for (int v = 0; v < V; v++) for (int i = 0; i < nn[v]; i++) drop(ma[v][i]);
	return NULL; }
static void clean(const char *what) {
	int runs = 0; for (int i = 0; i < NP; i++) runs += tab[i] != NULL;
	if (runs || holds || maps || kmaps || live || xg_vm_kept_n || xg_vm_kept_made != xg_vm_kept_back)
		panic("%s: left over: runs %d holds %ld mappings %ld addresses %ld memory %ld kept %u made %lu back %lu", what, runs, holds, maps, kmaps, live, xg_vm_kept_n, xg_vm_kept_made, xg_vm_kept_back);
	printf("ok   %s\n", what); }
int main(void) {
	unsigned long long pa[64]; vm_page_t ma[64], mb[64];
	for (int i = 0; i < 64; i++) pa[i] = ptoa(100 + i);
	for (int b = 0; b < 2; b++) {
		hold(b, pa, 64, ma); touch(pa[3]); touch(pa[3]); touch(pa[63]); if (xg_vm_kept_n != 2) panic("one mapping per page touched");
		for (int i = 0; i < 64; i++) drop(ma[i]);
		clean(b ? "blocks: gone with the last wiring" : "single pages: gone with the last wiring"); }
	hold(1, pa, 64, ma); touch(pa[5]); hold(1, pa, 64, mb); for (int i = 0; i < 64; i++) drop(ma[i]);
	if (xg_vm_kept_n != 1) panic("another hold still uses the page"); touch(pa[5]); for (int i = 0; i < 64; i++) drop(mb[i]);
	clean("held twice: stays for the second hold");
	/* a page of nobody's run, mapped, and then part of a contiguous block IOKit gives to the driver */
	touch(ptoa(14)); touch(ptoa(40)); if (xg_vm_kept_other != 2) panic("not counted as a page of no run");
	struct xg_vm_run *r = malloc(sizeof *r + 16 * sizeof(struct vm_page), 0, 0); xg_vm_xmem_t x = calloc(1, sizeof *x); static char kva[16 * 4096];
	x->what = X_RUN; x->page = 0; x->n = 16; r->pa = 0; r->npages = r->nlive = 16; r->kind = XG_RUN_PAGES; r->kva = kva; r->xm = x;
	if (xg_vm_run_insert(r) != 0) panic("the block did not go in"); if (xg_vm_kept_over != 1 || xg_vm_kept_n != 1) panic("over %lu, left %u", xg_vm_kept_over, xg_vm_kept_n);
	if (xg_vm_phys_to_kva(ptoa(14) + 8) != kva + ptoa(14) + 8) panic("the block's own mapping comes first");
	xg_vm_run_destroy_now(r); mtx_lock(&xg_vm_mtx); struct xg_vm_pmap *l = xg_vm_kept_take(0, NP); mtx_unlock(&xg_vm_mtx); xg_vm_kept_release(l);
	clean("a new block over an old mapping");
	for (nomem = 0; nomem < 2; nomem++) { pthread_t t[6]; for (uintptr_t i = 0; i < 6; i++) pthread_create(&t[i], 0, thread, (void *)i); for (int i = 0; i < 6; i++) pthread_join(t[i], 0);
		clean(nomem ? "6 threads, short of memory" : "6 threads"); }
	return 0; }
