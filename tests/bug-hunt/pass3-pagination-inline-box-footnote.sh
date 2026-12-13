#!/bin/bash
# Bug hunt pass 3 N1: a footnote linked from inside an inline box (inline-block, inline-table,
# ruby, MathML) is lost from the pages after a seam re-layout.
# The first layout of a paragraph renders each inline box once, sets BOX_IS_RENDERED and stores
# the box's footnote IDs in that layout's buffer (src/lvtextfm.cpp:2336-2395). When a narrated
# cue crosses a page, the fork lays the paragraph out again (src/lvrend.cpp:9157-9163). Format()
# clears the buffer's link table (src/lvtextfm.cpp:5906-5917) and the box is skipped because the
# flag is still set, so the kept layout has no links for the box and lvrend.cpp:9291-9303 adds
# none to the page context. With in-page footnotes the note is then shown on no page.
# Check: for each filler size, count the in-page footnotes over all pages, stock vs fork.
# A control with a plain <a> in place of the inline box must keep the note in the fork.
# Fails (exit 1) when the fork loses the note at a size where stock shows it.
. "$(dirname "$0")/pagination-common.sh"
NOTE='*[type~="footnote"] { -cr-hint: footnote-inpage; margin: 0 !important; }'

# Link the footnote-counting probe against the CRengine libraries pagination-build.sh made.
for variant in stock fork; do
    [ -x "$PAGINATION_BUILD/$variant-fn/probe" ] && continue
    src=$PAGINATION_BUILD/$variant-src/crengine
    lib=$PAGINATION_BUILD/$variant-build/libcre.a
    [ -f "$lib" ] || { echo "SETUP: no $lib"; exit 2; }
    mkdir -p "$WORK/fn-$variant"
    cat > "$WORK/fn-$variant/CMakeLists.txt" <<EOF
cmake_minimum_required(VERSION 3.20)
project(bug_hunt_fn_probe LANGUAGES CXX C)
set(CMAKE_CXX_STANDARD 17)
find_package(Freetype REQUIRED)
find_package(PNG REQUIRED)
find_package(JPEG REQUIRED)
find_package(ZLIB REQUIRED)
find_path(XXHASH_INCLUDE xxhash.h REQUIRED)
find_path(HARFBUZZ_INCLUDE hb.h PATH_SUFFIXES harfbuzz REQUIRED)
find_path(UTF8PROC_INCLUDE utf8proc.h REQUIRED)
find_path(ZSTD_INCLUDE zstd.h REQUIRED)
foreach(lib harfbuzz utf8proc zstd)
    find_library(\${lib}_LIBRARY \${lib} REQUIRED)
endforeach()
add_executable(probe "$BUG_HERE/pass3-footnote-probe.cpp")
target_compile_options(probe PRIVATE -include "$BUG_HERE/../sentence-pagination/probe-config.h" -w)
target_include_directories(probe PRIVATE "$src/include" \${XXHASH_INCLUDE} \${HARFBUZZ_INCLUDE} \${UTF8PROC_INCLUDE} \${ZSTD_INCLUDE})
target_link_libraries(probe PRIVATE "$lib" Freetype::Freetype PNG::PNG JPEG::JPEG ZLIB::ZLIB \${harfbuzz_LIBRARY} \${utf8proc_LIBRARY} \${zstd_LIBRARY})
EOF
    xx=(); [ -n "${XXHASH_INCLUDE:-}" ] && xx=(-DXXHASH_INCLUDE="$XXHASH_INCLUDE")
    { cmake -S "$WORK/fn-$variant" -B "$WORK/fn-$variant/build" -DCMAKE_BUILD_TYPE=Release ${xx[@]+"${xx[@]}"} >/dev/null &&
      cmake --build "$WORK/fn-$variant/build" >/dev/null; } || { echo "SETUP: footnote probe build failed"; exit 2; }
    mkdir -p "$PAGINATION_BUILD/$variant-fn"
    cp "$WORK/fn-$variant/build/probe" "$PAGINATION_BUILD/$variant-fn/probe"
done
fn_total() { # fn_total <stock|fork> <html file>
    printf '%s\n' "size 400 500 20" "footnotes 1" "css $HINT $NOTE" "render" |
        "$PAGINATION_BUILD/$1-fn/probe" "$2" "$KOREADER_STOCK/data/epub.css" "$FONT" |
        sed -n 's/^total fn=//p'
}
doc_for() { # doc_for <filler words> <link markup> <file>
    printf '%s' "<html><body><p>Filler $(words $1 f)</p><p><span type=\"storyteller:sentence-span\" id=\"c1\">Short one$2.</span> <span type=\"storyteller:sentence-span\" id=\"c2\">Second $(words 40 l)end.</span> <span type=\"storyteller:sentence-span\" id=\"c3\">Third $(words 20 x)end.</span></p><aside type=\"footnote\" id=\"n1\"><p>The note text.</p></aside><p>After $(words 200 a)</p></body></html>" > "$3"
}
BOX='<span style="display:inline-block"><a href="#n1">1</a></span>'
PLAIN='<a href="#n1">1</a>'
lost=0 stock_lost=0 plain_lost=0 cases=0 example=""
for n in $(seq 120 6 156); do
    doc_for $n "$BOX" "$WORK/box-$n.html"
    doc_for $n "$PLAIN" "$WORK/plain-$n.html"
    s=$(fn_total stock "$WORK/box-$n.html"); f=$(fn_total fork "$WORK/box-$n.html")
    p=$(fn_total fork "$WORK/plain-$n.html")
    if [ -z "$s" ] || [ -z "$f" ] || [ -z "$p" ]; then echo "SETUP: probe gave no output"; exit 2; fi
    echo "filler=$n inline-box: stock fn=$s fork fn=$f · plain link: fork fn=$p"
    [ "$s" -eq 0 ] && stock_lost=$((stock_lost + 1))
    [ "$p" -eq 0 ] && plain_lost=$((plain_lost + 1))
    if [ "$s" -gt 0 ] && [ "$f" -eq 0 ]; then
        lost=$((lost + 1)); [ -z "$example" ] && example="filler=$n"
    fi
    cases=$((cases + 1))
done
echo "cases=$cases fork_lost=$lost stock_lost=$stock_lost plain_link_lost=$plain_lost"
[ $stock_lost -gt 0 ] && { echo "SETUP: stock also shows no in-page footnote; the check is not valid"; exit 2; }
[ $plain_lost -gt 0 ] && { echo "SETUP: the fork also loses a plain link's footnote; this is not the inline-box path"; exit 2; }
if [ $lost -gt 0 ]; then
    echo "FAIL: the footnote linked from an inline box is on no page after a seam re-layout ($example)"
    exit 1
fi
echo "PASS"
