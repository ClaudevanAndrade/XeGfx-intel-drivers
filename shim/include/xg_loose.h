/*
 * Loose chunks (debug.xegfx_vm_loose, off by default; -xegfxvmloose). A chunk of 16 pages used to be asked for as one
 * physically contiguous, aligned block. For that macOS searches its whole memory for a free stretch and may move other
 * pages out of the way (kmem_alloc_contig), and only there did a laptop with 64 GB panic (issue 32). A loose chunk is one
 * allocation too, but macOS takes its pages off the list of free pages (kernel_memory_allocate), the way it does for a
 * single page: they are next to each other in the kernel's addresses and anywhere in memory.
 *
 * The chunk is one run, with its page structures in a row, so m + i is still its next page; it is not the next physical
 * one. The table of runs is keyed by physical address, so what goes in there is a small run for each stretch of the
 * chunk (XG_RUN_PART), and whoever finds one asks for its page (xg_vm_run_page) or for the chunk (xg_vm_run_whole). They
 * live in the chunk's own memory: a page that is held keeps both. The GPU loses its 64K pages for these objects.
 *
 * Included by shim/src/fbsd/xg_vm.c after the run table; the host tests use the first part with stand-ins for it.
 */
#ifndef _XG_LOOSE_H_
#define _XG_LOOSE_H_

static inline bool
xg_vm_run_loose(const struct xg_vm_run *r)
{
	return (r->kind == XG_RUN_PAGES && r->part != NULL);
}

/* the run that counts the live pages of what the table gave for an address */
static inline struct xg_vm_run *
xg_vm_run_whole(struct xg_vm_run *r)
{
	return (r != NULL && r->kind == XG_RUN_PART ? r->whole : r);
}

/* the page at pa, which is inside r */
static inline vm_page_t
xg_vm_run_page(struct xg_vm_run *r, vm_paddr_t pa)
{
	u_long i = atop(pa - r->pa);

	return (r->kind == XG_RUN_PART ? &r->whole->pages[atop(r->kva - r->whole->kva) + i] : &r->pages[i]);
}

#ifndef XG_LOOSE_HELPERS_ONLY
u_long xg_vm_loose_made, xg_vm_loose_parts;	/* chunks made, and the stretches they came in */

/* out of the table, the first n pages' stretches; xg_vm_mtx held */
static void
xg_vm_loose_remove(struct xg_vm_run *r, u_long n)
{
	struct xg_vm_run *p = r->part;

	for (u_long i = 0; i < n; i += p->npages, p++)
		XG_VM_RUN_PCTRIE_REMOVE(&xg_vm_runs, p->pa);
}

/* every stretch, or none and an error */
static int
xg_vm_loose_insert(struct xg_vm_run *r)
{
	struct xg_vm_pmap *kept = NULL;
	struct xg_vm_run *p = r->part;
	int error = 0;

	mtx_lock(&xg_vm_mtx);
	for (u_long i = 0; i < r->npages; i += p->npages, p++)
		if ((error = xg_vm_run_enter(p, &kept)) != 0) {
			xg_vm_loose_remove(r, i);
			break;
		}
	mtx_unlock(&xg_vm_mtx);
	xg_vm_kept_release(kept);
	return (error);
}

/* n pages in one allocation, wherever macOS has them, or NULL */
static struct xg_vm_run *
xg_vm_loose_alloc(u_long n)
{
	unsigned long long *pa = malloc(n * sizeof(*pa), M_XGVM, M_NOWAIT | M_ZERO);
	struct xg_vm_kmap *k = malloc(sizeof(*k), M_XGVM, M_NOWAIT | M_ZERO);
	struct xg_vm_run *r, *p = NULL;
	void *kva;

	xg_vm_init();
	r = malloc(sizeof(*r) + n * (sizeof(struct vm_page) + sizeof(struct xg_vm_run)), M_XGVM, M_NOWAIT | M_ZERO);
	if (pa == NULL || k == NULL || r == NULL || (r->xm = xg_vm_x_alloc_loose((unsigned int)n, &kva, pa)) == NULL)
		goto fail;
	r->npages = n;
	r->nlive = n;
	r->kind = XG_RUN_PAGES;
	r->kva = kva;
	r->part = (struct xg_vm_run *)&r->pages[n];
	for (u_long i = 0; i < n; i++) {
		xg_vm_page_init(&r->pages[i], pa[i], VM_MEMATTR_DEFAULT);
		if (p != NULL && pa[i] == p->pa + ptoa(p->npages)) {
			p->npages++;
			continue;
		}
		p = p == NULL ? r->part : p + 1;
		p->pa = pa[i];
		p->npages = 1;
		p->kind = XG_RUN_PART;
		p->kva = r->kva + ptoa(i);
		p->whole = r;
	}
	if (xg_vm_loose_insert(r) != 0)
		goto fail;
	k->kva = (uint64_t)kva;
	k->size = ptoa(n);
	k->kind = XG_KM_PAGES;	/* pmap_kextract takes the addresses from the pages */
	k->run = r;
	if (xg_vm_kmap_insert(k) != 0) {
		mtx_lock(&xg_vm_mtx);
		xg_vm_loose_remove(r, n);
		mtx_unlock(&xg_vm_mtx);
		goto fail;
	}
	atomic_add_long(&xg_vm_npages, n);
	atomic_add_long(&xg_vm_loose_made, 1);
	atomic_add_long(&xg_vm_loose_parts, (u_long)(p - r->part) + 1);
	free(pa, M_XGVM);
	return (r);
fail:
	if (r != NULL && r->xm != NULL)
		xg_vm_x_release(r->xm);
	free(r, M_XGVM);
	free(k, M_XGVM);
	free(pa, M_XGVM);
	return (NULL);
}
#endif
#endif
