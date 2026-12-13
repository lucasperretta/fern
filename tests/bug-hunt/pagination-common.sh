#!/usr/bin/env bash
# Sourced by tests/bug-hunt/pagination-*.sh. Builds (or reuses) the stock and fork probes and
# provides small helpers. Exit codes for the tests: 0 = no bug seen, 1 = bug reproduced, 2 = setup.
#
# Environment:
#   PAGINATION_BUILD  reuse this build folder (made by pagination-build.sh) [a temp folder, removed]
#   CRENGINE_FORK, XXHASH_INCLUDE  see pagination-build.sh
#   KOREADER_STOCK    pinned stock KOReader v2026.07.1 tree, found as tests/run-host.sh does
set -u
BUG_HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
HOST_ENV=${FERN_TEST_CACHE:-$HOME/.cache/fern-test}/host-env
if [ -z "${KOREADER_STOCK:-}" ] && [ -f "$HOST_ENV" ]; then
    KOREADER_STOCK=$(sed -n 's/^KOREADER_STOCK=//p' "$HOST_ENV" | head -n 1)
fi
[ -z "${KOREADER_STOCK:-}" ] && KOREADER_STOCK=/private/tmp/kobo-stock-baseline.AYxSSK/koreader
[ -f "$KOREADER_STOCK/data/epub.css" ] || { echo "SETUP: no stock KOReader tree"; exit 2; }
FONT=$KOREADER_STOCK/fonts/noto/NotoSans-Regular.ttf
WORK=$(mktemp -d)
if [ -z "${PAGINATION_BUILD:-}" ]; then
    PAGINATION_BUILD=$WORK/build
    trap 'rm -rf "$WORK"' EXIT
else
    trap 'rm -rf "$WORK"' EXIT
fi
"$BUG_HERE/pagination-build.sh" "$PAGINATION_BUILD" || { echo "SETUP: probe build failed"; exit 2; }

HINT='span[type~="storyteller:sentence-span"] { -cr-hint: keep-inline-sentence; }'
words() { local n=$1 p=${2:-w} s=""; for ((k = 0; k < n; k++)); do s+="$p$k "; done; printf '%s' "$s"; }
# probe <stock|fork> <html file> <commands...>  (one command per argument)
probe() {
    local variant=$1 doc=$2; shift 2
    printf '%s\n' "$@" | "$PAGINATION_BUILD/$variant/probe" "$doc" "$KOREADER_STOCK/data/epub.css" "$FONT"
}
# field <output> <id> -> "first-last" page range of that ID
pages_of() { printf '%s\n' "$1" | sed -n "s/^id $2 pages=\([0-9-]*\) .*/\1/p" | head -n 1; }
