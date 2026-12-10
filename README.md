<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/brand/fern-hero-dark.svg">
    <img src="docs/brand/fern-hero-light.svg" alt="Fern logo: a single fern frond" width="128" height="128">
  </picture>
</p>

<h1 align="center">Fern</h1>

<p align="center">
  <b>A calm e-reader for the Kobo Libra Colour, built for read-along books from Storyteller.</b>
</p>

<p align="center">
  <a href="LICENSE"><img alt="License: AGPL-3.0" src="https://img.shields.io/badge/license-AGPL--3.0-3c6252"></a>
  <img alt="Device: Kobo Libra Colour" src="https://img.shields.io/badge/device-Kobo%20Libra%20Colour-3c6252">
  <img alt="Firmware: 6.0.x" src="https://img.shields.io/badge/firmware-6.0.x-3c6252">
  <a href="https://storyteller-platform.gitlab.io"><img alt="Works great with Storyteller" src="https://img.shields.io/badge/works%20great%20with-Storyteller-7a5532"></a>
</p>

<p align="center">
  <sub><b>Compatible with:</b> Kobo Libra Colour · firmware 6.0.x</sub>
</p>

> [!WARNING]
> **First release.** Fern 1.0 is the first public release. Back up your Kobo before you install it.

---

Fern turns a Kobo Libra Colour into a read-along reader. Open a book from your [Storyteller](https://storyteller-platform.gitlab.io) server, put on your headphones, and the audiobook plays while the page follows the narrator, sentence by sentence. Your Storyteller library sits on the Home screen, books download with a tap, and your place stays in sync with your other devices.

Around that, Fern redesigns the reader for e-ink: one quiet panel, short sheets beside what you tapped, a library that looks like a shelf. It is not Storyteller-only: every EPUB and PDF still opens.

> [!NOTE]
> **Works great with Storyteller.** Storyteller is a self-hosted platform that aligns an audiobook with its ebook. Fern is designed around the read-along EPUBs it produces. You bring your own server and your own books.

## ✨ Features

**🎧 Read-along with Storyteller**
- Audiobook plays while the page follows the narrator, sentence by sentence
- Double-tap any sentence to start there; **Return to narration** brings you back after browsing
- Narrated sentences never split across a page break
- Your Storyteller library on Home: tap to download, resumable, verified
- Reading position syncs on open and close, and asks when devices disagree
- Headphone buttons skip back and forward; a small corner player stays out of the way

**🎧 Headphones**
- One picker to choose, pair and reconnect; plays as soon as audio is ready
- Bluetooth turns on by itself for read-along books and after wake

**📚 Menus made for e-ink**
- One panel from the status bar, with a rail for Library, Settings, Book, Text, Audio and More
- Short sheets beside a selection, word, link, highlight, note or book
- Common values like font size, margins and speed adjust in place

**🏠 Home**
- Clean cover grid on wooden or grayscale shelves, or 72 paper patterns
- Rows, columns and spacing per orientation
- Status bar with clock, battery, Wi-Fi, Bluetooth and light, each one tap away

**🎨 Theme & colors**
- 28 palettes in three intensities, tuned for the Kaleido color screen
- Tinted menus and bars, palette-matched shelves and highlights
- E-ink contrast boost and a separate night palette

**🔋 Battery**
- Percentage inside the icon, or icon only
- Red below 15%, green with a bolt while charging

**🌿 Fern Home button**
- A Fern tab in the Kobo Home bar: tap to open, hold for the NickelMenu list
- Opening Fern turns on Wi-Fi and Bluetooth and joins your network, so everything is ready on the first page

## 📱 Compatibility

**Compatible with Kobo Libra Colour (firmware 6.0.x; fully on 6.0.279225, see [compatibility](docs/compatibility.md)).**

Other Kobos, plus Kindle, PocketBook, Android and Linux through KOReader, should run much of the interface, with fewer features. Device by device: [docs/compatibility.md](docs/compatibility.md).

## 📦 Install

> [!IMPORTANT]
> Fern is compatible with the **Kobo Libra Colour** on **firmware 6.0.x**. Other devices may work with fewer features. An install changes system files on your Kobo. Read [SAFETY.md](SAFETY.md) and back up first.

### 🤖 Install with your AI agent

If you use Claude Code, Codex or a similar coding agent, it can do the install for you. Paste this:

```text
Install Fern on my Kobo Libra Colour by following
https://github.com/lucasperretta/fern/blob/main/docs/agent-install.md
Back up first, verify every file, and stop if anything doesn't match.
Then help me connect it to my Storyteller server.
```

Before you start:

- [ ] Kobo charged above 50%, connected by USB, and **Connect** tapped on its screen.
- [ ] The Kobo shows up as a drive (macOS `/Volumes/KOBOeReader`, a drive letter on Windows, a mount on Linux).
- [ ] The agent has file access to that drive and a folder for the backup.
- [ ] Your Storyteller server address and login at hand. You approve the login on a phone or computer where you're signed in to Storyteller; never paste a password or token into the chat.
- [ ] When it finishes: eject safely, unplug, and let the Kobo restart.

### 🔧 Install by hand

1. Check that you have a Kobo Libra Colour on firmware 6.0.x.
2. Back up `.adds/` and `.kobo/Kobo/Kobo eReader.conf` from the Kobo.
3. Install stock [KOReader v2026.07.1](https://github.com/koreader/koreader/releases/tag/v2026.07.1) and the [Audiobook Read-Along v0.6.20](https://github.com/stradichenko/audiobook.koplugin/releases/tag/v0.6.20) bundle.
4. Download `Fern-<version>-libra-colour.zip` from [Releases](https://github.com/lucasperretta/fern/releases), merge its `.adds` and `.kobo` folders into the Kobo's (never replace them; see [install by hand](docs/install.md#-install-by-hand)), and check them against `SHA256SUMS`.
5. Eject, let the Kobo restart, and tap **Fern**.
6. Connect [Storyteller](docs/storyteller.md).

The full guide, with every file Fern installs, verification and first-run settings, is **[docs/install.md](docs/install.md)**.

## 🔙 Rollback

Fern is built to be removed. Restore your `.adds/` backup, or reinstall the stock KOReader ZIP over `.adds/koreader`, and install the stock NickelMenu package to drop the Fern tab. Each user patch can also be removed on its own by deleting its file. Step by step: [docs/install.md](docs/install.md#-rollback).

## 🔨 Building and tests

No device is needed to work on Fern.

```sh
tests/run-host.sh            # host tests (LuaJIT and Python 3)
tests/run-host.sh --fork     # also the audiobook plugin's tests
tests/run-host.sh --render   # render the menus with the real reader widgets (QEMU)
```

Build the install package from a checkout:

```sh
python3 -B release/build-release.py --tree . --version <version> --out dist \
    --koreader-stock /path/to/koreader-v2026.07.1 --require-complete ...
```

[docs/development.md](docs/development.md) covers the test requirements, the render harness, building the NickelMenu fork and the renderer, and the release package.

## 📂 Project structure

```text
patches/            user patches: panel, sheets, Home, status bar, fixes
  kobo-menu-icons/  menu glyphs · kobo-popup-icons/ · storyteller-home/
  *.patch           changes to upstream files and plugins
forks/
  audiobook.koplugin/   read-along player, headphone picker (AGPL-3.0)
  NickelMenu/           Fern Home tab: tap to open, hold for the menu (MIT)
nickelmenu/         Kobo Home entry, Fern tab config, Wi-Fi and Bluetooth helpers
assets/ icons/      Home backgrounds, shelves, Lucide and Material icons
styles/ settings/   style tweak and menu order
renderer/           reproducible build of the EPUB renderer, plus the two CREngine patches (GPL-2.0)
tests/              host tests and the menu render harness
recovery/           reversible USB transfer tool with exact rollback
release/            release package builder
docs/               install, Storyteller setup, user guide, development
```

## 📜 Credits and license

Fern is a fork of [KOReader](https://github.com/koreader/koreader), licensed under the [GNU AGPL-3.0](LICENSE).

| Part | Upstream | License |
|---|---|---|
| Reader | [koreader/koreader](https://github.com/koreader/koreader) v2026.07.1 | AGPL-3.0 |
| Read-along plugin | [stradichenko/audiobook.koplugin](https://github.com/stradichenko/audiobook.koplugin) v0.6.20 | AGPL-3.0 |
| Kobo Home tab | [nicoverbruggen/NickelMenu](https://github.com/nicoverbruggen/NickelMenu) fork-v1.5, a fork of [pgaskin/NickelMenu](https://github.com/pgaskin/NickelMenu) | MIT |
| EPUB renderer | [koreader/crengine](https://github.com/koreader/crengine) | GPL-2.0 |
| Position sync | [Sirozha1337/storytellersync.koplugin](https://github.com/Sirozha1337/storytellersync.koplugin) 1.2.0 | MIT |
| Icons | [Lucide](https://lucide.dev) · [Material Symbols](https://github.com/google/material-design-icons) | ISC · Apache-2.0 |

Full credits are in [NOTICE](NOTICE). Changes by release are in [CHANGELOG.md](CHANGELOG.md).

## 🤖 AI disclaimer

Fern was developed with substantial help from AI coding assistants. Every change was reviewed, tested in an emulator and a render harness, and used on the author's own Kobo Libra Colour. It is still a personal project: **use it at your own risk**, and keep a backup.

Fern is not affiliated with, endorsed by or supported by KOReader, Kobo or Rakuten.

## 🙏 Acknowledgements

- The **KOReader** contributors, for the reader Fern is built on.
- **stradichenko**, for Audiobook Read-Along.
- **Patrick Gaskin** and **Nico Verbruggen**, for NickelMenu and its firmware 6 fork.
- The **Storyteller** project, for making read-along books something you can own.
- **Sirozha1337**, for Storyteller Sync.
- The **Lucide** and **Material Symbols** teams, for the icons.

---

<p align="center"><sub>Questions and ideas: <a href="https://github.com/lucasperretta/fern/issues">issues</a> · <a href="CONTRIBUTING.md">contributing</a> · <a href="SAFETY.md">safety</a></sub></p>
