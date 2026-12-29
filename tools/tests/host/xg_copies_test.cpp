// Memory of the GPU that a process hands to another one before it ends (issue 32). The driver's two halves are the code
// itself (real_map.c out of xkpi/src/i915/xg_i915_map.c, real_xnu.cpp out of shim/src/xnu/xg_vm.cpp); macOS is a model after
// its open source: IOMemoryDescriptor.cpp (one range is one piece, cut to the size of the last mapping made of it), vm_map.c
// (what the short and the long record count) and pmap_x86_common.c (a page given back while mapped is the panic).
#include <atomic>
#include <cstdarg>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <map>
#include <mutex>
#include <set>
#include <string>
#include <thread>
#include <vector>
#define PAGE_SIZE 4096ull
typedef uint64_t u64, addr64_t, mach_vm_address_t, mach_vm_size_t; typedef unsigned IOOptionBits; typedef size_t IOByteCount;
[[noreturn]] static void fail(const char *f, ...) { va_list v; va_start(v, f); printf("FAILED: "); vprintf(f, v); puts(""); va_end(v); fflush(stdout); _Exit(1); }
#define MUST(c, ...) do { if (!(c)) fail(__VA_ARGS__); } while (0)

// ---- macOS: pages, memory objects and maps, under one lock
static std::recursive_mutex vm;
struct Object { int refs = 0; bool one = false; std::vector<addr64_t> pages; mach_vm_size_t size = 0; ~Object(); };
struct Entry { Object *o; mach_vm_size_t off, len; int task; std::set<addr64_t> in; };
static std::map<mach_vm_address_t, Entry> maps; static mach_vm_address_t nextva = 0x1000000; static std::atomic<long> objects, mds; static bool blind, nova;
Object::~Object() { objects--; }
static void unref(Object *o) { if (!--o->refs) delete o; }
static mach_vm_address_t enter(Object *o, mach_vm_size_t off, mach_vm_size_t len, int task) {
	std::lock_guard<std::recursive_mutex> l(vm); o->refs++; mach_vm_address_t a = nextva; nextva += len + PAGE_SIZE; maps[a] = Entry{ o, off, len, task, {} }; return a; }
static bool touch(mach_vm_address_t a, mach_vm_size_t at) {	// a fault: false when the piece does not reach that far any more
	std::lock_guard<std::recursive_mutex> l(vm); Entry &e = maps.at(a); Object *o = e.o; const mach_vm_size_t x = e.off + at;
	if (o->one && x >= o->size) return false; e.in.insert(o->pages[x / PAGE_SIZE]); return true; }
static void leave(mach_vm_address_t a) { std::lock_guard<std::recursive_mutex> l(vm); auto i = maps.find(a); if (i == maps.end()) return; Object *o = i->second.o; maps.erase(i); unref(o); }
static void giveback(addr64_t pa) {	// kmem_free: pmap_recycle_page
	std::lock_guard<std::recursive_mutex> l(vm); for (auto &m : maps) if (m.second.in.count(pa)) fail("PANIC: page %#llx is referenced", (unsigned long long)pa); }
typedef int task_t; static const task_t kernel_task = 0; static task_t get_task_map(task_t t) { return t; }
enum { kIODirectionInOut = 3, kIOMemoryTypePhysical64 = 0x50, kIOMemoryMapperNone = 0x800, kIOMemoryPhysicallyContiguous = 0x10,
	kIOMapAnywhere = 1, kIOMapReadOnly = 0x1000, kIOMapUnique = 0x4000000, kIOMapWriteCombineCache = 0x300, kIOMapCopybackCache = 0x200 };
