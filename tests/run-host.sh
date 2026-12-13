#!/bin/bash
# Run every host-side Kobo test with its arguments and temporary paths.
#
# Usage: tests/run-host.sh [--fork] [--render] [--verbose] [--help]
#   --fork     also run the audiobook fork's tests/kobo-*.lua against $AUDIOBOOK_FORK, then
#              again in a temporary copy with the btmanager.lua installed on the Kobo
#              (built by tests/installed-btmanager.sh; names fork-installed/*)
#   --render   also run the QEMU menu render harness (tests/menu-render/run.sh) and its
#              battery scene (scene-battery.lua); slow
#   --verbose  print every test's full output, not only failures
#
# Environment (defaults in brackets):
#   LUAJIT          the pinned LuaJIT build [tests/setup-host.sh's cache, else the local build in /private/tmp]
#   PYTHON          Python 3 [python3]
#   KOREADER_STOCK  pinned stock KOReader v2026.07.1 tree [tests/setup-host.sh's cache, else the local tree
#                   in /private/tmp]. tests/setup-host.sh fetches and builds both; the runner stops when
#                   either is missing.
#   FERN_TEST_CACHE tests/setup-host.sh's cache folder [~/.cache/fern-test]
#   AUDIOBOOK_FORK  audiobook plugin checkout [forks/audiobook.koplugin]
#   STORYTELLERSYNC_SRC  pinned Storyteller Sync plugin source (commit ef852ec), for the StorytellerApi
#                   logging, automatic sync and open/close-with-automatic-sync tests [unset: skip]
#   KOBO_CRE_MODULE host-built CRengine Lua module (cre.so) for the pagination tests [unset: skip]
#   KOBO_CRE_FONT, KOBO_CRE_FAMILY  font for those tests [stock Noto Sans Regular, "Noto Sans"]
#   SENTENCE_STOCK_PROBE, SENTENCE_TRIAL_PROBE, SENTENCE_FONT_DIR
#                   built probes and Bookerly font directory for tests/sentence-pagination [unset: skip]
#   XXHASH_INCLUDE  folder holding xxhash.h, for the renderer regression tests in tests/bug-hunt
#                   (pagination-*.sh, pass*-pagination-*.sh); they also need CMake and CRengine's
#                   build libraries [skipped when CMake or xxhash.h is missing]
#   PAGINATION_BUILD  reuse this folder for their stock and fork probes [a temporary folder]
#
# New tests are picked up automatically:
#   tests/kobo-*.lua  gets the matching patch as arg[1]: patches/2-kobo-<name>.lua, else
#                     patches/2-<name>.lua, dropping trailing -words from <name> until one exists.
#   tests/*.py        runs with no arguments (except the known entries below).
#   tests/bug-hunt/*.lua  runs only with a "-- run-host:" line (a reproduction whose bug is fixed).
# Any Lua or Python test can instead declare its arguments in one comment line:
#   -- run-host: {patches}/2-example.lua {stock} {tmp}      (Lua)
#   # run-host: {repo}/nickelmenu                           (Python)
# Placeholders: {repo} {patches} {stock} {fork} {tmp} (a fresh empty directory) {newtmp}
# (a fresh path that does not exist yet). A test that uses {stock} or {fork} is skipped
# when that tree is unavailable.

set -u
cd "$(dirname "$0")/.." || exit 2
REPO=$PWD

FORK_TESTS=0 RENDER=0 VERBOSE=0
for option in "$@"; do
    case $option in
        --fork) FORK_TESTS=1 ;;
        --render) RENDER=1 ;;
        --verbose|-v) VERBOSE=1 ;;
        --help|-h) sed -n '2,/^$/s/^# \{0,1\}//p' "$0"; exit 0 ;;
        *) echo "unknown option: $option (see --help)" >&2; exit 2 ;;
    esac
done

