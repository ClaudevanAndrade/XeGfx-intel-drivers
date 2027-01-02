// Prova de shim/include/xg_stretch.h e do laco de paginas do i915 (xkpi/src/i915/i915_gem_shmem.c), fora do kernel, com o codigo de
// verdade dos dois. Objetos nascem, sao presos, soltos e apagados por varias threads, com a chave trocando no meio.
//   bash tools/tests/test_xg_stretch.sh      (recorta o laco para laco.h e roda com ASan/UBSan e com TSan)
#include <pthread.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
typedef unsigned int u_int; typedef unsigned long u_long, vm_paddr_t, vm_pindex_t; typedef uint8_t u8; typedef unsigned gfp_t;
#undef PAGE_SIZE
#define PAGE_SIZE 4096ul
#define PAGE_SHIFT 12
#define ptoa(x) ((u_long)(x) << 12)
#define atop(x) ((u_long)(x) >> 12)
#undef MIN
#define MIN(a, b) ((a) < (b) ? (a) : (b))
#define panic(...) do { fprintf(stderr, __VA_ARGS__); fputc('\n', stderr); abort(); } while (0)
#define XG_RUN_PAGES 1
#define XG_RUN_FICT 3
#define XG_RUN_PART 5
#define XG_LOOSE_HELPERS_ONLY
#define VPB_UNBUSIED 1u
#define VPRC_OBJREF 0x80000000u
#define VM_PAGER_OK 0
#define VM_ALLOC_NORMAL 0
#define VM_ALLOC_NOBUSY 1
#define VM_ALLOC_WIRED 2
#define atomic_load_int(p) __atomic_load_n(p, __ATOMIC_ACQUIRE)
#define atomic_fetchadd_long(p, v) __atomic_fetch_add(p, (u_long)(v), __ATOMIC_ACQ_REL)
typedef struct vm_page { struct vm_object *object; u_long pindex, phys_addr; volatile u_int ref_count, busy_lock; u8 valid, dirty; int usada; char resto[56]; } *vm_page_t;
struct xg_vm_run { u_long pa, npages; volatile u_long nlive; int kind; char *kva; union { struct xg_vm_run *part, *whole; }; struct vm_page pages[]; };
#include "../shim/include/xg_loose.h"
typedef struct vm_object { pthread_mutex_t t; u_long size; vm_page_t *pg; } *vm_object_t;
#define VM_OBJECT_WLOCK(o) pthread_mutex_lock(&(o)->t)
#define VM_OBJECT_WUNLOCK(o) pthread_mutex_unlock(&(o)->t)
#define vm_page_all_valid(m) ((m)->valid == 0xff)
#define vm_page_dirty(m) ((void)((m)->dirty = 0xff))
#define vm_page_reference(m) ((void)__atomic_store_n(&(m)->usada, 1, __ATOMIC_RELAXED))

// a tabela dos blocos: uma trava so, como no kernel; "enderecos" de 1 a NP paginas
enum { NP = 1 << 16, C = 16 };
static struct xg_vm_run *tab[NP]; static u8 ocup[NP]; static pthread_mutex_t mt = PTHREAD_MUTEX_INITIALIZER; static long blocos, buscas; static u_long cursor_ = C;
static struct xg_vm_run *xg_vm_run_find(u_long pa) {
    pthread_mutex_lock(&mt); buscas++; long i = (long)atop(pa); struct xg_vm_run *r = NULL;
    for (long k = i; k >= 0 && k > i - 64; k--) if (tab[k]) { r = tab[k]; break; }
    if (r && pa >= r->pa + ptoa(r->npages)) r = NULL;
    pthread_mutex_unlock(&mt); return r; }
static struct xg_vm_run *novo(u_long n) {                 // proximo lugar livre, alinhado ao tamanho: blocos seguidos ficam vizinhos
    struct xg_vm_run *r = calloc(1, sizeof *r + n * sizeof(struct vm_page)); r->npages = r->nlive = n; r->kind = XG_RUN_PAGES;
    pthread_mutex_lock(&mt);
    for (u_long t = 0;; t++) { if (t > 4 * NP) panic("sem lugar"); u_long b = (cursor_ + n - 1) / n * n; if (b + n > NP) { cursor_ = C; continue; }
        u_long i = 0; while (i < n && !ocup[b + i]) i++;
        if (i < n) { cursor_ = b + i + 1; continue; }
        memset(ocup + b, 1, n); cursor_ = b + n; r->pa = ptoa(b); tab[b] = r; blocos++; break; }
    pthread_mutex_unlock(&mt);
    for (u_long i = 0; i < n; i++) { r->pages[i].phys_addr = r->pa + ptoa(i); r->pages[i].busy_lock = VPB_UNBUSIED; }
    return r; }
