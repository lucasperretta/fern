#!/bin/bash
# Bug hunt pass 1 N4: planSentenceLines measures a cue's height on the current layout, where the
# cue still starts mid-line after the previous cue. A cue that fits on a fresh page when it starts
# a line measures one line taller than the page and is skipped as oversized, so it stays split.
# For each cue length, first renders the cue alone in a paragraph to prove it fits on one page,
# then places it after a short lead cue near the top of a page.
# Fails (exit 1) when a cue that fits alone is left split across two pages by the fork.
. "$(dirname "$0")/pagination-common.sh"
bad=0 cases=0 example=""
for W in 136 138 140; do
    doc=$WORK/alone-$W.html
    printf '%s' "<html><body><p><span type=\"storyteller:sentence-span\" id=\"c2\">Big $(words $W w)end.</span></p></body></html>" > "$doc"
    alone=$(probe fork "$doc" "size 400 500 20" "css $HINT" "ids c2" "render on")
    a=$(pages_of "$alone" c2)
    [ "${a%-*}" = "${a#*-}" ] || continue
    for lead in 3 6 9; do
        doc=$WORK/lead-$W-$lead.html
        printf '%s' "<html><body><p>Filler $(words 20 f)</p><p><span type=\"storyteller:sentence-span\" id=\"c1\">Lead $(words $lead l)end.</span> <span type=\"storyteller:sentence-span\" id=\"c2\">Big $(words $W w)end.</span></p><p>After $(words 200 a)</p></body></html>" > "$doc"
        out=$(probe fork "$doc" "size 400 500 20" "css $HINT" "ids c2" "render on")
        p=$(pages_of "$out" c2)
        cases=$((cases + 1))
        if [ "${p%-*}" != "${p#*-}" ]; then
            bad=$((bad + 1))
            [ -z "$example" ] && example="cue of $W words fits alone ($(printf '%s\n' "$alone" | grep '^id c2')), after a $lead-word lead: $(printf '%s\n' "$out" | grep '^id c2')"
        fi
    done
done
echo "cases=$cases split_but_fits=$bad"
[ $cases -eq 0 ] && { echo "SETUP: no cue length fit on one page alone"; exit 2; }
if [ $bad -gt 0 ]; then
    echo "FAIL: cue that fits on a fresh page left split ($example)"
    exit 1
fi
echo "PASS"
