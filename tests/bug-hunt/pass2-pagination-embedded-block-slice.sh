#!/bin/bash
# Bug hunt pass 2 N2: a paragraph holds a block nested in an inline element
# (<span>lead <span style="display:block">...</span> tail</span>), which CREngine wraps in an
# <inlineBox T="EmbeddedBlock">. A cue before it crosses the page bottom, so the fork sets a seam
# and lays the paragraph out again. On that second layout processEmbeddedBlock() sees
# BOX_IS_RENDERED and emits the whole block as one unbreakable line (src/lvtextfm.cpp:5752-5768)
# instead of its own lines, and those are the lines the fork sends to the page splitter. The
# splitter then slices the tall line at the page height, cutting through text lines.
# Check: every page that starts inside the block starts on one of its line boundaries
# (block top + k * 27 px; 20 px Noto Sans lines are 27 px high).
# Fails (exit 1) when a fork page starts mid-line inside the block.
. "$(dirname "$0")/pagination-common.sh"
LINE=27
yrange() { printf '%s\n' "$1" | sed -n "s/^id $2 pages=[0-9-]* y=\([0-9]*-[0-9]*\)$/\1/p" | head -n 1; }
# misaligned <output>: page starts strictly inside the block that are not on a line boundary
misaligned() {
    local out=$1 r t b
    r=$(yrange "$out" eb); t=${r%-*}; b=${r#*-}
    printf '%s\n' "$out" | sed -n 's/^page [0-9]* y=\([0-9]*\) .*/\1/p' | while read -r y; do
        [ "$y" -gt "$t" ] && [ "$y" -lt "$b" ] && [ $(((y - t) % LINE)) -ne 0 ] && printf '%s ' "$y"
    done
}
bad=0 stock_bad=0 cases=0 example=""
for n in 132 138 144 150; do
    for bw in 150 400; do
        doc=$WORK/embedded-$n-$bw.html
        printf '%s' "<html><body><p>Filler $(words $n f)</p><p><span type=\"storyteller:sentence-span\" id=\"c1\">Short one.</span> <span type=\"storyteller:sentence-span\" id=\"c2\">Second $(words 30 s)end.</span> <span class=\"wrap\">lead <span style=\"display:block\" id=\"eb\">Block $(words $bw b)end.</span> tail</span> <span type=\"storyteller:sentence-span\" id=\"c3\">Third $(words 20 x)end.</span></p></body></html>" > "$doc"
        for variant in stock fork; do
            out=$(probe $variant "$doc" "size 400 500 20" "css $HINT" "ids eb" "render on")
            [ -n "$(yrange "$out" eb)" ] || { echo "SETUP: no block range in $variant output"; printf '%s\n' "$out"; exit 2; }
            m=$(misaligned "$out")
            if [ -n "$m" ]; then
                if [ $variant = fork ]; then
                    bad=$((bad + 1))
                    if [ -z "$example" ]; then
                        example="filler=$n block=$bw words: block y=$(yrange "$out" eb), pages start mid-line at y=${m% }"
                        printf '%s\n' "$out" | sed 's/ text=.*//'
                    fi
                else
                    stock_bad=$((stock_bad + 1))
                fi
            fi
        done
        cases=$((cases + 1))
    done
done
echo "cases=$cases fork_sliced=$bad stock_sliced=$stock_bad"
[ $stock_bad -gt 0 ] && { echo "SETUP: stock also starts pages mid-line; the check is not valid"; exit 2; }
if [ $bad -gt 0 ]; then
    echo "FAIL: embedded block sliced through text lines after a seam ($example)"
    exit 1
fi
echo "PASS"
