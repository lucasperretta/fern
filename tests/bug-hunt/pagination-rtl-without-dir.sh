#!/bin/bash
# Bug hunt E10 regression: a seam starts a new formatter paragraph, which resolves its own base
# direction when the block sets none, so right-to-left text could flip to left-to-right after a
# seam. The fork must not plan such paragraphs. The host probe has no FriBidi, so this checks the
# exclusion itself: with the hint, a Hebrew paragraph without dir= must paginate exactly as stock,
# while the same layout in Latin text (control) is planned (moves at least one cue).
# Fails (exit 1) when the fork moves a cue of the Hebrew paragraph.
. "$(dirname "$0")/pagination-common.sh"
hebrew() { local n=$1 s=""; for ((k = 0; k < n; k++)); do s+="שלום$k "; done; printf '%s' "$s"; }
cue_ids="c1 c2 c3 c4 c5 c6"
para() { # para <word function>
    local body="<p>" i
    for i in 1 2 3 4 5 6; do body+="<span type=\"storyteller:sentence-span\" id=\"c$i\">$($1 $((8 + 5 * i))) end.</span> "; done
    printf '%s' "$body</p>"
}
latin() { words "$1" w; }
moved=0 control_moved=0 cases=0 example=""
for n in $(seq 60 6 180); do
    for kind in hebrew latin; do
        doc=$WORK/rtl-$kind-$n.html
        printf '%s' "<html><body><p>Filler $(words $n f)</p>$(para $kind)<p>After $(words 200 a)</p></body></html>" > "$doc"
        s=$(probe stock "$doc" "size 400 500 20" "css $HINT" "ids $cue_ids" "render on" | grep '^id c')
        f=$(probe fork "$doc" "size 400 500 20" "css $HINT" "ids $cue_ids" "render on" | grep '^id c')
        [ -n "$s" ] && [ -n "$f" ] || { echo "SETUP: probe gave no cue output"; exit 2; }
        if [ "$s" != "$f" ]; then
            if [ $kind = hebrew ]; then
                moved=$((moved + 1)); [ -z "$example" ] && example="filler=$n"
            else
                control_moved=$((control_moved + 1))
            fi
        fi
    done
    cases=$((cases + 1))
done
echo "cases=$cases hebrew_planned=$moved latin_planned=$control_moved"
[ $control_moved -eq 0 ] && { echo "SETUP: the Latin control is never planned; the check is not valid"; exit 2; }
if [ $moved -gt 0 ]; then
    echo "FAIL: a right-to-left paragraph without dir= was planned ($example)"
    exit 1
fi
echo "PASS"
