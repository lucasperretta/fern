#!/bin/sh
set -eu
cd "$(dirname "$0")"
python3 build.py
python3 ${KOBO_ARM_BUILDER:-/private/tmp/kobo-arm-builder}/vmrun.py -M virt -cpu cortex-a15 -accel tcg -m 1024 -nographic -nodefaults -nic none -serial stdio -monitor none -no-reboot -kernel ${KOBO_ARM_BUILDER:-/private/tmp/kobo-arm-builder}/vm/vmlinuz -initrd "${KOBO_RENDER_OUT:-.}/render.gz" -append 'console=ttyAMA0 rdinit=/init quiet panic=-1' > "${KOBO_RENDER_OUT:-.}/render.log" 2>&1 || true
python3 extract.py
