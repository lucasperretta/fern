#!/bin/sh
# run-host: {tmp}
# covers: tests/menu-render/run.sh tests/menu-render/build.py tests/menu-render/extract.py
# covers: tests/menu-render/render.lua tests/menu-render/labels.lua
# covers: release/public/tests/menu-render/assets/cover.jpg release/public/tests/menu-render/assets/shelf.jpg
# scans: patches/**
# tier: render
# needs: env:KOBO_ARM_BUILDER qemu-system-arm
# limit: 1800
# The panel, drawn with the real widgets. It proves that the scene draws; what it looks like is for eyes.
. tests/render/support/harness.sh
check "the harness runs to its end" sh tests/menu-render/run.sh
check "it left pictures" drew '*.png'
finish
