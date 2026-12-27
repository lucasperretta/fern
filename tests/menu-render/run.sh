#!/bin/sh
set -eu
cd "$(dirname "$0")"
if [ -z "${KOBO_ARM_BUILDER:-}" ]; then # as tests/run_host.py finds it
    for KOBO_ARM_BUILDER in /private/tmp/kobo-arm-builder*/; do [ -f "$KOBO_ARM_BUILDER/vmrun.py" ] && break; done
fi
export KOBO_ARM_BUILDER
[ -f "$KOBO_ARM_BUILDER/vmrun.py" ] || { echo "no ARM builder: set KOBO_ARM_BUILDER (see README.md)" >&2; exit 1; }
python3 build.py
python3 "$KOBO_ARM_BUILDER/vmrun.py" -M virt -cpu cortex-a15 -accel tcg -m 1024 -nographic -nodefaults -nic none -serial stdio -monitor none -no-reboot -kernel "$KOBO_ARM_BUILDER/vm/vmlinuz" -initrd "${KOBO_RENDER_OUT:-.}/render.gz" -append 'console=ttyAMA0 rdinit=/init quiet panic=-1' > "${KOBO_RENDER_OUT:-.}/render.log" 2>&1 || true
python3 extract.py
