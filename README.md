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

---

Fern is a KOReader fork for the Kobo Libra Colour, built for reading and listening with Storyteller. Open a book from your [Storyteller](https://storyteller-platform.gitlab.io) server, put on your headphones, and the audiobook plays while the page follows the narrator, sentence by sentence. Your Storyteller library sits on the Home screen, books download with a tap, and your place stays in sync with your other devices.

Around that, Fern redesigns the reader for e-ink: one quiet panel, short sheets beside what you tapped, a library that looks like a shelf. You can also read EPUBs and PDFs without Storyteller.

> [!NOTE]
> **Works great with Storyteller.** Storyteller is a self-hosted platform that aligns an audiobook with its ebook. Fern is designed around the read-along EPUBs it produces. You bring your own server and your own books.

## 📸 Screenshots

<p align="center">
  <img src="docs/screenshots/home.png" alt="Home with the current book, Hardcover covers, and Reading progress ribbons" width="220">
  <img src="docs/screenshots/home-library.png" alt="Home panel with Continue reading, Rows & columns, and Covers & shelves" width="220">
  <img src="docs/screenshots/reading-highlight.png" alt="Narration highlighting the current sentence" width="220">
  <br>
  <img src="docs/screenshots/player-bar.png" alt="Bottom player on a book page" width="220">
  <img src="docs/screenshots/lock-screen.png" alt="Listening lock screen with playback controls" width="220">
  <img src="docs/screenshots/theme-colors.png" alt="Theme & colors with Sage selected in the palette grid" width="220">
</p>

[See all ten pictures](docs/screenshots.md).

## ✨ Features

**🎧 Read-along with Storyteller**

- Audiobook plays while the page follows the narrator, sentence by sentence
- Double-tap a word with narration to start there. **Return to narration** brings you back after browsing
- In read-along books with Storyteller 3 sentence markers, Fern moves a sentence to the next page if it would split and fits there
- **Audio → Narration highlight → Dim text → Only ahead** keeps text you’ve already heard dark. **All around** is the default
- Your Storyteller library on Home: tap to download, resumable, verified
- Reading position syncs when you open and close a book. **Automatically sync** is also on by default after you sign in
- A bottom player with chapter, speed and volume controls, plus a minified player with an up-chevron button to open the bottom player
- The listening lock screen opens with the frontlight off. Tap the sun to turn it on or off while you listen

**🎧 Headphones**

- Pair or reconnect headphones in the Bluetooth popup. Choose **Rename…** to change their name
- Bluetooth turns on by itself for read-along books and after wake. Fern leaves AirPods alone when it detects playback or a call on another device
- Press Play once. If **Choose a device** opens, narration starts as soon as headphones are ready

**📚 Menus made for e-ink**

- Swipe down from the top edge for one panel. Its rail starts with **Home** on Home or **Book** and **Layout** in a book. Both have **Audio**, **Accounts**, **Settings** and **More**
- Tap the clock in the status bar for the time, date and calendar. New installs default to AM/PM and offer a 24-hour option.
- Short sheets beside a selection, word, link, highlight, note or book
- Common values like font size, margins and speed adjust in place
- Sleep screen covers follow Home’s crop limit by default. You can override it for one book or all books
- The book card shows a small clock, the title, author, cover and your reading progress while the book opens

**🏠 Home**

- **Show current book** in the **Home** panel puts your last book on the first page once, with its full cover and up to two lines each for the title and author. **Hardcover** under **Home → Covers & shelves** adds depth to covers and ledges. Both are on by default. Open **Home → Rows & columns** and choose **Portrait** or **Landscape** to adjust each layout.
- Choose inset Wood or Grayscale shelves independently of the Home background, which offers 72 paper patterns, plain colors and grain.
- The cover grid defaults to 4 × 3 in portrait and 5 × 2 in landscape. **Reading progress** is on by default and shows an ivory ribbon or a finished-book seal.
- Tap the page count in the Home footer to jump to a page. It stays hidden when everything fits on one page.
- The Home background fills the screen behind the status bar and Home footer. Both use matching Round controls, including Orbit for rotation and Tiles for More. Open the panel to see the status bar match the rail.
- The status bar shows the clock, battery, Wi-Fi, Bluetooth and light. If you switched Wi-Fi or Bluetooth off, tap its icon on Home to turn it on. Tap again for controls. You can cancel a Wi-Fi scan while it runs.
- When USB is unplugged during sleep, Fern checks Bluetooth shutdown before the Kobo enters kernel sleep.
- Settings uses distinct icons for neighboring controls on Home and in books, with shared icons for related choices and detected headphones.

**🎨 Theme & colors**

- 12 built-in palettes and three intensities, tuned for the Kaleido color screen. Use **Add a color** to make your own
- Tinted menus and edge scroll bars, palette-matched shelves and highlights
- E-ink contrast boost. Choose **Set Light and Night separately** to give Night mode its own palette

**🔋 Battery**

- Percentage inside the icon, or icon only
- Red below 15%, green with a bolt while charging

**🌿 Fern tab**

- A Fern tab in the Kobo Home bar: tap to open, hold for the NickelMenu list
- Opening Fern starts Bluetooth and tries to join your saved network unless you turned Wi-Fi off. After sleep, Fern gives Bluetooth the first six seconds when both radios need to start.

Tap **Fern** in the panel header to open **About Fern** and see the Fern and KOReader versions and credits.

## 📱 Compatibility

**Compatible with Kobo Libra Colour (firmware 6.0.x; fully on 6.0.279225, see [compatibility](docs/compatibility.md)).**

Other Kobos, plus Kindle, PocketBook, Android and Linux through KOReader, should run much of the interface, with fewer features. See the [device-by-device notes](docs/compatibility.md).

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
- [ ] Have your server address ready. Approve sign-in on a phone or computer where you're signed in to Storyteller; never paste a password or token into the chat.
- [ ] When it finishes: eject safely, unplug, and let the Kobo restart.

### 🔧 Install by hand

1. Check that you have a Kobo Libra Colour on firmware 6.0.x.
2. Back up `.adds/` and `.kobo/Kobo/Kobo eReader.conf` from the Kobo.
3. For a fresh install, follow the [install guide](docs/install.md#-install-by-hand) to set up stock [KOReader v2026.07.1](https://github.com/koreader/koreader/releases/tag/v2026.07.1) and the [Audiobook Read-Along v0.6.20](https://github.com/stradichenko/audiobook.koplugin/releases/tag/v0.6.20) bundle.
4. Download `Fern-0.4.0-libra-colour.zip` and its `.sha256` file from [Releases](../../releases). Check the ZIP before extracting it.
5. Exit Fern (or KOReader on a fresh install). Connect your Kobo by USB and tap **Connect**. Follow the [install guide](docs/install.md#-install-by-hand) to check existing files and copy the package. Check the copied files against `SHA256SUMS` before ejecting.
6. Eject safely, unplug and let the Kobo restart, then tap **Fern** on Kobo Home.
7. For read-along books, connect [Storyteller](docs/storyteller.md).

### 🔄 Update an existing Fern install

Back up first. Follow [Update Fern](docs/install.md#-update-fern) to compare both packages and remove only unchanged, backed-up files that Fern retired. Afterward check that **Automatically sync** is set the way you want it. An off from an older version may not have carried over.

The full guide, with every file Fern installs, verification and first-run settings, is **[docs/install.md](docs/install.md)**.

## 🔙 Rollback

Fern is built to be removed. Follow the [rollback steps](docs/install.md#-rollback) to restore your backup or return to stock KOReader and NickelMenu. Each user patch can also be removed on its own by deleting its file.

## 🔨 Building and tests

No device is needed to work on Fern.

```sh
tests/run-host.sh            # host tests (LuaJIT and Python 3)
tests/run-host.sh --fork     # also the Audiobook Read-Along tests
tests/run-host.sh --render   # render the menus with the real reader widgets (QEMU)
```

Build the install package from a checkout:

```sh
python3 -B release/build-release.py --tree . --version <version> --out dist \
    --koreader-stock "$KOREADER_STOCK" --require-complete ...
```

[docs/development.md](docs/development.md) covers the test requirements, the render harness, building the NickelMenu fork and the renderer, and the release package.

## 📂 Project structure

```text
patches/            user patches: panel, sheets, Home, status bar, fixes
  kobo-menu-icons/  menu glyphs · kobo-popup-icons/ · fern-shelf-icons/ · storyteller-home/
  *.patch           changes to upstream files and plugins
forks/
  audiobook.koplugin/   read-along player, Choose a device dialog (AGPL-3.0)
  NickelMenu/           Fern tab: tap to open, hold for the menu (MIT)
nickelmenu/         Kobo Home entry, Fern tab config, Wi-Fi and Bluetooth helpers
assets/ icons/      Home backgrounds, shelves and Lucide icons
settings/           menu order
renderer/           reproducible CREngine build and patches (GPL-2.0)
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
| Audiobook Read-Along | [stradichenko/audiobook.koplugin](https://github.com/stradichenko/audiobook.koplugin) v0.6.20 | AGPL-3.0 |
| Fern tab | [nicoverbruggen/NickelMenu](https://github.com/nicoverbruggen/NickelMenu) fork-v1.5, a fork of [pgaskin/NickelMenu](https://github.com/pgaskin/NickelMenu) | MIT |
| CREngine | [koreader/crengine](https://github.com/koreader/crengine) | GPL-2.0 |
| Storyteller Sync | [Sirozha1337/storytellersync.koplugin](https://github.com/Sirozha1337/storytellersync.koplugin) 1.2.0 | MIT |
| Icons | [Lucide](https://lucide.dev) · [Material Icons Round](https://github.com/google/material-design-icons) | ISC · Apache-2.0 |

Full credits are in [NOTICE](NOTICE). Changes by release are in [CHANGELOG.md](CHANGELOG.md).

The [design reference](docs/agents/design-reference.md) shows the screens Fern has today. Download the project, keep `atlas-pictures/` beside `atlas.html`, and open `atlas.html` in a browser.

## 🤖 AI disclaimer

Fern was developed with substantial help from AI coding assistants. Fern has host tests and a menu render harness. These checks cannot confirm how every change works on a Kobo. It is still a personal project: **use it at your own risk**, and keep a backup.

Fern is not affiliated with, endorsed by or supported by KOReader, Kobo or Rakuten.

## 🙏 Acknowledgements

- The **KOReader** contributors, for the reader Fern is built on.
- **stradichenko**, for Audiobook Read-Along.
- **Patrick Gaskin** and **Nico Verbruggen**, for NickelMenu and its firmware 6 fork.
- The **Storyteller** project, for making read-along books something you can own.
- **Sirozha1337**, for Storyteller Sync.
- The **Lucide** team, for the icons.

---

<p align="center"><sub><a href="../../issues">Issues</a> · <a href="CONTRIBUTING.md">contributing</a> · <a href="SAFETY.md">safety</a></sub></p>
