#!/bin/bash
# Bug hunt pass 1 N1: a paragraph opens with a sinking initial letter (initial-letter: 3) and its
# second cue starts on line 0 and crosses the page bottom. The formatter marks the lines beside
# the initial letter LTEXT_LINE_SPLIT_AVOID_BEFORE, but planSentenceLines clears that keep on the
# seam line and forces a break, so the page ends after line 0 while the cap still sinks into the
# next two lines. Stock keeps the cap's lines together.
# Fails (exit 1) when the fork ends a page right after line 0 of the drop-cap paragraph.
. "$(dirname "$0")/pagination-common.sh"
DC='p.dc::first-letter { initial-letter: 3; }'
range() { printf '%s\n' "$1" | sed -n "s/^id $2 pages=[0-9-]* y=\([0-9-]*\)$/\1/p" | head -n 1; }
bad=0 stock_bad=0 cases=0 example=""
for n in $(seq 116 2 144); do
    doc=$WORK/initial-letter-$n.html
    printf '%s' "<html><body><p>Filler $(words $n f)</p><p class=\"dc\"><span type=\"storyteller:sentence-span\" id=\"c1\">Once upon a time.</span> <span type=\"storyteller:sentence-span\" id=\"c2\">Second sentence $(words 30 w)end.</span> <span type=\"storyteller:sentence-span\" id=\"c3\">Third $(words 30 x)end.</span></p><p>After $(words 200 a)</p></body></html>" > "$doc"
    for variant in stock fork; do
        out=$(probe $variant "$doc" "size 400 500 20" "css $HINT $DC" "ids c1 c2" "render on")
        p1=$(pages_of "$out" c1); p2=$(pages_of "$out" c2); y1=$(range "$out" c1)
        top=${y1%-*} bottom=${y1#*-}
        # c1 fills only line 0 (shorter than two lines); a break between c1 and c2 is a break
        # after line 0, inside the initial letter's three-line exclusion.
        if [ "${p1%-*}" = "${p1#*-}" ] && [ "${p2%-*}" = $(( ${p1%-*} + 1 )) ] && [ $((bottom - top)) -lt 54 ]; then
            if [ $variant = fork ]; then
                bad=$((bad + 1))
                [ -z "$example" ] && example="filler=$n: c1 y=$y1 on page ${p1%-*}, c2 starts page ${p2%-*}" \
                    && printf '%s\n' "$out" | grep -E '^(page [01] |id)'
            else
                stock_bad=$((stock_bad + 1))
            fi
        fi
    done
    cases=$((cases + 1))
done
echo "cases=$cases fork_breaks_after_line0=$bad stock_breaks_after_line0=$stock_bad"
[ $stock_bad -gt 0 ] && { echo "SETUP: stock also breaks after line 0; the check is not valid"; exit 2; }
if [ $bad -gt 0 ]; then
    echo "FAIL: page break inside a sinking initial letter ($example)"
    exit 1
fi
echo "PASS"
