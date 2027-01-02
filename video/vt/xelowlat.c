// xelowlat.c: low-latency compression sessions on the Intel encoder.
// An app that asks VideoToolbox for low-latency rate control (Discord, when a screen share starts) gets -12902 on a Mac without Apple's own
// video hardware: macOS looks for Apple's encoders by name before it asks any other. When that happens, and only then, the session is made
// again without that request; if the encoder it lands on is ours, it is told of the request by the property it knows (xevtenc.c: the rate
// is held flat) and the app has its session. On any other encoder the app gets macOS's own answer, as before.
// The call is caught in the app's own images, those that import it; nothing that belongs to macOS is touched. Off by default:
// NMXVT_LowLatency(1), from the Metal plugin (xe-live's second number, 1073741824), or XEVT_LOWLAT=1 for one process.
#include <CoreFoundation/CoreFoundation.h>
#include <VideoToolbox/VideoToolbox.h>
#include <mach-o/dyld.h>
#include <mach-o/loader.h>
#include <mach-o/nlist.h>
#include <mach/mach.h>
#include <os/log.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

static os_log_t xlog(void) { static os_log_t l; static dispatch_once_t o; dispatch_once(&o, ^{ l = os_log_create("org.xegfx.video", "xelowlat"); }); return l; }

static OSStatus create_session(CFAllocatorRef al, int32_t w, int32_t h, CMVideoCodecType codec, CFDictionaryRef spec, CFDictionaryRef src,
                               CFAllocatorRef data, VTCompressionOutputCallback cb, void *ref, VTCompressionSessionRef *out)
{
    const OSStatus first = VTCompressionSessionCreate(al, w, h, codec, spec, src, data, cb, ref, out);
    if (!first || !out || !spec || (codec != kCMVideoCodecType_H264 && codec != kCMVideoCodecType_HEVC)) return first;
    const CFStringRef low = kVTVideoEncoderSpecification_EnableLowLatencyRateControl;
    const CFTypeRef asked = CFDictionaryGetValue(spec, low);
    if (!asked || CFGetTypeID(asked) != CFBooleanGetTypeID() || !CFBooleanGetValue(asked)) return first;
    CFMutableDictionaryRef plain = CFDictionaryCreateMutableCopy(NULL, 0, spec);
    if (!plain) return first;
    CFDictionaryRemoveValue(plain, low);
    VTCompressionSessionRef s = NULL;
    const OSStatus second = VTCompressionSessionCreate(al, w, h, codec, plain, src, data, cb, ref, &s);
    CFRelease(plain);
    CFStringRef id = NULL; bool ours = false;
    if (!second && s) {
        VTSessionCopyProperty(s, kVTCompressionPropertyKey_EncoderID, NULL, &id);
        ours = id && CFGetTypeID(id) == CFStringGetTypeID() && CFStringHasPrefix(id, CFSTR("org.xegfx.videoencoder."));
        if (id) CFRelease(id);
        ours = ours && !VTSessionSetProperty(s, low, kCFBooleanTrue);
    }
    os_log(xlog(), "xelowlat: %{public}s %dx%d in %{public}s: macOS said %d, %{public}s", codec == kCMVideoCodecType_H264 ? "H.264" : "HEVC", w, h,
           getprogname(), (int)first, ours ? "the Intel encoder takes it" : "and no Intel encoder for it either");
    if (ours) { *out = s; return noErr; }
    if (s) { VTCompressionSessionInvalidate(s); CFRelease(s); }
    return first;
}

