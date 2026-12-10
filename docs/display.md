# 📖 Reading display

## 💤 Sleep cover and clean reading screen

Deployed December 8 on KOReader v2026.07.1. The photo showed the temporary partial EPUB layout icon at upper left, a compact narration player, and KOReader’s separate progress line beneath it. Lucas confirmed the icon and progress were gone, the cover looked correct, the chapter title was right, and the mini-player aligned correctly.

- **Sleep and footer (native settings).** Set `screensaver_type="cover"`, `screensaver_show_message=false`, `reader_footer_mode=0`, `footer.lock_tap=true` and `footer.reclaim_height=true`. Only those five settings changed. The EPUB declares a JPEG cover. The controls live under Settings → Screen → Sleep screen and Settings → Status bar.
- **Upper-left symbol (local user patch).** [Hide EPUB rendering indicators](../patches/2-hide-epub-render-indicators.lua) goes under `.adds/koreader/patches/`. It clears the renderer’s four status-icon mappings. The EPUB layout process and audiobook controls continue working. Remove this one file to restore the drawings.
- **Mini-player title (plugin change).** After rebuilding the v0.6.20 audiobook baseline, apply the [chapter-title diff](../patches/audiobook-v0.6.20-chapter-titles.patch) inside `audiobook.koplugin/` with `patch -p1`. It corrects the nested NCX table-of-contents scan in `epubmediaoverlay.lua` and the compact title display in `audiobookplayer.lua`. The real EPUB test matched all 142 labels, including 19 missed by the previous scan. The fallback hides HTML-style filenames in the compact aligned player; a human-written label ending in that extension would also be suppressed. Version 2 of the timing cache rebuilds once and reuses extracted audio. Pressing Pause and reopening the book should retain access to the player.

Pre-change files for the grouped trial are in the private project directory `private/reading-ui-20261208-165307/`. For rollback, restore only the affected settings and plugin files, preserving later reader changes. Reverse the chapter diff on the matching version. No KOReader core fork was created.

## 💡 Frontlight on the Libra Colour

