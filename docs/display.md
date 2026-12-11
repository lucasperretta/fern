# 📖 Reading display

Install receipts, rollback directories and device-check notes for the changes below are kept in the maintainer's private records.

## 💤 Sleep cover and clean reading screen

- **Sleep and footer (native settings).** Set `screensaver_type="cover"`, `screensaver_show_message=false`, `reader_footer_mode=0`, `footer.lock_tap=true` and `footer.reclaim_height=true`. In a book, the controls live under **More → Settings → Screen → Sleep screen** and **More → Settings → Status bar**.
- **Upper-left symbol (local user patch).** [Hide EPUB rendering indicators](../patches/2-hide-epub-render-indicators.lua) goes under `.adds/koreader/patches/`. It clears the renderer’s four status-icon mappings. The EPUB layout process and audiobook controls continue working. Remove this one file to restore the drawings.
- **Mini-player title (plugin change).** The [chapter-title diff](../patches/audiobook-v0.6.20-chapter-titles.patch) applies inside `audiobook.koplugin/` with `patch -p1` on the v0.6.20 baseline; the plugin fork already contains it. It corrects the nested NCX table-of-contents scan in `epubmediaoverlay.lua` and the compact title display in `audiobookplayer.lua`. The fallback hides HTML-style filenames in the compact aligned player; a human-written label ending in that extension would also be suppressed.

No KOReader core fork is involved.

## ✨ Clean page after menus

When a menu, dialog, sheet or the panel closes over an open book, the [close-refresh patch](../patches/2-reader-close-refresh.lua) adds one full (flashing) refresh of the whole screen, so the page comes back without ghosting. It joins the frame that repaints the page and waits through nested dialogs and close-and-replace actions (the panel closing to open a sheet), so the page flashes once, after the last close. Menus, sheets and dialogs that ask for a choice flash, and so does a notice without a timeout that the reader taps or keys away; notices that close by themselves or by code stay quiet.

