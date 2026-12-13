#!/bin/bash
# Bug hunt pass 1 N2: generated content in front of a block's first cue (an inside list marker,
# ::before text, or an inline-block or inline image such as an ornament) consumes the block's
# pending newline, so when that first cue crosses the page the fork inserts a seam after the
# marker and forces a page break there. The marker is left alone at the bottom of the page and
# the item's text starts the next page without it.
# Uses the instrumented fork-trace build to read what is drawn on page 0 (for the image, the pages
# of the image and the first cue); the control is the same document without the sentence hint.
# Fails (exit 1) when the last thing drawn on page 0 is the marker, or the image and the first
# cue are on different pages.
. "$(dirname "$0")/pagination-common.sh"
bad=0 control_bad=0 cases=0 example=""
PIXEL='data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAAAAAA6mKC9AAAADUlEQVR4nGNgGAXIAAABEAABoJMRpQAAAABJRU5ErkJggg=='
for kind in inside before inline-block image; do
    case $kind in
        inside) CSS='li { list-style-position: inside; }'; OPEN='<ul><li>'; CLOSE='</li></ul>'; MARK='•';;
        before) CSS='p.n::before { content: "Note: "; }'; OPEN='<p class="n">'; CLOSE='</p>'; MARK='Note:';;
        inline-block) CSS='span.orn { display: inline-block; }'; OPEN='<p><span class="orn">ORN</span>'; CLOSE='</p>'; MARK='ORN';;
        image) CSS='img { height: 1em; }'; OPEN="<p><img id=\"orn\" src=\"$PIXEL\"/>"; CLOSE='</p>'; MARK='';;
    esac
    for n in $(seq 132 4 148); do
        doc=$WORK/marker-$kind-$n.html
        printf '%s' "<html><body><p>Filler $(words $n f)</p>$OPEN<span type=\"storyteller:sentence-span\" id=\"c1\">Opening sentence $(words 30 w)end.</span> <span type=\"storyteller:sentence-span\" id=\"c2\">Second $(words 10 x)end.</span>$CLOSE<p>After $(words 200 a)</p></body></html>" > "$doc"
        for css in "$HINT $CSS" "$CSS"; do
            out=$(probe fork-trace "$doc" "size 400 500 20" "css $css" "ids orn c1" "render on" "draw 0" "draw 1")
            last=$(printf '%s\n' "$out" | sed -n 's/^draw 0 "\(.*\)"$/\1/p' | awk '{print $NF}')
            first=$(printf '%s\n' "$out" | sed -n 's/^draw 1 "\(.*\)"$/\1/p' | awk '{print $1, $2}')
            stranded=0
            if [ -z "$MARK" ]; then
                image=$(pages_of "$out" orn) cue=$(pages_of "$out" c1)
                [ -n "$image" ] && [ -n "$cue" ] || { echo "SETUP: no position for the image or the first cue"; exit 2; }
                if [ "${image%-*}" != "${cue%-*}" ]; then
                    stranded=1 detail="the image is on page ${image%-*}, the first cue on page ${cue%-*}"
                fi
            # The list marker is drawn as "•" plus an en space, so match the prefix.
            elif [ "${last#"$MARK"}" != "$last" ]; then
                stranded=1 detail="page 0 ends with '$last', page 1 starts with '$first'"
            fi
            if [ $stranded = 1 ]; then
                if [ "$css" = "$CSS" ]; then
                    control_bad=$((control_bad + 1))
                else
                    bad=$((bad + 1))
                    [ -z "$example" ] && example="$kind, filler=$n: $detail"
                fi
            fi
        done
        cases=$((cases + 1))
    done
done
echo "cases=$cases fork_stranded=$bad control_stranded=$control_bad"
[ $control_bad -gt 0 ] && { echo "SETUP: the marker is stranded without the hint too"; exit 2; }
if [ $bad -gt 0 ]; then
    echo "FAIL: generated marker left alone at the page bottom ($example)"
    exit 1
fi
echo "PASS"