Lucas saw the light off on entering the post-reset stock reader. Open the top menu, then **Settings (gear) → Frontlight**. **Toggle** switches the light, **Brightness** sets its intensity and **Warmth** adjusts its color temperature. Stock v2026.07.1 defaults to reading the startup light level from Kobo Home. The cause of the dark launch and the physical response of the controls on this unit remain unverified. [Stock frontlight dialog](https://github.com/koreader/koreader/blob/v2026.07.1/frontend/ui/widget/frontlightwidget.lua) · [Startup defaults](https://github.com/koreader/koreader/blob/v2026.07.1/defaults.lua)

## 📄 Whole-sentence pagination

The pre-reset setup enabled the [Storyteller user style tweak](../styles/Keep_Storyteller_sentences_together.css) globally. On the Kobo it lived at `.adds/koreader/styletweaks/Keep_Storyteller_sentences_together.css`. The rule makes each tagged sentence a separate block, zeroes its vertical margins and asks the renderer to avoid a page break inside it. A sentence taller than a page must still split. The EPUB can supply paragraph indentation that repeats on the new blocks. Lucas reported an unwanted margin effect.

Open an EPUB and use **Typeset → Style tweaks → User style tweaks → Keep Storyteller sentences together**. Tap to toggle for the current book. Hold and choose **Don’t use on all books** or **Use on all books** to change the global default. Per-book overrides take precedence. The star marks the global default and the checkmark marks the current book’s effective setting. Turning the rule off restores the publisher’s paragraph flow.

This block-per-sentence rule is historical. The active [whole-cue renderer](sentence-pagination.md) keeps ordinary paragraphs. Its toggle is **Keep narrated sentences on one page**.

## 🟨 Narration highlight

The local Audiobook Read-Along patch added an optional yellow style on 2026-12-08.

| File | Local change |
|---|---|
| `highlightmanager.lua` | Draws the yellow sentence overlay through KOReader’s native highlighter and requests a color-capable partial refresh on the affected region. |
| `menubuilder.lua` and `main.lua` | Add **Yellow background** to the original styles and show the selected style in General settings. |

Source/API and LuaJIT checks passed. The settings copied to the Kobo selected yellow. The physical screen color still needs explicit confirmation.

With a book open, use **Tools → Audiobook Read-Along → General settings → Highlight style**. Choose **Background** for the original gray or **Yellow background** for the local style. The highlight control works independently of pagination. The new adjustable inverse focus mode is installed at 55%; it supersedes the active-sentence background while enabled. See the [plugin maintenance guide](plugin-maintenance.md) for controls and rollback.

## 🛠 Reader preference batch

Installed over SSH on December 8. All 15 preference-batch files matched the transfer manifest. Physical appearance and first-launch reconnection remain open.

- **Paragraphs.** Keep the publisher's paragraphs. The stock half-em spacing tweak adds vertical separation between paragraphs. In an open EPUB, choose **Typeset → Style tweaks → Paragraphs → Spacing between paragraphs → Spacing between paragraphs (half)**. Tap for the open book. Hold to change the global default. Leave the old block-per-sentence style off.
- **Font.** Four unmodified e-ink Bookerly faces from the [Amazon typeface package](https://developer.amazon.com/en-US/alexa/branding/echo-guidelines/identity-guidelines/typography) go under `/mnt/onboard/fonts/` for personal use. Set `cre_font` globally and change this already-open book's `font_face` to override its saved Noto Serif choice. Font binaries stay outside Git and the software bundle.
- **Menus.** `show_bottom_menu=false` switches off **Auto-show bottom menu**. The bottom edge still opens typesetting controls. See the [plugin menu overrides](plugin-maintenance.md#-reader-preferences-and-radio-trial) for Tools order.
- **Library.** File browser → first tab → **Display mode → Mosaic with cover images**. The bundled Cover browser stores this native preference as `filemanager_display_mode=mosaic_image` in its config table.
- **Kobo Home.** NickelMenu supports text labels for individual commands. Use ▶ Start SSH, ■ Stop SSH and ▤ Fern. Their original actions are preserved in the [SSH entries](../ssh/local-ssh) and the [reader entry](../nickelmenu/koreader). All three symbols exist in the firmware font set.


## 📚 Cover grid and Exit order

On KOReader v2026.07.1, open the **first folder tab → Grid layout** for columns (3–8), rows (2–8), cover spacing (0–24), side margins (0–48), corner rounding (0–18), and optional vertical swipes. Spacing and rounding are scaled for the screen. Portrait starts at 4 × 3, landscape at 5 × 2. Saved row and column values from the stock picker still apply. Default spacing is 8, side margin is 16, and rounding is 4. Vertical and horizontal swipes both turn pages by default. Set rounding to 0 for square corners.

The [cover grid patch](../patches/2-clean-library-grid.lua) removes the folded corners, cover frames, badges and progress marks. It center-crops covers that can fill a 2:3 viewport while keeping at least 92% of each dimension visible. Outliers use proportional fitting. The custom spacing applies between covers on both axes. A separate setting controls the left and right margins. The configured grid is vertically centered between the bars, with a stable row origin when the last page is short. At tall row counts, narrower covers are centered in their columns so all configured rows fit vertically. Folder names and the stock selection dimming remain available. A stock file-browser setting removes the parent-folder tile. A custom chevron at bottom left handles Up and respects the locked Home folder.

The [menu order files](../settings/) and [label patch](../patches/2-exit-options-label.lua) place a one-tap **Exit** before **Exit options** in the main tab in the reader and file browser. The direct action uses KOReader's stock exit callback. The advanced submenu retains the existing actions. USB readback verified every deployed file. The rollback directory is `private/grid-clock-options-20261208-195748/`. Its paths are relative to the Kobo volume and contain the five replaced files. To roll back the full batch, restore them with KOReader closed and remove the three added files listed in the [launcher record](firmware-launcher.md#-options-tab).

For updates, rerun:
- `luajit tests/clean-library-grid.lua patches/2-clean-library-grid.lua /path/to/koreader`
- `luajit tests/menu-order.lua settings /path/to/koreader/frontend patches/2-exit-options-label.lua`

The Mac verified 11 EPUBs in `Books/` and no saved grid dimensions overriding 4 × 3. The old 4 × 2 grid paginated after eight books. Arm emulation rendered all six filled layouts at three rows using repeated copies of the actual cover art to fill each preview. The physical grid and controls are pending Lucas's check.

## 🎨 Home backgrounds

In the file manager settings tab, **Home background** appears above **Grid layout**. Off is the default. Choose from 72 patterns or four shelf presets. Grayscale and Wood each offer standard and Inset ledges with softly beveled ends. Inset moves only the ledge ends inward. It preserves the same grid widths, side margins and cover positions as the standard shelf. Both shelf variants sit short covers on the ledge. Patterns fill the Home cover grid with a centered crop. Other folders use their regular background, and dark mode stays black.

The local package targets KOReader v2026.07.1. Install the [grid user patch](../patches/2-clean-library-grid.lua), [file manager menu order](../settings/filemanager_menu_order.lua), and [artwork and catalog](../assets/home-backgrounds/) under the reader's existing patches, settings and assets directories. The [generators](../source/) stay on the Mac. Run the grid and menu tests above from the repository root. LuaJIT passed 84 portrait and landscape grid configurations, fixed shelf grid positions, short-cover alignment, missing artwork and dark mode.

**Installed December 8.** Both originals matched pre-background commit `dd5d351` and are backed up in `private/home-backgrounds-20261208-210343/`. USB readback matched all 79 files and the Mac ejected the Kobo. Physical e-ink verification is pending. On the Kobo, switch between standard and Inset ledges and check cover alignment, then try a pattern and Off. Select Off for visual rollback. For full removal, restore the two backed-up files and remove the installed home-backgrounds asset directory. The saved choice is `library_home_background`.

The follow-up shelf-spacing patch at `b159184` adds clear space between each ledge and the next row equal to one ledge height. This applies to both shelf materials and both ledge styles. Horizontal measurements and side margins stay fixed. Dense layouts may fit shorter covers. Night mode hides the shelf artwork while preserving the selected shelf layout, so toggling it keeps the covers in place. Off, patterns and other folders use ordinary vertical spacing. The 84 layout checks passed and USB readback matched the new patch. To undo the spacing alone, restore `patches/2-clean-library-grid.lua` from `private/shelf-row-spacing-20261208-210852/`. Lucas confirmed the new shelf spacing looks right and accepted the backgrounds on the Kobo.

Commit `eb18175` keeps the existing colors and uses smooth back panels for the original shelf selections. Optional **Grain** back panels have broader, irregular lines for e-ink. Both materials retain the standard and inset ledges and their established spacing. The ledge PNGs are byte-identical. The 80 choices and 84 layout configurations passed LuaJIT checks. The two new grain JPEGs, replacement wood panel and grid patch matched on SSH readback. The e-ink comparison is pending.

**Wood shelves · white** uses a pure white panel with the existing inset wooden ledges. It keeps the inset shelf grid and spacing. The other background choices keep their colors. The added choice and its unchanged shelf geometry passed the grid test.

## 🎨 Material library controls

A [removable home-screen patch](../patches/2-material-library-icons.lua) uses the [pinned Material Round assets](../icons/material-home/SOURCE.txt) from `.adds/koreader/icons/material-home/`. Home, Add/Done, folder navigation and pagination retain their existing tap and hold actions. On Home, Exit and Add use 24-unit glyphs, and light and battery use 22. Outer insets are 16 units and pagination gaps are 12. The slightly heavier Add glyph is documented with the asset source.

Test with `luajit tests/material-library-icons.lua patches/2-material-library-icons.lua /path/to/koreader icons/material-home`. The deployed files passed host-side tests using the mounted KOReader widgets. Physical appearance remains for Lucas to check. To restore the previous controls, disable `2-material-library-icons.lua` and restart Fern. The cover-grid patch can stay enabled.


## 🏠 Single-line library header and covers

The current Material library patch replaces the stock two-line branding and shortcut star with one centered 22-unit title. At Home the regular Noto Sans face uses KOReader’s lighter synthesized bold. Folder names use the original bold face. It displays **Home** at the configured home folder and the folder name below it. At Home, the top-left Material logout icon sends the same Exit event as the stock menu. In subfolders it navigates Home. Multi-select retains Home and Done, and holding the left icon keeps the folder menu. The footer reads **1 / 3** or the appropriate current/total count and preserves the empty-folder message and jump action.

The clean-grid patch fits square and landscape artwork without cropping and gives close-to-2:3 jackets a shared viewport size. The focus underline and its reserved space were removed. Explicit multi-selection still dims selected files. Six aspect ratios, mixed cached/loading covers, folders and orientation were tested with the pinned widgets.

All four files in this library and corner-control update matched the Mac sources on the Kobo. Originals and manifest are in `private/library-layout-20261208-190259/`. To restore the last visual setup, use those prior versions of both library patches and the audio player file, then remove the added Material logout SVG. See [plugin maintenance](plugin-maintenance.md) for the matching audio revision.

The library patch at `b67c206` requests one full-screen refresh after Fern first paints the library at launch. A pinned UIManager test observed a 1264 × 1680 full update and no extra full update when starting in a book or dialog, or navigating folders. The installed patch matched the Mac over SSH. To restore the previous title and refresh behavior, restore just `.adds/koreader/patches/2-material-library-icons.lua` from `private/library-wifi-20261208-191049/` and reopen Fern.

## 🔋 Battery and frontlight on library Home

The local library patch places Exit and Add on the left of the centered Home title. The sun sits on the right beside the battery. The sun opens KOReader’s native brightness and warmth popup through its `ShowFlDialog` event. These controls appear in the configured Home folder. The battery uses the existing firmware-corrected KOReader power interface, updates on charging/wake events and checks once per minute while Home is visible. The battery is painted by [KoboBatteryIcon.lua](../patches/KoboBatteryIcon.lua): the percentage inside (or icon only), red below 15%, green with a bolt while charging, and a question mark for an unavailable reading. See [the battery indicator notes](menu-redesign/theme-notes.md#battery-indicator-approved-december-9).

Commits `9fb8f73` and `3e09388` contain the controls and framed icons. The ARM test rendered the indicator, opened the real popup by tapping the sun and tested brightness and warmth independently with simulated power settings. The twelve runtime files matched their project copies on the Kobo over USB. The Kobo was ejected. The physical light response and final appearance remain for Lucas to check.

To revert only this batch, exit Fern and restore `patches/2-material-library-icons.lua` from `private/home-controls-20261208-192233/` under `.adds/koreader/`. Remove the eleven newly added SVGs listed with a null previous hash in that backup’s manifest. Reopen Fern.

The Home-only alignment update at `1739903` uses narrower outer tap areas and preserves folder navigation. At the Kobo’s portrait resolution an ARM render measured 54 pixels between Exit and the sun and 52 between the percentage and Add, with all icon centers aligned within a pixel. The single changed patch matched the Mac on the device over USB. To restore the previous arrangement without removing the controls, restore `patches/2-material-library-icons.lua` from `private/header-alignment-20261208-192532/` under `.adds/koreader/` and reopen Fern.

The current control order was installed from `ead711e`. A coordinate-tap test with the Kobo ARM widgets opened the Add menu and the native light popup at their new positions. Selection mode and folder navigation passed. The single changed patch matched the project copy over USB. To restore the previous order, restore `patches/2-material-library-icons.lua` from `private/header-order-20261208-192728/` under `.adds/koreader/` and reopen Fern.

### 🕒 Home clock and alignment

The centered clock uses KOReader's local 12/24-hour preference and a regular-weight 17-unit font. It updates on minute boundaries while Home is visible and realigns its timer after wake. Folders show their names. The current Home order is Exit, battery, centered clock, frontlight, and dark/light. A three-dot More button opens the stock Add/actions dialog from the lower right. The footer uses the same font as the clock and omits the four page-arrow controls. Light full-width dividers bound the grid. Folder navigation continues to use the standard buttons. Clock ticks refresh just the clock area. The cover grid still gets its full refresh when shown or changed. The pinned ARM widgets passed tap checks for Exit, frontlight, dark/light and More, and rendered the charging state, both dividers and all 11 covers. USB readback verified the two patch files and two new SVGs. Physical appearance and tap behavior remain for Lucas to check. To roll back this batch, restore the patch files from `private/exit-left-home-20261208-201351/` and remove `.adds/koreader/icons/material-home/more.svg` and `.adds/koreader/icons/material-home/theme.svg` with KOReader closed.

### 🖋️ Lucide Fine trial

Home and the audiobook mini-player use Lucide v0.468.0 with 1.6-unit outlines. Home coverage includes folder navigation, Up, selection, paging glyphs, and the battery and charging states. This trial includes matching 46-unit top and bottom bars, larger battery artwork, stronger dividers, and the native **Last read date** sort with reverse disabled. KOReader uses that sort throughout its file browser. The confirmed Kobo/KOReader pair is 6.0.279225 and v2026.07.1. All 43 device files matched USB readback. The physical icon choice is pending.

To restore just the previous icon style and keep the bar, Apps, and sort changes, restore the mounted player `miniicon.lua` from `private/lucide-apps-bars-sort-20261208-202714/`, use the Home patch from commit `a3ca9a0`, and use the Apps icon from `4e5449e`. The old Material SVGs remain installed. To undo the whole batch, use the same backup directory for the prior Home patch and NickelMenu files, and restore just the previous sort keys if newer reader settings have been saved. Reopen Fern after restoring its files. Restart the Kobo after changing the Apps icon or label.

## ⌛ Book opening and color

The [book-opening patch](../patches/2-book-opening-hourglass.lua) and Lucide hourglass were installed on KOReader v2026.07.1 and matched on USB readback. The icon is static because KOReader's document open blocks the UI loop. The patch changes the existing opening notice and retains its lifecycle. LuaJIT smoke checks covered normal and seamless opening and constructor restoration on an injected error. Lucas confirmed the hourglass on the Kobo after restarting and opening *Tides of Verdance*. Remove this patch and `icons/lucide-fine/hourglass.svg` to restore the stock notice.

The reader already had night mode and color rendering enabled. The night-mode framebuffer inversion maps the stock white background to black. A read-only check found all 11 cached covers in RGB24, and the custom crop preserves color. No color settings were changed.

Opening notice follow-up `6bfe12a` sizes the dialog to its localized text and hourglass, with a screen-relative cap. The replacement matched on SSH readback. Its physical fit needs a check after reopening Fern.

## 📚 Home and page controls follow-up

The [Sync alignment follow-up](#-sync-icon-alignment) restored the original circular arrows. **Grid layout** provides separate **Portrait** and **Landscape** controls for rows, columns, cover spacing and rounding, side margins, and crop tolerance. Landscape appearance values inherit portrait values until overridden. Hold a physical page button to go to the first or last page, including on Home. A short press advances one page as before. While narration plays or is paused with its player in front, the audiobook plugin takes the page buttons for audio first, unless that is switched off ([Page buttons while listening](menu-redesign/audio-dialogs.md)); this patch is unchanged and still handles every other press.

All nine runtime files matched via SSH on KOReader v2026.07.1. LuaJIT checks covered both grid orientations, regional clock refreshes, physical page-key event handling, two downloads, and first-open rotation. The e-ink appearance and physical key holds still need a device check.

To roll back, close Fern. Restore the six files in `private/kobo-home-followup-20261208-231849/previous.tar` under `.adds/koreader/`. Remove the three new files listed in that backup's `SHA256SUMS` but absent from `original.sha256`. The backup also holds the original sidecar of the book whose rotation was corrected. If reversing the rotation correction after further reading, restore only its rotation field to preserve newer progress. Reopen Fern.

## 🖥️ Launch refresh

The Home controls request the startup refresh on KOReader's first UI tick so it merges with the grid's initial paint. Storyteller continues to check for updates on Home and only rebuilds for a changed catalog or a newly available cover. Full refreshes for page changes still apply. LuaJIT tests covered startup scheduling and unchanged and changed catalog results. Both patch files matched SSH readback on v2026.07.1. Lucas still needs to check the physical e-ink refresh.

To roll back this change, close Fern and restore both patch files from `private/kobo-start-refresh-20261208-232057/previous.tar` under `.adds/koreader/`. Reopen Fern.

### 📐 Sync icon alignment

The first alignment pass used the center of the battery and percentage group. Lucas's photo showed that Sync still sat closer to the battery icon than to Exit. The follow-up uses the painted battery icon's center, recalculates when the percentage width changes, and preserves the Sync tap area. Tests cover 9%, 92%, and 100% in portrait and landscape with both layout directions. The installed patch matched SSH readback on v2026.07.1. The physical appearance still needs a check. To roll back, close Fern and restore `private/kobo-visible-sync-20261208-233235/2-material-library-icons.lua` to `.adds/koreader/patches/`.

## ⏱ Physical page-button timing

Lucas reported an apparent jump after a normal physical page turn. The Kobo logged page 895 and a saved audio-file offset of 214.222 seconds on close, with no button-event trace. A later read of the *Tides of Verdance* sidecar showed the previous saved position at the end (about 100%) and the current entry at page 7 (about 0.8%). The previous hold timer could run before a queued short release was processed after a slow redraw. A simulated 80 ms press during that delay jumped to the last Home page on the previous patch.

The reviewed patch decides on release using the actual press and release timestamps. A short tap turns one page and a hold of at least 550 ms jumps to the first or last page on release. The LuaJIT regression passes, including repeat suppression and the existing view and rotation guards. Future endpoint jumps log direction and press duration. Installed over Wi-Fi SSH and verified by SHA-256 readback. Reopen Fern before testing. To roll back, restore only `.adds/koreader/patches/2-physical-page-hold.lua` from `private/kobo-wifi-and-page-hold-kj81CU/previous.tar`.

## 🧭 Shared Home and reader controls

The layout trial targets the Libra Colour, model 390, firmware 6.0.279225 and KOReader kobov5 v2026.07.1. It builds on Kobo commit `2843cc4`. Home, selection and the open reader menu share the status bar. Wi-Fi and Bluetooth connection events refresh the changed status area, and the existing minute timer covers passive changes. Home Search opens inside the header. Select keeps the native batch actions, while Home More groups Screen, Advanced Screen, Select books and Network settings. Its Folder actions entry opens the native folder menu. Book dialog headers show a cover and author/source when available. Back to Home and Search Home both use the native reader close path, and Search Home opens the keyboard after Home appears.

The three implementation commits are `c276bfa` (controls and dialogs), `ef12247` (More and popup headers) and `5440437` (radio redraw). The pinned KOReader ZIP SHA-256 is `b20ec657a4abe745994590b7b1233c692909b8f4b4160643a4bd453622aba1e6`. The combined candidate passed the ARM Home and reader, popup, selection, catalog and transfer fixtures. The radio fixtures exercised external Wi-Fi changes and the installed audiobook version's reconnect APIs with simulated services. The ARM renders were compared to the approved gallery. The Mac verified the live model and all 45 layout files in the [December 9 USB transfer](usb.md#-december-9-combined-transfer). E-ink and audio checks remain pending.

The transfer set is the 45 paths in `git diff --name-only 2843cc4 5440437`. All are Fern user patches and icons. Six paths replace existing files and 39 are added. The combined transfer matched all six live originals to the canonical preimages and confirmed the 39 additions were absent. Roll back the `layout` component using the [combined backup](usb.md#-december-9-combined-transfer) while KOReader is closed. Recheck the baseline before upgrading KOReader or changing the audiobook reconnect APIs.

After deployment, check portrait and landscape Search, Home More and native selection actions, Page buttons, e-ink repaint, 100% charging, AirPods audio and wake. In the reader, try Back to Home and Search Home with an accepted server bookmark, a remotely changed bookmark and Wi-Fi off. Reopen the book to check local position and confirm that only Search Home opens the keyboard.
