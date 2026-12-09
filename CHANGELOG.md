# 📝 Changelog

What changed in Fern, grouped by area. Fern follows [semantic versioning](https://semver.org) for its install package: a new KOReader base or a change that needs a fresh install raises the minor version until 1.0.

Base for every entry below: KOReader v2026.07.1 (kobov5), Audiobook Read-Along v0.6.20, NickelMenu fork-v1.5, Storyteller Sync 1.2.0. Compatible with the Kobo Libra Colour on firmware 6.0.x.

Each release has a section headed with its version and date, for example `## 1.0.0 (2026-12-20): first public release`. The release workflow copies that section into the GitHub release notes, so rename the `Unreleased` heading before tagging.

## Unreleased: first public release

Everything Fern is today. The sections after this one tell how it got here.

### 🎧 Read-along

- Bluetooth audio on the Libra Colour through the system's PulseAudio, with a stereo route check before playback starts.
- The page follows the narrator by the audio stream's own clock, so highlight and sound stay together at any speed.
- Sentence focus: the sentence being read stays in full ink and the rest of the page dims.
- Double-tap a sentence to play from it.
- A corner player that collapses out of the way, with Play/Pause, Back and Skip (15 or 30 seconds).
- **Return to narration** after browsing away from the narrator's page.
- Page buttons keep working while narration plays.
- Headphone next, previous, fast-forward and rewind skip by the player's Back and Skip seconds.
- Bluetooth powers on by itself when a read-along book opens and after the Kobo wakes; headphones reconnect once, not repeatedly.
- An hourglass instead of a dialog while audio starts, and no "Loading audiobook" notice on a simple re-position.
- Chapter titles in the player.
- Whole narrated sentences on a page, through a patched EPUB renderer and a style tweak, with an ARM alignment fix in the renderer.
- A daytime narration refresh trial, off by default.

### 🎧 Headphone picker

- One window to choose, pair, reconnect and retry, with paging for long lists and a Cancel that works mid-attempt.
- A sentence chosen before pairing starts playing as soon as audio is ready.

### 📚 Storyteller

- The server's library on Home, after local books, with covers, Search, Sort and a Cloud toggle.
- Tap to download: two at a time, resumable, verified before the book appears; cancel from the cover.
- Downloaded books keep their Storyteller cover and their link to the server copy.
- Position sync on open and close, with **Keep Kobo**, **Use Storyteller** and **Decide later** when the two differ.
- New Storyteller books open in the current screen orientation.

### 📋 Menus

- The panel: one menu from the status bar on Home and in books, with a category rail (Library, Settings, More; Book, Text, Audio, More).
- Steppers for font size, line spacing, margins and other values, with a sample line of text.
- Every KOReader menu item and reader option has a place; tests fail if one is left out.
- Reader sheets for a selected passage, a word, a link, a saved highlight and a saved note, placed beside the selection.
- Home sheets for a book, a Storyteller book, a multi-selection, folders, Sort and More.
- A shared status bar on Home and in the panel, with popups for Wi-Fi, Bluetooth and the light.
- Press feedback that tints instead of inverting, tuned for e-ink.

### 🏠 Home

- A clean cover grid: no badges, frames or progress marks; similar covers cropped to one size.
- Rows, columns, margins and gutters for portrait and landscape, with vertical paging.
- Shelves (wood and grayscale) and 72 paper backgrounds.
- Battery and light controls on Home; a clock that updates without refreshing the page.

### 🎨 Theme & colors

- 28 palettes in four families, at four intensities chosen for the Kaleido screen.
- Choose where color applies, tint backgrounds and bars, let shelves and new highlights follow the palette, boost contrast, and set a separate night palette.
- A battery indicator with the percentage inside, three number-contrast styles, red below 15% and green while charging.

### 🌿 Kobo Home and launch

- A **Fern** tab in the Kobo Home bar: tap to open, hold for the NickelMenu list (NickelMenu fork, one opt-in option).
- Launch turns on Bluetooth and Wi-Fi, joins the saved network silently and waits briefly for an address.
- Wi-Fi returns quietly after sleep.
- A short launch trace for diagnosing slow starts, with no network names or addresses in it.

### 🔧 Firmware 6 fixes

- Correct battery level and charging state on the Libra Colour (firmware 6 moved the battery interface).
- KOReader starts from NickelMenu and returns to Kobo Home without hanging.
- Wi-Fi can be turned on from inside the reader on this model.
- Hold a page button to jump to the first or last page; a short press never jumps.
- Hidden render indicators and a clearer exit menu label.

### 🧰 Project

- Host test suite with one runner, and a QEMU render harness that draws the menus with real KOReader widgets.
- Reproducible builds for the renderer module and the NickelMenu fork.
- A reversible USB transfer tool with exact rollback.
- A release package builder with pinned inputs, checksums and an install guide, and an install guide written for AI agents.

## 🌱 Before the first release

Fern grew in a few steps on one device. These were never packaged.

1. **Read-along baseline.** Stock KOReader and the audiobook plugin on firmware 6: fixed the battery reading and the hang on exit, got narration playing over Bluetooth, and settled the reading layout.
2. **Whole sentences.** A reproducible ARM build of the EPUB renderer with the page-break hint, checked page by page against the stock renderer for identical text.
3. **Home.** The undecorated cover grid, shelves and backgrounds, Home controls, and grid settings.
4. **Storyteller.** Login, the library on Home, downloads with resume, and position sync on open and close.
5. **Launch and radios.** Wi-Fi and Bluetooth brought up before the reader starts, quiet Wi-Fi after sleep, automatic Bluetooth for read-along books, and reliable headphone reconnection.
6. **Menu redesign.** The panel, the reader and Home sheets, the status bar, press feedback, and full coverage of KOReader's settings.
7. **Fern.** The name, the frond mark, the Home tab, Theme & colors and the battery indicator.
