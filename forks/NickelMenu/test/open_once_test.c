// Fern: host unit test for src/openonce.c, the one-shot open flag.
//
//   cc -std=c99 -Wall -Wextra -Werror -Isrc src/openonce.c test/open_once_test.c -o open_once_test
//   ./open_once_test <empty scratch folder>
//
// Prints one line per check and exits 1 if any failed.

#define _DEFAULT_SOURCE
#define _DARWIN_C_SOURCE
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <unistd.h>

#include "openonce.h"

static int failures = 0;
static char dir[1024];
static char flag[1100];
static char hidden[1100];
static time_t now;

#define CHECK(cond, ...) do { \
    if (cond) { printf("ok    "); } else { printf("FAIL  "); failures++; } \
    printf(__VA_ARGS__); printf("\n"); \
} while (0)

static bool exists(const char *p) {
    struct stat st;
    return lstat(p, &st) == 0;
}

static void make_flag(long long age_s) {
    FILE *f = fopen(flag, "w");
    if (!f) { perror(flag); exit(2); }
    fclose(f);
    struct timeval tv[2] = {{(time_t)(now - age_s), 0}, {(time_t)(now - age_s), 0}};
    if (utimes(flag, tv)) { perror("utimes"); exit(2); }
}

static nm_open_once_result_t consume_new(const char *path, nm_open_once_info_t *info) {
    nm_open_once_state_t state = {0};
    return nm_open_once_consume(&state, path, now, info);
}

static void age_case(const char *name, long long age_s, nm_open_once_result_t want) {
    make_flag(age_s);
    nm_open_once_info_t info;
    nm_open_once_result_t r = consume_new(flag, &info);
    CHECK(r == want, "%s: age %llds -> %s (want %s)", name, age_s, nm_open_once_result_str(r), nm_open_once_result_str(want));
    CHECK(info.age_s == age_s, "%s: reported age %llds", name, info.age_s);
    CHECK(!exists(flag) && !exists(hidden), "%s: flag and hidden copy deleted", name);
    CHECK(info.step == NULL, "%s: no failed step", name);
}

