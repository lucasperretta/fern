#include <errno.h>
#include <limits.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#include "openonce.h"

#ifndef PATH_MAX
#define PATH_MAX 4096
#endif

// Fern: see openonce.h.

static void nm_open_once_fail(nm_open_once_info_t *info, const char *step, int err) {
    info->step = step;
    info->err = err;
}

nm_open_once_result_t nm_open_once_consume(nm_open_once_state_t *state, const char *path, time_t now, nm_open_once_info_t *info) {
    nm_open_once_info_t ignored;
    if (!info)
        info = &ignored;
    *info = (nm_open_once_info_t){0};

    // The latch comes first: whatever happens below, the flag is looked at
    // only once per process, so a later rebuild of the tab never launches.
    if (state->checked)
        return NM_OPEN_ONCE_DONE;
    state->checked = true;

    // The hidden name sits in the flag's own folder (so rename stays on one
    // file system and is atomic): <dir>/.<name>.consumed
    const char *slash = path ? strrchr(path, '/') : NULL;
    if (!path || path[0] != '/' || !slash || !slash[1])
        return NM_OPEN_ONCE_BAD_PATH;
    char tmp[PATH_MAX];
    int n = snprintf(tmp, sizeof(tmp), "%.*s/.%s.consumed", (int)(slash - path), path, slash + 1);
    if (n < 0 || (size_t)n >= sizeof(tmp))
        return NM_OPEN_ONCE_BAD_PATH;

    // Take the flag away first. A leftover hidden copy from an interrupted
    // earlier run is simply replaced.
    if (rename(path, tmp)) {
        int err = errno;
        if (err == ENOENT)
            return NM_OPEN_ONCE_ABSENT;
        // Could not move it: at least try to delete it, so it can't fire
        // later, but don't open (its age is unknown).
        nm_open_once_fail(info, "rename", err);
        unlink(path);
        return NM_OPEN_ONCE_ERROR;
    }

    struct stat st;
    if (lstat(tmp, &st)) {
        nm_open_once_fail(info, "stat", errno);
        unlink(tmp);
        return NM_OPEN_ONCE_ERROR;
    }

    // Delete the hidden copy. The flag is already gone from its own path, so
    // a failure here can't make it fire again; it is reported, not fatal.
    if (S_ISDIR(st.st_mode) ? rmdir(tmp) : unlink(tmp))
        nm_open_once_fail(info, "unlink", errno);

    if (!S_ISREG(st.st_mode))
        return NM_OPEN_ONCE_INVALID;

    info->age_s = (long long)now - (long long)st.st_mtime;
    if (info->age_s > NM_OPEN_ONCE_MAX_AGE_S || info->age_s < -NM_OPEN_ONCE_FUTURE_S)
        return NM_OPEN_ONCE_STALE;
    return NM_OPEN_ONCE_FRESH;
}

const char *nm_open_once_result_str(nm_open_once_result_t r) {
    switch (r) {
    case NM_OPEN_ONCE_DONE:     return "already checked";
    case NM_OPEN_ONCE_BAD_PATH: return "bad path";
    case NM_OPEN_ONCE_ABSENT:   return "absent";
    case NM_OPEN_ONCE_FRESH:    return "fresh";
    case NM_OPEN_ONCE_STALE:    return "stale";
    case NM_OPEN_ONCE_INVALID:  return "not a regular file";
    case NM_OPEN_ONCE_ERROR:    return "error";
    }
    return "unknown";
}
