# 🍴 Forks

Fern changes three upstream projects. Two are here as folders with their full source, their own license and their upstream credited. They are plain folders, not submodules, and carry no history; the upstream links are the place to see where each started. The third, CREngine, is published as its three patches only.

| Folder | Upstream | Based on | License | What Fern changes |
|---|---|---|---|---|
| [`audiobook.koplugin/`](audiobook.koplugin/) | [stradichenko/audiobook.koplugin](https://github.com/stradichenko/audiobook.koplugin) | v0.6.20 | AGPL-3.0 | Bluetooth audio through PulseAudio on the Libra Colour, narration highlight, Double tap a word to play its narration, bottom player, minified player, Return to narration, Choose a device, headphone buttons, Bluetooth power on entry and wake |
| [`NickelMenu/`](NickelMenu/) | [nicoverbruggen/NickelMenu](https://github.com/nicoverbruggen/NickelMenu), a fork of [pgaskin/NickelMenu](https://github.com/pgaskin/NickelMenu) | fork-v1.5 | MIT | One opt-in option, `experimental:menu_main_15505_tap_item`: a tap on the Fern tab runs a menu item, a long press opens the menu |
| [`renderer/patches/`](../renderer/patches/) (patches only) | [koreader/crengine](https://github.com/koreader/crengine) | `b32a88ff` | GPL-2.0 | A page-break hint that keeps a narrated sentence on one page, an ARM alignment fix, sentence pagination fixes, and faster opening with safer saved page layouts. Apply them to upstream CREngine at that revision |

KOReader itself is not copied here. Fern's changes to it are user patches and source patches in [`patches/`](../patches/), applied to the official v2026.07.1 release.

## 📌 A note on `btmanager.lua`

`audiobook.koplugin/btmanager.lua` in this folder is the fork's development copy. Release packages do not ship it. They ship a pinned build: this file at a recorded earlier commit (`packaging/btmanager-base.lua`) plus `patches/audiobook-v0.6.20-manual-route-diagnostic.patch`, `patches/audiobook-v0.6.20-monza-pulse-query.patch`, `patches/audiobook-v0.6.20-airpods-in-use.patch`, `patches/audiobook-v0.6.20-wake-write.patch`, `patches/audiobook-v0.6.20-on-after-off.patch` and `patches/audiobook-v0.6.20-late-power-reply.patch`, accepted only when the result matches a recorded SHA-256. `release/build-release.py` enforces this, and `tests/installed-btmanager.sh` rebuilds the same file for the test suite.

## 🔁 Sending changes upstream

Fixes that are not specific to Fern belong upstream. If you improve something here that the original project would want, please offer it there too.
