# 📝 Changelog

What changed in Fern, grouped by area. Fern follows [semantic versioning](https://semver.org) for its install package: a new KOReader base or a change that needs a fresh install raises the major version; new features raise the minor version; fixes raise the patch version.

Base for every entry below: KOReader v2026.07.1 (kobov5), Audiobook Read-Along v0.6.20, NickelMenu fork-v1.5, Storyteller Sync 1.2.0. Compatible with the Kobo Libra Colour on firmware 6.0.x.

Each release has a section headed with its version and date. How to release: [docs/development.md → Release package](docs/development.md#-release-package).

## 0.2.0 (2026-12-12)

### 🎧 Read-along

- The bottom player puts chapters, playback speed and the Kobo's volume within reach. Tap the title to open the chapter list, or minify the player and tap its up chevron to expand it again.
- **Player opens as** lets you choose the bottom player, the minified player or the last view you used. **Keep player space** reserves room for the minified player if you want it.
- Change speed and volume during playback. Choose separate actions for pressing and holding the page buttons, including sentence skips, volume and play/pause. Narration keeps playing when you rotate the Kobo.
- Choose what your headphones' back and forward buttons do in **Headphone buttons**: skip by sentence, or by 15 or 30 seconds. With sentences, back restarts the current sentence, or goes to the previous one in the first three seconds.
- While listening, press the power button briefly or close the sleep cover to lock the screen and turn off the frontlight. Tap the sun to turn it back on at your last brightness and warmth. The cover uses the same corner rounding as on Home. The player stays available. Tap **Lock** to guard against stray taps. Press and hold **Hold to unlock** to use the controls again. The Kobo can go to sleep after playback has been paused for a while.
- Volume changes take effect without a pause. The player shows the new volume after you use the buttons on your headphones.
- The narration highlight no longer refreshes through an open menu or dialog as it moves on the same page.

### 📖 Reading and menus

- The book card shows the title, author, cover and your reading progress while the book opens. Other long waits in the reader use a slim bar at the top edge.
- Updated reading, folder and dialog screens bring common actions closer to where you tapped. Undo can recover a deleted highlight, note or bookmark.
- Tap **Fern** in the panel header or open **About Fern** in Settings to see the Fern version, the KOReader base and project credits.

### 🎧 Bluetooth

- Bluetooth settings open inside the Fern panel. Pair new headphones there, or open a paired device's **⋯** menu to rename it in Fern. You can restore its original name from the same menu.
- Pairing errors now show in the panel. Playback pauses when your headphones or speaker disconnect, and their media buttons work again after reconnecting.

### 📚 Storyteller

- If a download times out before any data arrives, Fern tries once more before showing an error.
- **Sync on open and close** and **Automatically sync** are both on by default once you sign in. Fern checks the reading position on open first, then syncs when the Kobo wakes or Wi-Fi connects and saves your place every few page turns. It waits while you choose between positions.
- Home refreshes the catalog when Wi-Fi connects and when the Kobo wakes to Home. The Sync badge appears when a problem persists or needs your attention.
- If you had turned **Automatically sync** off before updating, turn it off once more in 0.2 to keep that choice.

### 🎨 Home and themes

- Turn on reading progress to see how far you've read on your Home covers. A small progress ring shows active downloads.
- Scroll bars sit against the edge of Fern's popups, sheets and lists and follow the active theme. You can undo **Restore the default look** in **Theme & colors**.

### 🔧 Fixes

- Fixed issues with dictionary lookups, closing footnotes, menu search and pairing scans.
- Improved Wi-Fi recovery after sleep and made USB connection prompts easier to reach.
- Fern opens in the orientation you were using on Kobo Home.

## 0.1.0 (2026-12-09): first public release

Everything Fern is today. The sections after this one tell how it got here.

### 🎧 Read-along

- Bluetooth audio on the Libra Colour through the system's PulseAudio, with a stereo route check before playback starts.
- The page follows the narrator by the audio stream's own clock, so highlight and sound stay together at any speed.
- Sentence focus: the sentence being read stays in full ink and the rest of the page dims. **Surrounding text** in the panel's Audio tab sets how visible the rest of the page stays: 40% by default, 100% for normal text. A level you set before keeps its look.
- Double-tap a sentence to play from it.
- A corner player that collapses out of the way, with Play/Pause, Back and Skip (15 or 30 seconds).
- A speed button on the narration player and the corner player. Tap it for your next quick speed; hold it for a speed dial from 0.5× to 3×, with your own list of two to eight quick speeds and, when the book's length is known, the time left at that speed. The speed applies a moment after your last tap, the highlight and page turns stay with the narrator, and one speed carries across books. The same dial is in the panel's Audio tab, where the corner button can also be hidden. Text-to-speech keeps its own speed control.
- **Return to narration** after browsing away from the narrator's page.
- While narration plays or is paused, the page buttons control the audio: top for volume up, bottom for volume down; hold the top one to play or pause and the bottom one for your next quick speed. **Page buttons control audio** in the panel's Audio tab turns this off, and the buttons then turn pages as before. Without narration they always turn pages.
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
- Locking the Kobo in a linked book also saves the position, silently, behind the sleep screen. With Wi-Fi on, any change is saved before Wi-Fi turns off. With Wi-Fi off, a new chapter or a move of three pages or more turns Wi-Fi on quietly for up to about 15 seconds, then off again; your Wi-Fi setting doesn't change. If Storyteller changed meanwhile, nothing is written and the next open offers both positions.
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

- 28 palettes in four families, at three intensities chosen for the Kaleido screen.
- Choose where color applies, tint backgrounds and bars, let shelves and new highlights follow the palette, boost contrast, and set a separate night palette.
- A battery indicator with the percentage inside, three number-contrast styles, red below 15% and green while charging, updated within seconds of plugging in or unplugging.

### 🌿 Kobo Home and launch

- A **Fern** tab in the Kobo Home bar: tap to open, hold for the NickelMenu list (NickelMenu fork, one opt-in option).
- Launch turns on Bluetooth and Wi-Fi, joins the saved network silently and waits briefly for an address. If you turned Wi-Fi off in Fern, it stays off.
- Wi-Fi returns quietly after sleep.
- Wi-Fi is never powered off mid-connection, which could leave the radio stuck until a restart; if it gets stuck anyway, Fern says so and asks for a restart instead of retrying silently.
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
