# 🧱 Building the EPUB renderer module

Fern uses a patched build of KOReader's EPUB engine (CREngine). In Storyteller 3 read-along books it moves a narrated sentence to the next page when it would split and fits there. This folder rebuilds that module, `libkoreader-cre.so`, for the Kobo Libra Colour.

It is built for KOReader **v2026.07.1**, package **kobov5**, and only loads on that release. Pins: `koreader-base` `6e4bc81af4e04f78d81677a323a780a71b29702a`, `crengine` `b32a88ffbbf505cf2ea5208c1a49002d70d3609f`.

## 🔨 Rebuild

Use an empty work directory with a few GB free. The build was done on macOS and needs Python 3.9+, CMake, Git, curl, patch, tar, unzip and the LLVM tools from Android NDK r27.0.12077973 (set `KOBO_LLVM_BIN` to their `bin` directory). The compiler targets GNU/Linux with the official KOReader GCC 14.2.0 headers and libraries from koxtoolchain 2025.05. Downloads and outputs stay in the work directory. Nothing touches a device.

```sh
work=$(mktemp -d)
renderer/build/build.sh "$work/build" \
    renderer/patches/0001-storyteller-pagination.patch \
    renderer/patches/0002-arm-glyph-cache-alignment.patch \
    renderer/patches/0003-sentence-pagination-fixes.patch
```

The script downloads the pinned toolchain, KOReader release, `koreader-base` and `crengine`, verifies each checksum or revision, applies the three patches and builds the module.

- **0001** adds the page-break hint Fern applies automatically to tagged narration cues in Storyteller 3 read-along books.
- **0002** fixes the engine's glyph cache allocation on 32-bit ARM. The cache item needs 16-byte alignment, and `malloc` there can return an 8-byte-aligned address, which crashed a Clang build with SIGBUS.
- **0003** holds every later change. It fixes the sentence page planning: stale inline boxes and sliced blocks at seams, openers stranded away from their heading or list marker, the in-page footnote latch, and paragraphs the planner must leave to ordinary pagination (`::first-line`, drop caps, right-to-left text without a direction). It also opens books faster: a large read-along book is recognized without reading its recordings, and text already measured is not measured again. When only the fallback font has a text's first characters and none of them fits, measuring no longer reads outside its list of widths. Saved page layouts are kept within their limit by the space they really take, and their list is replaced only by a complete new one.

Apply these three to upstream CREngine at the pinned `crengine` revision above to get the changed source.

The script adds one more patch by itself, to KOReader's own `cre.cpp`: `color-conversion.patch` in this folder. After a page is drawn, it swaps red and blue eight pixels at a time where the processor can (NEON), with the same bytes as before. The build stops if `cre.cpp` is not the pinned one.

## 📎 Artifacts

| Artifact | SHA-256 |
|---|---|
| `0001-storyteller-pagination.patch` | `fc4dca0b598e9325b077385f0c72dce31202261aefc09485f9696334f565bad2` |
| `0002-arm-glyph-cache-alignment.patch` | `26ee447792ce4dfd807004405ebf9b5a3ac0ddc4dcd38c6009c4dbbbc8666a2d` |
| `0003-sentence-pagination-fixes.patch` | `c1e30bdc795cf9a0b10dd2c9d743dbbe29dfa1dffc4cf5ec17102bd5d38f9742` |
| `color-conversion.patch` | `79d0f5700cadebe3f62b7af67f60abf83670019024e9aa018a7a987301d26cf7` |
| `libkoreader-cre.so` with all three patches and the color conversion, built December 23, 2026 | `a81540131fca401bc39c5cc04d9d2ee214e1da30e5eb1a2e46020309b03613cc` |
| The build of December 22, 2026, without the color conversion and the fallback font repair (the way back) | `c3d0046b49c0bd4230cb956157c99e643839956ee116e2420ded33d42e3d558c` |
| `libkoreader-cre.so` from the official release (rollback) | `ccb871bd40ea04869e58b44bc5de30fdc77fb68b23a02ca370139c44504e831b` |

The helper checks the release and toolchain checksums, the dependency pins, the ARM ABI, RPATH, dependencies, exported functions, the glibc version requirement and the imported symbols. Two builds of the first module above, each in an empty folder, gave the same hash. It has not run on a Kobo yet. Omitting the third patch builds an earlier renderer, which can lose in-page footnotes linked from inline boxes and opens large read-along books more slowly.

## 📦 On the device

The module is installed beside the stock one, at `.adds/koreader/patches/storyteller/libkoreader-cre.so`, and loaded early by `patches/1-storyteller-pagination.lua`. The loader checks the KOReader release and falls back to the stock module on any mismatch. Removing the loader and restarting returns to the stock renderer.

## 🧪 Checks

`tests/reading/page-layout-module.lua`, `tests/reading/page-layout.py` and `tests/sentence-pagination/` compare the stock and patched engines on a generated EPUB: same text, same order, and no narrated sentence split when the hint is on. On a full-length read-along book at the Libra Colour's 1264 × 1680 profile, the stock engine split several hundred narrated sentences across pages and the patched engine none. That was measured on December 8, 2026 with the library built from the first two patches (SHA-256 `be7f0889cf2e8e7a62a0df6b8b3d8cffa93a38132d71b0c981f2abc588409dcb`). Repeat these checks for a new KOReader release before rebuilding for it.