// bloco espalhado (debug.xegfx_vm_loose): as paginas onde houver lugar, as vezes vizinhas; na tabela, um trecho de cada vez
static struct xg_vm_run *solto(u_long n) { static unsigned s = 77; struct xg_vm_run *r = calloc(1, sizeof *r + n * (sizeof(struct vm_page) + sizeof *r)), *p = NULL; r->npages = r->nlive = n; r->kind = XG_RUN_PAGES; r->part = (struct xg_vm_run *)&r->pages[n]; r->kva = (char *)1048576;
    pthread_mutex_lock(&mt); u_long b = 0;
    for (u_long i = 0; i < n; i++) { if (i && rand_r(&s) % 3 == 0 && b + 1 < NP && !ocup[b + 1]) b++; else do b = 1 + rand_r(&s) % (NP - 1); while (ocup[b]); ocup[b] = 1;
        r->pages[i].phys_addr = ptoa(b); r->pages[i].busy_lock = VPB_UNBUSIED; if (p && atop(p->pa) + p->npages == b) { p->npages++; continue; }
        p = p ? p + 1 : r->part; p->pa = ptoa(b); p->npages = 1; p->kind = XG_RUN_PART; p->kva = r->kva + ptoa(i); p->whole = r; tab[b] = p; }
    blocos++; pthread_mutex_unlock(&mt); return r; }
static void xg_vm_run_destroy(struct xg_vm_run *r) {
    for (u_long i = 0; i < r->npages; i++) if (r->pages[i].ref_count || r->pages[i].object) panic("bloco apagado com pagina em uso");
    if (xg_vm_run_loose(r)) { pthread_mutex_lock(&mt); struct xg_vm_run *p = r->part; for (u_long i = 0; i < r->npages; i += p->npages, p++) { u_long k = atop(p->pa); if (tab[k] != p) panic("trecho apagado duas vezes"); tab[k] = NULL; memset(ocup + k, 0, p->npages); } blocos--; pthread_mutex_unlock(&mt);
        memset(r, 0xdb, sizeof *r + r->npages * (sizeof(struct vm_page) + sizeof *r)); free(r); return; }
    pthread_mutex_lock(&mt); u_long b = atop(r->pa); if (tab[b] != r) panic("bloco apagado duas vezes"); tab[b] = NULL; memset(ocup + b, 0, r->npages); blocos--; pthread_mutex_unlock(&mt);
    memset(r, 0xdb, sizeof *r + r->npages * sizeof(struct vm_page)); free(r); }
static void solta_mem(vm_page_t m) { struct xg_vm_run *r = xg_vm_run_whole(xg_vm_run_find(m->phys_addr)); if (!r) panic("pagina sem bloco"); if (atomic_fetchadd_long(&r->nlive, -1) == 1) xg_vm_run_destroy(r); }
static bool limpa(vm_page_t m) { if (m->ref_count & ~VPRC_OBJREF) panic("pagina presa sendo apagada"); m->ref_count = 0; m->object = NULL; m->valid = m->dirty = 0; return true; }
static void xg_vm_wire(vm_page_t m) { __atomic_fetch_add(&m->ref_count, 1, __ATOMIC_ACQ_REL); }
static void linux_free_pages(vm_page_t m, u_int o) { (void)o; u_int a = __atomic_fetch_add(&m->ref_count, -1u, __ATOMIC_ACQ_REL);
    if (!(a & ~VPRC_OBJREF)) panic("solta sem estar presa"); if (a == 1) { limpa(m); solta_mem(m); } }