# The two pinned inputs: from the environment, else from tests/setup-host.sh's cache, else
# from the maintainer's local builds. Stop when one is missing rather than skip half the suite.
HOST_ENV=${FERN_TEST_CACHE:-$HOME/.cache/fern-test}/host-env
LOCAL_LUAJIT=/private/tmp/kobo-paused-exit.0Kh6OI/LuaJIT-2.1/src/luajit
LOCAL_STOCK=/private/tmp/kobo-stock-baseline.AYxSSK/koreader
pinned_input() { # variable local-fallback
    local value=${!1:-}
    [ -z "$value" ] && [ -f "$HOST_ENV" ] && value=$(sed -n "s/^$1=//p" "$HOST_ENV" | head -n 1)
    [ -z "$value" ] && [ -e "$2" ] && value=$2
    echo "$value"
}
missing_input() { # message
    echo "run-host: $1." >&2
    echo "run-host: run tests/setup-host.sh once; it fetches the pinned LuaJIT and stock KOReader" >&2
    echo "run-host: into a cache this runner finds, or prints LUAJIT and KOREADER_STOCK to set." >&2
    exit 2
}
LUAJIT=$(pinned_input LUAJIT "$LOCAL_LUAJIT")
STOCK=$(pinned_input KOREADER_STOCK "$LOCAL_STOCK")
[ -n "$LUAJIT" ] || missing_input "no LuaJIT (LUAJIT is unset)"
[ -x "$LUAJIT" ] || missing_input "LUAJIT=$LUAJIT is not an executable"
[ -n "$STOCK" ] || missing_input "no stock KOReader tree (KOREADER_STOCK is unset)"
[ -f "$STOCK/frontend/ui/widget/titlebar.lua" ] ||
    missing_input "KOREADER_STOCK=$STOCK is not an unzipped KOReader v2026.07.1 tree"
export LUAJIT KOREADER_STOCK=$STOCK   # the render harness reads KOREADER_STOCK
PYTHON=${PYTHON:-python3}
FORK=${AUDIOBOOK_FORK:-$REPO/forks/audiobook.koplugin}
case $FORK in /*) ;; *) FORK=$REPO/$FORK ;; esac
[ -f "$FORK/mediaengine.lua" ] || FORK=
CRE=${KOBO_CRE_MODULE:-}
CRE_FONT=${KOBO_CRE_FONT:-${STOCK:+$STOCK/fonts/noto/NotoSans-Regular.ttf}}
CRE_FAMILY=${KOBO_CRE_FAMILY:-Noto Sans}

SCRATCH=$(tmp_root=${TMPDIR:-/tmp}; mktemp -d "${tmp_root%/}/kobo-host-tests.XXXXXX") || exit 2
LOGS=$SCRATCH/logs
mkdir -p "$LOGS"
PASSED=0 FAILED=0 SKIPPED=0
FAILED_NAMES= SKIPPED_NAMES=

echo "LuaJIT: ${LUAJIT:-missing}"
echo "Stock KOReader: ${STOCK:-missing}"
echo "Audiobook fork: ${FORK:-missing}"
echo

newdir() { mktemp -d "$SCRATCH/tmp.XXXXXX"; }

skip() { # name reason
    printf 'SKIP  %-44s %s\n' "$1" "$2"
    SKIPPED=$((SKIPPED + 1)); SKIPPED_NAMES="$SKIPPED_NAMES $1"
}

run() { # name command...
    local name=$1; shift
    local log="$LOGS/$(echo "$name" | tr '/ ' '__').log"
    local start=$SECONDS
    "$@" >"$log" 2>&1
    local status=$?
    local took=$((SECONDS - start))
    if [ $status -eq 0 ]; then
        printf 'PASS  %-44s %ss\n' "$name" "$took"
        PASSED=$((PASSED + 1))
        [ $VERBOSE -eq 1 ] && sed 's/^/      /' "$log"
    else
        printf 'FAIL  %-44s exit %s, %ss, log %s\n' "$name" "$status" "$took" "$log"
        grep -v "^	no file '" "$log" | tail -n 12 | sed 's/^/      /'
        FAILED=$((FAILED + 1)); FAILED_NAMES="$FAILED_NAMES $name"
    fi
}

lua() { # name script args...
    local name=$1
    if [ -z "$LUAJIT" ]; then skip "$name" "no LuaJIT (set LUAJIT)"; return; fi
    shift
    run "$name" "$LUAJIT" "$@"
}

need_stock() {
    [ -n "$STOCK" ] && return 0
    skip "$1" "needs the pinned stock KOReader tree (set KOREADER_STOCK)"; return 1
}

need_fork() {
    [ -n "$FORK" ] && return 0
    skip "$1" "needs the audiobook fork checkout (set AUDIOBOOK_FORK)"; return 1
}

need_cre() {
    if [ -z "$CRE" ] || [ ! -f "$CRE" ]; then
        skip "$1" "needs a host-built cre.so (set KOBO_CRE_MODULE)"; return 1
    fi
    if [ -z "$CRE_FONT" ] || [ ! -f "$CRE_FONT" ] || [ -z "$STOCK" ]; then
        skip "$1" "needs KOBO_CRE_FONT and the stock KOReader data directory"; return 1
    fi
}

# Expand a "run-host:" declaration into ARGS. Returns 1 (after skipping) if a tree is missing.
declared_args() { # name declaration
    local name=$1 word
    ARGS=()
    for word in $2; do
        case $word in *"{stock}"*) need_stock "$name" || return 1 ;; esac
        case $word in *"{fork}"*) need_fork "$name" || return 1 ;; esac
        word=${word//\{repo\}/$REPO}
        word=${word//\{patches\}/$REPO/patches}
        word=${word//\{stock\}/$STOCK}
        word=${word//\{fork\}/$FORK}
        case $word in *"{tmp}"*) word=${word//\{tmp\}/$(newdir)} ;; esac
        case $word in *"{newtmp}"*) word=${word//\{newtmp\}/$(newdir)/new} ;; esac
        ARGS+=("$word")
    done
}

declaration() { # file comment-prefix
    sed -n "s/^$2 run-host:[[:space:]]*//p" "$1" | head -n 1
}

