---
name: fern-dev
description: Set up and work on the Fern codebase. Use when changing code, running the host tests or the render harness, or finding where something lives.
---

# 🛠️ Fern development

`AGENTS.md` holds the rules, [docs/development.md](../../../docs/development.md) the full reference.

## 🗺️ Where things live

| Task | Start in |
|---|---|
| What a screen looks like today | `docs/design-reference/screens/`, the data of `atlas.html`, before the code ([design reference](../../../docs/agents/design-reference.md)) |
| Panel, sheets, Home, status bar, theme | `patches/*.lua` (numbered files are loaded by KOReader; the others are shared modules) |
| A change to a file KOReader or a plugin ships | `patches/*.patch`, pinned to KOReader v2026.07.1 and the plugin versions in `README.md` *(public)* |
| Read-along player, headphones, Bluetooth | `forks/audiobook.koplugin` |
| Fern tab, launcher, Wi-Fi and Bluetooth launch helpers | `forks/NickelMenu`, `nickelmenu/` |
| Whole-sentence pages | `renderer/` (its patches; the full `forks/crengine` source is in the working repo only) |
| USB transfers, release package | `recovery/kobo-batch-transfer.py`, `release/` |

Each fork keeps its upstream remote, license and credits; in the working repo it is its own Git checkout.

## ⚙️ Set up

1. Get Python 3.9 or later, git, make, a C compiler, curl and unzip.
2. Run `tests/setup-host.sh` once. It puts the pinned LuaJIT 2.1 and stock KOReader v2026.07.1 where `tests/run-host.sh` finds them. For a single test, export the two lines it prints:

   ```sh
   export $(tests/setup-host.sh)   # LUAJIT, KOREADER_STOCK
   ```

## 🧪 Test

```sh
"$LUAJIT" tests/<name>.lua <arguments>   # one Lua test, from the repo root
python3 tests/<name>.py                  # one Python test
tests/run-host.sh --all --fork           # the full run, for integrated work; --render, --verbose
```

- A test says what it needs in comment lines at its top: `run-host:` with its arguments and `covers:` with the Fern files it checks. Without them the run stops. `tests/run-host.sh --help` lists every header line.
- The quick group: every test with `wifi`, `bluetooth` or `sleep` in its file name, and `radio/launcher`.
- When a test fails, check whether it also fails on the unchanged code.
- Keep the runner's summary with the working record, with failures and skips.
- Without an independent review, check your own diff against the `fern-review` skill before the commit.

## 📸 Render

`tests/menu-render/` draws the real KOReader widgets in an ARM virtual machine: see [its README](../../../tests/menu-render/README.md). Give each run its own `KOBO_RENDER_OUT` outside the repo.

## ⚠️ Rules that bite

- **Fail closed.** A patch checks the KOReader code it hooks and leaves stock behavior in place if it changed.
- **Call the native action.** Rows run KOReader's own callback; don't reimplement a setting.
- **Colors come from `KoboTheme`,** never literal ones.
- **Never edit `patches/kobo-menu-plan.lua` by hand.** Change its inputs and run `docs/menu-redesign/tools/menuplan.py` ("Generated plan" in `docs/menu-redesign/README.md`).
- **Comments:** clean them only in the code you are changing, and keep the explanation of an outside constraint.
- **Never ship the fork's `btmanager.lua`.** The release carries a pinned build.
- **Privacy:** `AGENTS.md`, Write to publish, also for code, tests, fixtures and logs.
