// llvm_own_new_main own | <library>: its own strings, or the library opened (its constructors run) and one module made and printed.
#include <dlfcn.h>
#include <stdio.h>
#include <string.h>
extern int own_uses(int);
int main(int c, char **v) {
    setvbuf(stdout, 0, _IONBF, 0);
    if (c < 2) return 2;
    if (own_uses(200) != 84000) return 4;
    if (!strcmp(v[1], "own")) return 0;
    void *l = dlopen(v[1], RTLD_NOW | RTLD_LOCAL);
    if (!l) { puts(dlerror()); return 3; }
    void *(*ctx)(void) = dlsym(l, "LLVMContextCreate"), *(*mod)(const char *, void *) = dlsym(l, "LLVMModuleCreateWithNameInContext");
    char *(*text)(void *) = dlsym(l, "LLVMPrintModuleToString"); void (*drop)(char *) = dlsym(l, "LLVMDisposeMessage"), (*end)(void *) = dlsym(l, "LLVMDisposeModule");
    void *m = mod("a module with a name longer than a short string", ctx()); char *s = text(m); int ok = strstr(s, "longer than a short string") != 0;
    drop(s); end(m); own_uses(200);
    return ok ? 0 : 5;
}
