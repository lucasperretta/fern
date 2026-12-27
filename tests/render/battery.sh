#!/bin/sh
# run-host: {tmp}
# covers: tests/menu-render/scene-battery.lua tests/menu-render/run.sh tests/menu-render/build.py
# covers: tests/menu-render/extract.py tests/menu-render/labels.lua
# covers: release/public/tests/menu-render/assets/cover.jpg release/public/tests/menu-render/assets/shelf.jpg
# scans: patches/** icons/**
# tier: render
# needs: env:KOBO_ARM_BUILDER qemu-system-arm
# limit: 1800
# The battery indicator at every level, on and off the charger, with real glyphs. The scene checks itself: it
# prints KOBO_BAD for what is wrong and its last step only when it got there.
. tests/render/support/harness.sh
KOBO_RENDER_SCRIPT=$PWD/tests/menu-render/scene-battery.lua KOBO_RENDER_ICONS=$PWD/icons
export KOBO_RENDER_SCRIPT KOBO_RENDER_ICONS
check "the harness runs to its end" sh tests/menu-render/run.sh
check "the scene found nothing wrong" no_fault
check "the scene came to its end" logged "^KOBO_STEP battery checks passed"
check "it drew every level" drew battery-sweep.png
finish
