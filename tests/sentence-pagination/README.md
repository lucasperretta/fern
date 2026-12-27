# 📏 Sentence pagination acceptance tests

The probe compares the pinned stock CREngine with a trial checkout at the same upstream revision. It renders a generated EPUB and optionally a local Storyteller edition of a read-along book. Font files, EPUBs and page images stay outside this directory. The probe emits coordinates, counts and fingerprints, with no book prose.

## 🔨 Build

Use CMake, a C++17 compiler, Python 3, FreeType, HarfBuzz, libjpeg, libpng, zlib, zstd, utf8proc and the xxHash header. Build both checkouts with the same dependencies. If xxHash is outside the normal include path, pass `-DXXHASH_INCLUDE=/path/to/header-directory` to CMake.

```sh
cmake -S . -B /tmp/sentence-stock -DCMAKE_BUILD_TYPE=Release -DCRENGINE_DIR=/path/to/pinned-stock-crengine
cmake --build /tmp/sentence-stock -j4
cmake -S . -B /tmp/sentence-trial -DCMAKE_BUILD_TYPE=Release -DCRENGINE_DIR=/path/to/trial-crengine
cmake --build /tmp/sentence-trial -j4
python3 audit.py /tmp/sentence-stock/probe /tmp/sentence-trial/probe \
    /path/to/koreader/data /path/to/Bookerly-font-directory \
    --book "/path/to/book.epub"
```

Omit `--book` to run just the generated fixture. [`tests/reading/page-layout.py`](../reading/page-layout.py) builds both probes and does that on every run, with Noto Sans in place of Bookerly unless `SENTENCE_FONT_DIR` names a folder with the Bookerly files. The optional real-book test checks this edition's 13,656 SMIL entries, 13,648 distinct targets and 132 narratable spine documents. The synthetic fixture includes 171 cues, nested bold and italics, flush and indented openers, multiple sentences sharing lines, one sentence intentionally taller than a page, a heading before each later paragraph, and an in-page footnote on its own first page (planning must stay on for every cue after it).

## ✅ What it checks

- The probe loads the real EPUB as a book with embedded styles and fonts enabled, KOReader’s bundled EPUB stylesheet and its imports, 96 CSS DPI, 100% line spacing, web-mode rendering, and half-em paragraph spacing. It loads all four Bookerly faces. With no DPI override, size 22 on a Libra Colour translates to 47 pixels. The page margin cases use 22 px left/right, 32 px top, and 32 px bottom with an additional 93 px for the live minified player. Enabled cases use the custom `-cr-hint: keep-inline-sentence` on Storyteller sentence spans.
- Each stock/trial pair uses the same geometry. It exercises portrait (1264 × 1680), larger text, landscape, the page without an overlay, the return to portrait, and disabling the feature on the same live document. The last two renders must return the exact earlier geometry. This checks in-memory layout invalidation.
- The SMIL driver resolves every original reference and checks monotonically ordered page assignments within every overlay, including repeated references. Every range must preserve text, style runs and normalized start/end XPointer fingerprints. Every measured first-line paragraph opener keeps the stock x coordinate. The suite counts consecutive sentences that still share a rendered line.
- A test-only observer records the source character and its node and character offset at the native font draw call for every rendered page, after the formatter’s line clip. The ordered fingerprints for the entire book must match the corresponding stock render. Each aligned source character must be sent for drawing exactly once. Fingerprints exclude whitespace and discretionary soft hyphens. The real font drawing still runs and the in-memory page buffers are discarded.
- This suite covers text flow in the native host renderer. It does not compare Kobo panel pixels, play audio, exercise KOReader’s Lua interaction, or reproduce persistence across a physical reboot. The desktop build disables some optional production libraries, including FriBidi and libunibreak. Keep the on-device visual and playback check separate.
