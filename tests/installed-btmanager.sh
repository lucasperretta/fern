#!/bin/bash
# run-host: none
# Rebuild the btmanager.lua installed on the Kobo into a directory.
#
# Usage: tests/installed-btmanager.sh OUTPUT_DIR
#   Writes OUTPUT_DIR/btmanager.lua and prints its path. Fails loudly if any step
#   fails or the result is not byte-identical to the installed copy.
#
# The installed copy is the fork's btmanager.lua at the base commit below, plus the
# manual route diagnostic, the Monza Pulse query, the AirPods-in-use, the wake
# write, the on after off and the late power reply patches, applied in that order.
# It is never deployed from the fork, so fork tests must also run against it.
#
# Environment: AUDIOBOOK_FORK  audiobook plugin checkout [forks/audiobook.koplugin]

set -eu
cd "$(dirname "$0")/.."
REPO=$PWD

BASE_COMMIT=ff3d9fe
PATCHES="patches/audiobook-v0.6.20-manual-route-diagnostic.patch patches/audiobook-v0.6.20-monza-pulse-query.patch patches/audiobook-v0.6.20-airpods-in-use.patch patches/audiobook-v0.6.20-wake-write.patch patches/audiobook-v0.6.20-on-after-off.patch patches/audiobook-v0.6.20-late-power-reply.patch"
INSTALLED_SHA256=d429324ee6d630b274640e900324e177e553633db0c64407f5b84906638d66d3

die() { echo "installed-btmanager: $*" >&2; exit 1; }

[ $# -eq 1 ] || die "usage: $0 OUTPUT_DIR"
out=$1
FORK=${AUDIOBOOK_FORK:-$REPO/forks/audiobook.koplugin}
case $FORK in /*) ;; *) FORK=$REPO/$FORK ;; esac

mkdir -p "$out" || die "cannot create $out"
work=$(mktemp -d "${TMPDIR:-/tmp}/installed-btmanager.XXXXXX") || die "mktemp failed"
trap 'rm -rf "$work"' EXIT

{ git -C "$FORK" show "$BASE_COMMIT:btmanager.lua" >"$work/btmanager.lua" 2>/dev/null ||
    cp "$REPO/packaging/btmanager-base.lua" "$work/btmanager.lua"; } ||
    die "cannot read btmanager.lua at $BASE_COMMIT from $FORK"
for p in $PATCHES; do
    [ -f "$REPO/$p" ] || die "missing $p"
    (cd "$work" && patch -s -p1 -N <"$REPO/$p") ||
        die "$p does not apply cleanly"
done

actual=$(shasum -a 256 "$work/btmanager.lua" | cut -d' ' -f1)
[ "$actual" = "$INSTALLED_SHA256" ] ||
    die "hash mismatch: got $actual, want $INSTALLED_SHA256 (installed copy not reproduced)"

cp "$work/btmanager.lua" "$out/btmanager.lua"
echo "$out/btmanager.lua"
