#!/bin/bash
# Bug hunt B-a1/B1: a narrated paragraph's first cue that would cross a page is forced to a new
# page even when the heading above it has page-break-after: avoid (stock html5.css on h1-h6), so
# the heading is left alone at the bottom of the previous page.
# Sweeps the heading's position down the page. Fails (exit 1) when the fork strands the heading.
. "$(dirname "$0")/pagination-common.sh"
LONG="Opening sentence $(words 45) end."
stranded=0 stock_stranded=0 cases=0 example=""
for n in $(seq 40 6 220); do
    doc=$WORK/heading-$n.html
    printf '%s' "<html><body><p>Filler $(words $n f)</p><h2 id=\"h\">Chapter Two</h2><p><span type=\"storyteller:sentence-span\" id=\"c1\">$LONG</span> <span type=\"storyteller:sentence-span\" id=\"c2\">Short second sentence.</span></p><p>After $(words 200 a)</p></body></html>" > "$doc"
    for variant in stock fork; do
        out=$(probe $variant "$doc" "size 400 500 20" "css $HINT" "ids h c1" "render on")
        h=$(pages_of "$out" h); c=$(pages_of "$out" c1)
        if [ "${h%-*}" != "${c%-*}" ]; then
            if [ $variant = fork ]; then
                stranded=$((stranded + 1))
                [ -z "$example" ] && example="filler=$n: heading on page ${h%-*}, its paragraph starts on page ${c%-*}" \
                    && printf '%s\n' "$out" | grep '^page 0 '
            else
                stock_stranded=$((stock_stranded + 1))
            fi
        fi
    done
    cases=$((cases + 1))
done
echo "cases=$cases fork_stranded=$stranded stock_stranded=$stock_stranded"
if [ $stranded -gt 0 ]; then
    echo "FAIL: heading separated from its paragraph ($example)"
    exit 1
fi
echo "PASS"
