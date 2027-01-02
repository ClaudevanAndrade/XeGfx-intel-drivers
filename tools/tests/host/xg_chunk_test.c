/* A block of 16 pages entering an object while memory runs out (shim/src/fbsd/xg_vm.c, the code itself: real.c is cut from it by
 * tools/tests/test_xg_chunk.sh). The tree of the object, the runs and IOKit are stand-ins; the insert is made to fail at each position in turn. */
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "xg_pgstat.h"
typedef unsigned int u_int; typedef unsigned long u_long, vm_paddr_t, vm_pindex_t; typedef int vm_memattr_t;
#define panic(...) do { fprintf(stderr, "PANIC " __VA_ARGS__); fputc('\n', stderr); exit(3); } while (0)
#define atomic_load_int(p) (*(p))
#define atomic_load_acq_int(p) (*(p))
#define atomic_fetchadd_long(p, v) (*(p) += (u_long)(v), *(p) - (u_long)(v))
#define ptoa(x) ((u_long)(x) << 12)
#undef PAGE_SIZE
#define PAGE_SIZE 4096ul
enum { VM_ALLOC_NOWAIT = 1, VM_ALLOC_WAITOK = 2, VM_ALLOC_WAITFAIL = 4, VM_ALLOC_NOBUSY = 8, VM_ALLOC_IGN_SBUSY = 16, VM_ALLOC_NOCREAT = 256, PG_ZERO = 2, VM_ALLOC_WIRED = 32, VM_ALLOC_ZERO = 64, VM_ALLOC_SBUSY = 128, VM_ALLOC_NOFREE = 1024 };
enum { OBJT_SWAP = 1, OBJ_UNMANAGED = 1, PG_FICTITIOUS = 1, VPO_UNMANAGED = 4, VM_PAGE_BITS_ALL = 0xff, XG_RUN_PAGES = 1, XG_RUN_FICT, XG_RUN_PART };
#define VPRC_OBJREF 0x80000000u
#define VPB_UNBUSIED 1u
#define VPB_CURTHREAD_EXCLUSIVE 2u
#define VPB_SHARERS_WORD(n) (4u * (n) + 1)
enum { N = 64 };
typedef struct vm_page { struct vm_object *object; u_long pindex, phys_addr; u_int ref_count, busy_lock; int flags, oflags; uint8_t valid; } *vm_page_t;
struct tree { vm_page_t at[N]; };
typedef struct vm_object { struct tree rtree; int type, flags, memattr; u_long size; long resident_page_count; } *vm_object_t;
struct pctrie_iter { struct tree *t; int resets; };
#define atop(x) ((u_long)(x) >> 12)
struct xg_vm_run { u_long npages; u_long nlive, pa; int kind; bool dead; char *kva; struct xg_vm_run *part, *whole; struct vm_page pages[16]; };
#define XG_LOOSE_HELPERS_ONLY
#include "xg_loose.h"
struct xg_pgstat xg_pgstat[XG_PG_N]; unsigned long long xg_pgstat_now(void) { return 0; }
int xg_vm_chunk = 16, xg_vm_guard, xg_vm_loose; static int empty_store; static int xg_pool_state = 2, xg_pool_mb;
static struct xg_vm_run *runs[256]; static int nruns, destroyed, left = -1, inserts;	/* left: inserts that still find memory for their node, -1 all */
static struct xg_vm_run *run(int n) { struct xg_vm_run *r = calloc(1, sizeof *r); r->npages = r->nlive = (u_long)n; r->kind = XG_RUN_PAGES;
	for (int i = 0; i < n; i++) { r->pages[i].phys_addr = ((u_long)(nruns + 1) << 16) | ptoa(i); r->pages[i].busy_lock = VPB_UNBUSIED; r->pages[i].oflags = VPO_UNMANAGED; } runs[nruns++] = r; return r; }
