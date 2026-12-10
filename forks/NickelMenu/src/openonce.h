#ifndef NM_OPENONCE_H
#define NM_OPENONCE_H
#ifdef __cplusplus
extern "C" {
#endif

// Fern: the one-shot "open once" flag behind
// experimental:menu_main_15505_open_once:<path>.
//
// Another program (Fern, just before it restarts the Kobo) creates the flag
// file. The first time Nickel builds the NickelMenu tab in a process,
// nm_open_once_consume takes the flag away before anything else happens: it
// renames it to a hidden name in the same folder, reads its modification
// time there and deletes it. So the flag is gone even if the launch that
// follows fails, and it can never fire twice. The caller then runs the tab's
// tap item only for NM_OPEN_ONCE_FRESH.
//
// This file is plain C with no Qt or Nickel dependency, so it can be tested
// on the host (test/open_once_test.c).

#include <stdbool.h>
#include <time.h>

// Fern: a flag older than this (by mtime) is deleted without a launch.
#define NM_OPEN_ONCE_MAX_AGE_S 900

// Fern: a flag dated this far in the future still counts as fresh (clock
// adjustments around a restart). Anything further ahead is stale.
#define NM_OPEN_ONCE_FUTURE_S 60

typedef enum {
    NM_OPEN_ONCE_DONE,    // already checked in this process; nothing touched
    NM_OPEN_ONCE_BAD_PATH,// the path is empty, relative or too long; nothing touched
    NM_OPEN_ONCE_ABSENT,  // no flag
    NM_OPEN_ONCE_FRESH,   // flag consumed, recent enough: open once
    NM_OPEN_ONCE_STALE,   // flag consumed, too old or dated in the future: don't open
    NM_OPEN_ONCE_INVALID, // something other than a regular file was consumed: don't open
    NM_OPEN_ONCE_ERROR,   // the flag could not be taken away: don't open
} nm_open_once_result_t;

typedef struct {
    bool checked;  // the latch: set by the first nm_open_once_consume call
} nm_open_once_state_t;

typedef struct {
    long long age_s;     // now - mtime of the consumed flag (FRESH, STALE)
    int err;             // errno of the failed step (ERROR), or of a failed delete after the rename
    const char *step;    // the failed step: "rename", "stat" or "unlink" (NULL if none failed)
} nm_open_once_info_t;

// nm_open_once_consume checks and consumes the flag at path, once per state.
// now is the current time (time(NULL) on the device). info may be NULL.
nm_open_once_result_t nm_open_once_consume(nm_open_once_state_t *state, const char *path, time_t now, nm_open_once_info_t *info);

// nm_open_once_result_str names a result for the log.
const char *nm_open_once_result_str(nm_open_once_result_t r);

#ifdef __cplusplus
}
#endif
#endif