KNOWN=" "
known() { KNOWN="$KNOWN$1 "; }

# ---- Project Lua tests with fixed arguments --------------------------------

known clean-library-grid.lua
if need_stock clean-library-grid; then
    # The grid patch reads <data>/assets/home-backgrounds. Keep <data>/patches absent so
    # this test exercises the grid alone; Storyteller Home has its own tests.
    data=$(newdir); ln -s "$REPO/assets" "$data/assets"
    lua clean-library-grid tests/clean-library-grid.lua patches/2-clean-library-grid.lua "$STOCK" "$data"
fi

known kobo-physical-page-hold.lua
lua kobo-physical-page-hold tests/kobo-physical-page-hold.lua patches/2-physical-page-hold.lua

known local-ssh.lua
lua local-ssh tests/local-ssh.lua patches

known material-library-icons.lua
need_stock material-library-icons &&
    lua material-library-icons tests/material-library-icons.lua patches/2-material-library-icons.lua \
        "$STOCK" icons/lucide-fine

known menu-order.lua
need_stock menu-order &&
    lua menu-order tests/menu-order.lua settings "$STOCK/frontend" patches/2-exit-options-label.lua

known pagination-smoke.lua
need_cre pagination-smoke &&
    lua pagination-smoke tests/pagination-smoke.lua "$CRE" "$(newdir)" "$STOCK/data" "$CRE_FONT" "$CRE_FAMILY"

known pulse-clock.lua
# docs/recovery-upgrade.md, Pre-reset baseline step 4: a new temporary clock-log path, then the patched mediaengine.lua.
need_fork pulse-clock &&
    lua pulse-clock tests/pulse-clock.lua "$(newdir)/clock.log" "$FORK/mediaengine.lua"

known storyteller-book-sync.lua
# The patch creates StorytellerBookSync.lua; apply only that file to an empty directory.
sync=$(newdir)
if awk 'NR > 1 && /^diff --git /{exit} {print}' patches/storyteller-book-sync.patch |
        (cd "$sync" && patch -s -p1) >"$LOGS/storyteller-book-sync.patch.log" 2>&1; then
    lua storyteller-book-sync tests/storyteller-book-sync.lua "$sync/StorytellerBookSync.lua"
