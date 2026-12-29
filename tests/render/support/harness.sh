# shellcheck shell=bash
# Shared by the render tests. Not a test. Sourced with the test's own empty folder as $1.
# The harness itself is tests/menu-render/ (see its README): it draws a scene with the real widgets in an ARM
# virtual machine and leaves out/*.png and render.log in $KOBO_RENDER_OUT.
#   check "what holds" COMMAND...   one check; counted, and a FAIL line when it does not hold
#   finish                          the result line, and the exit status
set -u
KOBO_RENDER_OUT=${1:?a folder for the pictures}
export KOBO_RENDER_OUT
if [ -z "${KOBO_RENDER_ASSETS:-}" ]; then # shelf.jpg and cover.jpg; the last one is where the public copy keeps them
    for KOBO_RENDER_ASSETS in "$PWD/private/menu-render" "$PWD/release/public/tests/menu-render/assets" \
            "$PWD/tests/menu-render/assets"; do
        [ -f "$KOBO_RENDER_ASSETS/shelf.jpg" ] && break
    done
fi
export KOBO_RENDER_ASSETS
checks=0 failures=0

check() {
    what=$1
    shift
    checks=$((checks + 1))
    "$@" && return
    failures=$((failures + 1))
    echo "FAIL $what"
}
drew() { ls "$KOBO_RENDER_OUT"/out/$1 >/dev/null 2>&1; }
logged() { grep -aq "$1" "$KOBO_RENDER_OUT/render.log"; }
no_fault() { ! grep -a "^KOBO_BAD\|^KOBO_ERROR" "$KOBO_RENDER_OUT/render.log"; }

finish() {
    echo "$checks checks, $failures failures"
    [ $failures -eq 0 ] && [ $checks -gt 0 ]
    exit
}
