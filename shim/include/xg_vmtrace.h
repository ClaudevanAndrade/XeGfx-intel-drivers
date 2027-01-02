/* SPDX-License-Identifier: BSD-2-Clause */
/*
 * debug.xegfx_vm_trace (off by default; -xegfxvmtrace), for issue 32: with the chunks on, a laptop with 64 GB panics in
 * parts of macOS that have nothing to do with the GPU, with kernel data found zeroed. The panic shows who tripped over it,
 * not who wrote. A third-party kext may not add to the panic report, so this looks before it comes to that: object memory
 * that would go back to macOS is filled with a pattern and held for XG_TR_HOLD_S seconds, and looked at after one second and
 * at the end. A write that comes late is then in the ordinary log, with its address and values, and that memory is
 * never given back. No late write and a panic all the same: the memory was damaged by somebody else.
 * Included by xg_vm.c, and by tools/tests/host/xg_vmtrace_test.c with a make-believe kernel.
 */
#define	XG_TR_LOOK_NS	1000000000ull
#define	XG_TR_HOLD_S	10
#define	XG_TR_HOLD_NS	(XG_TR_HOLD_S * 1000000000ull)
#define	XG_TR_MB	512			/* the oldest go back sooner above this */
#define	XG_TR_REPORTS	40			/* lines in the log */
#define	XG_TR_WORDS	(PAGE_SIZE / sizeof(uint64_t))

int xg_vm_trace;
unsigned long xg_vm_trace_seen, xg_vm_trace_bad, xg_vm_trace_pages;	/* blocks held so far, blocks written late, pages held now */
static struct mtx xg_tr_mtx;
static struct xg_vm_run *xg_tr_head, *xg_tr_tail, *xg_tr_new;	/* oldest first; xg_tr_new: the first one not looked at yet */
static struct taskqueue *xg_tr_tq;
static struct task xg_tr_task;
static struct callout xg_tr_tick;
static volatile u_int xg_tr_state;	/* 0 never on, 1 starting, 2 up */

static inline uint64_t
xg_tr_word(uint64_t pa, u_long i)
{
	return (0x5a17c0de00000000ull ^ (pa + i * sizeof(uint64_t)));
}

/* the GPU may write past the CPU's caches: nothing of the page may stay in them */
static void
xg_tr_flush(const char *p)
{
	for (u_long o = 0; o < PAGE_SIZE; o += 64)
		__asm__ __volatile__("clflush (%0)" :: "r"(p + o) : "memory");
	__asm__ __volatile__("mfence" ::: "memory");
}

static void
xg_tr_fill(struct xg_vm_run *r)
{
	for (u_long i = 0; i < r->npages; i++) {
		volatile uint64_t *w = (volatile uint64_t *)(r->kva + ptoa(i));
		const uint64_t pa = r->pages[i].phys_addr;

		for (u_long k = 0; k < XG_TR_WORDS; k++)
			w[k] = xg_tr_word(pa, k);
		xg_tr_flush(r->kva + ptoa(i));
	}
}

/* true if the block still holds its pattern; otherwise a line in the log */
static bool
xg_tr_look(struct xg_vm_run *r, uint64_t now)
{
	u_long bad = 0, zero = 0, pages = 0, fp = 0, fw = 0, lw = 0;
	uint64_t was = 0;

	for (u_long i = 0; i < r->npages; i++) {
		const volatile uint64_t *w = (const volatile uint64_t *)(r->kva + ptoa(i));
		const uint64_t pa = r->pages[i].phys_addr;
		const u_long before = bad;

		xg_tr_flush(r->kva + ptoa(i));
		for (u_long k = 0; k < XG_TR_WORDS; k++) {
			const uint64_t v = w[k];

			if (v == xg_tr_word(pa, k))
				continue;
			if (bad++ == 0) {
				fp = i;
				fw = k;
				was = v;
			}
			lw = k;
			zero += v == 0;
		}
		pages += bad != before;
	}
	if (bad == 0)
		return (true);
	if (atomic_fetchadd_long(&xg_vm_trace_bad, 1) < XG_TR_REPORTS)
		printf("xegfx: vm: LATE WRITE: block of %lu pages, seen %llu ms after its last user let go: %lu words in %lu pages (%lu of them "
		    "zero), first at physical 0x%llx, last word of that page %lu, value 0x%llx\n", r->npages,
		    (unsigned long long)((now - r->tr_at) / 1000000), bad, pages, zero,
		    (unsigned long long)r->pages[fp].phys_addr + fw * sizeof(uint64_t), pages == 1 ? lw : XG_TR_WORDS - 1,
		    (unsigned long long)was);
	return (false);
}