else
    run storyteller-book-sync sh -c 'echo "could not extract StorytellerBookSync.lua:"; cat "$1"; exit 1' sh \
        "$LOGS/storyteller-book-sync.patch.log"
fi

known storyteller-suspend-sync.lua
# Print only the named files' sections of a unified diff (hunk-aware: a removed Lua
# comment line also starts with "--- ").
patch_files() { # patch file...
    awk -v want=" ${*:2} " '
        left > 0 || right > 0 {
            c = substr($0, 1, 1)
            if (c != "+" && c != "\\") left--
            if (c != "-" && c != "\\") right--
            if (keep) print
            next
        }
        /^--- / { from = $0; next }
        /^\+\+\+ / {
            name = $2; sub(/^b\//, "", name)
            keep = index(want, " " name " ") > 0
            if (keep) { print from; print }
            next
        }
        /^@@ / {
            split($2, a, ","); split($3, b, ",")
            left = (2 in a) ? a[2] : 1; right = (2 in b) ? b[2] : 1
            if (keep) print
        }' "$1"
}
# The four Storyteller Sync patches build these plugin files; main.lua needs the pinned archive.
sleep_sync=$(newdir)
if (for patch in storyteller-book-sync storyteller-keep-kobo-responsive-v2 storyteller-suspend-sync \
        storyteller-session-fixes; do
        patch_files "patches/$patch.patch" StorytellerBookSync.lua StorytellerBookmarkJob.lua \
            StorytellerSuspendSync.lua | (cd "$sleep_sync" && patch -s -F0 -p1) || exit 1
    done) >"$LOGS/storyteller-suspend-sync.patch.log" 2>&1; then
    need_stock storyteller-suspend-sync &&
        lua storyteller-suspend-sync tests/storyteller-suspend-sync.lua "$sleep_sync" "$STOCK" "$(newdir)"
else
    run storyteller-suspend-sync sh -c 'echo "could not build the Storyteller Sync files:"; cat "$1"; exit 1' sh \
        "$LOGS/storyteller-suspend-sync.patch.log"
fi

known storyteller-api-logging.lua
# StorytellerApi.lua is upstream code: build it from the pinned plugin source and the patch.
if [ -z "${STORYTELLERSYNC_SRC:-}" ] || [ ! -f "$STORYTELLERSYNC_SRC/StorytellerApi.lua" ]; then
    skip storyteller-api-logging "needs the pinned Storyteller Sync source (set STORYTELLERSYNC_SRC)"
else
    api=$(newdir)
    cp "$STORYTELLERSYNC_SRC/StorytellerApi.lua" "$api/"
    if patch_files patches/storyteller-session-fixes.patch StorytellerApi.lua |
            (cd "$api" && patch -s -F0 -p1) >"$LOGS/storyteller-api-logging.patch.log" 2>&1; then
        lua storyteller-api-logging tests/storyteller-api-logging.lua "$api/StorytellerApi.lua"
    else
        run storyteller-api-logging sh -c 'echo "could not patch StorytellerApi.lua:"; cat "$1"; exit 1' sh \
            "$LOGS/storyteller-api-logging.patch.log"
    fi
fi

known storyteller-auto-sync.lua
known storyteller-sync-together.lua
# "Automatically sync" and "Sync on open and close": the plugin is upstream code, built from the
# pinned plugin source and the five Storyteller Sync patches, in order.
if [ -z "${STORYTELLERSYNC_SRC:-}" ] || [ ! -f "$STORYTELLERSYNC_SRC/main.lua" ]; then
    skip storyteller-auto-sync "needs the pinned Storyteller Sync source (set STORYTELLERSYNC_SRC)"
    skip storyteller-sync-together "needs the pinned Storyteller Sync source (set STORYTELLERSYNC_SRC)"
else
    storysync=$(newdir)
    cp "$STORYTELLERSYNC_SRC"/*.lua "$storysync/"
    if (for patch in storyteller-book-sync storyteller-keep-kobo-responsive-v2 storyteller-suspend-sync \
            storyteller-session-fixes storyteller-auto-sync-default; do
            patch -s -F0 -p1 -d "$storysync" <"patches/$patch.patch" || exit 1
        done) >"$LOGS/storyteller-auto-sync.patch.log" 2>&1; then
        lua storyteller-auto-sync tests/storyteller-auto-sync.lua "$storysync"
        lua storyteller-sync-together tests/storyteller-sync-together.lua "$storysync"
    else
        for name in storyteller-auto-sync storyteller-sync-together; do
            run "$name" sh -c 'echo "could not build the Storyteller Sync plugin:"; cat "$1"; exit 1' sh \
                "$LOGS/storyteller-auto-sync.patch.log"
        done
    fi
fi

known storyteller-first-rotation.lua
lua storyteller-first-rotation tests/storyteller-first-rotation.lua patches/2-storyteller-first-rotation.lua

known storyteller-home-transport.lua
need_stock storyteller-home-transport &&
    lua storyteller-home-transport tests/storyteller-home-transport.lua \
        patches/storyteller-home/StorytellerHomeTransport.lua "$STOCK"

known storyteller-home.lua
lua storyteller-home tests/storyteller-home.lua patches/storyteller-home

# ---- New and other Lua tests ------------------------------------------------

for test in tests/*.lua; do
    file=${test#tests/}
    case $KNOWN in *" $file "*) continue ;; esac
    name=${file%.lua}
    declared=$(declaration "$test" "--")
    if [ -n "$declared" ]; then
        declared_args "$name" "$declared" && lua "$name" "$test" "${ARGS[@]}"
        continue
    fi
    case $name in
        kobo-*)
            stem=${name#kobo-} patch=
            while :; do
                for candidate in "patches/2-kobo-$stem.lua" "patches/2-$stem.lua"; do
                    [ -f "$candidate" ] && { patch=$candidate; break 2; }
                done
                case $stem in *-*) stem=${stem%-*} ;; *) break ;; esac
            done
            if [ -n "$patch" ]; then
                lua "$name" "$test" "$patch"
            else
                skip "$name" "no matching patches/2-*.lua; add a '-- run-host:' line"
            fi ;;
        *) skip "$name" "no runner entry; add a '-- run-host:' line" ;;
    esac
done

# ---- Fixed bug hunt reproductions -------------------------------------------

# A reproduction in tests/bug-hunt/ becomes a regression test once its bug is fixed and it
# declares its arguments with a "-- run-host:" line. The others still fail and are not run.
for test in tests/bug-hunt/*.lua; do
    declared=$(declaration "$test" "--")
    [ -n "$declared" ] || continue
    name=bug-hunt/$(basename "$test" .lua)
    declared_args "$name" "$declared" && lua "$name" "$test" "${ARGS[@]}"
done

# ---- Python tests -----------------------------------------------------------

if ! command -v "$PYTHON" >/dev/null 2>&1; then
    skip "python tests" "no $PYTHON"
else
    for test in tests/*.py; do
        file=${test#tests/}
        name=${file%.py}
        case $file in
            launcher-bluetooth.py) run "$name" "$PYTHON" -B "$test" nickelmenu ;;
            *)
                declared=$(declaration "$test" "#")
                if [ -n "$declared" ]; then
                    declared_args "$name" "$declared" && run "$name" "$PYTHON" -B "$test" "${ARGS[@]}"
                else
                    run "$name" "$PYTHON" -B "$test"
                fi ;;
        esac
    done
fi

# ---- Renderer and harness suites --------------------------------------------

if [ -n "${SENTENCE_STOCK_PROBE:-}" ] && [ -n "${SENTENCE_TRIAL_PROBE:-}" ] && [ -n "${SENTENCE_FONT_DIR:-}" ]; then
    if need_stock sentence-pagination; then
        run sentence-pagination "$PYTHON" -B tests/sentence-pagination/audit.py \
            "$SENTENCE_STOCK_PROBE" "$SENTENCE_TRIAL_PROBE" "$STOCK/data" "$SENTENCE_FONT_DIR"
    fi
else
    skip sentence-pagination "needs built probes (SENTENCE_STOCK_PROBE, SENTENCE_TRIAL_PROBE, SENTENCE_FONT_DIR); see its README"
fi

# Renderer regression tests from the bug hunt: build the stock and fork CRengine probes once
# (the fork from its working tree), then run each comparison against them.
pagination_tests=
for test in tests/bug-hunt/pagination-*.sh tests/bug-hunt/pass*-pagination-*.sh; do
    case $test in */pagination-build.sh|*/pagination-common.sh) continue ;; esac
    [ -f "$test" ] && pagination_tests="$pagination_tests $test"
