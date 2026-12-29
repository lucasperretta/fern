# 📦 Installing Fern

This guide installs Fern on a Kobo Libra Colour over USB, checks the result, and shows how to undo it. Allow about 20 minutes.

> [!IMPORTANT]
> **Compatible hardware.** Fern is compatible with the **Kobo Libra Colour** (model ID ending in `390`) with firmware **6.0.279225**, KOReader **v2026.07.1** and Audiobook Read-Along **v0.6.20**. On other 6.0 builds the launch fix, the clean return to Kobo Home, and the Wi-Fi and Bluetooth launch helpers switch themselves off, so Exit can hang as in stock KOReader. Other Kobo models and other firmware versions are not confirmed; see [compatibility](compatibility.md). Other parts may simply not work elsewhere. Read [SAFETY.md](../SAFETY.md) first.

**Contents:** [With an AI agent](#-install-with-your-ai-agent) · [What you need](#-what-you-need) · [Steps](#-install-by-hand) · [Update](#-update-fern) · [First run](#-first-run) · [What gets installed](#-what-gets-installed) · [Verify](#-verify) · [Rollback](#-rollback) · [Optional extras](#-optional-extras) · [Troubleshooting](#-troubleshooting)

## 🤖 Install with your AI agent

A coding agent with file access (Claude Code, Codex or similar) can run this whole guide for you. Paste this prompt:

```text
Install Fern on my Kobo Libra Colour by following
https://github.com/lucasperretta/fern/blob/main/docs/agent-install.md
Back up first, verify every file, and stop if anything doesn't match.
Then help me connect it to Storyteller.
```

Get these ready first:

- [ ] The Kobo is charged above 50%.
- [ ] It is connected by USB and you tapped **Connect** on its screen.
- [ ] It shows up as a drive: `/Volumes/KOBOeReader` on macOS, a drive letter such as `E:` on Windows, `/media/<you>/KOBOeReader` or `/run/media/<you>/KOBOeReader` on Linux.
- [ ] The agent may read and write that drive and a folder on your computer for the backup.
- [ ] You have your Storyteller address and sign-in details at hand. You approve the sign-in in your own browser. Never paste a password or token into the chat.
- [ ] When the agent says it is done: eject the drive safely, unplug, and let the Kobo restart.

The agent follows [agent-install.md](agent-install.md), which is this guide written as a checklist with stop conditions.

## 🧰 What you need

| | |
|---|---|
| **Device** | Kobo Libra Colour, firmware 6.0.279225 (for other 6.0 builds, see the note above). Check under **Device information** in the Kobo's settings. |
| **Computer** | macOS, Linux or Windows with a USB cable that carries data. |
| **Space** | At least 500 MB free for a fresh install. Allow room for extracted files and filesystem overhead, plus a backup on your computer. |
| **Wi-Fi** | The Kobo has already joined your Wi-Fi network once, from Kobo's own settings. Fern reconnects to saved networks; it does not ask for a password at launch. |
| **Headphones** | Bluetooth headphones for read-along. Pair them later from Fern. |
| **Storyteller** | Optional but recommended. Use Storyteller 2.11.4 or newer, reachable from the Kobo over HTTPS. |

Downloads:

1. **Fern**: `Fern-<version>-libra-colour.zip` and its `.sha256` file from [Releases](https://github.com/lucasperretta/fern/releases).
2. **KOReader v2026.07.1**: `koreader-kobov5-v2026.07.1.zip` from the [KOReader release](https://github.com/koreader/koreader/releases/tag/v2026.07.1). SHA-256 `b20ec657a4abe745994590b7b1233c692909b8f4b4160643a4bd453622aba1e6`. Use this exact version. Fern replaces fifteen of its files with copies patched from this release, so another version can break.
3. **Audiobook Read-Along v0.6.20**: the release bundle from the [plugin's release page](https://github.com/stradichenko/audiobook.koplugin/releases/tag/v0.6.20). It carries the audio programs for the Kobo, which the Fern package does not include.

Check the Fern download before you use it. Substitute the release number for `<version>` throughout. Unzip each verified download in its own folder. Check the plugin files listed in step 1 before using the bundle.

```sh
shasum -a 256 -c Fern-<version>-libra-colour.zip.sha256      # macOS, Linux
```

```powershell
Get-FileHash Fern-<version>-libra-colour.zip -Algorithm SHA256   # Windows: compare with the .sha256 file
```

## 🔧 Install by hand

The Kobo's `.adds` and `.kobo` folders are hidden. Show hidden files first: **Cmd+Shift+.** in Finder, **View → Hidden items** in Windows Explorer, **Ctrl+H** on Linux.

> [!WARNING]
> **Merge, never replace.** When you copy a folder onto one that already exists, macOS Finder offers **Replace**, which deletes what was there. Use the commands below, or copy the files inside each folder rather than the folder itself. Replacing `.kobo` erases your Kobo library database.

```sh
KOBO=/Volumes/KOBOeReader          # Linux: /media/$USER/KOBOeReader   Windows: use Explorer and the drive letter
FERN=~/Downloads/Fern-<version>-libra-colour
```

### 1. Check the device

Exit Fern or KOReader, connect the Kobo, tap **Connect**, and read `.kobo/version`. It is one line with six fields separated by commas:

```sh
cut -d, -f3,6 "$KOBO/.kobo/version"
# 6.0.279225,00000000-0000-0000-0000-000000000390
```

Stop unless field 3 starts with `6.0.` and field 6 ends in `390`. Keep the file private. Field 1 is your serial number.

**Stop and ask** if `.kobo/Kobo.tgz` or `.adds/nm/uninstall` exists. Leave them alone. The latter removes NickelMenu at startup. If `.adds/koreader/` exists, its `git-rev` must read `v2026.07.1`. Check any existing `plugins/audiobook.koplugin/` under it. Look for version `0.6.20` in `_meta.lua`, plus `main.lua`, `audioout/audioout.bin`, `bin/ffmpeg.bin` and `bin/ffmpeg-legacy.bin`. Stop on a different version or a missing or empty file.

### 2. Back up

Create a new folder on your computer accessible only to you. Stop if creation, permissions or any check fails. On Windows, copy `.adds` if present and `.kobo/Kobo/Kobo eReader.conf` there, including hidden files.

```sh
BACKUP=~/kobo-backup-$(date +%Y%m%d-%H%M%S)
( set -eu
  umask 077 && mkdir "$BACKUP" || exit 1
  if [ -d "$KOBO/.adds" ]; then cp -R "$KOBO/.adds" "$BACKUP/"; fi
  cp "$KOBO/.kobo/Kobo/Kobo eReader.conf" "$BACKUP/"
)
```

Verify the file count, relative names and SHA-256 hashes. Keep the backup and package lists. Record each destination before writing or removing it, including partial copies. Before copying, check `ExcludeSyncFolders` (step 3) and compare existing files with the original downloads or previous Fern. Stop on a conflicting setting. Check both `.adds/nm/koreader` and `.adds/nm/options-ui`. Verify backups and approve each custom file or changed entry before replacing it.

NickelMenu can rewrite `.adds/nm/doc` and `.adds/.nm.initialized` on restart. Record both and verify any existing copies in the backup. Move personal lines from `doc` to a new menu file in `.adds/nm/`. Keep backups outside that folder.

### 🔄 Update Fern

**First install?** Skip to step 3. Otherwise read `.adds/koreader/patches/fern-version.txt`. Compare paths in `SHA256SUMS` **inside** the old and new verified ZIPs. From 0.3.1 to 0.4.0, these files under `.adds/koreader/` retire:

- `patches/2-fern-library-undo.lua`. Old numbered patches still load.
- `styletweaks/Keep_narrated_sentences_on_one_page.css`.
- In `icons/lucide-fine/`, the eight SVG files `arrow-left-right.svg`, `bluetooth-pending.svg`, `bluetooth-ready.svg`, `circle-arrow-down.svg`, `fern-return.svg`, `logout.svg`, `theme.svg` and `wifi-pending.svg`.

Check each remaining retired file against the **old** hash and backup with `shasum -a 256 "path"` or PowerShell’s `Get-FileHash -LiteralPath "path"`. Stop if records are missing. Leave changed files alone and ask the owner. After checking all, record and remove only unchanged, backed-up copies under `.adds/`.

### 3. Check KOReader and hidden folders

If KOReader is missing, create `.adds/` if needed and copy only the extracted `koreader` folder into it. Leave `koreader.png` out. On macOS or Linux, adjust the source path if needed:

```sh
mkdir -p "$KOBO/.adds" && cp -R ~/Downloads/koreader "$KOBO/.adds/"
```

**On every install and update**, check `.kobo/Kobo/Kobo eReader.conf` so the Kobo skips hidden folders. Add the section or line only if missing. Keep the original line endings. If the setting differs, stop before copying and resolve it without losing existing exclusions.

```ini
[FeatureSettings]
ExcludeSyncFolders=(\\.(?!kobo|adobe).+|([^.][^/]*/)+\\..+)
```

### 4. Install the Audiobook Read-Along bundle

Keep the bundle checked in step 1. If absent, copy the extracted `audiobook.koplugin` folder into `.adds/koreader/plugins/`. Check any folders you copied in steps 3–4 against their sources before adding Fern.

### 5. Copy Fern

On Windows use [Verify](#-verify). On macOS or Linux run the whole block. It checks `.adds` before copying `Kobo.tgz` last.

```sh
( set -eu
  cd "$KOBO"
  test ! -e .kobo/Kobo.tgz && test ! -e .adds/nm/uninstall || exit 1
  if [ "$(uname)" = Darwin ]; then ditto --norsrc --noextattr --noqtn "$FERN/.adds" .adds
  else cp -r "$FERN/.adds/." .adds/; fi
  grep '  \.adds/' "$FERN/SHA256SUMS" | shasum -a 256 -c
  test ! -e .kobo/Kobo.tgz && test ! -e .adds/nm/uninstall || exit 1
  if [ "$(uname)" = Darwin ]; then cp -Xn "$FERN/.kobo/Kobo.tgz" .kobo/
  else cp -n "$FERN/.kobo/Kobo.tgz" .kobo/; fi
  grep '  \.kobo/Kobo.tgz$' "$FERN/SHA256SUMS" | shasum -a 256 -c
)
```

### 6. Check the copy

Require only `OK` results, ending with `.kobo/Kobo.tgz`. On any error, stay connected. Undo only your failed archive write, if any, then see [Rollback](#-rollback).

### 7. Eject and restart

Eject the drive safely, then unplug. The Kobo notices `Kobo.tgz`, shows an update screen for a moment, and restarts on its own. If it does not restart within a minute, turn it off and on again.

### 8. Open Fern

The Kobo Home bar now has a **Fern** tab with a frond icon. Tap it. Bluetooth and Wi-Fi turn on, the Kobo joins your saved network, and Fern opens after a few seconds. Hold the tab instead to get the NickelMenu list.

On Home, tap the page count in the footer to jump to another page. The count appears only when there is more than one page.

## 🌱 First run

Do these once, inside Fern. Swipe down from the top edge to open the panel.

1. **Covers on Home.** Fern shows the cover grid automatically, even if you used a different view before. On the **Home** panel, **Show current book** is on by default. **Hardcover** is also on by default, under **Covers & shelves**. The last book opened appears once on page one with its full cover and up to two lines each for the title and author. Hardcover adds depth to covers and ledges. Portrait defaults to 4 × 3 and landscape to 5 × 2. Set both dimensions under **Home → Rows & columns**. **Reading progress** on the Home panel starts on. Under **Covers & shelves**, **Home background** and **Shelf style** start at Wood. Choose inset Wood or Grayscale shelves, or turn them off with **Show shelves**.
2. **Quiet Wi-Fi.** In **Settings → Connections → Wi-Fi**, set *Action when Wi-Fi is off* to **turn on**, *Action when done with Wi-Fi* to **leave on**, and enable **Automatically restore Wi-Fi connection after resume**. Fern then tries to reconnect after sleep, even if the previous attempt failed. When both radios need to start, Bluetooth gets the first six seconds. If a wake scan finishes with no networks, Fern can hold idle Bluetooth off for one Wi-Fi retry. This requires no connected device and no headphone or audio work. Fern restores Bluetooth afterward. If you switched either one off, tap its icon on Home to turn it back on. Tap again for controls. **Cancel** stops a Wi-Fi scan and keeps your saved networks.
3. **Storyteller.** Follow [storyteller.md](storyteller.md) to set the server address and sign in.
4. **Headphones.** Open a read-along book, then **Settings → Connections → Bluetooth settings** in the panel. Put your headphones in pairing mode and choose them. If you press Play before they connect, **Choose a device** closes and narration starts once they’re ready. To take AirPods playing on another device, use **Connect** or **Play**.
5. **Theme.** **Settings → Theme & colors** has the palettes for Light and Night and the battery style. The defaults are Sage at Strong intensity.

New installs use AM/PM by default. Updates keep the existing time format. Turn off **Settings → System & language → Time and date → 12-hour clock** for 24-hour time.

**Settings → Sleep screen → Sleep screen cover** sets how a book cover looks during sleep, with a live preview. Tap the preview to see it on the whole screen, and tap **X** to return. The Frontlight turns off while the picture is on the whole screen and comes back when you close it. Changes are saved at once.

To see the first page of the chapter you are in instead, choose **Show chapter's first page on sleep screen** under **Sleep screen → Wallpaper**. Fern prepares the page after 10 seconds without a touch, but not while narration plays; until it is ready, the current page stays on the screen. On Home the book cover shows, with the choices below.

- **Around the cover** fills the space a cover leaves on the screen. The default is **Blurred cover**; the arrows step through eleven fills, including plain **Black** and **White**.
- **Blend sides** lets the edges of the cover run into the fill, and **Blur** makes the fill softer. They show only with fills they change, and Blend sides only while Cover shadow is off.
- **AI sides**, near the end, has an image service paint the sides to match the cover. Open **AI setup** there and enter an API key from your account with the service, which charges for each picture. Fern sends it the book's cover once you have opened the book, only while Wi-Fi is already on and the Kobo is idle. A book you only downloaded costs nothing. **AI whole cover**, after it, has the complete cover redrawn to fill the screen instead. Until a picture is ready, Blurred cover shows. **Check the result** has a model look at each new picture and, by default, has it painted once more if the sides don't fit. Set it to **Off** to pay for one picture only; **Until it fits** can pay for up to five. Anybody who holds the Kobo can read the key, so use one made for this alone, with a spending limit.
- **Cover shadow** adds a soft shadow around the cover. It is off by default.
- **Cropping** defaults to **Match Home**, which uses the portrait crop limit. Choose **Never crop** to keep the whole cover or **Always crop** to fill the screen. With a book open, **Always crop this book** applies only to that book.

Fonts are yours to choose. Fern ships none. To add one, copy its files to a `fonts` folder at the top of the Kobo drive and pick it under **Layout → Font**.

## 📋 What gets installed

Everything Fern needs on the Kobo, and what each part is for. Paths are relative to the Kobo drive. *Source* says which download brings it.

### KOReader and its patched files

| Path | Purpose | Source |
|---|---|---|
| `.adds/koreader/` | KOReader v2026.07.1, the reader itself | KOReader ZIP |
| `.adds/koreader/koreader.sh` | Start script, with the Libra Colour firmware 6 launch fix and launch timing; marks a launch from Kobo Home for the automatic Wi-Fi restart; finds the firmware 6 battery and charger files for USB storage and shows the frond during sharing | Fern (replaces stock) |
| `.adds/koreader/nickel.sh` | Clean return to Kobo Home on exit | Fern (replaces stock) |
| `.adds/koreader/enable-wifi.sh` | Wi-Fi bring-up for this model on firmware 6 | Fern (replaces stock) |
| `.adds/koreader/disable-wifi.sh` | Turns Wi-Fi off through the checked radio power helper below | Fern (replaces stock) |
| `.adds/koreader/obtain-ip.sh` | Asks the network for an address, and keeps renewing the one Kobo Home had when Fern opens | Fern (replaces stock) |
| `.adds/koreader/wmt-wifi-power.sh` | Powers the Wi-Fi radio on and off, checking each step, and reports when the radio needs a restart | Fern (new) |
| `.adds/koreader/frontend/device/kobo/device.lua` | Wi-Fi control, quiet restore after sleep and the Bluetooth check before kernel sleep | Fern (replaces stock) |
| `.adds/koreader/frontend/device/generic/device.lua`, `frontend/ui/network/manager.lua`, `networklistener.lua`, `wpa_supplicant.lua`, `frontend/ui/widget/networksetting.lua` | Wi-Fi comes back after sleep without dialogs | Fern (replace stock) |
| `.adds/koreader/frontend/ui/network/koboquietwifi.lua` | New file used by the quiet Wi-Fi restore, and to restart the Kobo once by itself when the Wi-Fi radio is stuck as Fern opens | Fern (new) |
| `.adds/koreader/frontend/ui/uimanager.lua` | Screen refresh when the narration moves on in Light mode | Fern (replaces stock) |
| `.adds/koreader/frontend/apps/filemanager/filemanager.lua`, `frontend/apps/reader/modules/readerview.lua` | Updates for Home and the reader | Fern (replace stock) |
| `.adds/koreader/frontend/apps/reader/modules/readerannotation.lua`, `readerbookmark.lua`, `readerhighlight.lua` | Keep saved highlights and notes during **Extend selection** and restore unfinished selections as highlights | Fern (replace stock) |
| `.adds/koreader/plugins/readtimer.koplugin/main.lua` | Reading timer updates both displays with one task and stops updating when the book closes or the timer ends | Fern (replaces stock) |

That is 18 stock files replaced and two added. The package holds the patched copies; the patches themselves are `patches/koreader-v2026.07.1-*.patch` in the repository.

### Fern's interface

| Path | Purpose |
|---|---|
| `.adds/koreader/patches/2-kobo-menu-panel.lua`, `KoboMenuPanel.lua`, `KoboSettingsGlyphs.lua`, `kobo-menu-screens.lua`, `kobo-menu-plan.lua` | The panel, rail, pages, steppers, placement of KOReader settings and Settings icons |
| `.adds/koreader/patches/FernPlugin.lua` | Lets Fern change plugin windows while keeping KOReader’s error handling for events |
| `.adds/koreader/patches/FernMenuSearch.lua` | Menu search over the panel |
| `.adds/koreader/patches/FernFindInBook.lua`, `FernBookSearch.lua` | Find in book and its passage search |
| `.adds/koreader/patches/FernRoundedCorners.lua` | Shared rounded corners |
| `.adds/koreader/patches/2-fern-clock-format.lua` | Default AM/PM once, then honor your clock setting |
| `.adds/koreader/patches/2-fern-color-notice.lua` | Skip KOReader's color rendering notice the first time Fern opens; Color rendering stays on unless you turned it off |
| `.adds/koreader/patches/2-kobo-reader-sheets.lua`, `2-kobo-home-sheets.lua`, `KoboActionSheet.lua` | Sheets for selections, highlights, notes, links and books |
| `.adds/koreader/patches/2-fern-reading-lists.lua`, `FernNavigation.lua`, `2-fern-reading-annotations.lua`, `FernMarks.lua` | Reading navigation, Bookmarks & highlights, notes and Browse annotations |
| `.adds/koreader/patches/2-fern-reading-lookup.lua`, `FernVocabulary.lua` | Dictionary, Wikipedia, translation, links and Vocabulary builder |
| `.adds/koreader/patches/2-fern-book-info.lua`, `FernStatistics.lua` | Book status, the end of a book, Book information, Reading statistics and Calendar view |
| `.adds/koreader/patches/kobo-status-bar.lua`, `KoboClockPopup.lua`, `kobo-status-popups.lua`, `KoboStatusPopups.lua`, `KoboPopup.lua`, `FernWifiPopup.lua`, `FernBluetoothPopup.lua`, `FernLightWindow.lua`, `FernBatteryWindow.lua` | Status bar, clock popup, Wi-Fi, Bluetooth, battery and light controls |
| `.adds/koreader/patches/2-fern-cloud.lua`, `FernCloudTransfer.lua` | Cloud storage and Cloud storage+ with cancelable staged downloads |
| `.adds/koreader/patches/2-fern-services.lua`, `FernCatalogWindows.lua` | Catalog and service windows, including OPDS and Progress sync |
| `.adds/koreader/patches/FernStorytellerAccount.lua`, `FernBookLink.lua`, `2-fern-reading-sync.lua` | Storyteller account, Book link and reading position Sync |
| `.adds/koreader/patches/kobo-bottom-panel.lua` | Home footer and page controls |
| `.adds/koreader/patches/FernWifiScan.lua` | Cancelable Wi-Fi scans |
| `.adds/koreader/patches/2-fern-dialogs-shared.lua`, `FernFields.lua`, `FernWindow.lua` | KOReader's dialogs, forms and messages as Fern windows |
| `.adds/koreader/patches/KoboTheme.lua`, `KoboThemeLoad.lua`, `kobo-theme-menu.lua`, `KoboPressFeedback.lua` | Theme & colors: palettes and intensities, and how the status bar places its icons |
| `.adds/koreader/patches/KoboBatteryIcon.lua` | Battery indicator |
| `.adds/koreader/patches/2-kobo-theme.lua` | Theme & colors in stock parts: the reading footer, the battery fill and highlight colors |
| `.adds/koreader/patches/2-fern-read-timer.lua` | Reading timer's windows for an interval, an alarm and the end; without it, KOReader's own open |
| `.adds/koreader/patches/2-fern-setting-windows.lua` | Gesture overview, Multiswipe recorder and settings windows |
| `.adds/koreader/patches/2-fern-maintenance.lua` | System statistics, Terminal and Text editor headers, alias editing and Report a bug |
| `.adds/koreader/patches/2-fern-reading-footer.lua` | The reading footer without KOReader's progress bar and page count; off on a new install |
| `.adds/koreader/patches/2-fern-name.lua` | The Fern name in the file browser title and the About dialog, and no KOReader logo on a failed OPDS page or as the HTTP inspector's tab icon |
| `.adds/koreader/patches/2-clean-library-grid.lua`, `2-material-library-icons.lua`, `FernCurrentBook.lua`, `FernHardcover.lua`, `FernHomeColors.lua` | Home cover grid, Show current book, Hardcover, shelves, backgrounds and icons |
| `.adds/koreader/patches/FernHomeSearchRefresh.lua` | Changed areas and the final full refresh during Search on Home |
| `.adds/koreader/patches/2-fern-collections.lua`, `2-fern-recents.lua` | Collections & favorites and Recently opened on Home's shelves |
| `.adds/koreader/patches/FernFileActions.lua`, `2-fern-export-forms.lua` | The windows for files and folders, lists you can arrange, and the page before Export highlights |
| `.adds/koreader/patches/FernStorage.lua` | Storage: free space, what your books take, and Remove for Storyteller downloads |
| `.adds/koreader/patches/2-sleep-screen-crop.lua`, `FernSleepCovers.lua`, `FernAiSides.lua` | Sleep screen cover: the fill around a book cover, its shadow and cropping, the pictures prepared for sleep, and AI sides |
| `.adds/koreader/patches/2-sleep-screen-chapter.lua` | The Wallpaper choice for the first page of the current chapter |
| `.adds/koreader/patches/2-sleep-screen-plain.lua` | A plain black Sleep screen when there is no picture, instead of KOReader's logo |
| `.adds/koreader/patches/storyteller-home/` | Storyteller library on Home: catalog, covers, search, sort, downloads |
| `.adds/koreader/patches/STHOME/SEARCH.LUA`, `BOOKACT.LUA` | Short-name copies of two Home modules, used if the drive loses a long file name |
| `.adds/koreader/patches/kobo-menu-icons/`, `kobo-popup-icons/`, `fern-shelf-icons/` | Icons for the panel, sheets, popups and the lists on Home's shelves |
| `.adds/koreader/icons/lucide-fine/` | Round controls for the status bar and Home footer, plus icons for notices |
| `.adds/koreader/assets/home-backgrounds/` | Shelves and paper patterns for Home |
| `.adds/koreader/settings/reader_menu_order.lua`, `filemanager_menu_order.lua` | Order of KOReader's own menus, kept as a fallback when the panel is off |

### Fixes

| Path | Purpose |
|---|---|
| `.adds/koreader/patches/2-kobo-fw6-battery.lua` | Reads the battery from the place firmware 6 moved it to. Without it the level is wrong |
| `.adds/koreader/patches/2-book-opening-hourglass.lua` | A book card with a clock, cover, title, author and reading progress while the book opens |
| `.adds/koreader/patches/2-hide-epub-render-indicators.lua` | Hides the corner marks shown while a page is laid out |
| `.adds/koreader/patches/2-physical-page-hold.lua` | A page button turns one page as it goes down. With **Act on button down** off, hold it to jump to the first or last page. Turns on **Wake up on page-turn button press** once |
| `.adds/koreader/patches/2-storyteller-first-rotation.lua` | New Storyteller books open in the current orientation |
| `.adds/koreader/patches/2-exit-options-label.lua` | Clearer label for the exit submenu |
| `.adds/koreader/patches/2-fern-settings-save.lua` | Saves a changed setting within seconds. A crash or a dead battery can still take back the last few seconds, and a change a plugin makes on its own until your next touch |

### Read-along

| Path | Purpose | Source |
|---|---|---|
| `.adds/koreader/plugins/audiobook.koplugin/` | Audiobook Read-Along v0.6.20 with its audio programs | Plugin bundle |
| …the Lua files Fern replaces inside it | Narration highlight, Dim text, Double tap a word to play its narration, bottom player, minified player, listening lock screen, Return to narration, Choose a device, Bluetooth power, Headset media buttons | Fern |
| `.adds/koreader/plugins/audiobook.koplugin/btmanager.lua` | Bluetooth connection manager, pinned to a reviewed build. Its SHA-256 is in `INSTALL.txt` | Fern |
| `.adds/koreader/plugins/storytellersync.koplugin/` | Storyteller Sync 1.2.0 with sync on open and close | Fern |
| `.adds/koreader/patches/1-storyteller-pagination.lua` | Loads the renderer below, only on KOReader v2026.07.1 | Fern |
| `.adds/koreader/patches/storyteller/libkoreader-cre.so` | CREngine build that keeps a narrated sentence on one page. The stock renderer stays in place and is used if this one is removed | Fern |
| `.adds/koreader/patches/2-fern-cue-layout.lua` | Keeps fitting narration cues together in Storyteller 3 read-along books as soon as they open | Fern |

### Kobo Home and launch

| Path | Purpose |
|---|---|
| `.kobo/Kobo.tgz` | The Fern build of NickelMenu. The Kobo installs it on restart and deletes the file |
| `.adds/nm/koreader` | The **▤ Fern** entry: turns on Bluetooth and Wi-Fi, then starts Fern |
| `.adds/nm/options-ui` | Names the Home tab **Fern**, sets its icons, and makes a tap open Fern |
| `.adds/nm/.fern.png`, `.adds/nm/.fern-active.png` | The tab's icons |
| `.adds/kobo-launch/bluetooth.py` | Waits up to 8 seconds for Bluetooth power. Does nothing on other firmware or models |
| `.adds/kobo-launch/wifi.py` | Waits for the Wi-Fi connection and an address before Fern starts |

### Created on the device

These appear as you use Fern. None is in the package.

| Path | Contents |
|---|---|
| `.adds/koreader/settings.reader.lua` | All KOReader settings, including the Storyteller address and sign-in token **in plain text** |
| `.adds/koreader/settings.reader.lua.old`, `settings.reader.lua.new`, `settings.reader.lua.old.new` | The previous settings, used if the file above is damaged, and two files that exist only while they are written. The same private data, also **in plain text** |
| `.adds/koreader/settings/` | Per-plugin settings. `opds.lua` holds any OPDS catalog credentials **in plain text** |
| `.adds/koreader/cache/storyteller-home/` | Storyteller catalog, thumbnails and larger covers downloaded over Wi-Fi for books on the Kobo. No credentials |
| `.adds/koreader/cache/fern-sleep-covers/` | Book covers prepared for the Sleep screen, 200 MB at most. Safe to delete |
| `.adds/koreader/cache/fern-sleep-page/` | Up to two chapter pages for the Sleep screen, while a book is open. Safe to delete |
| `.adds/kobo-launch/wifi-launch.trace` | Timing of the last launch: a few lines, overwritten each time. No network names or addresses |
| `.adds/koreader/fern-wifi-restart.guard` | Only after Fern restarted the Kobo for a stuck Wi-Fi radio: the restart time, so it never restarts twice for the same fault. Removed once Wi-Fi works or the next check is done |
| `.adds/kobo-launch/open-fern-once` | Only for a moment around that restart: asks the Fern tab to open Fern once after it. Removed on use and whenever Fern starts |
| `.adds/.nm.initialized`, `.adds/nm/doc` | Written by NickelMenu: its version and its option reference |
| `<book>.sdr/` folders next to books | KOReader's per-book position, highlights and notes |

## ✅ Verify

On Windows, use PowerShell for steps 5–6. Set the package path and drive letter first.

```powershell
& {
  $ErrorActionPreference = 'Stop'
  $f = "$HOME\Downloads\Fern-<version>-libra-colour"
  Set-Location E:\
  if ((Test-Path .kobo/Kobo.tgz) -or (Test-Path .adds/nm/uninstall)) { throw 'Stop' }
  Get-ChildItem "$f\.adds" -Force | Copy-Item -Destination .adds -Recurse -Force
  function Check-FernFile($row) {
    $hash,$path = $row -split '  ',2
    if ((Get-FileHash -LiteralPath $path).Hash -ne $hash) { throw $path }
    "$path OK"
  }
  $rows = Get-Content "$f\SHA256SUMS"
  $files = $rows -like '*  .adds/*'
  $archive = @($rows -like '*  .kobo/Kobo.tgz')
  if (!$files -or $archive.Count -ne 1) { throw 'Check SHA256SUMS' }
  $files | ForEach-Object { Check-FernFile $_ }
  if (Test-Path .adds/nm/uninstall) { throw 'Stop' }
  [IO.File]::Copy("$f\.kobo\Kobo.tgz","$PWD\.kobo\Kobo.tgz")
  Check-FernFile $archive[0]
}
```

**After the restart:**

| Check | Expected |
|---|---|
| Kobo Home bar | A **Fern** tab with a frond icon |
| `.adds/.nm.initialized` (next USB connection) | Names the [Fern NickelMenu build](nickelmenu-fork.md) for this release |
| Tap **Fern** | Fern opens; Wi-Fi and Bluetooth are on |
| Hold **Fern** for a second | The NickelMenu list opens; lifting your finger does not start Fern |
| Swipe down from the top edge in Fern | The panel drops down and the status bar takes the rail’s fill and separator |
| Tap the clock in the status bar | The clock popup shows the time, date and current month with today highlighted. Tap **×** or outside the popup to close it. |
| Battery in the status bar | Matches the level Kobo Home shows |
| Open a read-along book, double-tap a sentence | Narration starts there. If a connection is needed, **Choose a device** opens first |
| Exit from the panel | Back on Kobo Home, touch still works |

## 🔙 Rollback

Stay connected after a failed copy. Otherwise exit Fern and connect by USB. Stop and ask about pending archives or uninstall requests you didn’t create. Keep every backup. Before changing anything, repeat the step 2 backup in a new owner-only folder, check required records and verify the backups and any replacement `Kobo.tgz` against trusted SHA-256 hashes. Stop if any check fails. If rollback or removal fails after changes begin, stay connected. Remove only files added by that attempt, restore the files saved just beforehand and verify their hashes before ejecting.

**Undo one install.** Remove only your own unconsumed archive if unchanged. Use the original change list and backup. Leave later edits alone. Restore replaced or retired files and verify their hashes. Remove only verified additions and known partial writes. Keep `.adds`, `.kobo`, unrelated files, books and `.sdr` folders. Undo only your configuration edits. Keep exclusions other tools need.

**Back to the previous Fern.** Undo just the update. Check restored files against the old manifest, allowing for customizations. If the restart changed NickelMenu, use `Kobo.tgz` from the previous verified Fern ZIP.

**Remove Fern completely.** Undo each install newest first. Without first-install records, stop at any file whose origin you cannot prove. Restore the previous NickelMenu package if present. Otherwise, if no other tool needs NickelMenu, create an empty `.adds/nm/uninstall` (create `nm` if needed). To keep NickelMenu, use [stock NickelMenu](https://github.com/nicoverbruggen/NickelMenu/releases/tag/fork-v1.5).

**For either route**, never overwrite a pending archive. Copy any replacement `Kobo.tgz` last to `.kobo/Kobo.tgz` and check the same hash before ejecting.

**Only the tab needs fixing?** Back up `.adds/nm/options-ui` and remove just Fern’s `tap_item` line to open the list on tap. To turn off one Fern user patch, append `.disabled` to its filename and restart Fern.

## 🧩 Optional extras

None of these is in the release package. They are in the repository for people who develop on the device.

| Extra | What it is | Where |
|---|---|---|
| **SSH on demand** | A key-only SSH server (Dropbear, port 2222) started and stopped from a menu entry, for copying files without USB. You supply the server program and your own public key | `ssh/`, `patches/2-local-ssh.lua`, [development.md](development.md#-ssh-on-demand) |
| **USB recovery entry** | A NickelMenu entry that opens the USB connection even when the Kobo does not offer it | `nickelmenu/usb-recovery/` |
| **Reversible transfers** | A tool that copies a set of files to the Kobo, records what it replaced, and can restore it exactly | `recovery/kobo-batch-transfer.py` |

## 🩺 Troubleshooting

| Problem | Try |
|---|---|
| No Fern tab after restart | Repeat steps [5](#5-copy-fern) and [6](#6-check-the-copy). |
| The tab says **More** and opens a list | Choose **▤ Fern**. To restore the tab, repeat steps [5](#5-copy-fern) and [6](#6-check-the-copy). |
| Tapping Fern shows a black screen, then Kobo Home | KOReader is missing or is not v2026.07.1. Check `.adds/koreader/git-rev` |
| Fern opens but looks like stock KOReader | `.adds/koreader/patches/` is missing or was copied to the wrong place |
| A crash right after installing | Restart Fern once. KOReader skips a patch that failed and names it under **Patch management** |
| Wi-Fi is not connected when Fern opens | Join the network once from Kobo's own Wi-Fi settings, then open Fern again |
| Battery shows 0% or a wrong level | `2-kobo-fw6-battery.lua` is missing, or the firmware is not 6.x |
| Books from `.adds` show up in the Kobo library | The `ExcludeSyncFolders` line is missing from `Kobo eReader.conf` |
| No sound | Follow the headphone steps in [features.md](features.md#-headphones). The plugin bundle must be the v0.6.20 release bundle, not a source download |
| Storyteller books do not appear | See [storyteller.md](storyteller.md#-troubleshooting) |

Still stuck? [Open an issue](https://github.com/lucasperretta/fern/issues/new/choose) with the firmware version and what you see. Leave out serial numbers, network names and addresses.