static _Thread_local unsigned sem = 1; static int avulsas, soltos;           // 1 em cada N blocos cai em paginas avulsas, como com a reserva vazia
static void entra(vm_object_t o, vm_page_t m, u_long i) { m->object = o; m->pindex = i; m->ref_count |= VPRC_OBJREF; m->valid = 0xff; o->pg[i] = m; }
static int falha;                                           // 1 em cada N pedidos fica sem memoria
static int vm_page_grab_valid(vm_page_t *mp, vm_object_t o, u_long i, int f) { (void)f;
    if (falha && rand_r(&sem) % (unsigned)falha == 0) { *mp = NULL; return 1; }
    if (i >= o->size) panic("fora do objeto");
    if (!o->pg[i]) { bool cabe = i % C == 0 && i + C <= o->size; for (u_long k = 0; cabe && k < C; k++) cabe = !o->pg[i + k];
        if (cabe && !(avulsas && rand_r(&sem) % (unsigned)avulsas == 0)) { struct xg_vm_run *r = soltos && rand_r(&sem) % (unsigned)soltos == 0 ? solto(C) : novo(C); for (u_long k = 0; k < C; k++) entra(o, &r->pages[k], i + k); }
        else entra(o, &novo(1)->pages[0], i); }
    vm_page_t m = o->pg[i]; if (m->busy_lock != VPB_UNBUSIED) m->busy_lock = VPB_UNBUSIED; if (!vm_page_all_valid(m)) m->valid = 0xff;
    xg_vm_wire(m); *mp = m; return VM_PAGER_OK; }
struct xg_vm_seg { struct vm_page *m; unsigned long n; };
#include "../shim/include/xg_stretch.h"

// o que o laco do i915 usa do Linux
#define page vm_page
struct folio { struct page page; };
struct scatterlist { struct page *p; unsigned offset, length; bool fim; };
struct sg_table { struct scatterlist *sgl; unsigned nents, orig_nents; };
struct sgt_iter { struct scatterlist *sgp; u_long pfn; unsigned curr, max; };
struct folio_batch { unsigned nr; struct folio *f[15]; };
struct drm_i915_private { int x; }; struct intel_memory_region { u_long region; };
int xg_vm_stretch;
static vm_page_t PHYS_TO_VM_PAGE(u_long pa) { struct xg_vm_run *r = xg_vm_run_find(pa); return r ? xg_vm_run_page(r, pa) : NULL; }
#define page_to_phys(m) ((m)->phys_addr)
#define page_to_pfn(m) atop((m)->phys_addr)
#define pfn_to_page(n) PHYS_TO_VM_PAGE(ptoa(n))
#define page_folio(m) ((struct folio *)(m))
#define folio_pfn(f) page_to_pfn(&(f)->page)
#define folio_nr_pages(f) 1ul
#define folio_mark_dirty(f) vm_page_dirty(&(f)->page)
#define folio_mark_accessed(f) vm_page_reference(&(f)->page)
#define folio_batch_init(b) ((b)->nr = 0)
#define folio_batch_add(b, x) ((b)->f[(b)->nr++] = (x), 15 - (b)->nr)
static void check_release_folio_batch(struct folio_batch *b) { for (unsigned i = 0; i < b->nr; i++) linux_free_pages(&b->f[i]->page, 0); b->nr = 0; }
#define sg_page(s) ((s)->p)
#define sg_is_last(s) ((s)->fim)
#define __sg_next(s) ((s)->fim ? NULL : (s) + 1)
#define sg_next(s) __sg_next(s)
#define sg_mark_end(s) ((s)->fim = true)
#define sg_set_folio(s, f, l, o) ((s)->p = &(f)->page, (s)->length = (unsigned)(l), (s)->offset = (o))
static struct sgt_iter __sgt_iter(struct scatterlist *s, bool d) { (void)d; struct sgt_iter i = { .sgp = s }; if (s) { i.max = i.curr = s->offset; i.max += s->length; i.pfn = page_to_pfn(s->p); } return i; }
#define for_each_sgt_page(__pp, __iter, __sgt) for ((__iter) = __sgt_iter((__sgt)->sgl, false); ((__pp) = (__iter).pfn == 0 ? NULL : pfn_to_page((__iter).pfn + ((__iter).curr >> PAGE_SHIFT))); (((__iter).curr += PAGE_SIZE) >= (__iter).max) ? (__iter) = __sgt_iter(__sg_next((__iter).sgp), false), 0 : 0)
static int sg_alloc_table(struct sg_table *t, unsigned n, int g) { (void)g; t->sgl = calloc(n, sizeof *t->sgl); t->nents = t->orig_nents = n; t->sgl[n - 1].fim = true; return 0; }
static void sg_free_table(struct sg_table *t) { free(t->sgl); t->sgl = NULL; }
static bool i915_sg_trim(struct sg_table *t) { struct sg_table n; if (t->nents == t->orig_nents) return false; sg_alloc_table(&n, t->nents, 0); memcpy(n.sgl, t->sgl, t->nents * sizeof *t->sgl); n.sgl[t->nents - 1].fim = true; sg_free_table(t); *t = n; return true; }
#define ARRAY_SIZE(a) (sizeof(a) / sizeof *(a))
#define READ_ONCE(x) __atomic_load_n(&(x), __ATOMIC_RELAXED)
#define min_t(t, a, b) ((t)(a) < (t)(b) ? (t)(a) : (t)(b))
#define overflows_type(a, b) 0
#define resource_size(r) (*(r))
#define cond_resched() ((void)0)
#define IS_ERR(p) ((u_long)(p) > -4096ul)
#define PTR_ERR(p) ((int)(long)(p))
#define ERR_PTR(e) ((void *)(long)(e))
#define GEM_BUG_ON(c) ((void)0)
#define mapping_clear_unevictable(m) ((void)0)
static long i915_gem_shrink(void *w, struct drm_i915_private *i, u_long n, u_long *q, unsigned f) { (void)w; (void)i; (void)n; (void)q; (void)f; return 0; }   // funcao: o laco conta as tentativas no argumento
enum { GFP_KERNEL = 1, __GFP_NOWARN = 2, __GFP_NORETRY = 4, __GFP_RETRY_MAYFAIL = 8, __GFP_DMA32 = 16, I915_SHRINK_BOUND = 1, I915_SHRINK_UNBOUND = 2 };
#undef EINVAL
enum { EINVAL = 22 };
#undef E2BIG
#undef ENOMEM
#undef ENOSPC
enum { E2BIG = 7, ENOMEM = 12, ENOSPC = 28 };
enum { XG_PG_SG_TABLE, XG_PG_SG_PAGES, XG_PG_SG_SHRINK, XG_PG_SG_TRIM, XG_PG_SG_FREE };
static unsigned long long xg_pgstat_now(void) { return 0; }
#define xg_pgstat_add(k, t, n) ((void)(t), (void)(n))
static struct folio *shmem_read_folio_gfp(vm_object_t o, u_long i, gfp_t g) { (void)g; vm_page_t m; VM_OBJECT_WLOCK(o); int e = vm_page_grab_valid(&m, o, i, 0); VM_OBJECT_WUNLOCK(o); return e ? ERR_PTR(-ENOMEM) : page_folio(m); }
#ifndef __FreeBSD__
#define __FreeBSD__ 14
#endif
#include "laco.h"