/* a block whose pages are all free and that no table knows any more: held here (true), or the caller gives it back */
static bool
xg_tr_put(struct xg_vm_run *r)
{
	if (atomic_load_acq_int(&xg_tr_state) != 2 || atomic_load_int(&xg_vm_trace) == 0 || r->kind != XG_RUN_PAGES)
		return (false);
	xg_tr_fill(r);
	r->tr_at = xg_pgstat_now();
	r->tr_bad = false;
	r->pnext = NULL;
	mtx_lock(&xg_tr_mtx);
	if (xg_tr_tail != NULL)
		xg_tr_tail->pnext = r;
	else
		xg_tr_head = r;
	xg_tr_tail = r;
	if (xg_tr_new == NULL)
		xg_tr_new = r;
	xg_vm_trace_pages += r->npages;
	xg_vm_trace_seen++;
	mtx_unlock(&xg_tr_mtx);
	return (true);
}

static void
xg_tr_timer(void *arg __unused)
{
	taskqueue_enqueue(xg_tr_tq, &xg_tr_task);
}

/* on its own thread, once a second. Only this thread takes blocks out, so it may look at one without the lock */
static void
xg_tr_work(void *arg __unused, int pending __unused)
{
	const uint64_t now = xg_pgstat_now();
	struct xg_vm_run *r;
	bool out;

	for (;;) {
		mtx_lock(&xg_tr_mtx);
		if ((r = xg_tr_new) != NULL && now - r->tr_at >= XG_TR_LOOK_NS && now > r->tr_at)
			xg_tr_new = r->pnext;
		else
			r = NULL;
		mtx_unlock(&xg_tr_mtx);
		if (r == NULL)
			break;
		r->tr_bad = !xg_tr_look(r, now);
	}
	for (;;) {
		mtx_lock(&xg_tr_mtx);
		r = xg_tr_head;
		out = r != NULL && (atomic_load_int(&xg_vm_trace) == 0 || (now > r->tr_at && now - r->tr_at >= XG_TR_HOLD_NS) ||
		    xg_vm_trace_pages > ((u_long)XG_TR_MB << 20) / PAGE_SIZE);
		if (out) {
			if ((xg_tr_head = r->pnext) == NULL)
				xg_tr_tail = NULL;
			if (xg_tr_new == r)
				xg_tr_new = r->pnext;
			xg_vm_trace_pages -= r->npages;
		}
		mtx_unlock(&xg_tr_mtx);
		if (!out)
			break;
		if (r->tr_bad || !xg_tr_look(r, xg_pgstat_now()))
			continue;	/* somebody still writes there: macOS does not get it back */
		xg_vm_x_release(r->xm);
		free(r, M_XGVM);
	}
	if (atomic_load_int(&xg_vm_trace) != 0 || xg_tr_head != NULL)
		callout_reset_sbt(&xg_tr_tick, SBT_1S, SBT_1S / 10, xg_tr_timer, NULL, 0);
}

/* 0 and 1, or 2 while on: a late write on purpose, into the block held last, to see that it is found */
int
xg_vm_trace_set(int on)
{
	if (on == 2 && atomic_load_int(&xg_vm_trace) == 1) {
		bool any;

		mtx_lock(&xg_tr_mtx);
		if ((any = xg_tr_tail != NULL)) {
			*(volatile uint64_t *)(xg_tr_tail->kva + 40) = 0;
			xg_tr_flush(xg_tr_tail->kva);
		}
		mtx_unlock(&xg_tr_mtx);
		return (any ? 0 : EAGAIN);
	}
	if (on != 0 && on != 1)
		return (EINVAL);
	if (on == 0 && atomic_load_acq_int(&xg_tr_state) == 0)
		return (0);
	if (atomic_cmpset_int(&xg_tr_state, 0, 1)) {
		mtx_init(&xg_tr_mtx, "xgvmtrace", NULL, MTX_DEF);
		callout_init(&xg_tr_tick, 1);
		TASK_INIT(&xg_tr_task, 0, xg_tr_work, NULL);
		xg_tr_tq = taskqueue_create("xgvm trace", M_WAITOK, taskqueue_thread_enqueue, &xg_tr_tq);
		if (xg_tr_tq == NULL || taskqueue_start_threads(&xg_tr_tq, 1, PWAIT, "xgvm trace") != 0) {
			atomic_store_rel_int(&xg_tr_state, 0);
			return (ENOMEM);
		}
		atomic_store_rel_int(&xg_tr_state, 2);
	}
	if (atomic_load_acq_int(&xg_tr_state) != 2)
		return (EBUSY);
	atomic_store_rel_int(&xg_vm_trace, on);
	taskqueue_enqueue(xg_tr_tq, &xg_tr_task);
	printf("xegfx: vm: memory given back is %s\n", on ? "held for 10 s and looked at (test)" : "not held any more");
	return (0);
}