static struct xg_vm_run *xg_vm_run_find(u_long pa) { u_long i = (pa >> 16) - 1; return i < (u_long)nruns && !runs[i]->dead ? runs[i] : NULL; }
static void xg_vm_run_destroy(struct xg_vm_run *r) { if (r->dead) panic("run destroyed twice"); r->dead = true; destroyed++; }
static vm_page_t xg_vm_pool_take(int c, int ma) { (void)ma; return empty_store ? NULL : run(c)->pages; }
static int loose_asked; static vm_page_t xg_vm_loose_pages(int c, int ma) { (void)ma; loose_asked++; return run(c)->pages; }
static vm_page_t vm_page_alloc_noobj_contig_domain(int d, int req, u_long n, u_long lo, u_long hi, u_long al, u_long bd, int ma) { (void)d; (void)req; (void)lo; (void)hi; (void)al; (void)bd; (void)ma; return run((int)n)->pages; }
static int locked = 1, waits, back;	/* back: the wait after which there is memory again */
static int put(struct tree *t, vm_page_t m) { inserts++; if (!locked) panic("the tree changed without the lock"); if (inserts > 1000) panic("tries for ever with the lock held"); if (t->at[m->pindex]) panic("index %lu is taken", m->pindex); if (left == 0) return 12; if (left > 0) left--; t->at[m->pindex] = m; return 0; }
#define vm_radix_insert(t, m) put(t, m)
#define vm_radix_iter_insert(p, m) put((p)->t, m)
static vm_page_t vm_radix_lookup_ge(struct tree *t, u_long i) { for (; i < N; i++) if (t->at[i]) return t->at[i]; return NULL; }
#define pctrie_iter_reset(p) ((p)->resets++)
#define VM_OBJECT_ASSERT_WLOCKED(o) do { if (!locked) panic("not locked"); } while (0)
#define VM_OBJECT_WLOCK(o) do { if (locked) panic("locked twice"); locked = 1; } while (0)
#define VM_OBJECT_WUNLOCK(o) do { if (!locked) panic("unlocked twice"); locked = 0; } while (0)
#define vm_wait(o) do { if (locked) panic("waits with the lock held"); if (++waits == back) left = -1; } while (0)
#define vm_radix_iter_lookup(p, i) ((p)->t->at[i])
#define xg_vm_trybusy(m, f) (1)
#define xg_vm_grab_sleep(o, m, i, f) (0)
#define pmap_zero_page(m) ((void)0)
#define xg_vm_sunbusy(m) ((void)(m))
#define vm_page_xunbusy(m) ((m)->busy_lock = VPB_UNBUSIED)
#define xg_vm_wire(m) ((m)->ref_count++)
static void xg_vm_page_release(vm_page_t m);
static void vm_page_free(vm_page_t m) { if (m->object) panic("a page still in its object freed here"); xg_vm_page_release(m); }
#include "real.c"
static int bad, checks;
static void is(const char *w, int k, long got, long want) { checks++; if (got != want) { bad++; printf("WRONG %s, memory for %d inserts: %ld, expected %ld\n", w, k, got, want); } }
int main(void) {
	for (int iter = 0; iter < 2; iter++) for (int k = 0; k <= 16; k++) {
		static struct vm_object o; memset(&o, 0, sizeof o); o.type = OBJT_SWAP; o.size = N; struct pctrie_iter it = { &o.rtree, 0 };
		nruns = destroyed = inserts = 0; left = k; memset(xg_pgstat, 0, sizeof xg_pgstat);
		vm_page_t m = xg_vm_alloc_obj(&o, 16, VM_ALLOC_WIRED, iter ? &it : NULL); const int in = k;
		is("the caller's page", k, m != NULL, k > 0); is("pages in the object", k, o.resident_page_count, in); is("live pages of the run", k, runs[0]->dead ? 0 : (long)runs[0]->nlive, in); is("run destroyed", k, destroyed, k == 0);
		is("tries after the first failure", k, inserts, k < 16 ? k + 1 : 16); is("the iterator starts again", k, it.resets, iter && k > 0);
		for (int i = 0; i < 16; i++) { vm_page_t q = o.rtree.at[16 + i]; is("page in place", k, q == (i < in ? &runs[0]->pages[i] : NULL), 1); vm_page_t p = &runs[0]->pages[i];
			is("its object", k, p->object == (i < in ? &o : NULL), 1); is("its reference", k, (p->ref_count & VPRC_OBJREF) != 0, i < in); is("its data are good", k, p->valid, i > 0 && i < in ? 0xff : 0); is("not busy", k, p->busy_lock, i == 0 && k ? VPB_CURTHREAD_EXCLUSIVE : VPB_UNBUSIED); }
		if (!k) continue;
		/* memory is back: the indexes left out get single pages, and everything goes back */
		left = -1; for (int i = in; i < 16; i++) { is("a page for the rest", k, xg_vm_alloc_obj(&o, 16 + (u_long)i, 0, NULL) != NULL, 1); is("a single one", k, runs[nruns - 1]->npages, 1); }
		is("the block is whole", k, o.resident_page_count, 16);
		for (int i = 0; i < 16; i++) { vm_page_t p = o.rtree.at[16 + i]; o.rtree.at[16 + i] = NULL; xg_vm_remove_done(p); xg_vm_page_release(p); }
		is("all runs back", k, destroyed, nruns); is("none left in the object", k, o.resident_page_count, 0); }
	/* no memory for the node of the first page: who may wait does so without the lock, and gets the page when there is memory */
	for (int c = 1; c <= 16; c += 15) for (int w = 1; w <= 3; w++) { static struct vm_object o; xg_vm_chunk = c;
		for (int f = 0; f < 3; f++) { memset(&o, 0, sizeof o); o.type = OBJT_SWAP; o.size = N; struct pctrie_iter it = { &o.rtree, 0 }; nruns = destroyed = inserts = waits = left = 0; back = w;
			vm_page_t m = vm_page_grab_iter(&o, 16, f == 0 ? VM_ALLOC_WIRED : f == 1 ? VM_ALLOC_NOWAIT : VM_ALLOC_WAITFAIL, &it);
			is("grab: the page", w, m != NULL, f == 0); is("grab: waits", w, waits, f == 0 ? w : f == 1 ? 0 : 1); is("grab: the lock is held again", w, locked, 1);
			is("grab: the iterator starts again", w, it.resets, f == 0 ? w + (c > 1) : f == 1 ? 0 : 1); is("grab: pages in the object", w, o.resident_page_count, f == 0 ? c : 0); is("grab: runs back", w, destroyed, f == 0 ? w : 1); } }
	/* the store is empty: single pages, or with loose chunks a whole one at once */
	xg_vm_chunk = 16; empty_store = 1; xg_vm_guard = 1; xg_pool_mb = 64; left = -1;
	for (xg_vm_loose = 0; xg_vm_loose < 2; xg_vm_loose++) { static struct vm_object o; memset(&o, 0, sizeof o); o.type = OBJT_SWAP; o.size = N; nruns = destroyed = loose_asked = 0; vm_page_t m = xg_vm_alloc_obj(&o, 16, 0, NULL);
		is("empty store: a page", xg_vm_loose, m != NULL, 1); is("empty store: pages in the object", xg_vm_loose, o.resident_page_count, xg_vm_loose ? 16 : 1); is("empty store: loose chunks asked for", xg_vm_loose, loose_asked, xg_vm_loose); }
	printf("%s: %d checks\n", bad ? "FAILED" : "ok", checks); return bad != 0; }