struct IOAddressRange { u64 address, length; };
struct Obj { std::atomic<int> rc{ 1 }; virtual ~Obj() {} void release() { if (!--rc) delete this; } };
struct IOMemoryMap;
struct IOMemoryDescriptor : Obj {
	std::vector<IOAddressRange> r; Object *o = nullptr; unsigned cache = 0; bool writable = false; std::vector<IOMemoryMap *> had;
	IOMemoryDescriptor() { mds++; }
	static IOMemoryDescriptor *withAddressRanges(IOAddressRange *r, unsigned n, IOOptionBits, void *) { auto *m = new IOMemoryDescriptor; m->r.assign(r, r + n); return m; }
	IOMemoryMap *createMappingInTask(task_t t, mach_vm_address_t, IOOptionBits opt, mach_vm_size_t off, mach_vm_size_t len);
	~IOMemoryDescriptor() override { std::lock_guard<std::recursive_mutex> l(vm); if (o) { unref(o); unref(o); } mds--; }
};
struct IOMemoryMap : Obj {
	IOMemoryDescriptor *md; mach_vm_address_t a; task_t t; unsigned opt; mach_vm_size_t len; mach_vm_address_t getAddress() { return a; }
	~IOMemoryMap() override { std::lock_guard<std::recursive_mutex> l(vm); leave(a); for (auto &m : md->had) if (m == this) { m = md->had.back(); md->had.pop_back(); break; } md->release(); }
};
IOMemoryMap *IOMemoryDescriptor::createMappingInTask(task_t t, mach_vm_address_t, IOOptionBits opt, mach_vm_size_t off, mach_vm_size_t len) {
	std::lock_guard<std::recursive_mutex> l(vm); if (t == kernel_task && nova) return nullptr;
	if (opt & kIOMapUnique) {	// makeMapping(): of physical memory it is a new descriptor of one range, or nothing
		std::vector<addr64_t> p; for (auto &x : r) for (u64 q = 0; q < x.length; q += PAGE_SIZE) p.push_back(x.address + q); for (u64 i = PAGE_SIZE; i < len; i += PAGE_SIZE) if (p[(off + i) / PAGE_SIZE] != p[off / PAGE_SIZE] + i) return nullptr;
		IOAddressRange one = { p[off / PAGE_SIZE], len }; auto *d = withAddressRanges(&one, 1, 0, nullptr); auto *m = d->createMappingInTask(t, 0, opt & ~kIOMapUnique, 0, len); d->release(); return m; }
	for (auto *m : had) if (m->t == t && !((m->opt ^ opt) & (kIOMapReadOnly | 0xf00)) && !off && m->len == len) { m->rc++; return m; }	// copyCompatible(): the same mapping again
	if (!o) { writable = !(opt & kIOMapReadOnly); o = new Object; objects++; o->refs = 2; o->one = r.size() == 1; for (auto &x : r) for (u64 p = 0; p < x.length; p += PAGE_SIZE) o->pages.push_back(x.address + p); cache = opt & 0xf00; }
	MUST((opt & 0xf00) == cache, "two cache modes for the same memory"); MUST(len && off + len <= o->pages.size() * PAGE_SIZE, "mapped past the memory's end");
	if (t == kernel_task && !(opt & kIOMapReadOnly) && !writable) return nullptr;	// the first mapping's rights are everybody's: the write fault fails
	if (o->one) o->size = len;	// vm_object_populate_with_private
	auto *m = new IOMemoryMap; m->md = this; rc++; m->a = enter(o, off, len, t); m->t = t; m->opt = opt; m->len = len; had.push_back(m);
	if (t == kernel_task) { for (mach_vm_size_t p = 0; p < len; p += PAGE_SIZE) touch(m->a, p); }
	return m;
}
struct IOBufferMemoryDescriptor { addr64_t pa; static IOBufferMemoryDescriptor *inTaskWithPhysicalMask(task_t, IOOptionBits, mach_vm_size_t, u64) { return new IOBufferMemoryDescriptor{ 0x7000000 }; }
	addr64_t getPhysicalSegment(IOByteCount, IOByteCount *n, IOOptionBits) { *n = 2 * PAGE_SIZE; return pa; } void release() { giveback(pa); giveback(pa + PAGE_SIZE); delete this; } };