done
xxhash=${XXHASH_INCLUDE:-}
if [ -z "$xxhash" ]; then
    for dir in /opt/homebrew/include /usr/local/include /usr/include; do
        [ -f "$dir/xxhash.h" ] && { xxhash=$dir; break; }
    done
fi
if [ -z "$pagination_tests" ]; then
    :
elif [ ! -d "${CRENGINE_FORK:-$REPO/forks/crengine}/crengine" ]; then
    skip bug-hunt/pagination "needs the CREngine checkout and history, absent from the public export"
elif ! command -v cmake >/dev/null 2>&1; then
    skip bug-hunt/pagination "needs CMake and CRengine's build libraries (see tests/bug-hunt/pagination-build.sh)"
elif [ -z "$xxhash" ] || [ ! -f "$xxhash/xxhash.h" ]; then
    skip bug-hunt/pagination "needs xxhash.h (set XXHASH_INCLUDE)"
elif need_stock bug-hunt/pagination; then
    pagination_build=${PAGINATION_BUILD:-$SCRATCH/pagination-build}
    run bug-hunt/pagination-build env XXHASH_INCLUDE="$xxhash" tests/bug-hunt/pagination-build.sh "$pagination_build"
    for test in $pagination_tests; do
        name=bug-hunt/$(basename "$test" .sh)
        if [ -x "$pagination_build/fork/probe" ] && [ -x "$pagination_build/stock/probe" ]; then
            run "$name" env XXHASH_INCLUDE="$xxhash" PAGINATION_BUILD="$pagination_build" \
                KOREADER_STOCK="$STOCK" bash "$test"
        else
            skip "$name" "the probe build failed"
        fi
    done
