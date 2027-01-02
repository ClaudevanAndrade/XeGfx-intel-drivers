// A library with its own operator new and delete, as UnityPlayer.dylib exports: what it returns is not something free() knows.
#include <cstdlib>
#include <new>
#include <string>
static void *take(std::size_t n) { char *p = (char *)std::malloc(n + 64); if (!p) std::abort(); return p + 64; }
static void drop(void *p) { if (p) std::free((char *)p - 64); }
void *operator new(std::size_t n) { return take(n); }
void *operator new[](std::size_t n) { return take(n); }
void *operator new(std::size_t n, const std::nothrow_t &) noexcept { return take(n); }
void *operator new[](std::size_t n, const std::nothrow_t &) noexcept { return take(n); }
void operator delete(void *p) noexcept { drop(p); }
void operator delete[](void *p) noexcept { drop(p); }
void operator delete(void *p, const std::nothrow_t &) noexcept { drop(p); }
void operator delete[](void *p, const std::nothrow_t &) noexcept { drop(p); }
// Strings that grow inside libc++ and are freed here: they show that dyld made libc++ use the pair above.
extern "C" int own_uses(int n) {
    int t = 0;
    for (int i = 0; i < n; i++) { std::string s; for (int k = 0; k < 30; k++) s.append("a longer text "); t += (int)s.size(); }
    return t;
}
struct alignas(64) wide { char c[64]; };
extern "C" void *own_wide(void) { return new wide; }
extern "C" void own_wide_free(void *p) { delete (wide *)p; }