struct vm_region_top_info_data_t { unsigned obj_id, ref_count; }; struct vm_region_extended_info_data_t { unsigned ref_count; };
typedef void *vm_region_info_t; typedef unsigned mach_msg_type_number_t, mach_port_t; enum { VM_REGION_TOP_INFO = 12, VM_REGION_TOP_INFO_COUNT = 5, VM_REGION_EXTENDED_INFO = 13, VM_REGION_EXTENDED_INFO_COUNT = 11, MACH_PORT_NULL = 0, KERN_SUCCESS = 0 };
static int mach_vm_region(task_t t, mach_vm_address_t *a, mach_vm_size_t *s, int flavor, vm_region_info_t info, mach_msg_type_number_t *, mach_port_t *) {
	std::lock_guard<std::recursive_mutex> l(vm);
	for (auto &m : maps) if (m.second.task == t && m.first + m.second.len > *a) { *a = m.first; *s = m.second.len; Object *o = m.second.o;
		if (flavor == VM_REGION_TOP_INFO) ((vm_region_top_info_data_t *)info)->ref_count = blind ? 1 : (unsigned)o->refs;
		else ((vm_region_extended_info_data_t *)info)->ref_count = o->one ? 0 : (unsigned)o->refs; return 0; }
	return 1;
}
enum { XG_VM_CACHE_WB = 1, XG_VM_CACHE_WC = 2 };
static IOOptionBits xg_vm_cacheopt(int c) { return c == XG_VM_CACHE_WC ? kIOMapWriteCombineCache : kIOMapCopybackCache; }
struct xg_vm_xmem { IOMemoryDescriptor *md; IOMemoryMap *map; bool prepared; IOMemoryMap *look; mach_vm_size_t looklen; int cache; }; typedef xg_vm_xmem *xg_vm_xmem_t;
static thread_local task_t me = 1; static task_t current_task() { return me; }
static std::atomic<int> logs; static int xg_printf(const char *, ...) { logs++; return 0; }
#define printk xg_printf
static void IOFree(void *p, size_t) { free(p); }
static xg_vm_xmem_t xg_vm_map_ranges(task_t t, const unsigned long long *pa, const unsigned long long *len, unsigned n, int cache, int writable, unsigned long long *addr) {
	std::vector<IOAddressRange> r; mach_vm_size_t size = 0; for (unsigned i = 0; i < n; i++) { r.push_back({ pa[i], len[i] }); size += len[i]; }
	auto *md = IOMemoryDescriptor::withAddressRanges(r.data(), n, 0, nullptr); auto *map = md->createMappingInTask(t, 0, kIOMapAnywhere | xg_vm_cacheopt(cache) | (writable ? 0 : kIOMapReadOnly), 0, size);
	auto *x = (xg_vm_xmem_t)calloc(1, sizeof(xg_vm_xmem)); x->md = md; x->map = map; *addr = map->a; return x; }
extern "C" {
#include "real_xnu.cpp"
}

// ---- Linux: lists, a lock, work that is run when its time has come, and buffer objects
struct list_head { list_head *next, *prev; };
#define LIST_HEAD(n) list_head n = { &n, &n }
static void list_add(list_head *n, list_head *h) { n->next = h->next; n->prev = h; h->next->prev = n; h->next = n; }
static void list_add_tail(list_head *n, list_head *h) { list_add(n, h->prev); }
static void list_del(list_head *n) { n->prev->next = n->next; n->next->prev = n->prev; }
static void list_move(list_head *n, list_head *h) { list_del(n); list_add(n, h); }
static bool list_empty(const list_head *h) { return h->next == h; }
#define ent(p, T) ((T *)((char *)(p) - offsetof(T, link)))
#define list_for_each_entry(m, h, link) for (m = ent((h)->next, xg_map); &m->link != (h); m = ent(m->link.next, xg_map))
#define list_for_each_entry_safe(m, t, h, link) for (m = ent((h)->next, xg_map), t = ent(m->link.next, xg_map); &m->link != (h); m = t, t = ent(t->link.next, xg_map))
struct mutex { std::mutex m; };
#define DEFINE_MUTEX(n) mutex n
static void mutex_lock(mutex *m) { m->m.lock(); } static void mutex_unlock(mutex *m) { m->m.unlock(); }
struct work_struct { int x; }; struct delayed_work { work_struct work; void (*f)(work_struct *); std::atomic<bool> due; };
enum { HZ = 1000 };
static void INIT_DELAYED_WORK(delayed_work *w, void (*f)(work_struct *)) { w->f = f; w->due = false; }
static bool schedule_delayed_work(delayed_work *w, long) { return !w->due.exchange(true); }
#define EINVAL 22
static std::atomic<long> bufs;
struct drm_i915_gem_object { std::vector<addr64_t> pages; std::atomic<int> refs{ 1 }, pins{ 1 }; };
static void i915_gem_object_unpin_pages(drm_i915_gem_object *o) { MUST(--o->pins >= 0, "unpinned twice"); }
static void i915_gem_object_put(drm_i915_gem_object *o) { const int r = --o->refs; MUST(r >= 0, "put twice"); if (r) return; MUST(!o->pins, "freed with its pages pinned"); for (auto p : o->pages) giveback(p); delete o; bufs--; }
static void kfree(void *p) { free(p); }
struct xg_drm_munmap { u64 addr, size; };
#include "real_map.c"

