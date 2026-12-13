#!/bin/bash
# Bug hunt B3 (claim): a SENTENCE_STARTS_PAGE seam stored during an enhanced render survives a
# switch to legacy render mode and adds a stray line break there.
# Renders in enhanced mode until a cue is flagged, switches the same live document to legacy
# (block rendering flags 0) and compares with a fresh legacy render. Passes (exit 0) when the
# switched layout equals the fresh one, which disproves the claim for the in-memory switch.
. "$(dirname "$0")/pagination-common.sh"
doc=$WORK/legacy.html
body="<p>Filler $(words 27 f)</p><p>"
for i in 1 2 3 4 5 6 7 8; do body+="<span type=\"storyteller:sentence-span\" id=\"c$i\">Cue $i $(words 14 x$i) end.</span> "; done
printf '%s' "<html><body>$body</p><p>After $(words 300 a)</p></body></html>" > "$doc"
switched=$(probe fork "$doc" "size 400 500 20" "css $HINT" "ids c7 c8" "render enhanced" "flags 0" "render legacy")
fresh=$(probe fork "$doc" "size 400 500 20" "flags 0" "css $HINT" "ids c7 c8" "render legacy")
enh_c8=$(printf '%s\n' "$switched" | sed -n '/^layout enhanced/,/^layout legacy/p' | sed -n 's/^id c8 .*y=\([0-9]*\)-.*/\1/p')
sw=$(printf '%s\n' "$switched" | sed -n '/^layout legacy/,$p' | grep -E '^(page|id)')
fr=$(printf '%s\n' "$fresh" | grep -E '^(page|id)')
fr_c8=$(printf '%s\n' "$fresh" | sed -n 's/^id c8 .*y=\([0-9]*\)-.*/\1/p')
echo "c8 top: enhanced (seam set)=$enh_c8, legacy after switch=$(printf '%s\n' "$sw" | sed -n 's/^id c8 .*y=\([0-9]*\)-.*/\1/p'), fresh legacy=$fr_c8"
if [ "$sw" != "$fr" ]; then
    echo "FAIL: legacy layout after the switch differs from a fresh legacy render"
    diff <(printf '%s\n' "$fr") <(printf '%s\n' "$sw") | head
    exit 1
fi
echo "PASS: no stale seam after switching to legacy"
