#!/bin/bash
# Bug hunt B-a2/B2: the in-page footnote guard for sentence planning.
# Uses KOReader's default "In-page EPUB footnotes" tweak (css_tweaks.lua footnote-inpage_epub).
# Check 1 (latch): one footnote body early in the book turns planning off for every later
#   paragraph, so cues far from any note split across pages again.
# Check 2 (planned too early): a planned paragraph that links to a note whose body comes later
#   is previewed without the note's height; the final layout then has a page with no body text.
# Fails (exit 1) when either check shows the bug.
. "$(dirname "$0")/pagination-common.sh"
NOTE='*[type~="footnote"] { -cr-hint: footnote-inpage; margin: 0 !important; }'
cues() { # cues <link-on-cue-number or 0>
    local body="<p>" l
    for i in 1 2 3 4 5 6 7 8; do
        l=""; [ "$i" = "$1" ] && l='<a href="#n1">1</a>'
        body+="<span type=\"storyteller:sentence-span\" id=\"c$i\">Cue $i $(words 14 x$i)$l end.</span> "
    done
    printf '%s' "$body</p>"
}
split_count() { printf '%s\n' "$1" | awk '/^id c/{split($3,a,"[=-]"); if (a[2]!=a[3]) c++} END{print c+0}'; }
bug=0

# Check 1: footnote body at the start, narrated paragraph much later, no links in it.
without=0 with=0
for n in $(seq 20 7 300); do
    for early in 0 1; do
        doc=$WORK/latch-$n-$early.html
        note=""; [ $early = 1 ] && note='<p>Intro<a href="#n1">1</a>.</p><aside type="footnote" id="n1"><p>The note.</p></aside>'
        printf '%s' "<html><body>$note<p>Filler $(words $n f)</p>$(cues 0)<p>After $(words 300 a)</p></body></html>" > "$doc"
        out=$(probe fork "$doc" "size 400 500 20" "css $HINT $NOTE" "ids c1 c2 c3 c4 c5 c6 c7 c8" "render on")
        s=$(split_count "$out")
        if [ $early = 1 ]; then with=$((with + s)); else without=$((without + s)); fi
    done
done
echo "check 1: split cues without an earlier footnote body=$without, with one=$with"
if [ "$without" -eq 0 ] && [ "$with" -gt 0 ]; then
    echo "FAIL 1: one earlier footnote body turned sentence planning off for the rest of the document"
    bug=1
fi

# Check 2: the note body comes after the paragraph that links to it.
blank=""
for n in $(seq 20 5 120); do
    doc=$WORK/late-$n.html
    printf '%s' "<html><body><p>Filler $(words $n f)</p>$(cues 3)<p>After $(words 600 a)</p><aside type=\"footnote\" id=\"n1\"><p>Note $(words 30 n)</p></aside></body></html>" > "$doc"
    out=$(probe fork "$doc" "size 400 500 20" "css $HINT $NOTE" "render on")
    stock_out=$(probe stock "$doc" "size 400 500 20" "css $HINT $NOTE" "render on")
    if printf '%s\n' "$out" | grep -q '^page [0-9]* y=[0-9]* h=0 text=""'; then
        printf '%s\n' "$stock_out" | grep -q '^page [0-9]* y=[0-9]* h=0 text=""' || { blank=$n; break; }
    fi
done
if [ -n "$blank" ]; then
    echo "FAIL 2: filler=$blank gives a page with no body text (stock has none):"
    printf '%s\n' "$out" | grep -E '^page [0-2] ' | cut -c1-140
    bug=1
else
    echo "check 2: no body-less page found"
fi
[ $bug = 1 ] && exit 1
echo "PASS"