// ---- processes
static std::atomic<u64> nextpa{ 0x10000000 };
static drm_i915_gem_object *buffer(unsigned pages, bool loose) { auto *o = new drm_i915_gem_object; bufs++; u64 p = nextpa.fetch_add(4 * PAGE_SIZE * pages); for (unsigned i = 0; i < pages; i++) o->pages.push_back(p + (loose ? 2 : 1) * PAGE_SIZE * i); return o; }
static xg_map *mapit(void *key, drm_i915_gem_object *o, int cache = XG_VM_CACHE_WB, int writable = 1) {	// the end of xg_map_mmap()
	std::vector<unsigned long long> pa, len; for (auto p : o->pages) if (!pa.empty() && pa.back() + len.back() == p) len.back() += PAGE_SIZE; else { pa.push_back(p); len.push_back(PAGE_SIZE); }
	auto *m = (xg_map *)calloc(1, sizeof(xg_map)); unsigned long long a = 0; o->refs++; o->pins++; m->xm = xg_vm_x_map_user(pa.data(), len.data(), (unsigned)pa.size(), cache, writable, &a); m->addr = a; m->size = o->pages.size() * PAGE_SIZE; m->key = key; m->obj = o;
	mutex_lock(&xg_maps_lock); list_add(&m->link, &xg_maps); mutex_unlock(&xg_maps_lock); for (size_t i = 0; i < o->pages.size(); i++) touch(a, i * PAGE_SIZE); return m; }
static mach_vm_address_t handon(xg_map *m, task_t to) {	// a memory entry, mapped by another process (or the same one)
	std::lock_guard<std::recursive_mutex> l(vm); Object *o = maps.at(m->addr).o; mach_vm_address_t a = enter(o, 0, m->size, to); for (u64 p = 0; p < m->size; p += PAGE_SIZE) touch(a, p); return a; }
static void done(drm_i915_gem_object *o) { o->pins--; i915_gem_object_put(o); }	// the file's own handle
static void exits(void *key, std::vector<drm_i915_gem_object *> os) {	// task_terminate: the map first, then the files (proc_exit)
	{ std::lock_guard<std::recursive_mutex> l(vm); for (auto i = maps.begin(); i != maps.end();) if (i->second.task == (int)(intptr_t)key) { Object *o = i->second.o; i = maps.erase(i); unref(o); } else ++i; }
	xg_map_close(key); for (auto *o : os) done(o); }
static void second() { if (xg_left_work.due.exchange(false)) xg_left_work.f(&xg_left_work.work); }
static void clean(const char *w) { MUST(!bufs && !objects && !mds && maps.empty(), "%s: left behind: %ld buffers, %ld objects, %ld descriptors, %zu mappings", w, bufs.load(), objects.load(), mds.load(), maps.size());
	MUST(!xg_vm_left_n && !xg_vm_left_bytes && xg_vm_left_made == xg_vm_left_back && list_empty(&xg_left), "%s: the counters do not close", w); }

