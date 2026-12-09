#!/bin/bash
# Fetch and build the two pinned inputs of the host tests into a cache folder,
# then print the two environment lines that point tests/run-host.sh at them.
# CI uses this script too, so a local run and a CI run test against the same inputs.
#
# Usage: tests/setup-host.sh [CACHE_DIR]
#   CACHE_DIR  [$FERN_TEST_CACHE, else ~/.cache/fern-test]
#
# Pinned inputs:
#   LUAJIT          LuaJIT, v2.1 branch at commit b82d612fe6d4 (2.1.1795877850), built from source
#   KOREADER_STOCK  koreader-kobov5-v2026.07.1.zip from the KOReader release, checked by SHA-256
#                   and unzipped. Set KOREADER_ZIP to a copy you already have to skip the download.
#
# Prints, on stdout (progress goes to stderr):
#   LUAJIT=<cache>/luajit-<commit>/src/luajit
#   KOREADER_STOCK=<cache>/koreader-v2026.07.1/koreader
# The same two lines are saved as <cache>/host-env, where tests/run-host.sh finds them when
# LUAJIT and KOREADER_STOCK are unset. In CI, append the output to $GITHUB_ENV.
#
# Needs git, make, a C compiler, curl and unzip. A second run reuses what is already there.

set -euo pipefail

LUAJIT_REPO=https://github.com/LuaJIT/LuaJIT.git
LUAJIT_COMMIT=b82d612fe6d4d9901e63cb9fb9d7ddd201b03180
LUAJIT_VERSION="LuaJIT 2.1.1795877850"

KOREADER_VERSION=v2026.07.1
KOREADER_ARCHIVE=koreader-kobov5-$KOREADER_VERSION.zip
KOREADER_URL=https://github.com/koreader/koreader/releases/download/$KOREADER_VERSION/$KOREADER_ARCHIVE
KOREADER_SHA256=b20ec657a4abe745994590b7b1233c692909b8f4b4160643a4bd453622aba1e6

case ${1:-} in -h|--help) sed -n '2,/^$/s/^# \{0,1\}//p' "$0"; exit 0 ;; esac
CACHE=${1:-${FERN_TEST_CACHE:-$HOME/.cache/fern-test}}
case $CACHE in /*) ;; *) CACHE=$PWD/$CACHE ;; esac

die() { echo "setup-host: $*" >&2; exit 1; }
note() { echo "setup-host: $*" >&2; }
sha256() {
    if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1
    else shasum -a 256 "$1" | cut -d' ' -f1; fi
}

for tool in git make curl unzip; do
    command -v "$tool" >/dev/null 2>&1 || die "needs $tool"
done
mkdir -p "$CACHE"

# ---- LuaJIT ------------------------------------------------------------------

luajit_dir=$CACHE/luajit-$LUAJIT_COMMIT
luajit=$luajit_dir/src/luajit
if [ "$("$luajit" -v 2>/dev/null | cut -d' ' -f1,2)" = "$LUAJIT_VERSION" ]; then
    note "LuaJIT: cached ($luajit)"
else
    note "LuaJIT: building commit $LUAJIT_COMMIT"
    work=$luajit_dir.partial
    rm -rf "$work" "$luajit_dir"
    mkdir -p "$work"
    git -C "$work" init -q
    git -C "$work" fetch -q --depth 1 "$LUAJIT_REPO" "$LUAJIT_COMMIT"
    git -C "$work" checkout -q --detach FETCH_HEAD
    [ "$(git -C "$work" rev-parse HEAD)" = "$LUAJIT_COMMIT" ] || die "LuaJIT checkout is not $LUAJIT_COMMIT"
    jobs=$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 2)
    # LuaJIT's Makefile refuses to build on macOS without a deployment target.
    if [ "$(uname -s)" = Darwin ] && [ -z "${MACOSX_DEPLOYMENT_TARGET:-}" ]; then
        MACOSX_DEPLOYMENT_TARGET=$(sw_vers -productVersion | cut -d. -f1,2)
        export MACOSX_DEPLOYMENT_TARGET
    fi
    if ! make -C "$work" -j"$jobs" >"$CACHE/luajit-build.log" 2>&1; then
        tail -n 20 "$CACHE/luajit-build.log" >&2
        die "LuaJIT build failed; full log in $CACHE/luajit-build.log"
    fi
    rm -rf "$work/.git"
    mv "$work" "$luajit_dir"
    built=$("$luajit" -v | cut -d' ' -f1,2)
    [ "$built" = "$LUAJIT_VERSION" ] || die "built $built, expected $LUAJIT_VERSION"
    rm -f "$CACHE/luajit-build.log"
fi

# ---- Stock KOReader -----------------------------------------------------------

stock_dir=$CACHE/koreader-$KOREADER_VERSION
stock=$stock_dir/koreader
if [ "$(cat "$stock_dir/.archive-sha256" 2>/dev/null)" = "$KOREADER_SHA256" ] &&
        [ "$(cat "$stock/git-rev" 2>/dev/null)" = "$KOREADER_VERSION" ]; then
    note "KOReader: cached ($stock)"
else
    work=$stock_dir.partial
    rm -rf "$work" "$stock_dir"
    mkdir -p "$work"
    if [ -n "${KOREADER_ZIP:-}" ]; then
        note "KOReader: using $KOREADER_ZIP"
        archive=$KOREADER_ZIP
    else
        note "KOReader: downloading $KOREADER_URL"
        archive=$work/$KOREADER_ARCHIVE
        curl -fsSL --retry 3 -o "$archive" "$KOREADER_URL" || die "could not download $KOREADER_URL"
    fi
    actual=$(sha256 "$archive")
    [ "$actual" = "$KOREADER_SHA256" ] || die "$KOREADER_ARCHIVE has SHA-256 $actual, expected $KOREADER_SHA256"
    unzip -q "$archive" -d "$work/tree"
    [ "$(cat "$work/tree/koreader/git-rev" 2>/dev/null)" = "$KOREADER_VERSION" ] ||
        die "$KOREADER_ARCHIVE does not hold a koreader/ tree at $KOREADER_VERSION"
    mv "$work/tree" "$stock_dir"
    echo "$KOREADER_SHA256" >"$stock_dir/.archive-sha256"
    rm -rf "$work"
fi

# ---- Result -------------------------------------------------------------------

printf 'LUAJIT=%s\nKOREADER_STOCK=%s\n' "$luajit" "$stock" | tee "$CACHE/host-env"
