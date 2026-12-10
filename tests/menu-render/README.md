# 📸 Menu render harness

Renders Fern's panel, sheets and status bar with the real KOReader v2026.07.1 widgets, inside an ARM QEMU virtual machine, and writes PNGs. It is a development tool for reviewing layout changes before they reach a device.

Renders use stand-in fonts, fixtures and status bar text, so they do not match the device and are never published as screenshots.

## 🚀 Run

```sh
tests/run-host.sh --render        # with the other host tests
tests/menu-render/run.sh          # alone
```

`run.sh` builds `render.gz` (the stock tree, `patches/` and a scene script), boots it, and `extract.py` decodes the images from the log into `out/`.

## 🧰 Requirements

The harness is not self-contained yet. You supply:

| What | How it is found |
|---|---|
| Stock KOReader v2026.07.1 (kobov5), unzipped | `KOREADER_STOCK` |
| An ARM builder directory with `vmrun.py` (a QEMU launcher), `vm/vmlinuz` (an ARM `virt` kernel), `field/init` (an init that runs `/luajit check.lua`) and the kobov5 sysroot from koxtoolchain under `stock/x-tools` | `KOBO_ARM_BUILDER` |
| `llvm-readelf` | `KOBO_LLVM_READELF` |
| `qemu-system-arm`, Python 3 | on `PATH` |

Without them, `tests/run-host.sh --render` skips the render: report it as skipped, never as passed.

## 🔩 Options

| Variable | Default | Use |
|---|---|---|
| `KOBO_PATCHES` | `../../patches` | Render another checkout's patches |
| `KOBO_RENDER_ASSETS` | `assets/` | Folder with `shelf.jpg` and `cover.jpg` |
| `KOBO_RENDER_SCRIPT` | `render.lua` | Scene script: `render.lua` (panel), `scene-home-sheets.lua`, `scene-reader-sheets.lua`, `scene-battery.lua`, `scene-speed-dial.lua`, `scene-speed-panel.lua`, `scene-theme.lua`, `scene-wifi.lua`. Each scene's header says what else it needs |
| `KOBO_RENDER_OUT` | this folder | Where `render.gz`, `render.log` and `out/` go. Give each parallel run its own |
| `KOBO_RENDER_ICONS` | unset | Absolute path to the repository's `icons/`, so the status bar's icons render (needed by `scene-battery.lua`, `scene-theme.lua` and `scene-speed-panel.lua`) |
| `KOBO_RENDER_SHELVES` | unset | Absolute path to the repository's `assets/home-backgrounds/`, for the Home shelf art in `scene-theme.lua` |

## 🎭 Fixtures

`assets/cover.jpg` is a placeholder cover drawn for this project and `assets/shelf.jpg` is one of Fern's own shelves. The book titles and author in the scenes are invented. Without `KOBO_RENDER_ICONS`, a few status bar icons render as empty boxes, and the status bar text is a stand-in.

`labels.lua` lists KOReader's menu ids, which the coverage tests use to prove that every setting has a place in the panel.