int main() {
	xg_i915_map_init_test(); MUST(xg_vm_alone == 3, "alone is %d", xg_vm_alone); clean("start");
	for (int loose = 0; loose < 2; loose++) for (unsigned pages : { 1u, 2u, 16u, 700u }) for (int cache : { XG_VM_CACHE_WB, XG_VM_CACHE_WC }) for (int rw = 0; rw < 2; rw++) {
		void *k = (void *)5; char w[80]; snprintf(w, sizeof w, "%u pages, %s, cache %d, %s", pages, loose ? "loose" : "one block", cache, rw ? "written" : "read only");
		auto *o = buffer(pages, loose); auto *m = mapit(k, o, cache, rw); xg_drm_munmap u = { m->addr, m->size };			// nobody else: given back at once
		me = 5; MUST(!xg_map_munmap(k, &u), "%s: munmap", w); done(o); clean(w); MUST(!xg_left_work.due, "%s: the worker has nothing to do", w);
		o = buffer(pages, loose); mapit(k, o, cache, rw); exits(k, { o }); clean(w);
		o = buffer(pages, loose); m = mapit(k, o, cache, rw); auto c = handon(m, 6); exits(k, { o });					// a copy outlives the process
		MUST(xg_vm_left_n == 1 && bufs == 1 && xg_vm_left_bytes == pages * PAGE_SIZE, "%s: the copy's memory was not kept", w);
		for (int i = 0; i < 3; i++) { second(); MUST(bufs == 1 && xg_left_work.due, "%s: gave up on the copy", w); }
		for (unsigned p = 0; p < pages; p++) MUST(touch(c, p * PAGE_SIZE), "%s: the copy lost page %u", w, p);
		auto c2 = enter(maps.at(c).o, 0, pages * PAGE_SIZE, 7); leave(c); second(); MUST(bufs == 1, "%s: a copy of the copy", w);	// handed on again
		leave(c2); second(); clean(w); MUST(!xg_left_work.due, "%s: the worker went on", w);
		o = buffer(pages, loose); m = mapit(k, o, cache, rw); c = handon(m, 5); u = { m->addr, m->size }; MUST(!xg_map_munmap(k, &u), "munmap"); done(o);	// a second address in the same process
		MUST(bufs == 1, "%s: the second address was not seen", w); second(); MUST(bufs == 1, "%s", w); leave(c); second(); clean(w);
		o = buffer(pages, loose); m = mapit(k, o, cache, rw); c = handon(m, 6); nova = true; exits(k, { o }); MUST(bufs == 1, "%s: not known is not nobody", w); second(); nova = false; second(); MUST(bufs == 1, "%s", w); leave(c); second(); clean(w);
	}
	{ void *a = (void *)5, *b = (void *)6; auto *o = buffer(16, false); o->refs++; o->pins++; auto *m = mapit(a, o); mapit(b, o); auto c = handon(m, 7);	// two processes share the buffer the right way, one hands it on
		exits(a, { o }); MUST(xg_vm_left_n == 1, "shared: kept"); exits(b, { o }); MUST(bufs == 1 && xg_vm_left_n == 1, "shared: only the handed one waits"); leave(c); second(); clean("shared"); }
	blind = true; xg_vm_x_copies_init(); MUST(xg_vm_alone == -1 && logs, "a macOS that does not count went unnoticed"); { auto *o = buffer(3, true); mapit((void *)5, o); exits((void *)5, { o }); clean("not counted"); }
	blind = false; xg_vm_x_copies_init(); MUST(xg_vm_alone == 3, "counted again");
	std::atomic<bool> stop{ false }; std::thread w([&] { while (!stop) { second(); std::this_thread::yield(); } }); std::vector<std::thread> t;		// many processes, the worker running all the time
	for (int i = 0; i < 6; i++) t.emplace_back([i] { unsigned s = 77u * i + 1; me = 100 + i; void *k = (void *)(intptr_t)(100 + i); std::vector<mach_vm_address_t> cs;
		for (int n = 0; n < 60; n++) { std::vector<drm_i915_gem_object *> os; for (int b = 0; b < 4; b++) { s = s * 1103515245 + 12345; auto *o = buffer(1 + (s >> 16) % 20, (s >> 8) & 1); auto *m = mapit(k, o); os.push_back(o); if ((s >> 20) & 1) cs.push_back(handon(m, 200 + i)); }
			exits(k, os); while (cs.size() > 5) { leave(cs.front()); cs.erase(cs.begin()); } }
		for (auto c : cs) leave(c); });
	for (auto &x : t) x.join(); stop = true; w.join(); second(); second(); clean("many"); MUST(xg_vm_left_made > 400, "only %llu copies", xg_vm_left_made);
	printf("ok: the last user keeps the memory: 32 kinds of buffer, exit and munmap, copies of copies, %llu kept and given back\n", xg_vm_left_made); return 0;
}
