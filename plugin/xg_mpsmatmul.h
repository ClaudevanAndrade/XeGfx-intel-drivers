// <wtl> Matrix products of MPSGraph and MPSNDArrayMatrixMultiplication on a GPU named "Intel" (macOS 26).
//
// MPSCore gives a device the kind 0x18 when its name has "Intel". -[MPSNDArrayMatrixMultiplication initWithDevice:sourceCount:] makes no
// MPSMatrixMultiplication (_mmul) for the kinds 0x12 to 0x18, but the encoder those kinds share still sends the product to _mmul for
// every kind that is not Apple's. The messages go to nil: nothing is encoded, no error is given, and the result stays all zeros.
// -initWithCoder:device: of the same class always makes it. So the missing kernel is made here, with the values that one uses; a macOS
// that makes it by itself finds nothing to do. The product then runs through MPSMatrixMultiplication, which is right on this GPU.
//
// Two methods of that one class are wrapped, in processes that use MPS only: the init, and the step every encode starts with, for a kernel
// whose init was already running when MPS first asked for the device.
// NVMTL_MPS_MATMUL=0 with NVMTL_PROCESS_ENV=1 turns it off. Test: g15/medir/mpsgraph-matriz.m
#ifndef XG_MPSMATMUL_H
#define XG_MPSMATMUL_H
#include <objc/message.h>
#include <objc/runtime.h>
#include <pthread.h>
#include <stdatomic.h>

static ptrdiff_t g_xgMpsMmul;   // where _mmul is in the kernel
static void *(*g_xgMpsInit)(void *, SEL, void *, unsigned long);
static void *(*g_xgMpsPre)(void *, SEL, void *, void *, void *, void *, void *);

// Plain pointers: ARC must not count what an init consumes or gives back.
static void xg_mps_mmul_fill(void *kernel, void *device)
{
    _Atomic(void *) *slot = (_Atomic(void *) *)((char *)kernel + g_xgMpsMmul); void *none = NULL;
    if (!device || atomic_load(slot)) return;
    Class c = objc_getClass("MPSMatrixMultiplication"); if (!c) return;
    SEL s = sel_registerName("initWithDevice:transposeLeft:transposeRight:resultRows:resultColumns:interiorColumns:alpha:beta:");
    if (!class_getInstanceMethod(c, s)) return;
    void *m = ((void *(*)(Class, SEL))objc_msgSend)(c, sel_registerName("alloc"));
    // the sizes, alpha and beta are set again at every encode
    m = ((void *(*)(void *, SEL, void *, BOOL, BOOL, unsigned long, unsigned long, unsigned long, double, double))objc_msgSend)(m, s, device, NO, NO, 0, 0, 0, 1.0, 1.0);
    if (m && !atomic_compare_exchange_strong(slot, &none, m)) ((void (*)(void *, SEL))objc_msgSend)(m, sel_registerName("release"));   // the kernel's dealloc releases the one kept
}
static void *xg_mps_init(void *self, SEL s, void *device, unsigned long sources)
{
    void *k = g_xgMpsInit(self, s, device, sources);
    if (k) xg_mps_mmul_fill(k, device);
    return k;
}
static void *xg_mps_pre(void *self, SEL s, void *enc, void *cb, void *sources, void *dest, void *dag)
{
    if (!*(void **)((char *)self + g_xgMpsMmul)) xg_mps_mmul_fill(self, ((void *(*)(void *, SEL))objc_msgSend)(self, sel_registerName("device")));
    return g_xgMpsPre(self, s, enc, cb, sources, dest, dag);
}
// The class's own method, not one it inherits: replacing that one would change every other kernel.
static Method xg_mps_own(Class c, const char *name, unsigned args)
{
    SEL s = sel_registerName(name); Method m = class_getInstanceMethod(c, s);
    return m && m != class_getInstanceMethod(class_getSuperclass(c), s) && method_getNumberOfArguments(m) == args ? m : NULL;
}
// Called when MPS describes the device to itself, before any of its kernels can encode.
static void xg_mps_matmul_install(int wanted)
{
    static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER; static _Atomic int done;
    if (!wanted || atomic_load(&done)) return;
    Class c = objc_getClass("MPSNDArrayMatrixMultiplication"); if (!c) return;   // not loaded yet: asked again with the next MPS device
    pthread_mutex_lock(&lock);
    if (!atomic_load(&done)) {
        Method init = xg_mps_own(c, "initWithDevice:sourceCount:", 4);
        Method pre = xg_mps_own(c, "encodePreProcessingToCommandEncoder:commandBuffer:sourceArrays:destinationArray:kernelDAGObject:", 7);
        Ivar v = class_getInstanceVariable(c, "_mmul"); const char *t = v ? ivar_getTypeEncoding(v) : NULL;
        if (init && pre && t && t[0] == '@') {
            g_xgMpsMmul = ivar_getOffset(v);
            g_xgMpsInit = (void *)method_getImplementation(init); g_xgMpsPre = (void *)method_getImplementation(pre);
            atomic_thread_fence(memory_order_seq_cst);
            method_setImplementation(pre, (IMP)xg_mps_pre); method_setImplementation(init, (IMP)xg_mps_init);
        }
        atomic_store(&done, 1);   // another shape of the class: left as it is
    }
    pthread_mutex_unlock(&lock);
}
#endif
