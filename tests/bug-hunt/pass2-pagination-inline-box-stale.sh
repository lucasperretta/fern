#!/bin/bash
# Bug hunt pass 2 N1: a narrated cue that holds an inline-block crosses the page bottom, so the
# fork sets a seam and lays the paragraph out again. alignLine() stores an inline box's x/y only
# once per render (BOX_IS_POSITIONNED, src/lvtextfm.cpp:3273-3278), so the box keeps its first,
# pre-seam position while the words around it move to the next line or page. Drawing, getRect(),
# highlights and taps all use that stale position.
# Check: BOX sits between REF and NXT ("REF BOX NXT"), so its line must be REF's or NXT's.
# Fails (exit 1) when the fork reports the box on a line that holds neither neighbour.
. "$(dirname "$0")/pagination-common.sh"
top() { printf '%s\n' "$1" | sed -n "s/^id $2 pages=[0-9-]* y=\([0-9]*\)-.*/\1/p" | head -n 1; }
page() { local r; r=$(pages_of "$1" "$2"); printf '%s' "${r%-*}"; }
bad=0 stock_bad=0 cases=0 example=""
for n in $(seq 132 6 156); do
    for pre in 0 3; do
        doc=$WORK/inline-box-$n-$pre.html
        printf '%s' "<html><body><p>Filler $(words $n f)</p><p><span type=\"storyteller:sentence-span\" id=\"c1\">Short one.</span> <span type=\"storyteller:sentence-span\" id=\"c2\">$(words $pre v)<span id=\"ref\">REF</span> <span id=\"ib\" style=\"display:inline-block\">BOX</span> <span id=\"nxt\">NXT</span> Long $(words 40 l)end.</span> <span type=\"storyteller:sentence-span\" id=\"c3\">Third $(words 20 x)end.</span></p></body></html>" > "$doc"
        for variant in stock fork; do
            out=$(probe $variant "$doc" "size 400 500 20" "css $HINT" "ids ref ib nxt" "render on")
            r=$(top "$out" ref); b=$(top "$out" ib); x=$(top "$out" nxt)
            if [ -z "$r" ] || [ -z "$b" ] || [ -z "$x" ]; then
                echo "SETUP: missing ids in $variant output"; printf '%s\n' "$out"; exit 2
            fi
            if [ "$b" != "$r" ] && [ "$b" != "$x" ]; then
                if [ $variant = fork ]; then
                    bad=$((bad + 1))
                    [ -z "$example" ] && example="filler=$n pre=$pre: REF page $(page "$out" ref) y=$r, BOX page $(page "$out" ib) y=$b, NXT page $(page "$out" nxt) y=$x"
                else
                    stock_bad=$((stock_bad + 1))
                fi
            fi
        done
        cases=$((cases + 1))
    done
done
echo "cases=$cases fork_stale_box=$bad stock_stale_box=$stock_bad"
[ $stock_bad -gt 0 ] && { echo "SETUP: stock also separates the box from its neighbours; the check is not valid"; exit 2; }
if [ $bad -gt 0 ]; then
    echo "FAIL: inline-block keeps its pre-seam position ($example)"
    exit 1
fi
echo "PASS"
