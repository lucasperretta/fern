# 📖 Whole narration cues in natural paragraphs

Goal: ordinary book typography. Move a complete Storyteller narration cue to the next page only when it crosses a boundary and fits on a fresh page. Preserve the publisher's paragraph opening, inline emphasis, same-line sentences and SMIL anchors. The maintainer chose ordinary page flow for a cue taller than a full available page. Preserve playback and position after reflow, including font, margins, player geometry and rotation changes.

## 🔎 Evidence and limits

The device runs KOReader v2026.07.1. Its [CREngine revision](https://github.com/koreader/crengine/tree/b32a88ffbbf505cf2ea5208c1a49002d70d3609f) collects formatted lines before paginating. In a real chapter fixture an inline avoid-break rule produced the same 24 splits as plain inline text. Making every sentence a block lost the shared lines and could repeat the paragraph indent, so that archived style stays off.

A host probe kept paragraphs and used measured line feeds only before a crossing cue. An independent probe used a zero-height page break immediately before a crossing cue. Both produced chapters with zero split cues at two heights. These proofs establish rewrapping at the boundary is possible. A fixed set of page starts goes stale when the reader changes its layout. These two research alternatives led to the native renderer below.

A separate sweep of 112 chapters at two test heights found groups of individually short cues sharing physical lines across more than a screenful. Adjusting only the vertical scroll offset can therefore repeat or omit words or split cues. In the original EPUB, the SMIL references resolve to 13,648 distinct sentence elements across 132 XHTML documents. Some anchors occur in several timing entries. Use the actual media overlay references instead of assuming every tagged span has narration.

## 🧪 Acceptance

1. Check a split cue that starts mid-line. The previous page ends with the preceding text and the new page starts at its proper margin. Other sentences still share lines, real paragraphs retain indents, and italic/bold words stay styled.
2. Test two text sizes, portrait and landscape, the normal and compact player, and mixed short and oversized cues. Inspect preceding/following pages for repeated or missing words and excessive blank lines.
3. Preserve the original EPUB and stable anchors. Double-tap to play, follow across a page turn, pause and resume, close and reopen at the same passage. Separate host observations from physical Kobo results.


## 🧩 Local EPUB renderer

Source lives in `forks/crengine`, branch `kobo/storyteller-pagination`, based on upstream `b32a88ffbbf505cf2ea5208c1a49002d70d3609f`. Pagination is commit `482a59258ff3d9f3411d174aea7ab78df2cf8184`. The ARM glyph-allocation fix is `32b1793b15f5716c1e5a9ab199da6e048a3e359f`, the tip of the branch. Keep renderer work on this branch, separate from the audiobook plugin's. The CREngine tree is held out of the public repository (the export uses `--without-crengine-tree`); only its two patches ship there, as `renderer/patches/0001-storyteller-pagination.patch` and `renderer/patches/0002-arm-glyph-cache-alignment.patch`.

The renderer asks whether a fitting cue would cross a page, rewraps its original paragraph at the start of that cue, and stores that decision for drawing and selection. The EPUB, text, audio, SMIL and anchors stay intact. No overlap or repeated lead-in is needed. Normal paragraph starts and italic spans retain their semantics. Scrolling uses ordinary text flow. Oversized cues, floats, certain footnote or padded blocks and a final paragraph containing more than 128 cues fall back to ordinary pagination. The largest paragraph measured in *Tides of Verdance* had 31 cues.

**Control.** In an EPUB, open **Text → Typography & styles → Style tweaks → User style tweaks → Keep narrated sentences on one page**. A tap changes the open book. Hold the entry to change the global default. The [stylesheet](../styles/Keep_narrated_sentences_on_one_page.css) uses the private renderer hint `keep-inline-sentence`, scoped to Storyteller-tagged inline spans. The filename including `.css` is its KOReader settings ID. The old **Keep Storyteller sentences together** block style must stay off for normal prose.

**Runtime and rollback.** On this release, place the ARM module (the recorded build, a local untracked file at `private/builds/libkoreader-cre-kobov5-v2026.07.1-storyteller.so`) in `.adds/koreader/patches/storyteller/libkoreader-cre.so` and the [early loader](../patches/1-storyteller-pagination.lua) in `.adds/koreader/patches/`. The loader only selects the sidecar on v2026.07.1. The original library remains at `.adds/koreader/libs/libkoreader-cre.so`. To return to the original engine, exit Fern, rename the **loader** to `1-storyteller-pagination.lua.disabled` and restart. Switching only the style off restores ordinary pagination within the local engine. CREngine may rebuild its page cache. Books, reading position and audio files need no rollback.

**Recovery and updates.** Restore the upstream base in a fresh checkout, then fetch the local bundle (untracked, `private/bundles/crengine-local.bundle`) with refspec `refs/heads/kobo/storyteller-pagination:refs/heads/kobo/storyteller-pagination`. The bundle restored the exact commit above in a separate copy. On a KOReader update, identify its new KOReader-base and CREngine pins, compare upstream's layout and cache changes, rebase on a fresh branch and rebuild the target-specific module. Keep the loader's version guard until the new binary passes ABI, text, layout, cache and Kobo tests.

| Component | SHA-256 |
|---|---|
| Original official kobov5 module | `ccb871bd40ea04869e58b44bc5de30fdc77fb68b23a02ca370139c44504e831b` |
| Local kobov5 ARM module | `be7f0889cf2e8e7a62a0df6b8b3d8cffa93a38132d71b0c981f2abc588409dcb` |

**Evidence.** At the 1264 × 1680 portrait profile, 47 px Bookerly, 22 px horizontal margins and 125 px bottom player margin, the host renderer split 476 of the book's 13,648 distinct narrated targets with ordinary pagination and zero with the hint. All 2,374 measured paragraph openers preserved their horizontal position. Separate tests covered a larger size, landscape, disabling the hint, scroll mode and a fresh-process disk-cache reopen. A stock and patched [96-cue smoke test](../tests/pagination-smoke.lua) ran in separate processes on the physical Kobo. The patched process reduced 11 split cues to zero and restored 11 when switched off. Text, reading order and cue anchors matched in all three states. Physical listening and visual acceptance are separate.


The [macOS build procedure](../renderer/build/README.md) reproduced the same stripped ARM library in a second clean build. The [host acceptance suite](../tests/sentence-pagination/README.md) checks original SMIL order, paragraph opening positions and the text delivered to the font for each page. Across four layouts it matched all 786,119 visible source characters counted in the stock render, excluding whitespace and discretionary soft hyphens. Every one of the 784,625 counted characters inside narrated ranges reached drawing exactly once. The deliberately oversized synthetic cue continued for seven pages and preserved all of its text.


**ARM build correction.** A full-book test on the physical Kobo exposed an alignment fault while resolving a text position with the first Clang-built module. It occurred even with pagination disabled. The glyph cache declares a 16-byte-aligned bitmap, while ordinary allocation on ARM32 can return an 8-byte-aligned address. The second local commit uses aligned allocation on ARM32 Linux and reserves at least the object's size for tiny glyphs. The two source changes have separate commits. Use the final library checksum above when transferring or restoring this build.


## ✅ Physical full-book test and activation

The Mac ran the exact final ARM module through the Kobo's installed LuaJIT while Nickel Home stayed on screen. This isolated process opened the original EPUB once, rendered it with the setting off, enabled the hint on the same document and rendered it again. Each pass resolved and inspected the endpoints of all 13,648 distinct SMIL targets. The enabled pass compared each target's UTF-8 text to the disabled result and checked reading order. No audiobook was played by this test.

| Physical Kobo, same book and Bookerly profile | Ordinary pages | Whole cues |
|---|---:|---:|
| Pages | 918 | 943 |
| Split targets | 476 | 0 |
| Missing, empty or out-of-order targets | 0 | 0 |
| Total UTF-8 bytes across targets | 952,967 | 952,967 |

All 13,648 target strings matched. The initial cold load and render took 11.15 seconds; switching the setting and reflowing the open book took 2.84 seconds. The test process exited normally and Home remained running. A separate Lua process verified that the normal early loader selected the local module and the global style was enabled. The install receipt and settings backup are in the maintainer's private records. Panel appearance and live narration at a page turn require a reading session.