static vm_object_t objeto(u_long n) { vm_object_t o = calloc(1, sizeof *o); pthread_mutex_init(&o->t, NULL); o->size = n; o->pg = calloc(n, sizeof *o->pg); return o; }
static void apaga(vm_object_t o, bool trecho) {           // xg_vm_object_free_pages
    struct xg_vm_freed f = { NULL, NULL, NULL, 0 }; VM_OBJECT_WLOCK(o);
    for (u_long i = 0; i < o->size; i++) { vm_page_t m = o->pg[i]; if (!m) continue; o->pg[i] = NULL;
        u_int a = __atomic_fetch_and(&m->ref_count, ~VPRC_OBJREF, __ATOMIC_ACQ_REL);
        if (a != VPRC_OBJREF) { m->object = NULL; continue; }                      // ainda presa: quem solta por ultimo apaga
        limpa(m); if (trecho) xg_vm_freed_add(&f, m); else solta_mem(m); }
    xg_vm_freed_flush(&f); VM_OBJECT_WUNLOCK(o); pthread_mutex_destroy(&o->t); free(o->pg); free(o); }
static struct intel_memory_region regiao = { 1ul << 40 }; static struct drm_i915_private i915;
static _Thread_local bool recusada;      // conferindo outra lista depois de uma recusa: a pagina que ela nao alcancou pode seguir invalida
static u_long confere(struct sg_table *t, vm_object_t o, u_long n, unsigned maxseg, int presas, const u8 *mais) {
    u_long i = 0, k = 0; unsigned e = 0; u_long fim = 0;
    for (struct scatterlist *s = t->sgl; s; s = __sg_next(s), e++) { if (!s->length || s->length % PAGE_SIZE || s->offset) panic("tamanho %u", s->length);
        if (s->length > maxseg) panic("trecho de %u passa de %u", s->length, maxseg);
        if (e && s->p->phys_addr == fim && s[-1].length + PAGE_SIZE <= maxseg && s->length + s[-1].length <= maxseg) k++;
        for (u_long j = 0; j < s->length >> 12; j++, i++) { if (i >= n) panic("lista maior que o objeto"); vm_page_t m = o->pg[i];
            if (m->phys_addr != s->p->phys_addr + ptoa(j)) panic("pagina %lu errada", i);
            if (m->object != o || m->pindex != i || (m->valid != 0xff && !recusada)) panic("pagina %lu fora do objeto ou invalida", i);
            int q = presas + (mais ? mais[i] : 0); if ((int)(m->ref_count & ~VPRC_OBJREF) != q) panic("pagina %lu presa %u vezes, esperado %d", i, m->ref_count & ~VPRC_OBJREF, q); }
        fim = s->p->phys_addr + s->length; }
    if (i != n || e != t->nents) panic("lista com %lu de %lu paginas, %u de %u trechos", i, n, e, t->nents);
    return k; }                                                                    // vizinhos que cabiam juntos e ficaram separados
