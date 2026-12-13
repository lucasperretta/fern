#!/bin/sh
# Bug hunt reproduction (fern-ui a-3): tests/kobo-menu-audio-rows.lua ignores AUDIOBOOK_FORK.
#
# Usage: AUDIOBOOK_FORK=<audiobook.koplugin checkout> LUAJIT=<luajit> KOREADER_STOCK=<stock tree> \
#            sh tests/bug-hunt/fern-ui-audio-rows-fork-path.sh
#
# tests/run-host.sh documents AUDIOBOOK_FORK for checkouts without forks/ (scratch
# worktrees, where forks/ is git-ignored). This runs the test the way run-host.sh does
# ("-- run-host: {repo} {stock}") from such a checkout, with AUDIOBOOK_FORK set.
# Expected: the test finds the plugin through AUDIOBOOK_FORK and passes. Before the fix it
# read <repo>/forks/audiobook.koplugin, found no focusdim.lua and dropped the row; run-host.sh
# now passes the plugin it resolved ({fork}).
cd "$(dirname "$0")/../.." || exit 2
: "${AUDIOBOOK_FORK:?set AUDIOBOOK_FORK to an audiobook.koplugin checkout}"
: "${LUAJIT:=/private/tmp/kobo-paused-exit.0Kh6OI/LuaJIT-2.1/src/luajit}"
: "${KOREADER_STOCK:=/private/tmp/kobo-stock-baseline.AYxSSK/koreader}"
[ -f "$AUDIOBOOK_FORK/focusdim.lua" ] || { echo "no focusdim.lua in AUDIOBOOK_FORK" >&2; exit 2; }
if [ -e forks/audiobook.koplugin ]; then
    echo "this checkout has forks/audiobook.koplugin; run from one without it" >&2
    exit 2
fi
AUDIOBOOK_FORK=$AUDIOBOOK_FORK "$LUAJIT" tests/kobo-menu-audio-rows.lua "$PWD" "$KOREADER_STOCK"
status=$?
if [ $status -eq 0 ]; then
    echo "OK:   kobo-menu-audio-rows passes with AUDIOBOOK_FORK"
else
    echo "FAIL: kobo-menu-audio-rows exit $status although AUDIOBOOK_FORK points at the plugin"
fi
exit $status