fi

if [ $RENDER -eq 0 ]; then
    skip menu-render "QEMU render harness; pass --render (simulation only)"
elif [ ! -f ${KOBO_ARM_BUILDER:-/private/tmp/kobo-arm-builder}/vmrun.py ] || [ -z "$STOCK" ]; then
    skip menu-render "needs the ARM builder in ${KOBO_ARM_BUILDER:-/private/tmp/kobo-arm-builder} and the stock tree"
else
    out=$(newdir)
    run menu-render env KOBO_RENDER_OUT="$out" sh -c \
        'sh tests/menu-render/run.sh && ls "$KOBO_RENDER_OUT"/out/*.png >/dev/null && echo "PNGs in $KOBO_RENDER_OUT/out"'
    # The battery scene checks every level with real glyphs. It passes only if the
    # scene printed its last step; a failed check prints KOBO_BAD and KOBO_ERROR.
    out=$(newdir)
    run menu-render-battery env KOBO_RENDER_OUT="$out" KOBO_RENDER_SCRIPT="$REPO/tests/menu-render/scene-battery.lua" \
        KOBO_RENDER_ICONS="$REPO/icons" sh -c \
        'sh tests/menu-render/run.sh &&
            ! grep -a "^KOBO_BAD\|^KOBO_ERROR" "$KOBO_RENDER_OUT/render.log" &&
            grep -aq "^KOBO_STEP battery checks passed" "$KOBO_RENDER_OUT/render.log" &&
            ls "$KOBO_RENDER_OUT"/out/battery-sweep.png >/dev/null && echo "PNGs in $KOBO_RENDER_OUT/out"'
    out=$(newdir)
    if [ -n "$FORK" ]; then
        run menu-render-corner-player env KOBO_RENDER_OUT="$out" AUDIOBOOK_FORK="$FORK" \
            sh tests/menu-render/run-corner-player.sh
    else
        skip menu-render-corner-player "needs the audiobook fork checkout (set AUDIOBOOK_FORK)"
    fi