// Points this image's own imports of `symbol` at `to`: lazy and non-lazy pointers. Returns how many. Called by the loader for each image,
// so no allocation here; an image that does not import it costs a walk of its undefined names.
static int point_import(const struct mach_header_64 *mh, intptr_t slide, const char *symbol, void *to)
{
    const struct segment_command_64 *le = NULL; const struct symtab_command *st = NULL; const struct dysymtab_command *dy = NULL;
    const uint8_t *lc = (const uint8_t *)(mh + 1);
    for (uint32_t i = 0; i < mh->ncmds; i++, lc += ((const struct load_command *)lc)->cmdsize) {
        const struct load_command *c = (const struct load_command *)lc;
        if (c->cmd == LC_SEGMENT_64 && !strcmp(((const struct segment_command_64 *)c)->segname, SEG_LINKEDIT)) le = (const struct segment_command_64 *)c;
        else if (c->cmd == LC_SYMTAB) st = (const struct symtab_command *)c;
        else if (c->cmd == LC_DYSYMTAB) dy = (const struct dysymtab_command *)c;
    }
    if (!le || !st || !dy || !dy->nindirectsyms || !dy->nundefsym) return 0;
    const uint8_t *base = (const uint8_t *)(slide + (intptr_t)le->vmaddr - (intptr_t)le->fileoff);
    const struct nlist_64 *sym = (const struct nlist_64 *)(base + st->symoff);
    const char *str = (const char *)(base + st->stroff);
    const uint32_t *ind = (const uint32_t *)(base + dy->indirectsymoff);
    uint32_t want = UINT32_MAX;
    for (uint64_t i = dy->iundefsym; i < (uint64_t)dy->iundefsym + dy->nundefsym && i < st->nsyms; i++)
        if (sym[i].n_un.n_strx < st->strsize && !strcmp(str + sym[i].n_un.n_strx, symbol)) { want = (uint32_t)i; break; }
    if (want == UINT32_MAX) return 0;
    int n = 0;
    lc = (const uint8_t *)(mh + 1);
    for (uint32_t i = 0; i < mh->ncmds; i++, lc += ((const struct load_command *)lc)->cmdsize) {
        const struct segment_command_64 *sg = (const struct segment_command_64 *)lc;
        if (sg->cmd != LC_SEGMENT_64 || strncmp(sg->segname, "__DATA", 6)) continue;
        const struct section_64 *sec = (const struct section_64 *)(sg + 1);
        for (uint32_t k = 0; k < sg->nsects; k++, sec++) {
            const uint32_t type = sec->flags & SECTION_TYPE;
            if (type != S_LAZY_SYMBOL_POINTERS && type != S_NON_LAZY_SYMBOL_POINTERS) continue;
            void **slot = (void **)(slide + (intptr_t)sec->addr);
            for (uint64_t e = 0; e < sec->size / sizeof(void *) && (uint64_t)sec->reserved1 + e < dy->nindirectsyms; e++) {
                if (ind[sec->reserved1 + e] != want) continue;
                const vm_address_t page = (vm_address_t)&slot[e] & ~(vm_address_t)(vm_page_size - 1);
                const bool ro = !strcmp(sg->segname, "__DATA_CONST");   // read-only once bound: one page opened, written, closed
                if (ro && vm_protect(mach_task_self(), page, vm_page_size, 0, VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY)) continue;
                __atomic_store_n(&slot[e], to, __ATOMIC_RELEASE);
                if (ro) vm_protect(mach_task_self(), page, vm_page_size, 0, VM_PROT_READ);
                n++;
            }
        }
    }
    return n;
}

// Another copy of this library in the same process (one built by hand next to the installed one). Each would send the other's call to
// itself, and a refused session would go round until the stack ended.
static bool is_copy(const struct mach_header_64 *mh)
{
    const uint8_t *lc = (const uint8_t *)(mh + 1);
    for (uint32_t i = 0; i < mh->ncmds; i++, lc += ((const struct load_command *)lc)->cmdsize) {
        const struct dylib_command *d = (const struct dylib_command *)lc;
        if (d->cmd != LC_ID_DYLIB || d->dylib.name.offset >= d->cmdsize) continue;
        const char *id = (const char *)d + d->dylib.name.offset, *last = strrchr(id, '/');
        return !strcmp(last ? last + 1 : id, "libnmxvt.dylib");
    }
    return false;
}

static void image_added(const struct mach_header *h, intptr_t slide)
{
    const struct mach_header_64 *mh = (const struct mach_header_64 *)h;
    if (h == &__dso_handle || mh->magic != MH_MAGIC_64 || (mh->flags & MH_DYLIB_IN_CACHE)) return;   // this library, and macOS itself
    if (is_copy(mh)) return;
    if (point_import(mh, slide, "_VTCompressionSessionCreate", (void *)create_session))
        os_log(xlog(), "xelowlat: watching low-latency encoding in %{public}s", getprogname());
}

__attribute__((visibility("default"))) void NMXVT_LowLatency(int on)
{
    static atomic_flag done = ATOMIC_FLAG_INIT;
    const char *e = getenv("XEVT_LOWLAT");
    if (e && *e) on = e[0] != '0';
    if (!on || atomic_flag_test_and_set(&done)) return;
    _dyld_register_func_for_add_image(image_added);   // the images already here, now, and each later one as it loads
}
