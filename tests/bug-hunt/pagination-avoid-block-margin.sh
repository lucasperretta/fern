#!/bin/bash
# Bug hunt B-a3/B6: the early flow->pushVerticalMargin() before sentence planning emits the
# collapsed margin while last_split_after_flag still holds the preceding
# page-break-inside: avoid block's AVOID, so the margin is glued to that block. When the block
# fits at the foot of a page but block + margin does not, the whole block moves to the next page.
# Sweeps the block's position. Fails (exit 1) when the fork moves the block and stock does not.
. "$(dirname "$0")/pagination-common.sh"
CSS="$HINT .poem { page-break-inside: avoid; margin-bottom: 3em; } .poem p { margin: 0; }"
moved=0 cases=0 example=""
for n in $(seq 10 2 200); do
    doc=$WORK/avoid-$n.html
    printf '%s' "<html><body><p>Filler $(words $n f)</p><div class=\"poem\" id=\"poem\"><p>Line one of the stanza</p><p>Line two of the stanza</p><p>Line three of the stanza</p></div><p><span type=\"storyteller:sentence-span\" id=\"c1\">Cue one $(words 8 x) end.</span> <span type=\"storyteller:sentence-span\" id=\"c2\">Cue two $(words 30 y) end.</span></p><p>After $(words 300 a)</p></body></html>" > "$doc"
    s=$(probe stock "$doc" "size 400 500 20" "css $CSS" "ids poem" "render on")
    f=$(probe fork "$doc" "size 400 500 20" "css $CSS" "ids poem" "render on")
    sp=$(pages_of "$s" poem); fp=$(pages_of "$f" poem)
    cases=$((cases + 1))
    if [ "$sp" != "$fp" ]; then
        moved=$((moved + 1))
        [ -z "$example" ] && example="filler=$n: stanza on page $sp in stock, $fp in the fork; $(printf '%s\n' "$f" | grep '^page 0 ' | cut -d' ' -f1-4)"
    fi
done
echo "cases=$cases stanza_moved=$moved"
if [ $moved -gt 0 ]; then
    echo "FAIL: page-break-inside: avoid block pushed to the next page by its own margin ($example)"
    exit 1
fi
echo "PASS"