static long recusas; static int voltas = 3000; static u_long separados;
static void *fio(void *a) { sem = (unsigned)(uintptr_t)a * 7919 + 1; enum { V = 5, X = 12 }; struct { vm_object_t o; struct sg_table t[2]; int n; u8 mais[700]; vm_page_t x[X]; int nx; } *v = calloc(V, sizeof *v);
    for (int q = 0; q < voltas; q++) { int k = rand_r(&sem) % V; if (rand_r(&sem) % 8 == 0) __atomic_store_n(&xg_vm_stretch, (int)(rand_r(&sem) % 2), __ATOMIC_RELAXED);
        if (!v[k].o) { while (v[k].nx) linux_free_pages(v[k].x[--v[k].nx], 0); memset(v[k].mais, 0, sizeof v[k].mais); v[k].o = objeto(1 + rand_r(&sem) % (rand_r(&sem) % 3 ? 90 : 700)); }
        vm_object_t o = v[k].o; int w = rand_r(&sem) % 14;
        if (w == 10 || w == 11) { u_long i = rand_r(&sem) % o->size; vm_page_t m = o->pg[i]; if (m && v[k].nx < X) { xg_vm_wire(m); v[k].x[v[k].nx++] = m; v[k].mais[i]++; } continue; }   // uma pagina presa sozinha
        if (w >= 12) { u_long a = rand_r(&sem) % o->size, b = a + 1 + rand_r(&sem) % 40; VM_OBJECT_WLOCK(o);                       // vm_object_page_remove num pedaco
            for (u_long i = a; i < b && i < o->size; i++) { vm_page_t m = o->pg[i]; if (!m) continue; if (m->ref_count & ~VPRC_OBJREF) { m->valid = m->dirty = 0; continue; } o->pg[i] = NULL; limpa(m); solta_mem(m); }
            VM_OBJECT_WUNLOCK(o); continue; } unsigned ms = rand_r(&sem) % 5 ? 0xfffff000u : PAGE_SIZE << rand_r(&sem) % 7;
        if (w < 5 && v[k].n < 2) { if (rand_r(&sem) % 6 == 0) { VM_OBJECT_WLOCK(o); vm_page_t m = o->pg[rand_r(&sem) % o->size]; if (m) { if (rand_r(&sem) % 2) m->busy_lock = 2; else if (!(m->ref_count & ~VPRC_OBJREF)) m->valid = 0; } VM_OBJECT_WUNLOCK(o); }
            struct sg_table *t = &v[k].t[v[k].n]; if (shmem_sg_alloc_table(&i915, t, ptoa(o->size), &regiao, o, ms)) { if (!falha) panic("alloc"); __atomic_fetch_add(&recusas, 1, __ATOMIC_RELAXED);
                recusada = true; if (v[k].n) confere(&v[k].t[0], o, o->size, 0xfffff000u, v[k].n, v[k].mais); recusada = false; continue; }      // a lista que falhou nao deixa pagina presa
            v[k].n++;
            __atomic_fetch_add(&separados, confere(t, o, o->size, ms, v[k].n, v[k].mais), __ATOMIC_RELAXED); }
        else if (w < 9) { if (v[k].n) shmem_sg_free_table(&v[k].t[--v[k].n], o, rand_r(&sem) % 2, rand_r(&sem) % 2); }
        else { bool antes = rand_r(&sem) % 2; if (antes) apaga(o, rand_r(&sem) % 2);     // o objeto some com as paginas ainda presas, e o contrario
            while (v[k].n) shmem_sg_free_table(&v[k].t[--v[k].n], o, 1, 1);
            if (!antes) apaga(o, rand_r(&sem) % 2); v[k].o = NULL; } }
    for (int k = 0; k < V; k++) if (v[k].o) { while (v[k].n) shmem_sg_free_table(&v[k].t[--v[k].n], v[k].o, 0, 0); apaga(v[k].o, 1); }
    for (int k = 0; k < V; k++) while (v[k].nx) linux_free_pages(v[k].x[--v[k].nx], 0);
    free(v); return NULL; }
