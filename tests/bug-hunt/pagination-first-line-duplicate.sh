#!/bin/bash
# Bug hunt B4 (and reviewer a's ::first-line lead): in a paragraph styled with ::first-line, the
# planner ignores line-0 words (they belong to the pseudo-element clones) and forces the seam
# after line 0. The re-wrapped original span then lays out its text from the start again, so the
# opening words are drawn twice: on line 0 and again on the next page.
# Uses the instrumented fork-trace build to count what is actually drawn.
# Fails (exit 1) when any word of the opening sentence is drawn more than once.
. "$(dirname "$0")/pagination-common.sh"
dup="" checked=0
for n in $(seq 100 4 160); do
    doc=$WORK/first-line-$n.html
    printf '%s' "<html><body><p>Filler $(words $n f)</p><p class=\"o\"><span type=\"storyteller:sentence-span\" id=\"c1\">Opening $(words 30 x) end.</span> <span type=\"storyteller:sentence-span\" id=\"c2\">Second $(words 12 y) end.</span></p><p>After $(words 300 a)</p></body></html>" > "$doc"
    for css in "$HINT p.o::first-line { font-weight: bold; }" "p.o::first-line { font-weight: bold; }"; do
        out=$(probe fork-trace "$doc" "size 400 500 20" "css $css" "render on" "draw 0" "draw 1" "draw 2" "draw 3")
        count=$(printf '%s\n' "$out" | grep '^draw' | grep -o 'Opening' | wc -l | tr -d ' ')
        checked=$((checked + 1))
        if [ "$count" -gt 1 ]; then
            case $css in "$HINT"*) dup="filler=$n: 'Opening' drawn $count times with the hint on";; *) echo "control drew it twice too (filler=$n)"; exit 2;; esac
            printf '%s\n' "$out" | grep '^draw [01]' | sed 's/  */ /g' | grep -oE '^draw [0-9]|Opening|x[0-9]+|end\.' | tr '\n' ' ' | sed 's/draw/\n  draw/g'; echo
            break 2
        fi
    done
done
echo "renders checked=$checked"
if [ -n "$dup" ]; then
    echo "FAIL: duplicated text ($dup)"
    exit 1
fi
echo "PASS"
