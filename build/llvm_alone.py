#!/usr/bin/env python3
"""Makes the bundled libLLVM.dylib use its own code only.

It exports C++ templates and inline functions as weak definitions. dyld shares those between all the images of a process, also with
RTLD_LOCAL, and takes the first one it finds: in an app that has already opened Apple's LLVM (its shader compiler, or OpenGL) about 490
pointers of ours went to Apple's, another version with other structures. Here every weak import is bound to one library: this one where
it defines the symbol, else the C++ library; and the header flag that offers its symbols to the others goes away.
operator new and delete stay shared, as in any other library: an app may bring its own (every Unity game does), dyld then makes libc++ use
them too, and a string libc++ allocated for LLVM has to be freed by the same pair. Bound to libc++ they aborted in LLVM's constructors.
Use: llvm_alone.py <in> <out>. The result has to be signed again. Refuses anything it does not know, and a file already done is copied."""
import re, struct, subprocess, sys

WEAK_DEFINES = 0x8000                                                      # BINDS_TO_WEAK stays, for new and delete
NEW_DELETE = re.compile(r'__Z(n[wa]m|d[la]Pvm?)(St11align_val_t)?(RKSt9nothrow_t)?$')


def main(src, dst):
    b = bytearray(open(src, 'rb').read())
    magic, _, _, _, ncmds, _, flags, _ = struct.unpack_from('<8I', b, 0)
    assert magic == 0xfeedfacf, 'not a 64-bit Mach-O'
    at, libs, fix = 32, [], None
    for _ in range(ncmds):
        cmd, size = struct.unpack_from('<2I', b, at)
        if cmd in (0xc, 0x80000018, 0x8000001f, 0x80000023, 0x20):       # LC_LOAD_DYLIB and its variants, in order
            libs.append(b[at + struct.unpack_from('<I', b, at + 8)[0]:at + size].split(b'\0')[0].decode())
        if cmd == 0x80000034:
            fix = struct.unpack_from('<2I', b, at + 8)[0]
        at += size
    assert fix, 'no chained fixups'
    _, _, imports, symbols, count, kind, packed = struct.unpack_from('<7I', b, fix)
    assert kind == 1 and packed == 0, 'imports in a format this does not know'
    cxx = [i + 1 for i, n in enumerate(libs) if n == '/usr/lib/libc++.1.dylib']
    assert len(cxx) == 1, 'libc++ not found once'
    out = subprocess.run(['nm', '-gjU', src], check=True, capture_output=True, text=True).stdout
    own = set(out.split())
    mine = other = shared = 0
    for i in range(count):
        o = fix + imports + 4 * i
        v, = struct.unpack_from('<I', b, o)
        if v & 0xff != 0xfd:                                              # BIND_SPECIAL_DYLIB_WEAK_LOOKUP
            continue
        n = fix + symbols + (v >> 9)
        name = b[n:b.index(b'\0', n)].decode()
        if NEW_DELETE.match(name) and name not in own:
            shared += 1
            continue
        if name in own:
            to, mine = 0, mine + 1                                        # BIND_SPECIAL_DYLIB_SELF
        else:
            assert name.startswith(('__ZN', '__ZS', '__ZT', '__ZNK')), name + ': whose is it?'
            to, other = cxx[0], other + 1
        struct.pack_into('<I', b, o, v & ~0xff | to)
    struct.pack_into('<I', b, 24, flags & ~WEAK_DEFINES)
    open(dst, 'wb').write(b)
    assert shared, 'no operator new or delete among the weak imports: is this file from before 28/12?'
    print('libLLVM: %d weak imports bound to itself, %d to libc++, %d (new and delete) left shared' % (mine, other, shared))


main(*sys.argv[1:])
