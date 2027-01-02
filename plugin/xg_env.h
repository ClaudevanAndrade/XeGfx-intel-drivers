// SPDX-License-Identifier: BSD-2-Clause
/* setenv and unsetenv for a library that is loaded into somebody else's program (issue 47).
 * libc edits the array behind `environ` in place, and may move and free it. A program that looked at it once and kept the address, as
 * those written in Zig do (Ghostty), then reads a hole or freed memory. Here every change makes a new array and only the pointer moves:
 * an array that was ever current, and its strings, stay as they were. What is left behind is a few KB per process. */
#ifndef XG_ENV_H
#define XG_ENV_H
#include <crt_externs.h>
#include <errno.h>
#include <os/lock.h>
#include <stdlib.h>
#include <string.h>
__attribute__((weak, visibility("hidden"))) os_unfair_lock xg_env_lock = OS_UNFAIR_LOCK_INIT;   // one for the whole library
static inline int xg_env_is(const char *line, const char *name, size_t n) { return !strncmp(line, name, n) && line[n] == '='; }
// value NULL: take it out
static inline int xg_env_change(const char *name, const char *value, int over)
{
    const size_t nl = name ? strlen(name) : 0; if (!nl || strchr(name, '=')) { errno = EINVAL; return -1; }
    char *line = NULL;
    if (value) { const size_t vl = strlen(value) + 1; if (!(line = malloc(nl + 1 + vl))) return -1;
                 memcpy(line, name, nl); line[nl] = '='; memcpy(line + nl + 1, value, vl); }
    os_unfair_lock_lock(&xg_env_lock);
    char ***at = _NSGetEnviron(), **old = *at; size_t n = 0; const char *has = NULL;
    for (; old && old[n]; n++) if (!has && xg_env_is(old[n], name, nl)) has = old[n];
    int r = 0; char **now = NULL;
    if (value ? !has || (over && strcmp(has, line)) : has != NULL) {
        if (!(now = malloc((n + 2) * sizeof *now))) r = -1;   // from the default zone, as libc's own: it may take over from here
        else { size_t k = 0; int put = 0;
            for (size_t i = 0; i < n; i++) { if (!xg_env_is(old[i], name, nl)) now[k++] = old[i]; else if (line && !put) { now[k++] = line; put = 1; } }
            if (line && !put) now[k++] = line;
            now[k] = NULL; __atomic_store_n(at, now, __ATOMIC_RELEASE); }
    }
    os_unfair_lock_unlock(&xg_env_lock);
    if (!now) free(line);
    return r;
}
static inline int xg_setenv(const char *name, const char *value, int over) { return value ? xg_env_change(name, value, over) : (errno = EINVAL, -1); }
static inline int xg_unsetenv(const char *name) { return xg_env_change(name, NULL, 1); }
#endif