static double us(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec * 1e6 + t.tv_nsec / 1e3; }
int main(int c, char **a) { if (c > 1) voltas = atoi(a[1]); int ok = 1;
    // a mesma lista nos dois modos, para o mesmo objeto
    for (int q = 0; q < 400; q++) { sem = (unsigned)q + 1; avulsas = q % 3 ? 5 : 0; soltos = q % 5 < 2 ? 0 : 1 + q % 5 % 2; u_long n = 1 + rand_r(&sem) % 900; unsigned ms = q % 4 ? 0xfffff000u : PAGE_SIZE << q % 7; vm_object_t o = objeto(n); struct sg_table x, y;
        xg_vm_stretch = q % 2; shmem_sg_alloc_table(&i915, &x, ptoa(n), &regiao, o, ms); xg_vm_stretch ^= 1; shmem_sg_alloc_table(&i915, &y, ptoa(n), &regiao, o, ms);
        confere(&x, o, n, ms, 2, NULL); confere(&y, o, n, ms, 2, NULL); u_long px = 0, py = 0; for (unsigned i = 0; i < x.nents; i++) px += x.sgl[i].length; for (unsigned i = 0; i < y.nents; i++) py += y.sgl[i].length;
        bool igual = x.nents == y.nents && px == py; for (unsigned i = 0; igual && i < x.nents; i++) igual = x.sgl[i].p == y.sgl[i].p && x.sgl[i].length == y.sgl[i].length;
        if (!igual && (ms == 0xfffff000u || ms >= C * PAGE_SIZE)) { printf("ERRO lista diferente: %lu paginas, limite %u, %u e %u trechos\n", n, ms, x.nents, y.nents); ok = 0; }
        shmem_sg_free_table(&x, o, 1, 1); xg_vm_stretch ^= 1; shmem_sg_free_table(&y, o, 1, 0); for (u_long i = 0; i < n; i++) if (o->pg[i]->dirty != 0xff || !o->pg[i]->usada) panic("marca perdida");
        apaga(o, q % 2); }
    printf("%s a lista da GPU sai igual nos dois modos (400 objetos)\n", ok ? "ok  " : "ERRO"); if (blocos) { printf("ERRO sobraram %ld blocos\n", blocos); ok = 0; }
    // so uma parte do objeto, e a visita sozinha com lista curta: nada preso alem do pedido, nem pagina que saiu do objeto
    for (int q = 0; q < 1500; q++) { sem = (unsigned)q + 9; avulsas = q % 3 ? 6 : 0; soltos = q % 2; xg_vm_stretch = 1; u_long n = 2 + rand_r(&sem) % 120, parte = 1 + rand_r(&sem) % n; struct sg_table t; vm_object_t o = objeto(n);
        if (shmem_sg_alloc_table(&i915, &t, ptoa(parte), &regiao, o, 0xfffff000u)) panic("parte"); confere(&t, o, parte, 0xfffff000u, 1, NULL);
        for (u_long i = parte; i < n; i++) if (o->pg[i] && o->pg[i]->ref_count & ~VPRC_OBJREF) panic("pagina %lu presa alem da parte de %lu", i, parte);
        shmem_sg_free_table(&t, o, 0, 0); vm_page_t fora = NULL; u_long k = rand_r(&sem) % n;                    // uma sai do objeto sem perder o conteudo
        if (o->pg[k] && q % 4 == 0) { fora = o->pg[k]; o->pg[k] = NULL; fora->object = NULL; fora->ref_count &= ~VPRC_OBJREF; }
        struct xg_vm_seg s[17]; int nseg = 1 + rand_r(&sem) % 16; u_long max = 1 + rand_r(&sem) % 40, ms = 1 + rand_r(&sem) % 20, i = rand_r(&sem) % n, a = i; if (max > n - i) max = n - i; s[nseg].m = NULL; s[nseg].n = 7777;
        int e = xg_vm_obj_stretches(o, i, max, ms, s, nseg); if (e < 1 || e > nseg || s[nseg].n != 7777) panic("%d trechos numa lista de %d", e, nseg);
        for (int j = 0; j < e; j++) { if (!s[j].n || s[j].n > ms) panic("trecho de %lu paginas, limite %lu", s[j].n, ms);
            for (u_long y = 0; y < s[j].n; y++, a++) if (a >= i + max || o->pg[a] != s[j].m + y || s[j].m[y].phys_addr != s[j].m->phys_addr + ptoa(y) || o->pg[a]->ref_count != (VPRC_OBJREF | 1)) panic("visita: pagina %lu errada", a); }
        for (u_long y = 0; y < n; y++) if ((y < i || y >= a) && o->pg[y] && o->pg[y]->ref_count != VPRC_OBJREF) panic("visita: pagina %lu presa sem estar na lista", y);
        if (fora && fora->ref_count) panic("visita: pagina de fora do objeto presa");
        for (u_long y = i; y < a; y++) linux_free_pages(o->pg[y], 0); if (fora) { limpa(fora); solta_mem(fora); } apaga(o, q % 2); }
    printf("%s parte do objeto e lista curta (1500 objetos)\n", blocos ? "ERRO" : "ok  "); ok &= !blocos;
    for (int m = 0; m < 5; m++) { avulsas = m % 2 ? 4 : 0; soltos = m < 2 ? 0 : m == 4 ? 2 : m - 1; falha = m == 4 ? 4 : 0; recusas = 0; pthread_t t[6]; for (uintptr_t i = 0; i < 6; i++) pthread_create(&t[i], 0, fio, (void *)(i + 1)); for (int i = 0; i < 6; i++) pthread_join(t[i], 0);
        printf("%s 6 threads, chave trocando%-28s sobras: %ld blocos\n", blocos ? "ERRO" : "ok  ", m == 4 ? ", faltando memoria" : m == 3 ? ", avulsas e espalhados" : m == 2 ? ", so blocos espalhados" : m ? ", com paginas avulsas" : "", blocos); ok &= !blocos; if (m == 4 && !recusas) { puts("ERRO nenhuma lista falhou"); ok = 0; } } falha = 0;
    avulsas = 0; for (int m = 0; m < 4; m++) { xg_vm_stretch = m % 2; soltos = m / 2; double melhor[3] = {1e9, 1e9, 1e9}; long b = 0; for (int q = 0; q < 30; q++) { vm_object_t o = objeto(8100); struct sg_table t; buscas = 0; double t0 = us(); shmem_sg_alloc_table(&i915, &t, ptoa(8100), &regiao, o, 0xfffff000u);
            double t1 = us(); shmem_sg_free_table(&t, o, 1, 1); double t2 = us(); apaga(o, m % 2); double t3 = us(); b = buscas; double d[3] = {t1 - t0, t2 - t1, t3 - t2}; for (int i = 0; i < 3; i++) if (d[i] < melhor[i]) melhor[i] = d[i]; }
        printf("     imagem 4K, blocos %s, chave %d: pegar %.0f us, soltar %.0f, apagar %.0f; %ld buscas na tabela (tempos so deste ensaio)\n", m / 2 ? "espalhados" : "colados", m % 2, melhor[0], melhor[1], melhor[2], b); }
    printf("%s\n", ok ? "tudo certo" : "FALHOU"); return !ok; }