These never flash: toasts, timed notices (even when tapped away), notices closed by code (such as narration starting or headphones connecting; a pending flash runs when one goes away), the keyboard, the sleep screen (stock refreshes the whole screen on wake, so a dialog that closed while it was up leaves no flash for later), the narration player showing, hiding, minimizing or rebuilding, any overlay marked `fern_no_close_flash`, a book being closed, and Home (the [cover grid](#-cover-grid) has its own refresh). Sentence changes, seeks and page turns are not closes and keep their partial refreshes. A dialog over the expanded narration player does not flash, because the player covers the page. Delete the patch to return to stock close refreshes. Test with `tests/kobo-reader-close-refresh.lua`, which drives the stock window stack.

## 💡 Frontlight on the Libra Colour

In a book, open the panel, then **More → Settings → Screen → Frontlight** (on Home: **Settings → Screen → Frontlight**). **Toggle** switches the light, **Brightness** sets its intensity and **Warmth** adjusts its color temperature. Stock v2026.07.1 defaults to reading the startup light level from Kobo Home, so the reader can start with the light off. [Stock frontlight dialog](https://github.com/koreader/koreader/blob/v2026.07.1/frontend/ui/widget/frontlightwidget.lua) · [Startup defaults](https://github.com/koreader/koreader/blob/v2026.07.1/defaults.lua)

## 📄 Whole-sentence pagination

See [Whole narration cues](sentence-pagination.md): the whole-cue renderer keeps ordinary paragraphs, and its toggle is **Keep narrated sentences on one page**.

## 🟨 Narration highlight

The plugin fork adds an optional yellow highlight style.

| File | Local change |
|---|---|
| `highlightmanager.lua` | Draws the yellow sentence overlay through KOReader’s native highlighter and requests a color-capable partial refresh on the affected region. |
| `menubuilder.lua` and `main.lua` | Add **Yellow background** to the original styles and show the selected style in General settings. |

With a book open, use **Audio → Narration settings → General settings → Highlight style**. Choose **Background** for the original gray or **Yellow background** for the local style. The highlight control works independently of pagination. **Audio → Surrounding text** sets how visible the text around the narrated sentence stays (see [audio dialogs](menu-redesign/audio-dialogs.md)); while it dims the page, it replaces the sentence background. See the [plugin maintenance guide](plugin-maintenance.md) for the plugin source and tests.

### Daytime narration refresh trial

**Audio → Narration settings → General settings → Daytime narration refresh trial** starts off. When on, it substitutes the stock regional framebuffer method after UIManager processes the original partial request, for eligible grayscale cue changes in Light mode on the same painted text page. The normal cadence, flash promotions, merges and dithering stay in place. The two grayscale scans each cover at most one eighth of the screen and run only on candidate cues. No timer or global e-ink preference is added. Uncheck it to return to stock dispatch. If **Avoid mandatory black flashes in UI** already maps the cue to UI, both settings can use the same waveform. The [runtime patch](../patches/koreader-v2026.07.1-daytime-narration.patch) carries the pinned KOReader UIManager change.

To compare, use an aligned book with plain text in Light mode and play the same short passage and the following page turn with the trial off and on, keeping the same dim, frontlight and full-refresh rate.

## 🛠 Reader preferences

- **Paragraphs.** Keep the publisher's paragraphs. The stock half-em spacing tweak adds vertical separation between paragraphs. In an open EPUB, choose **Text → Typography & styles → Style tweaks → Paragraphs → Spacing between paragraphs → Spacing between paragraphs (half)**. Tap for the open book. Hold to change the global default.
- **Font.** Four unmodified e-ink Bookerly faces from the [Amazon typeface package](https://developer.amazon.com/en-US/alexa/branding/echo-guidelines/identity-guidelines/typography) go under `/mnt/onboard/fonts/` for personal use. Set `cre_font` globally; a book that already saved another face needs its own `font_face` changed. Font binaries stay outside Git and the software bundle.
- **Menus.** `show_bottom_menu=false` switches off **Auto-show bottom menu**. The bottom edge still opens typesetting controls. The [menu order files](../settings/) set the order of the native menus.
- **Rotation.** The screen used to rotate when a book opened or closed. The fix is KOReader's own **Keep current rotation across views** setting, stored as `lock_rotation = true`, which keeps the active orientation between Home and a book. It is a setting, not a patch, so a fresh install needs it switched on again.
- **Library.** The Cover browser's mosaic mode with cover images is stored as `filemanager_display_mode=mosaic_image`.
- **Kobo Home.** NickelMenu supports text labels for individual commands: ▶ Start SSH, ■ Stop SSH and ▤ Fern. See the [SSH entries](../ssh/local-ssh) and the [reader entry](../nickelmenu/koreader). All three symbols exist in the firmware font set.

## 📚 Cover grid

On Home, **Settings → Library → Cover grid layout** has separate **Portrait** and **Landscape** pages for columns (3–8), rows (2–8), cover spacing (0–24), side margins (0–48), corner rounding (0–18), crop tolerance (0–30%, default 12%) and optional vertical swipes. Landscape values inherit portrait values until overridden. Spacing and rounding are scaled for the screen. Portrait starts at 4 × 3, landscape at 5 × 2. Saved row and column values from the stock picker still apply. Default spacing is 8, side margin is 16 and rounding is 4. Vertical and horizontal swipes both turn pages by default. Set rounding to 0 for square corners.

The [cover grid patch](../patches/2-clean-library-grid.lua) removes the folded corners, cover frames, badges and progress marks. It center-crops covers that can fill a 2:3 viewport within the crop tolerance; at 0% covers fit without cropping. Square and landscape artwork fits without cropping. The custom spacing applies between covers on both axes, and a separate setting controls the left and right margins. The grid is vertically centered between the bars, with a stable row origin when the last page is short. At tall row counts, narrower covers are centered in their columns so all configured rows fit. Explicit multi-selection still dims selected files. A stock file-browser setting removes the parent-folder tile. New Home downloads use the screen rotation on first open when the EPUB has no saved orientation.

The [label patch](../patches/2-exit-options-label.lua) and menu order files place a one-tap **Exit** before **Exit options** in the native main menu. The direct action uses KOReader's stock exit callback, and the submenu keeps the other exit actions.

For updates, rerun:
- `luajit tests/clean-library-grid.lua patches/2-clean-library-grid.lua /path/to/koreader <dir containing assets/>` (`tests/run-host.sh` sets this up)
- `luajit tests/menu-order.lua settings /path/to/koreader/frontend patches/2-exit-options-label.lua`

## 🎨 Home backgrounds

**Settings → Library → Home background** offers Off (the default), 72 patterns and shelf presets. Grayscale and Wood shelves each come with standard and Inset ledges with softly beveled ends, smooth or **Grain** back panels, and **Wood shelves · white** pairs a pure white panel with the inset wooden ledges. Inset moves only the ledge ends inward and keeps the same grid widths, side margins and cover positions. Short covers sit on the ledge. Each ledge is followed by clear space equal to one ledge height before the next row; horizontal measurements stay fixed, so dense layouts may fit shorter covers. Patterns fill the Home cover grid with a centered crop. Other folders use their regular background. Night mode hides the shelf artwork and keeps the row sizes, but short covers are no longer aligned to the ledge, so they can sit higher in their cells. The saved choice is `library_home_background`.

The package targets KOReader v2026.07.1: the [grid user patch](../patches/2-clean-library-grid.lua), [file manager menu order](../settings/filemanager_menu_order.lua), and [artwork and catalog](../assets/home-backgrounds/) go under the reader's patches, settings and assets directories. The [generators](../source/) stay on the Mac. The grid test above covers 84 portrait and landscape configurations, shelf positions, short-cover alignment, missing artwork and dark mode. Select Off to remove the background.

## 🏠 Fern Home layout

Home and the open reader share one status bar ([kobo-status-bar.lua](../patches/kobo-status-bar.lua)). From the left: battery, Wi-Fi and Bluetooth (the reader adds a Home button first); the clock in the center; then light/dark, rotation lock and Search on the right. The clock follows KOReader's 12/24-hour preference, updates on minute boundaries and refreshes only its own area. Wi-Fi and Bluetooth events refresh the changed status area, and the minute timer covers passive changes. Search opens inside the header and filters by title, author and series; in the reader, Search Home returns to Home through the native close path and then opens the keyboard.

The battery is painted by [KoboBatteryIcon.lua](../patches/KoboBatteryIcon.lua): the percentage inside (or icon only), red below 15%, green with a bolt while charging, and a question mark for an unavailable reading. It uses the firmware-corrected KOReader power interface. See [the battery indicator notes](menu-redesign/theme-notes.md#battery-indicator-approved-december-9).

The footer ([kobo-bottom-panel.lua](../patches/kobo-bottom-panel.lua)) has Up and More at the left, the page count in the center when there is more than one page, and Sort, Cloud and Sync at the right (see [Storyteller on Fern Home](library-sync.md#-storyteller-on-fern-home)). More groups Select books, Screen settings, Network settings, Advanced screen settings and Folder actions. In selection mode the footer shows Cancel and Actions, which opens the native batch actions. Book dialog headers show a cover and author or source when available. Folders show their names, and folder navigation keeps the standard buttons.

Icons are Lucide v0.468.0 with 1.6-unit outlines ([icons/lucide-fine](../icons/lucide-fine/)). The earlier [Material Round set](../icons/material-home/SOURCE.txt) stays in the repository for reference. Home uses KOReader's native **Last read date** sort with reverse disabled.

At launch the Home controls request one full-screen refresh on KOReader's first UI tick, merged with the grid's first paint. Storyteller checks for catalog updates on Home and rebuilds only for a changed catalog or a newly available cover. The cover grid gets a full refresh when shown or changed.

Test with `luajit tests/material-library-icons.lua patches/2-material-library-icons.lua /path/to/koreader icons/lucide-fine`, plus the status bar tests (`tests/kobo-status-bar-*.lua`) and the Home sheet test (`tests/kobo-home-sheets.lua`). `tests/run-host.sh` runs them all.

## ⏱ Physical page buttons

Hold a physical page button for at least 550 ms to go to the first or last page, including on Home; a short press turns one page. [The page-hold patch](../patches/2-physical-page-hold.lua) decides on release from the actual press and release timestamps, so a slow redraw cannot turn a short press into a jump. It suppresses key repeats and keeps the existing view and rotation guards. Endpoint jumps log direction and press duration. While narration plays or is paused with its player in front, the audiobook plugin takes the page buttons for audio first unless that is switched off ([Page buttons while listening](menu-redesign/audio-dialogs.md)). Test with `tests/kobo-physical-page-hold.lua`.

## ⌛ Book opening and color

The [book-opening patch](../patches/2-book-opening-hourglass.lua) replaces the opening notice with a Lucide hourglass and keeps its lifecycle. The dialog sizes to its localized text and hourglass, with a screen-relative cap. The icon is static because KOReader's document open blocks the UI loop. Remove this patch and `icons/lucide-fine/hourglass.svg` to restore the stock notice.

Night mode and color rendering are enabled. The night-mode framebuffer inversion maps the stock white background to black. Cached covers are RGB24, and the custom crop preserves color.
