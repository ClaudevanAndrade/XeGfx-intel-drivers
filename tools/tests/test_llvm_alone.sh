#!/bin/bash
# The bundled LLVM and Apple's in one process, in both orders: after build/llvm_alone.py neither may point into the other.
# The library as it comes must, or this proves nothing. Use: test_llvm_alone.sh [libLLVM.dylib as it comes]
set -u
HERE=$(cd "$(dirname "$0")" && pwd); L=${1:-/Library/GPUBundles/NVMTLDriver.bundle/Contents/MacOS/air-runtime/libLLVM.dylib}
[ -f "$L" ] || { echo "skipped: no $L"; exit 0; }
T=$(cd "$(mktemp -d)" && pwd -P); trap 'rm -rf "$T"' EXIT; R=0
mkdir "$T/as-is" "$T/alone"; cp -X "$L" "$T/as-is/libLLVM.dylib"; for d in as-is alone; do ln -s "$(dirname "$L")/libzstd.1.dylib" "$T/$d/"; done
/usr/bin/clang -O1 "$HERE/host/llvm_alone_test.c" -o "$T/t" || exit 1
python3 -I "$HERE/../../build/llvm_alone.py" "$L" "$T/alone/libLLVM.dylib" && codesign -f -s - "$T/alone/libLLVM.dylib" 2>/dev/null || exit 1
for a in /System/Library/PrivateFrameworks/GPUCompiler.framework/Versions/32023/Libraries/libLLVM.dylib /System/Library/Frameworks/OpenGL.framework/Versions/A/Libraries/libLLVMContainer.dylib; do
    W=$("$T/t" "$T/as-is/libLLVM.dylib" "$a" 1) || { echo "skipped: $a"; continue; }
    [ "${W% *}" -gt 0 ] && echo "ok   as it comes, after $(basename "$a"): ${W% *} pointers of ours in Apple's" || { echo "FAIL as it comes: nothing shared ($W), so this proves nothing"; R=1; }
    # A number of LLVM's tables (0x11e000010) now and then falls on a symbol where the libraries were loaded, 1 run in 160: a real pointer is there in every run.
    for o in 1 0; do for k in 1 2 3; do N=$("$T/t" "$T/alone/libLLVM.dylib" "$a" $o); [ "$N" = "0 0" ] && break; done; [ "$N" = "0 0" ] && echo "ok   alone, $(basename "$a") $([ $o = 1 ] && echo first || echo second): none either way" || { echo "FAIL alone, order $o: $N"; R=1; }; done
done
python3 -I "$HERE/../../build/llvm_alone.py" "$T/alone/libLLVM.dylib" "$T/again" | grep -q ' 0 weak imports bound to itself, 0 ' && echo "ok   a file already done has nothing left to change" || { echo "FAIL a second pass changes it"; R=1; }
# An app with operator new and delete of its own (every Unity game): dyld makes libc++ use them, and LLVM has to as well. In a library and in the program.
own() { "$@" >/dev/null 2>&1; }
O="-std=c++17 -O2 -mmacosx-version-min=11.0 -Wl,-no_fixup_chains"; H="$HERE/host"
/usr/bin/clang -c "$H/llvm_own_new_main.c" -o "$T/m.o" && /usr/bin/clang++ -dynamiclib $O "$H/llvm_own_new.cpp" -o "$T/libown.dylib" 2>/dev/null &&
    /usr/bin/clang++ "$T/m.o" "$T/libown.dylib" -o "$T/in-library" && /usr/bin/clang++ -std=c++17 -O2 "$H/llvm_own_new.cpp" "$T/m.o" -o "$T/in-program" || exit 1
for p in in-library in-program; do
    own "$T/$p" own || { echo "skipped: new and delete $p do not work here even without LLVM"; continue; }
    own "$T/$p" "$T/alone/libLLVM.dylib" && echo "ok   an app with its own new and delete ($p) opens it" || { echo "FAIL an app with its own new and delete ($p) aborts"; R=1; }
done
[ $R = 0 ] && echo "all ok" || echo FAILED; exit $R
