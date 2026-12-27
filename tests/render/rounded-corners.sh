#!/bin/sh
# run-host: {tmp}
# covers: tests/menu-render/scene-rounded-corners.lua tests/menu-render/run.sh tests/menu-render/build.py
# covers: tests/menu-render/extract.py tests/menu-render/labels.lua
# covers: patches/FernRoundedCorners.lua patches/FernCurrentBook.lua patches/KoboMenuPanel.lua
# covers: patches/FernHardcover.lua patches/KoboTheme.lua patches/kobo-menu-screens.lua
# covers: release/public/tests/menu-render/assets/cover.jpg release/public/tests/menu-render/assets/shelf.jpg
# tier: render
# needs: env:KOBO_ARM_BUILDER qemu-system-arm
# limit: 1800
. tests/render/support/harness.sh
KOBO_RENDER_SCRIPT=$PWD/tests/menu-render/scene-rounded-corners.lua
export KOBO_RENDER_SCRIPT
check "the harness runs to its end" sh tests/menu-render/run.sh
check "no pixel or count differences" no_fault
check "both painters matched in every display mode" logged '^KOBO_CASES 96'
check "the scene came to its end" logged '^KOBO_TEST_EXIT=0'
grep -a '^KOBO_COUNTS' "$KOBO_RENDER_OUT/render.log"
finish
