#!/bin/sh
# Render scene-lock-screen.lua: the audiobook plugin's real listening lock
# screen (R75 12.3) with the taller bar in lock-screen mode: controls
# unlocked, locked, mid hold-to-unlock, grayscale and landscape.
# Stages the plugin files the scene needs into a copy of patches/ (the image
# packs only patches/), runs run.sh, and fails if any state did not draw.
# Env: KOBO_RENDER_OUT (required: a private output folder), AUDIOBOOK_FORK
# (default: forks/audiobook.koplugin), KOBO_PATCHES (default: patches/),
# KOBO_RENDER_ASSETS as for run.sh.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../.." && pwd)
fork=${AUDIOBOOK_FORK:-$repo/forks/audiobook.koplugin}
out=${KOBO_RENDER_OUT:?set KOBO_RENDER_OUT to a private output folder}
stage=$out/stage
rm -rf "$stage"
mkdir -p "$stage"
cp -R "${KOBO_PATCHES:-$repo/patches}" "$stage/patches"
mkdir -p "$stage/patches/audiobook/icons"
for f in lockscreen.lua audiobookplayer.lua playerbar.lua miniicon.lua volumeindicator.lua speedprefs.lua speeddial.lua; do
    cp "$fork/$f" "$stage/patches/audiobook/"
done
cp -R "$fork/icons/lucide-fine" "$fork/icons/player-bar" "$stage/patches/audiobook/icons/"
KOBO_PATCHES=$stage/patches KOBO_RENDER_SCRIPT=$here/scene-lock-screen.lua sh "$here/run.sh"
rm -rf "$stage" "$out/render.gz"
if grep -a "^KOBO_BAD\|^KOBO_ERROR" "$out/render.log"; then exit 1; fi
grep -aq "^KOBO_TEST_EXIT=0" "$out/render.log"
ls "$out"/out/lock-screen.png "$out"/out/lock-screen-locked.png "$out"/out/lock-screen-hold.png >/dev/null
echo "PNGs in $out/out"
