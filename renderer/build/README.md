# 🧱 Building the EPUB renderer module

Fern keeps a narrated sentence on one page with a patched build of KOReader's EPUB engine (CREngine). This folder rebuilds that module, `libkoreader-cre.so`, for the Kobo Libra Colour.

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

- **0001** adds the page-break hint used by the style tweak *Keep narrated sentences on one page*.
- **0002** fixes the engine's glyph cache allocation on 32-bit ARM. The cache item needs 16-byte alignment, and `malloc` there can return an 8-byte-aligned address, which crashed a Clang build with SIGBUS.
- **0003** fixes the sentence page planning: stale inline boxes and sliced blocks at seams, openers stranded away from their heading or list marker, the in-page footnote latch, and paragraphs the planner must leave to ordinary pagination (`::first-line`, drop caps, right-to-left text without a direction).

Apply them to upstream CREngine at the pinned `crengine` revision above to get the changed source.

## 📎 Artifacts

| Artifact | SHA-256 |
|---|---|
| `0001-storyteller-pagination.patch` | `fc4dca0b598e9325b077385f0c72dce31202261aefc09485f9696334f565bad2` |
| `0002-arm-glyph-cache-alignment.patch` | `26ee447792ce4dfd807004405ebf9b5a3ac0ddc4dcd38c6009c4dbbbc8666a2d` |
| `0003-sentence-pagination-fixes.patch` | `15f65e2f3982e858c349187115c5d5f49b7b7b9123163c618384d7b2df0df8dc` |
| `libkoreader-cre.so` with all three patches | `590d5e59225065bf458dcf80d02a6ec83cea06f96e6b71f11a2a38694b5c226a` |
| `libkoreader-cre.so` from the official release (rollback) | `ccb871bd40ea04869e58b44bc5de30fdc77fb68b23a02ca370139c44504e831b` |

The helper checks the release and toolchain checksums, the dependency pins, the ARM ABI, RPATH, dependencies, exported functions, the glibc version requirement and the imported symbols. Include all three patches to reproduce the module hash above. Omitting the third patch builds the earlier renderer, which can lose in-page footnotes linked from inline boxes.

## 📦 On the device

The module is installed beside the stock one, at `.adds/koreader/patches/storyteller/libkoreader-cre.so`, and loaded early by `patches/1-storyteller-pagination.lua`. The loader checks the KOReader release and falls back to the stock module on any mismatch. Removing the loader and restarting returns to the stock renderer.

## 🧪 Checks

`tests/pagination-smoke.lua` and `tests/sentence-pagination/` compare the stock and patched engines on a generated EPUB: same text, same order, and no narrated sentence split when the hint is on. On a full-length read-along book at the Libra Colour's 1264 × 1680 profile, the stock engine split several hundred narrated sentences across pages and the patched engine none. Repeat these checks for a new KOReader release before rebuilding for it.
