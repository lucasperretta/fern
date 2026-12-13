#!/bin/bash
# Bug hunt B5: LVDocView::Render now sets DOC_FLAG_SCROLL_VIEW, which is part of the render
# context, so every page/scroll view switch forces a full re-render, on any document, with or
# without Storyteller markup or the style tweak. Counts full renders (OnFormatStart).
# Fails (exit 1) when the fork does more full renders than stock for the same switches.
# Guard: a book with narrated cues and the hint must still re-render on every switch, since its
# page and scroll layouts differ; fails (exit 1) when the fork skips one of those re-renders.
# Partial rerendering (on by default for EPUBs in KOReader): after a page height change is
# rerendered partially, a book without cues must not set up a new rerendering on each switch
# (stock does not), while the book with cues still must.
. "$(dirname "$0")/pagination-common.sh"
doc=$WORK/plain.html
{ printf '<html><body>'; for i in $(seq 1 300); do printf '<p>Paragraph %d %s</p>' "$i" "$(words 60 w)"; done; printf '</body></html>'; } > "$doc"
steps=("size 400 500 20" "css p { }" "quiet first" "view scroll" "quiet scroll1" "view pages" "quiet pages1" "view scroll" "quiet scroll2" "view pages" "quiet pages2")
s=$(probe stock "$doc" "${steps[@]}" | tail -n 1 | sed 's/.*full_renders=//')
f=$(probe fork "$doc" "${steps[@]}" | tail -n 1 | sed 's/.*full_renders=//')
echo "full renders for one load and 4 view switches (no Storyteller markup, no hint): stock=$s fork=$f"
if [ "$f" -gt "$s" ]; then
    echo "FAIL: each view switch re-renders the whole document"
    exit 1
fi
hinted=$WORK/hinted.html
{ printf '<html><body>'; for i in $(seq 1 300); do printf '<p><span type="storyteller:sentence-span" id="c%d">Paragraph %d %s</span></p>' "$i" "$i" "$(words 60 w)"; done; printf '</body></html>'; } > "$hinted"
steps[1]="css $HINT"
h=$(probe fork "$hinted" "${steps[@]}" | tail -n 1 | sed 's/.*full_renders=//')
echo "full renders for one load and 4 view switches (narrated cues, hint on): fork=$h"
if [ "$h" -ne 5 ]; then
    echo "FAIL: a book with narrated cues kept its page layout across a view switch"
    exit 1
fi
# make_epub <out.epub> <0|1 cue markup>: three chapters, since partial rerendering needs DocFragments
make_epub() {
    python3 -B - "$1" "$2" <<'PY'
import sys, zipfile
out, cues = sys.argv[1], sys.argv[2] == "1"
words = " ".join(f"w{k}" for k in range(60))
def chapter(n):
    body = "".join(f'<p><span type="storyteller:sentence-span" id="c{n}-{i}">Paragraph {i} {words}</span></p>'
                   if cues else f"<p>Paragraph {i} {words}</p>" for i in range(80))
    return ('<?xml version="1.0" encoding="utf-8"?><html xmlns="http://www.w3.org/1999/xhtml">'
            f"<head><title>{n}</title></head><body>{body}</body></html>")
with zipfile.ZipFile(out, "w") as z:
    z.writestr("mimetype", "application/epub+zip")
    z.writestr("META-INF/container.xml", '<?xml version="1.0"?><container version="1.0" '
               'xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile '
               'full-path="content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>')
    items = "".join(f'<item id="ch{n}" href="ch{n}.xhtml" media-type="application/xhtml+xml"/>' for n in range(3))
    spine = "".join(f'<itemref idref="ch{n}"/>' for n in range(3))
    z.writestr("content.opf", '<?xml version="1.0"?><package xmlns="http://www.idpf.org/2007/opf" version="2.0" '
               'unique-identifier="id"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>T</dc:title>'
               f'<dc:identifier id="id">x</dc:identifier></metadata><manifest>{items}</manifest><spine>{spine}</spine></package>')
    for n in range(3):
        z.writestr(f"ch{n}.xhtml", chapter(n))
PY
}
# switch_rerenders <variant> <cues 0|1>: rerenderings set up by 2 view switches after a partial one
switch_rerenders() {
    local book=$WORK/book-$1-$2.epub cache=$WORK/cache-$1-$2 out
    make_epub "$book" "$2"; mkdir -p "$cache"
    out=$(probe "$1" "$book" "cache $cache" "size 400 500 20" "css $HINT" "quiet first" "partial" \
        "size 400 470 20" "quiet shorter" "delayed shorter" "view scroll" "quiet scroll" "delayed scroll" \
        "view pages" "quiet pages" "delayed pages")
    printf '%s\n' "$out" | grep -qx 'partial 1' && printf '%s\n' "$out" | grep -qx 'delayed shorter 1 partials=0' ||
        { echo "SETUP: no partial rerendering on the $1 probe" >&2; return 2; }
    printf '%s\n' "$out" | grep -cE '^delayed (scroll|pages) 1 ' || true
}
ps=$(switch_rerenders stock 0) || exit 2
pf=$(switch_rerenders fork 0) || exit 2
ph=$(switch_rerenders fork 1) || exit 2
echo "rerenderings set up by 2 view switches after a partial rerendering: no cues stock=$ps fork=$pf, cues with hint fork=$ph"
if [ "$pf" -gt "$ps" ]; then
    echo "FAIL: after a partial rerendering, each view switch rerenders a book without narrated cues"
    exit 1
fi
if [ "$ph" -ne 2 ]; then
    echo "FAIL: after a partial rerendering, a book with narrated cues kept its page layout across a view switch"
    exit 1
fi
echo "PASS"
