# 🔨 Development

How to test, build and package Fern. No Kobo is needed for any of it.

**Contents:** [Layout](#-layout) · [Tests](#-tests) · [Render harness](#-render-harness) · [How the patches work](#-how-the-patches-work) · [NickelMenu fork](#-building-the-nickelmenu-fork) · [Renderer](#-building-the-renderer) · [Release package](#-release-package) · [SSH on demand](#-ssh-on-demand) · [Testing on a device](#-testing-on-a-device)

## 📂 Layout

| Path | Contents |
|---|---|
| `patches/*.lua` | KOReader user patches. Files starting with a number are loaded by KOReader; the others are modules they share |
| `patches/*.patch` | Source patches for files that KOReader and its plugins ship |
| `patches/storyteller-home/` | The Storyteller library on Home |
| `forks/` | The Audiobook Read-Along, NickelMenu and CREngine forks ([forks/README.md](../forks/README.md)) |
| `nickelmenu/` | The Kobo Home entry, the Fern tab config and icons, the Wi-Fi and Bluetooth launch helpers |
| `icons/`, `assets/`, `source/` | Icon sets, Home backgrounds, and the scripts that generate the backgrounds |
| `renderer/` | Reproducible build of the CREngine module and its three patches |
| `tests/` | Host tests and the render harness |
| `recovery/kobo-batch-transfer.py` | Reversible USB transfers |
| `release/build-release.py` | Builds the install package |
| `packaging/audiobook-overlay.txt` | The plugin files the package installs over the upstream v0.6.20 bundle |

## 🧪 Tests

```sh
tests/setup-host.sh            # once: fetch and build the pinned LuaJIT and stock KOReader
tests/run-host.sh              # the everyday tests, plus the tools and read-along tests whose files you changed
tests/run-host.sh --all        # every everyday, tools and read-along test, changed or not
tests/run-host.sh --fork       # also every Audiobook Read-Along test
tests/run-host.sh --render     # also the render tests (slow)
tests/run-host.sh --verbose    # full output, not only failures
```

A test says what it needs in comment lines at its top: its arguments (`run-host:`) and the Fern files it checks (`covers:`). There is no list to add a new test to, and a test file without those lines stops the run. `--help` documents every header line, and how `--changed`, `--for` and `--only` choose tests.

`tests/setup-host.sh` builds LuaJIT from its pinned commit and downloads `koreader-kobov5-v2026.07.1.zip`, checks its SHA-256 and unzips it, all into `~/.cache/fern-test` (another folder: pass it as the argument, or set `FERN_TEST_CACHE`). It prints the `LUAJIT` and `KOREADER_STOCK` lines; the runner finds the default cache without them. CI runs the same script, so your run and CI's test against the same inputs.

| Needs | Set | Without it |
|---|---|---|
| The pinned LuaJIT | `LUAJIT`, or `tests/setup-host.sh` | The runner stops |
| Python 3 | `PYTHON` | Nothing runs: the runner is written in Python |
| Stock KOReader v2026.07.1 (kobov5), unzipped | `KOREADER_STOCK`, or `tests/setup-host.sh` | The runner stops |
| A host build of the CREngine Lua module | `KOBO_CRE_MODULE` | Pagination tests are skipped |
| The CREngine checkout, with CMake | `CRENGINE_FORK` (default `forks/crengine`) | The cases that build CREngine are skipped |
| `xxhash.h`, where the compiler doesn't find it by itself | `XXHASH_INCLUDE` | The cases that lay pages out or open books are skipped |
| The render tests' ARM builder | `KOBO_ARM_BUILDER` | Render tests are skipped |
| ffmpeg | on the `PATH` | The tests that need it are skipped by name |

The runner reports skipped tests by name. A run with skips is not a full pass: say which were skipped when you open a pull request.

Most tests load a patch against small stand-ins for KOReader's modules and assert on behavior: what a tap does, what is drawn, what is written to settings. The coverage tests check that every KOReader menu item and reader option has a place in the panel.

## 📸 Render harness

`tests/menu-render/` draws the panel, the sheets and the status bar with the real KOReader widgets inside an ARM virtual machine and saves PNGs. Use it to review a visual change before anyone copies it to a device. Its requirements and options are in [tests/menu-render/README.md](../tests/menu-render/README.md).

A render shows layout and color. It does not show e-ink ghosting, refresh speed or touch behavior. Never report a render as a device test.

## 🧩 How the patches work

KOReader runs every `.adds/koreader/patches/<number>-<name>.lua` at startup. Fern's features are such patches, which is why each can be removed by deleting one file.

Conventions that keep them safe:

- **Fail closed.** A patch checks that the KOReader code it hooks still looks as expected. If not, it leaves stock behavior in place and logs why. It must never leave the user without a working menu.
- **Call the native action.** A panel row or a sheet row runs KOReader's own callback for that item. Fern rearranges the interface; it does not reimplement settings.
- **No setting left behind.** `patches/kobo-menu-plan.lua` maps every KOReader menu id to a place in the panel. It is generated; the coverage tests fail when an id has no place.
- **Shared modules.** `KoboMenuPanel.lua`, `KoboActionSheet.lua`, `KoboPopup.lua`, `KoboTheme.lua` (loaded through `KoboThemeLoad.lua`, which falls back to the default look), `KoboPressFeedback.lua` and `KoboBatteryIcon.lua` are loaded by the numbered patches. They are not patches themselves.
- **Colors come from the theme.** Nothing draws a literal color; ask `KoboTheme`.
- **Pinned to a release.** Source patches (`*.patch`) apply to KOReader v2026.07.1 and to Audiobook Read-Along v0.6.20, exactly. Moving to a new release means re-checking each one.

## 🏠 Building the NickelMenu fork

`forks/NickelMenu` builds in the upstream fork's pinned container:

```sh
cd forks/NickelMenu
sh tools/build.sh --qt 6 --version fork-v1.5-fern.<n>
```

The result is `Kobo.tgz`, whose only member is `imageformats/libnm.so`. To check your toolchain, build the unmodified `fork-v1.5` tag the same way first: it should reproduce the library in the official release package byte for byte. `Kobo.tgz` itself is not reproducible, because it records the build time; compare the library inside it.

The change is one opt-in option, documented in `forks/NickelMenu/res/doc`. Without `experimental:menu_main_15505_tap_item` the build behaves like stock.

## 📖 Building the renderer

[renderer/build/README.md](../renderer/build/README.md) rebuilds `libkoreader-cre.so` from pinned sources and checks its hash.

## 📦 Release package

`release/build-release.py` assembles `Fern-<version>-libra-colour.zip`, laid out exactly as the files sit on the Kobo, with `INSTALL.txt` and `SHA256SUMS`.

Set `VERSION` to the release number without the leading `v`.

```sh
python3 -B release/build-release.py --tree . --version "${VERSION:?Set VERSION first}" --out dist \
    --koreader-stock      /path/to/koreader \
    --storytellersync-src /path/to/storytellersync.koplugin \
    --nickelmenu-package  /path/to/Kobo.tgz \
    --cre-module          /path/to/libkoreader-cre.so \
    --require-complete
```

| Component | Input | What the builder does |
|---|---|---|
| `fern` | the tree | Copies the user patches, modules, icons, backgrounds and menu order |
| `launcher` | the tree | Copies the NickelMenu entry, tab config, icons and helpers, and checks that the tab's `tap_item` names the entry |
| `audiobook` | the tree | Copies the files listed in `packaging/audiobook-overlay.txt`, and builds the pinned `btmanager.lua` |
| `core` | `--koreader-stock`: the unzipped official v2026.07.1 kobov5 release | Verifies every stock file it patches by hash, applies the core patches in order, ships the results |
| `storytellersync` | `--storytellersync-src`: [Storyteller Sync](https://github.com/Sirozha1337/storytellersync.koplugin) at commit `ef852ec05e04b62569a83805ba7f54a7a9246d90` | Verifies the source by hash, applies Fern's patches, ships the plugin |
| `nickelmenu` | `--nickelmenu-package`: `Kobo.tgz` from the fork build | Verifies it and ships it as `.kobo/Kobo.tgz` |
| `renderer` | `--cre-module`: `libkoreader-cre.so` from the renderer build | Verifies its hash, ships it with its loader and narration cue layout patch |

Rules the builder enforces:

- A component whose input is missing is skipped and the ZIP is named `-incomplete`. `--require-complete` turns that into an error. **Only complete builds are releases.**
- The fork's own `btmanager.lua` never ships. The package gets the fork file at a recorded earlier commit plus six patches, and only if the result has the recorded SHA-256.
- Nothing outside `.adds/` and `.kobo/Kobo.tgz` is packaged. Settings files, logs, traces, keys, books and tests are refused by name.
- Every name must be safe on the Kobo's FAT filesystem.
- The ZIP is deterministic: the same inputs give the same bytes.

To release:

1. Give the version its section in [CHANGELOG.md](../CHANGELOG.md), headed `## <version> (<date>)`.
2. Push the tag `v<version>`. The release workflow (`.github/workflows/release.yml`) runs the tests, builds with `--require-complete`, writes `SHA256SUMS`, attests the ZIP's build provenance and creates a **draft** release with that section as its notes and the ZIP, its `.sha256` file and `SHA256SUMS` attached.
3. Install the ZIP from the draft on a device by following [install.md](install.md) exactly as written. Publish the draft only after that.

The workflow takes `Kobo.tgz` and `libkoreader-cre.so` from the repository's `build-inputs-v2026.07.1-4` release, a release that holds build inputs only. A maintainer creates it for each set of pinned inputs, before tagging the first release that uses them, from builds whose hashes match the ones `build-release.py` pins: `RENDERER_SHA256` for the module, and `NICKELMENU_LIB_SHA256` for the `imageformats/libnm.so` inside `Kobo.tgz` (`tar -xOzf Kobo.tgz ./imageformats/libnm.so | shasum -a 256`). It is a pre-release, so it is never shown as the latest release:

```sh
gh release create build-inputs-v2026.07.1-4 --prerelease \
    --title "Build inputs for KOReader v2026.07.1" \
    --notes "Inputs for release.yml. Not an install package." \
    Kobo.tgz libkoreader-cre.so
```

Releases on the public repository are immutable, so published assets can't be replaced. A rebuilt input with a new hash needs the matching pin changed in `build-release.py` in its own reviewed pull request, a new inputs release (for example `build-inputs-v2026.07.1-5`), and `BUILD_INPUTS_TAG` in `release.yml` pointed at it. A different KOReader version gets a new `build-inputs-<version>` release the same way.

## 🔑 SSH on demand

For development, `ssh/` and `patches/2-local-ssh.lua` add a menu entry that starts a key-only SSH server on port 2222 and stops it again. It is not in the release package, and Fern does not need it.

You supply the pieces that must not come from a stranger: a Dropbear binary you built or trust (the tested one is Dropbear 2026.94), and your own public key in `authorized_keys`. The server refuses passwords, generates its host key on the Kobo, and runs only while you switch it on. The files live in `.adds/local-ssh/` and the control script documents their layout. Check the host key fingerprint the first time you connect.

## 📱 Testing on a device

- Use `recovery/kobo-batch-transfer.py` to copy a set of files. It records what it replaces and can restore it exactly. `--help` explains its manifest.
- Copy only with Fern closed and the Kobo in USB mode, and eject before unplugging.
- Test on the Kobo Libra Colour with firmware 6.0.279225, or say clearly which device you used.
- `.adds/kobo-launch/wifi-launch.trace` shows the timing of the last launch. `.adds/koreader/crash.log` is KOReader's log. Both can contain your network's state; read them before sharing, and never post serial numbers, network names or addresses.
