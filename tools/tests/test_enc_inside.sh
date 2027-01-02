#!/bin/bash
# Which processes get our encoders when the library is loaded in the middle of a compression session (video/vt/xevtenc.c, inside_session):
# AirPlay's helper always, VideoToolbox's encoding service only with -xegfxairplay (issue 35), a command-line tool never.
set -eu; cd "$(dirname "$0")/../.."; T=$(mktemp -d); trap 'rm -r "$T"' EXIT
sed -n '/^static bool airplay_on/,/^}/p;/^static bool inside_session/,/^}/p' video/vt/xevtenc.c > "$T/i.inc"
cat > "$T/t.c" <<'C'
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>
#include <dlfcn.h>
#include <execinfo.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "i.inc"
__attribute__((noinline)) int VTCompressionSessionCreateHere(void) { const int r = inside_session(); __asm__ volatile(""); return r; }
int main(void) { printf("%d %d\n", VTCompressionSessionCreateHere(), inside_session()); return 0; }
C
clang -O0 -Wall -I"$T" "$T/t.c" -framework IOKit -framework CoreFoundation -o "$T/ffmpeg"; cp "$T/ffmpeg" "$T/VTEncoderXPCService"; cp "$T/ffmpeg" "$T/AirPlayXPCHelper"
n=0; ve() { [ "$2" = "$3" ] && echo "ok $1" || { echo "FAIL $1: $2, not $3"; n=1; }; }
on=$(ioreg -l -w0 | grep -c '"IOGVACodec" = "XeGfx"' || true)
ve "a command-line tool is left out in a session, not outside one" "$("$T/ffmpeg")" "1 0"
ve "with AirPlay on too" "$(XEVT_AIRPLAY=1 "$T/ffmpeg")" "1 0"
ve "AirPlay's helper is let in" "$("$T/AirPlayXPCHelper")" "0 0"
ve "the encoding service, AirPlay off" "$("$T/VTEncoderXPCService")" "$([ "$on" = 0 ] && echo "1 0" || echo "0 0")"
ve "the encoding service, AirPlay on" "$(XEVT_AIRPLAY=1 "$T/VTEncoderXPCService")" "0 0"
exit $n
