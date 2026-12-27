#!/bin/sh
# run-host: {tmp}
# covers: tests/menu-render/run-corner-player.sh tests/menu-render/scene-corner-player.lua
# covers: tests/menu-render/run.sh tests/menu-render/build.py tests/menu-render/extract.py
# covers: tests/menu-render/labels.lua
# covers: release/public/tests/menu-render/assets/cover.jpg release/public/tests/menu-render/assets/shelf.jpg
# scans: patches/** forks/audiobook.koplugin/icons/** forks/audiobook.koplugin/audiobookplayer.lua
# scans: forks/audiobook.koplugin/playerbar.lua forks/audiobook.koplugin/miniicon.lua
# scans: forks/audiobook.koplugin/volumeindicator.lua forks/audiobook.koplugin/speedprefs.lua
# scans: forks/audiobook.koplugin/speeddial.lua
# tier: render
# needs: env:KOBO_ARM_BUILDER qemu-system-arm env:AUDIOBOOK_FORK
# limit: 1800
# The plugin's own minified player and volume indicator, in each state.
. tests/render/support/harness.sh
check "every state draws" sh tests/menu-render/run-corner-player.sh
check "the scene found nothing wrong" no_fault
check "the scene ended well" logged "^KOBO_TEST_EXIT=0"
check "it drew the player" drew pill-playing.png
check "it drew the volume" drew volume-50.png
finish
