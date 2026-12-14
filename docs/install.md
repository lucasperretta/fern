# 📦 Installing Fern

This guide installs Fern on a Kobo Libra Colour over USB, checks the result, and shows how to undo it. Allow about 20 minutes.

> [!IMPORTANT]
> **Compatible hardware.** Fern is compatible with the **Kobo Libra Colour** (model ID ending in `390`) with firmware **6.0.279225**, KOReader **v2026.07.1** and Audiobook Read-Along **v0.6.20**. On other 6.0 builds the launch fix, the clean return to Kobo Home, and the Wi-Fi and Bluetooth launch helpers switch themselves off, so Exit can hang as in stock KOReader. Other Kobo models and other firmware versions are not confirmed; see [compatibility](compatibility.md). Other parts may simply not work elsewhere. Read [SAFETY.md](../SAFETY.md) first.

**Contents:** [With an AI agent](#-install-with-your-ai-agent) · [What you need](#-what-you-need) · [Steps](#-install-by-hand) · [First run](#-first-run) · [What gets installed](#-what-gets-installed) · [Verify](#-verify) · [Rollback](#-rollback) · [Optional extras](#-optional-extras) · [Troubleshooting](#-troubleshooting)

## 🤖 Install with your AI agent

A coding agent with file access (Claude Code, Codex or similar) can run this whole guide for you. Paste this prompt:

```text
Install Fern on my Kobo Libra Colour by following
https://github.com/lucasperretta/fern/blob/main/docs/agent-install.md
Back up first, verify every file, and stop if anything doesn't match.
Then help me connect it to my Storyteller server.
```

Get these ready first:

- [ ] The Kobo is charged above 50%.
- [ ] It is connected by USB and you tapped **Connect** on its screen.
- [ ] It shows up as a drive: `/Volumes/KOBOeReader` on macOS, a drive letter such as `E:` on Windows, `/media/<you>/KOBOeReader` or `/run/media/<you>/KOBOeReader` on Linux.
- [ ] The agent may read and write that drive and a folder on your computer for the backup.
- [ ] You have your Storyteller server address and login at hand. You approve the login in your own browser. Never paste a password or token into the chat.
- [ ] When the agent says it is done: eject the drive safely, unplug, and let the Kobo restart.

The agent follows [agent-install.md](agent-install.md), which is this guide written as a checklist with stop conditions.

## 🧰 What you need

| | |
|---|---|
| **Device** | Kobo Libra Colour, firmware 6.0.279225 (for other 6.0 builds, see the note above). Check under **Device information** in the Kobo's settings. |
| **Computer** | macOS, Linux or Windows with a USB cable that carries data. |
| **Space** | About 300 MB free on the Kobo, and room on the computer for a backup of `.adds/`. |
| **Wi-Fi** | The Kobo has already joined your Wi-Fi network once, from Kobo's own settings. Fern reconnects to saved networks; it does not ask for a password at launch. |
| **Headphones** | Bluetooth headphones for read-along. Pair them later from Fern. |
| **Storyteller** | Optional but recommended: a Storyteller server, version 2.11.4 or newer, reachable from the Kobo over HTTPS. |

Downloads:

1. **Fern**: `Fern-<version>-libra-colour.zip` and its `.sha256` file from [Releases](https://github.com/lucasperretta/fern/releases).
2. **KOReader v2026.07.1**: `koreader-kobov5-v2026.07.1.zip` from the [KOReader release](https://github.com/koreader/koreader/releases/tag/v2026.07.1). SHA-256 `b20ec657a4abe745994590b7b1233c692909b8f4b4160643a4bd453622aba1e6`. Use this exact version. Fern replaces thirteen of its files with copies patched from this release, so another version can break.
3. **Audiobook Read-Along v0.6.20**: the release bundle from the [plugin's release page](https://github.com/stradichenko/audiobook.koplugin/releases/tag/v0.6.20). It carries the audio programs for the Kobo, which the Fern package does not include.

Check the Fern download before you use it:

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

The commands use `KOBO` for the Kobo drive and `FERN` for the unzipped Fern folder:

```sh
KOBO=/Volumes/KOBOeReader          # Linux: /media/$USER/KOBOeReader   Windows: use Explorer and the drive letter
FERN=~/Downloads/Fern-<version>-libra-colour
```

### 1. Check the device

Connect the Kobo, tap **Connect**, and read `.kobo/version`. It is one line with six fields separated by commas:

```sh
cut -d, -f3,6 "$KOBO/.kobo/version"
# 6.0.279225,00000000-0000-0000-0000-000000000390
```

The third field is the firmware and must start with `6.0.`. The last field is the model and must end in `390`. If either differs, stop: Fern is not confirmed compatible with your device. The first field is your serial number. Do not post that file anywhere.

### 2. Back up

Copy these from the Kobo to a dated folder on your computer:

```sh
BACKUP=~/kobo-backup-$(date +%Y%m%d-%H%M%S) && mkdir -p "$BACKUP"
[ -d "$KOBO/.adds" ] && cp -R "$KOBO/.adds" "$BACKUP/"
cp "$KOBO/.kobo/Kobo/Kobo eReader.conf" "$BACKUP/"
```

On a Kobo that never had KOReader or NickelMenu, there is no `.adds` yet. That is fine; the backup is then only the `.conf` file. Keep the backup until you are sure you want to keep Fern.

### 3. Install stock KOReader

Skip this step if KOReader v2026.07.1 is already installed (`.adds/koreader/git-rev` reads `v2026.07.1`).

1. Unzip `koreader-kobov5-v2026.07.1.zip`. It contains one folder, `koreader`.
2. Copy that folder to `.adds/koreader` on the Kobo.

   ```sh
   mkdir -p "$KOBO/.adds" && cp -R ~/Downloads/koreader "$KOBO/.adds/"
   ```

3. Tell the Kobo not to scan hidden folders for books. Open `.kobo/Kobo/Kobo eReader.conf` in a plain text editor and add this under the `[FeatureSettings]` heading (add the heading at the end of the file if it is missing). Without it, the Kobo imports KOReader's icons and images into your library.

   ```ini
   [FeatureSettings]
   ExcludeSyncFolders=(\\.(?!kobo|adobe).+|([^.][^/]*/)+\\..+)
   ```

### 4. Install the Audiobook Read-Along bundle

Skip this step if the plugin's v0.6.20 bundle is already installed.

Unzip the v0.6.20 release bundle and copy its `audiobook.koplugin` folder to `.adds/koreader/plugins/audiobook.koplugin`. Fern's files go on top of it in the next step.

### 5. Copy Fern

Unzip the Fern package. It contains `.adds/`, `.kobo/`, `INSTALL.txt`, `SHA256SUMS`, `LICENSE` and `NOTICE`. Merge the two folders into the Kobo:

```sh
# macOS
ditto --norsrc --noextattr --noqtn "$FERN/.adds" "$KOBO/.adds"
ditto --norsrc --noextattr --noqtn "$FERN/.kobo" "$KOBO/.kobo"

# Linux
cp -r "$FERN/.adds/." "$KOBO/.adds/" && cp -r "$FERN/.kobo/." "$KOBO/.kobo/"
```

On Windows, open the package's `.adds` folder, select everything inside it, and copy it into the Kobo's `.adds` folder, choosing to merge folders and replace files. Then copy `Kobo.tgz` from the package's `.kobo` folder into the Kobo's `.kobo` folder.

If you already use NickelMenu with your own entries, they stay. Fern adds its own files to `.adds/nm/` and replaces only `koreader` and `options-ui` there. Do not keep backup copies inside `.adds/nm/`: NickelMenu reads every file in it whose name does not start with a dot.

### 6. Check the copy

```sh
cd "$KOBO" && shasum -a 256 -c "$FERN/SHA256SUMS"        # macOS, Linux
```

Every line must end in `OK`. If one fails, copy that file again. Do this before you eject: the Kobo consumes `.kobo/Kobo.tgz` when it restarts, so it is gone afterwards. On Windows, see [Verify](#-verify).

### 7. Eject and restart

Eject the drive safely, then unplug. The Kobo notices `Kobo.tgz`, shows an update screen for a moment, and restarts on its own. If it does not restart within a minute, turn it off and on again.

### 8. Open Fern

The Kobo Home bar now has a **Fern** tab with a frond icon. Tap it. Bluetooth and Wi-Fi turn on, the Kobo joins your saved network, and Fern opens after a few seconds. Hold the tab instead to get the NickelMenu list.

On Home, tap the page count in the footer to jump to another page. The count appears only when there is more than one page.

## 🌱 First run

Do these once, inside Fern. Swipe down from the top edge to open the panel.

1. **Covers on Home.** Fern shows the cover grid automatically, even if you used a different view before. Under **Settings → Library → Cover grid layout**, **Show current book** and **Hardcover** are on by default. The last book opened appears once on page one with its full cover and up to two lines each for the title and author. Hardcover adds depth to covers and ledges. Portrait defaults to 4 × 3 and landscape to 5 × 2. Set both dimensions under **Cover grid layout**. **Reading progress** starts on. **Home background** and **Shelf style** start at Wood. Choose inset Wood or Grayscale shelves, or turn them off with **Show shelves**.
2. **Quiet Wi-Fi.** In **Settings → Connections**, set *Action when Wi-Fi is off* to **turn on**, *Action when done with Wi-Fi* to **leave on**, and enable **Automatically restore Wi-Fi connection after resume**. Fern then tries to reconnect after sleep, even if the previous attempt failed. When both radios need to start, Bluetooth gets the first six seconds. If a wake scan finishes with no networks, Fern can hold idle Bluetooth off for one Wi-Fi retry. This requires no connected device and no headphone or audio work. Fern restores Bluetooth afterward. If you switched either one off, tap its icon on Home to turn it back on. Tap again for controls. **Cancel** stops a Wi-Fi scan and keeps your saved networks.
3. **Storyteller.** Follow [storyteller.md](storyteller.md) to set the server address and log in.
4. **Headphones.** Open a read-along book, then **Audio → Devices** in the panel. Put your headphones in pairing mode and choose them. If you press Play before they connect, **Choose a device** closes and narration starts once they’re ready. To take AirPods playing on another device, use **Connect** or **Play**.
5. **Whole sentences.** In a read-along book, open **Text → Typography & styles → Style tweaks → User style tweaks** and hold **Keep narrated sentences on one page**, then choose **Use on all books**.
6. **Theme.** **Settings → Theme & colors** has the palettes, the battery style and the night palette. The defaults are sage at Strong intensity.

New installs use AM/PM by default. Updates keep the existing time format. Turn off **Settings → Language, time & units → Time and date → 12-hour clock** for 24-hour time.

**Settings → Sleep & power → Sleep screen** defaults to **Match Home**, which uses the portrait crop limit. Choose **Never crop** to keep the previous fit or **Always crop** to fill the screen. With a book open, **Always crop this book** applies only to that book.

Fonts are yours to choose. Fern ships none. To add one, copy its files to a `fonts` folder at the top of the Kobo drive and pick it under **Text → Font**.

## 📋 What gets installed

Everything Fern needs on the Kobo, and what each part is for. Paths are relative to the Kobo drive. *Source* says which download brings it.

### KOReader and its patched files

| Path | Purpose | Source |
|---|---|---|
| `.adds/koreader/` | KOReader v2026.07.1, the reader itself | KOReader ZIP |
| `.adds/koreader/koreader.sh` | Start script, with the Libra Colour firmware 6 launch fix and launch timing; marks a launch from Kobo Home for the automatic Wi-Fi restart | Fern (replaces stock) |
| `.adds/koreader/nickel.sh` | Clean return to Kobo Home on exit | Fern (replaces stock) |
| `.adds/koreader/enable-wifi.sh` | Wi-Fi bring-up for this model on firmware 6 | Fern (replaces stock) |
| `.adds/koreader/disable-wifi.sh` | Turns Wi-Fi off through the checked radio power helper below | Fern (replaces stock) |
| `.adds/koreader/wmt-wifi-power.sh` | Powers the Wi-Fi radio on and off, checking each step, and reports when the radio needs a restart | Fern (new) |
| `.adds/koreader/frontend/device/kobo/device.lua` | Wi-Fi control, launch timing and quiet restore after sleep | Fern (replaces stock) |
| `.adds/koreader/frontend/device/generic/device.lua`, `frontend/ui/network/manager.lua`, `networklistener.lua`, `wpa_supplicant.lua`, `frontend/ui/widget/networksetting.lua` | Wi-Fi comes back after sleep without dialogs | Fern (replace stock) |
| `.adds/koreader/frontend/ui/network/koboquietwifi.lua` | New file used by the quiet Wi-Fi restore, and to restart the Kobo once by itself when the Wi-Fi radio is stuck as Fern opens | Fern (new) |
| `.adds/koreader/frontend/ui/uimanager.lua` | Screen refresh for the daytime narration trial (off unless enabled) | Fern (replaces stock) |
| `.adds/koreader/frontend/apps/filemanager/filemanager.lua`, `frontend/apps/reader/modules/readerview.lua` | Fern Home and reader updates | Fern (replace stock) |

That is thirteen stock files replaced and two added. The package holds the patched copies; the patches themselves are `patches/koreader-v2026.07.1-*.patch` in the repository.

### Fern's interface

| Path | Purpose |
|---|---|
| `.adds/koreader/patches/2-kobo-menu-panel.lua`, `KoboMenuPanel.lua`, `kobo-menu-screens.lua`, `kobo-menu-plan.lua` | The panel, rail, pages, steppers and placement of KOReader settings |
| `.adds/koreader/patches/2-fern-clock-format.lua` | Default AM/PM once, then honor your clock setting |
| `.adds/koreader/patches/2-kobo-reader-sheets.lua`, `2-kobo-home-sheets.lua`, `KoboActionSheet.lua` | Sheets for selections, highlights, notes, links and books |
| `.adds/koreader/patches/kobo-status-bar.lua`, `KoboClockPopup.lua`, `kobo-status-popups.lua`, `KoboStatusPopups.lua`, `KoboPopup.lua` | Status bar, clock popup, Wi-Fi, Bluetooth, battery and light controls |
| `.adds/koreader/patches/kobo-bottom-panel.lua` | Home footer and page controls |
| `.adds/koreader/patches/FernWifiScan.lua`, `2-fern-dialogs-shared.lua` | Cancelable Wi-Fi scans and shared dialog styling |
| `.adds/koreader/patches/KoboTheme.lua`, `KoboThemeLoad.lua`, `kobo-theme-menu.lua`, `KoboPressFeedback.lua` | Theme & colors: palettes, intensities, press tint |
| `.adds/koreader/patches/KoboBatteryIcon.lua` | Battery indicator |
| `.adds/koreader/patches/2-kobo-theme.lua` | Theme & colors in stock parts: the reader footer, the battery fill and highlight colors |
| `.adds/koreader/patches/2-fern-name.lua` | The Fern name in the file browser title and the About dialog |
| `.adds/koreader/patches/2-clean-library-grid.lua`, `2-material-library-icons.lua`, `FernCurrentBook.lua`, `FernHardcover.lua` | Home cover grid, Show current book, Hardcover, shelves, backgrounds and icons |
| `.adds/koreader/patches/2-sleep-screen-crop.lua` | Book cover cropping on the Sleep screen |
| `.adds/koreader/patches/storyteller-home/` | Storyteller library on Home: catalog, covers, search, sort, downloads |
| `.adds/koreader/patches/STHOME/SEARCH.LUA`, `BOOKACT.LUA` | Short-name copies of two Home modules, used if the drive loses a long file name |
| `.adds/koreader/patches/kobo-menu-icons/`, `kobo-popup-icons/` | Icons for the panel, sheets and popups |
| `.adds/koreader/icons/lucide-fine/` | Round controls for the status bar and Home footer, plus icons for notices |
| `.adds/koreader/assets/home-backgrounds/` | Shelves and paper patterns for Home |
| `.adds/koreader/settings/reader_menu_order.lua`, `filemanager_menu_order.lua` | Order of KOReader's own menus, kept as a fallback when the panel is off |

### Fixes

| Path | Purpose |
|---|---|
| `.adds/koreader/patches/2-kobo-fw6-battery.lua` | Reads the battery from the place firmware 6 moved it to. Without it the level is wrong |
| `.adds/koreader/patches/2-book-opening-hourglass.lua` | A book card with a clock, cover, title, author and reading progress while the book opens |
| `.adds/koreader/patches/2-hide-epub-render-indicators.lua` | Hides the corner marks shown while a page is laid out |
| `.adds/koreader/patches/2-physical-page-hold.lua` | Hold a page button to jump to the first or last page |
| `.adds/koreader/patches/2-storyteller-first-rotation.lua` | New Storyteller books open in the current orientation |
| `.adds/koreader/patches/2-exit-options-label.lua` | Clearer label for the exit submenu |

### Read-along

| Path | Purpose | Source |
|---|---|---|
| `.adds/koreader/plugins/audiobook.koplugin/` | Audiobook Read-Along v0.6.20 with its audio programs | Plugin bundle |
| …the Lua files Fern replaces inside it | Narration highlight, Dim text, Double tap a word to play its narration, bottom player, minified player, listening lock screen, Return to narration, Choose a device, Bluetooth power, Headset media buttons | Fern |
| `.adds/koreader/plugins/audiobook.koplugin/btmanager.lua` | Bluetooth connection manager, pinned to a reviewed build. Its SHA-256 is in `INSTALL.txt` | Fern |
| `.adds/koreader/plugins/storytellersync.koplugin/` | Storyteller Sync 1.2.0 with sync on open and close | Fern |
| `.adds/koreader/patches/1-storyteller-pagination.lua` | Loads the renderer below, only on KOReader v2026.07.1 | Fern |
| `.adds/koreader/patches/storyteller/libkoreader-cre.so` | EPUB renderer that keeps a narrated sentence on one page. The stock renderer stays in place and is used if this one is removed | Fern |
| `.adds/koreader/styletweaks/Keep_narrated_sentences_on_one_page.css` | The style tweak that turns whole-sentence pages on | Fern |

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
| `.adds/koreader/settings.reader.lua` | All KOReader settings, including the Storyteller server address and login token **in plain text** |
| `.adds/koreader/settings/` | Per-plugin settings. `opds.lua` holds any OPDS catalog login **in plain text** |
| `.adds/koreader/cache/storyteller-home/` | Storyteller catalog, thumbnails and larger covers downloaded over Wi-Fi for books on the Kobo. No credentials |
| `.adds/kobo-launch/wifi-launch.trace` | Timing of the last launch: a few lines, overwritten each time. No network names or addresses |
| `.adds/koreader/fern-wifi-restart.guard` | Only after Fern restarted the Kobo for a stuck Wi-Fi radio: the restart time, so it never restarts twice for the same fault. Removed once Wi-Fi works or the next check is done |
| `.adds/kobo-launch/open-fern-once` | Only for a moment around that restart: asks the Fern tab to open Fern once after it. Removed on use and whenever Fern starts |
| `.adds/.nm.initialized`, `.adds/nm/doc` | Written by NickelMenu: its version and its option reference |
| `<book>.sdr/` folders next to books | KOReader's per-book position, highlights and notes |

## ✅ Verify

**Before ejecting**, with the Kobo still mounted:

```sh
cd "$KOBO" && shasum -a 256 -c "$FERN/SHA256SUMS"
cat .adds/koreader/git-rev          # v2026.07.1
```

On Windows, in PowerShell, from the Kobo drive:

```powershell
$env:FERN = "$HOME\Downloads\Fern-<version>-libra-colour"   # the unzipped package
Set-Location E:\                                                # the Kobo drive
Get-Content "$env:FERN\SHA256SUMS" | ForEach-Object {
  $hash, $path = $_ -split '  ', 2
  if ((Get-FileHash $path -Algorithm SHA256).Hash.ToLower() -ne $hash) { "FAILED  $path" }
}
```

It prints nothing when every file matches.

**After the restart:**

| Check | Expected |
|---|---|
| Kobo Home bar | A **Fern** tab with a frond icon |
| `.adds/.nm.initialized` (next USB connection) | Names the Fern NickelMenu build listed in `INSTALL.txt` |
| Tap **Fern** | Fern opens; Wi-Fi and Bluetooth are on |
| Hold **Fern** for a second | The NickelMenu list opens; lifting your finger does not start Fern |
| Swipe down from the top edge in Fern | The panel drops down and the status bar takes the rail’s fill and separator |
| Tap the clock in the status bar | The clock popup shows the time, date and current month with today highlighted. Tap **×** or outside the popup to close it. |
| Battery in the status bar | Matches the level Kobo Home shows |
| Open a read-along book, double-tap a sentence | Narration starts there. If a connection is needed, **Choose a device** opens first |
| Exit from the panel | Back on Kobo Home, touch still works |

## 🔙 Rollback

Pick the smallest step that fixes your problem. All of them start the same way: exit Fern, connect USB, tap **Connect**.

**Turn off one feature.** Each file in `.adds/koreader/patches/` whose name starts with a number is one feature. Rename it so it ends in `.disabled` (or delete it) and restart Fern. KOReader also lists them under **More → Maintenance → Patch management**.

**The Fern tab launches Fern but holding does not open the menu.** Open `.adds/nm/options-ui` in a text editor and delete the line containing `tap_item`. The next tap opens the NickelMenu list. No restart is needed.

**Back to stock KOReader, keeping your books and settings.**

1. Delete `.adds/koreader/patches/`, `.adds/koreader/icons/lucide-fine/`, `.adds/koreader/assets/home-backgrounds/`, `.adds/koreader/styletweaks/Keep_narrated_sentences_on_one_page.css`, `.adds/koreader/frontend/ui/network/koboquietwifi.lua` and `.adds/koreader/wmt-wifi-power.sh`.
2. Unzip `koreader-kobov5-v2026.07.1.zip` again and merge its `koreader` folder over `.adds/koreader`. This restores the thirteen replaced files. In `.adds/koreader/settings/`, restore `filemanager_menu_order.lua` and `reader_menu_order.lua` from your backup. Remove either file if it was absent before installation.
3. For the stock plugin, delete `.adds/koreader/plugins/audiobook.koplugin` and install the v0.6.20 bundle again. Delete `.adds/koreader/plugins/storytellersync.koplugin` or replace it with the stock 1.2.0 plugin.

**Back to stock NickelMenu.** Download `Kobo.tgz` from the [NickelMenu fork-v1.5 release](https://github.com/nicoverbruggen/NickelMenu/releases/tag/fork-v1.5), copy it to `.kobo/Kobo.tgz`, eject and let the Kobo restart. In `.adds/nm/`, delete `options-ui`, `.fern.png` and `.fern-active.png`. The tab is called **More** again and opens the list on tap. The `koreader` entry still starts Fern or KOReader from that list.

**Remove everything.**

1. Delete `.adds` on the Kobo. If you had an `.adds` folder before Fern, copy your backup of it back.
2. Restore the backed-up `Kobo eReader.conf` to `.kobo/Kobo/`, or leave the `ExcludeSyncFolders` line in place. It is harmless.
3. Eject and restart the Kobo. NickelMenu removes itself when it finds no `.adds/nm` folder. If your backup had one, NickelMenu stays; install the stock package as described above to drop the Fern build.

**The Kobo does not start.** Fern does not change the firmware, so the Kobo's own recovery still applies: hold the power button for 30 seconds to force a restart. As a last resort, a factory reset from Kobo's recovery mode removes everything in `.adds`. See [SAFETY.md](../SAFETY.md).

## 🧩 Optional extras

None of these is in the release package. They are in the repository for people who develop on the device.

| Extra | What it is | Where |
|---|---|---|
| **SSH on demand** | A key-only SSH server (Dropbear, port 2222) started and stopped from a menu entry, for copying files without USB. You supply the server program and your own public key | `ssh/`, `patches/2-local-ssh.lua`, [development.md](development.md#-ssh-on-demand) |
| **USB recovery entry** | A NickelMenu entry that opens the USB connection even when the Kobo does not offer it | `nickelmenu/usb-recovery/` |
| **Reversible transfers** | A tool that copies a set of files to the Kobo, records what it replaced, and can restore it exactly | `recovery/kobo-batch-transfer.py` |
| **Daytime narration refresh** | A trial screen-refresh mode for bright light, off by default | [features.md](features.md#-read-along) |

## 🩺 Troubleshooting

| Problem | Try |
|---|---|
| No Fern tab after restart | The Kobo did not install `Kobo.tgz`. Copy it to `.kobo/` again, eject safely, and wait for the update screen |
| The tab says **More** and opens a list | `options-ui` is missing from `.adds/nm/`, or stock NickelMenu is installed. Choose **▤ Fern** from the list; reinstall `Kobo.tgz` |
| Tapping Fern shows a black screen, then Kobo Home | KOReader is missing or is not v2026.07.1. Check `.adds/koreader/git-rev` |
| Fern opens but looks like stock KOReader | `.adds/koreader/patches/` is missing or was copied to the wrong place |
| A crash right after installing | Restart Fern once. KOReader skips a patch that failed and names it under **Patch management** |
| Wi-Fi is not connected when Fern opens | Join the network once from Kobo's own Wi-Fi settings, then open Fern again |
| Battery shows 0% or a wrong level | `2-kobo-fw6-battery.lua` is missing, or the firmware is not 6.x |
| Books from `.adds` show up in the Kobo library | The `ExcludeSyncFolders` line is missing from `Kobo eReader.conf` |
| No sound | Follow the headphone steps in [features.md](features.md#-headphones). The plugin bundle must be the v0.6.20 release bundle, not a source download |
| Storyteller books do not appear | See [storyteller.md](storyteller.md#-troubleshooting) |

Still stuck? [Open an issue](https://github.com/lucasperretta/fern/issues/new/choose) with the firmware version and what you see. Leave out serial numbers, network names and addresses.
