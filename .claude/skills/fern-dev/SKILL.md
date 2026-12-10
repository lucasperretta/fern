---
name: fern-dev
description: Set up and work on the Fern codebase (KOReader patches, audiobook plugin, NickelMenu fork, launcher). Use when changing code, running the host tests or the render harness, or finding where something lives. No Kobo is needed.
---

# 🛠️ Fern development

Read `AGENTS.md` first: it holds the rules, including the tests to run and the local state file. This skill is the short path to the tools. The full reference is [docs/development.md](../../../docs/development.md); don't restate it, open it.

## 🗺️ Where things live

| Task | Start in |
|---|---|
| Panel, sheets, Home, status bar, theme | `patches/*.lua` (numbered files are loaded by KOReader; the others are shared modules) |
| A change to a file KOReader or a plugin ships | `patches/*.patch`, pinned to KOReader v2026.07.1 and the plugin versions in `README.md` |
| Read-along player, headphones, Bluetooth | `forks/audiobook.koplugin` |
| Fern tab on Kobo Home | `forks/NickelMenu`, `nickelmenu/` |
| Whole-sentence pages | `renderer/` (its patches; the full `forks/crengine` source is in the working repo only) |
| Why something is the way it is | `docs/` topic notes, then the design references in `docs/menu-redesign/` |

## ⚙️ Set up

1. Get Python 3.9 or later, git, make, a C compiler, curl and unzip.
2. Run `tests/setup-host.sh` once. It builds LuaJIT from its pinned commit and downloads, checks and unzips the stock `koreader-kobov5-v2026.07.1.zip`, into `~/.cache/fern-test`. `tests/run-host.sh` finds that cache by itself, and stops if either input is missing. To use another folder, pass it as the argument and export the two lines the script prints:

   ```sh
   export $(tests/setup-host.sh /path/to/cache)   # sets LUAJIT and KOREADER_STOCK
   ```

`tests/run-host.sh --help` lists every variable, including the ones for the pagination tests.

## 🧪 Test

```sh
tests/run-host.sh
tests/run-host.sh --fork
tests/run-host.sh --render     # needs the ARM builder; see Render below
tests/run-host.sh --verbose    # full output of every test
```

Which flags a change needs: `AGENTS.md`, Required tests.

- The runner prints `PASS`, `FAIL` or `SKIP` per test, then the totals.
- New tests are found by name: `tests/kobo-<name>.lua` gets the matching patch as its first argument; `tests/<name>.py` runs with none. A test can declare its own arguments in a `run-host:` comment line.
- Tests load a patch against small stand-ins for KOReader's modules and assert on behavior.

## 📸 Render

`tests/menu-render/` draws the real KOReader widgets in an ARM virtual machine and writes PNGs. Requirements and options are in [tests/menu-render/README.md](../../../tests/menu-render/README.md).

- Give each run its own output folder with `KOBO_RENDER_OUT`, outside the repo.

## ⚠️ Rules that bite

- **Fail closed.** A patch checks the KOReader code it hooks and leaves stock behavior in place if it changed.
- **Call the native action.** Rows run KOReader's own callback; don't reimplement a setting.
- **Colors come from `KoboTheme`.** No literal colors.
- **Never edit `patches/kobo-menu-plan.lua` by hand.** Change its inputs and regenerate it with `docs/menu-redesign/tools/menuplan.py`, as "Generated plan" in `docs/menu-redesign/README.md` describes.
- **Never ship the fork's `btmanager.lua`.** The release carries a pinned build.
- **Privacy:** `AGENTS.md`, Write to publish, also for code, tests, fixtures and logs.
- **Device work** goes through the `fern-device` skill, not this one.

## ✅ Finish

1. Run the tests above and keep the summary.
2. Review your own diff with the `fern-review` skill, or better, have a fresh agent do it.
3. Commit as `AGENTS.md` (Git and commits) says, with the `git-commit` skill.
4. Say what passed in the host tests, what was rendered, and what still needs a real device.