int main(int argc, char **argv) {
    if (argc != 2) {
        fprintf(stderr, "usage: %s <empty scratch folder>\n", argv[0]);
        return 2;
    }
    snprintf(dir, sizeof(dir), "%s", argv[1]);
    snprintf(flag, sizeof(flag), "%s/open-fern-once", dir);
    snprintf(hidden, sizeof(hidden), "%s/.open-fern-once.consumed", dir);
    now = time(NULL);

    // Absent flag, then the once-per-process latch.
    {
        nm_open_once_state_t state = {0};
        nm_open_once_result_t r = nm_open_once_consume(&state, flag, now, NULL);
        CHECK(r == NM_OPEN_ONCE_ABSENT, "absent flag -> %s", nm_open_once_result_str(r));
        CHECK(state.checked, "absent flag sets the latch");
        make_flag(5);
        r = nm_open_once_consume(&state, flag, now, NULL);
        CHECK(r == NM_OPEN_ONCE_DONE, "second check in the same process -> %s", nm_open_once_result_str(r));
        CHECK(exists(flag), "second check leaves a new flag untouched");
        unlink(flag);
    }

    // Fresh: consumed and reported fresh; the latch then blocks a second launch.
    {
        nm_open_once_state_t state = {0};
        make_flag(10);
        nm_open_once_result_t r = nm_open_once_consume(&state, flag, now, NULL);
        CHECK(r == NM_OPEN_ONCE_FRESH, "fresh flag -> %s", nm_open_once_result_str(r));
        CHECK(!exists(flag) && !exists(hidden), "fresh flag deleted before the launch");
        make_flag(10);
        r = nm_open_once_consume(&state, flag, now, NULL);
        CHECK(r == NM_OPEN_ONCE_DONE, "fresh flag again in the same process -> %s", nm_open_once_result_str(r));
        unlink(flag);
    }

    // Age limits.
    age_case("just written", 0, NM_OPEN_ONCE_FRESH);
    age_case("at the limit", NM_OPEN_ONCE_MAX_AGE_S, NM_OPEN_ONCE_FRESH);
    age_case("one second past the limit", NM_OPEN_ONCE_MAX_AGE_S + 1, NM_OPEN_ONCE_STALE);
    age_case("a day old", 86400, NM_OPEN_ONCE_STALE);
    age_case("slightly in the future", -NM_OPEN_ONCE_FUTURE_S, NM_OPEN_ONCE_FRESH);
    age_case("far in the future", -NM_OPEN_ONCE_FUTURE_S - 1, NM_OPEN_ONCE_STALE);

    // A leftover hidden copy from an interrupted run is replaced and removed.
    {
        FILE *f = fopen(hidden, "w");
        if (f) fclose(f);
        make_flag(20);
        nm_open_once_result_t r = consume_new(flag, NULL);
        CHECK(r == NM_OPEN_ONCE_FRESH, "flag with a leftover hidden copy -> %s", nm_open_once_result_str(r));
        CHECK(!exists(flag) && !exists(hidden), "leftover hidden copy removed");
    }

    // Bad paths touch nothing and still set the latch.
    {
        const char *bad[] = {"", "open-fern-once", "relative/open-fern-once", "/trailing/", NULL};
        for (int i = 0; bad[i]; i++) {
            nm_open_once_result_t r = consume_new(bad[i], NULL);
            CHECK(r == NM_OPEN_ONCE_BAD_PATH, "path '%s' -> %s", bad[i], nm_open_once_result_str(r));
        }
        nm_open_once_result_t r = consume_new(NULL, NULL);
        CHECK(r == NM_OPEN_ONCE_BAD_PATH, "NULL path -> %s", nm_open_once_result_str(r));
        nm_open_once_state_t state = {0};
        nm_open_once_consume(&state, "relative", now, NULL);
        CHECK(state.checked, "a bad path sets the latch");
    }

    // A directory or a symlink is consumed but never launches.
    {
        mkdir(flag, 0755);
        nm_open_once_result_t r = consume_new(flag, NULL);
        CHECK(r == NM_OPEN_ONCE_INVALID, "directory at the flag path -> %s", nm_open_once_result_str(r));
        CHECK(!exists(flag) && !exists(hidden), "empty directory removed");

        char target[1200];
        snprintf(target, sizeof(target), "%s/target", dir);
        FILE *f = fopen(target, "w");
        if (f) fclose(f);
        if (symlink(target, flag)) { perror("symlink"); return 2; }
        nm_open_once_info_t info;
        r = consume_new(flag, &info);
        CHECK(r == NM_OPEN_ONCE_INVALID, "symlink at the flag path -> %s", nm_open_once_result_str(r));
        CHECK(!exists(flag) && !exists(hidden), "symlink removed");
        CHECK(exists(target), "symlink target left alone");
        unlink(target);
    }

    // A flag that can't be moved: error, no launch.
    if (geteuid() != 0) {
        char locked[1100], lflag[1200];
        snprintf(locked, sizeof(locked), "%s/locked", dir);
        snprintf(lflag, sizeof(lflag), "%s/open-fern-once", locked);
        mkdir(locked, 0755);
        FILE *f = fopen(lflag, "w");
        if (f) fclose(f);
        chmod(locked, 0555);
        nm_open_once_info_t info;
        nm_open_once_result_t r = consume_new(lflag, &info);
        CHECK(r == NM_OPEN_ONCE_ERROR, "flag in a read-only folder -> %s", nm_open_once_result_str(r));
        CHECK(info.step && !strcmp(info.step, "rename") && info.err == EACCES, "error names the rename step (%s, %s)",
              info.step ? info.step : "none", strerror(info.err));
        chmod(locked, 0755);
        unlink(lflag);
        rmdir(locked);
    } else {
        printf("skip  read-only folder case (running as root)\n");
    }

    printf("%s: %d failed\n", failures ? "FAIL" : "PASS", failures);
    return failures ? 1 : 0;
}