fi

# ---- Audiobook fork tests ---------------------------------------------------

# Run every fork test against one plugin tree. Names are <prefix>/<test>.
run_fork_round() { # prefix plugin-dir
    local prefix=$1 test base name declared FORK=$2
    for test in "$FORK"/tests/kobo-*.lua; do
        [ -f "$test" ] || continue
        base=$(basename "$test" .lua)
        name=$prefix/$base
        declared=$(declaration "$test" "--")
        if [ -n "$declared" ]; then
            declared_args "$name" "$declared" && lua "$name" "$test" "${ARGS[@]}"
            continue
        fi
        case $base in
            kobo-cue-end)
                need_cre "$name" &&
                    lua "$name" "$test" "$FORK" "$CRE" "$CRE_FONT" "$CRE_FAMILY" "$STOCK/data" "$(newdir)" ;;
            kobo-explicit-reconnect-hold) lua "$name" "$test" "$FORK" v6 ;;
            kobo-mini-player)
                # With the stock tree, also run the pixel checks with KOReader's Lua blitter.
                lua "$name" "$test" "$FORK" ${STOCK:+"$STOCK"} ;;
            kobo-page-keys) need_stock "$name" && lua "$name" "$test" "$FORK" "$STOCK/frontend" ;;
            kobo-pulse-stop) lua "$name" "$test" "$(newdir)" "$FORK" ;;
            kobo-render-lifecycle|kobo-render-lifecycle-edges)
                need_stock "$name" && lua "$name" "$test" "$STOCK" "$FORK" fixed ;;
            *) lua "$name" "$test" "$FORK" ;;
        esac
    done
}

ROUND_RESULTS=
round_counts() { # label passed-before failed-before skipped-before
    ROUND_RESULTS="$ROUND_RESULTS
  $1: $((PASSED - $2)) passed, $((FAILED - $3)) failed, $((SKIPPED - $4)) skipped"
}

if [ $FORK_TESTS -eq 1 ]; then
    if [ -z "$FORK" ]; then
        skip "fork tests" "needs the audiobook fork checkout (set AUDIOBOOK_FORK)"
    else
        # Round 1: the fork as checked out.
        p=$PASSED f=$FAILED s=$SKIPPED
        run_fork_round fork "$FORK"
        round_counts "fork (fork btmanager.lua)" $p $f $s

        # Round 2: the same tests in a temporary copy of the fork with the btmanager.lua
        # the Kobo actually runs (tests/installed-btmanager.sh). The fork is never modified.
        echo
        echo "Fork tests again with the installed btmanager.lua:"
        p=$PASSED f=$FAILED s=$SKIPPED
        installed=$(newdir)
        if AUDIOBOOK_FORK=$FORK tests/installed-btmanager.sh "$installed/build" \
                >"$LOGS/installed-btmanager.log" 2>&1 &&
                mkdir "$installed/plugin" &&
                (cd "$FORK" && tar --exclude ./.git -cf - .) | (cd "$installed/plugin" && tar -xf -) &&
                cp "$installed/build/btmanager.lua" "$installed/plugin/btmanager.lua"; then
            run_fork_round fork-installed "$installed/plugin"
        else
            run fork-installed/build sh -c 'echo "could not build the installed btmanager.lua:"; cat "$1"; exit 1' sh \
                "$LOGS/installed-btmanager.log"
        fi
        round_counts "fork-installed (Kobo's installed btmanager.lua)" $p $f $s
    fi
fi

# ---- Summary -----------------------------------------------------------------

echo
echo "Summary: $PASSED passed, $FAILED failed, $SKIPPED skipped"
[ -n "$ROUND_RESULTS" ] && echo "Audiobook fork rounds:$ROUND_RESULTS"
[ -n "$FAILED_NAMES" ] && echo "Failed:$FAILED_NAMES"
[ -n "$SKIPPED_NAMES" ] && echo "Skipped:$SKIPPED_NAMES"
if [ $FAILED -eq 0 ]; then
    rm -rf "$SCRATCH"
    exit 0
fi
echo "Logs kept in $LOGS"
exit 1
