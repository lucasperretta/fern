# 📖 Reading display

Install receipts, rollback directories and device-check notes for the changes below are kept in the maintainer's private records.

## 💤 Sleep cover and clean reading screen

- **Sleep and footer (native settings).** Set `screensaver_type="cover"`, `screensaver_show_message=false`, `reader_footer_mode=0`, `footer.lock_tap=true` and `footer.reclaim_height=true`. In a book, the controls live under **Settings → Screen → Sleep screen** and **Settings → Status bar**.
- **Book cover cropping.** Under **Settings → Screen → Sleep screen**, choose **Match Home** (default), **Always crop** or **Never crop**. In a book, **Always crop this book** overrides the general choice. Turn it off to follow the general choice again. The [user patch](../patches/2-sleep-screen-crop.lua) applies only after KOReader chooses the current or last book’s cover. Hidden covers stay hidden. Custom and random wallpapers, shutdown, the listening lock screen and the cached artwork stay unchanged.
- **Match Home** uses the portrait **Cover crop tolerance** (12% by default) because KOReader displays covers in portrait even after reading in landscape. Fern compares the fraction of each dimension that would remain after scaling to fill the screen, rounded to pixels as on Home. A 2∶3 cover on the Libra Colour loses about 11.4% of its height, split between the top and bottom. A cover over the limit keeps the existing fit, including any stretch and border settings. **Always crop** skips the limit. KOReader still handles rotation.
- **Upper-left symbol (local user patch).** [Hide EPUB rendering indicators](../patches/2-hide-epub-render-indicators.lua) goes under `.adds/koreader/patches/`. It clears the renderer’s four status-icon mappings. The EPUB layout process and audiobook controls continue working. Remove this one file to restore the drawings.
- **Loading bar (local user patch).** [The loading bar](../patches/2-fern-loading-bar.lua) and its shared module [FernLoadingBar.lua](../patches/FernLoadingBar.lua) draw a book's loading waits as one bar on the screen's top edge: full width, 14 px, square ends, no box or text, the Fern accent (when available, else `#176343`) over a light grey track (`#E1E8E4`). It replaces the renderer's black load and re-render bar in the upper-left corner (same values and 2 s delay; at most one strip refresh a second) and follows the audiobook player's loading line (filled from its count, sliding without one). Text notices stay as they are: the Bluetooth wait with its Cancel, the narration voice's "Starting…, please wait" and slow-synthesis notices, Storyteller sync and Find. The **Opening** book card shows saved reading progress. The loading bar stays hidden until the card closes. Once done, the strip is repainted and gets a regional `flashui` as the last refresh of that repaint, never merged with the page's refreshes, so it never becomes a full-screen flash or a wider band and no ghost stays (also with Avoid mandatory black flashes on); at the periodic full refresh the strip rides on the page's own flash. The bar leaves double tap as the reader set it. At night the fill keeps the accent and the track turns dark with the page. Remove `2-fern-loading-bar.lua` to restore the stock bar. Tests: `tests/fern-loading-bar.lua`.
- **Chapter title (plugin change).** The [chapter-title diff](../patches/audiobook-v0.6.20-chapter-titles.patch) applies inside `audiobook.koplugin/` with `patch -p1` on the v0.6.20 baseline; the plugin fork already contains it. It corrects the nested NCX table-of-contents scan in `epubmediaoverlay.lua` and the chapter title display in `audiobookplayer.lua`. The fallback hides HTML-style filenames during read-along; a human-written label ending in that extension would also be suppressed.

No KOReader core fork is involved.

## ✨ Clean page after menus

When a menu, dialog, sheet or the panel closes over an open book, the [close-refresh patch](../patches/2-reader-close-refresh.lua) adds one full (flashing) refresh of the whole screen, so the page comes back without ghosting. It joins the frame that repaints the page and waits through nested dialogs and close-and-replace actions (the panel closing to open a sheet), so the page flashes once, after the last close. Menus, sheets and dialogs that ask for a choice flash, and so does a notice without a timeout that the reader taps or keys away; notices that close by themselves or by code stay quiet.

These never flash: toasts, timed notices (even when tapped away), notices closed by code (such as narration starting or headphones connecting; a pending flash runs when one goes away), the keyboard, the sleep screen (stock refreshes the whole screen on wake, so a dialog that closed while it was up leaves no flash for later), the narration player showing, hiding, minimizing or rebuilding, any overlay marked `fern_no_close_flash`, a book being closed, and Home (the [cover grid](#-cover-grid) has its own refresh). Sentence changes, seeks and page turns are not closes and keep their partial refreshes. The volume indicator is not a window either: each change keeps its fast refresh, and when it hides in a book it asks for the same full refresh of the page ([volume indicator](menu-redesign/corner-player.md#-volume-indicator)). Delete the patch to return to stock close refreshes. Test with `tests/kobo-reader-close-refresh.lua`, which drives the stock window stack.

## 💡 Frontlight on the Libra Colour

At Home or in a book, open the panel, then **Settings → Screen → Frontlight**. **Toggle** switches the light, **Brightness** sets its intensity and **Warmth** adjusts its color temperature. Stock v2026.07.1 defaults to reading the startup light level from Kobo Home, so the reader can start with the light off. [Stock frontlight dialog](https://github.com/koreader/koreader/blob/v2026.07.1/frontend/ui/widget/frontlightwidget.lua) · [Startup defaults](https://github.com/koreader/koreader/blob/v2026.07.1/defaults.lua)

## 📄 Whole-sentence pagination

See [Whole narration cues](sentence-pagination.md): the whole-cue renderer keeps ordinary paragraphs, and its toggle is **Keep narrated sentences on one page**.

## 🟨 Narration highlight

The plugin fork adds an optional yellow highlight style.

| File | Local change |
|---|---|
| `highlightmanager.lua` | Draws the yellow sentence overlay through KOReader’s native highlighter and requests a color-capable partial refresh on the affected region. With a menu, sheet or dialog open over the page, the refresh leaves that window out, so it does not flash. A page turn during narration still refreshes the whole screen, window included. |
| `menubuilder.lua` and `main.lua` | Add **Yellow background** to the original styles and show the selected style in General settings. |

With a book open, use **Audio → Narration settings → General settings → Highlight style**. Choose **Background** for the original gray or **Yellow background** for the local style. The highlight control works independently of pagination. **Audio → Surrounding text** sets how visible the text around the narrated sentence stays (see [audio dialogs](menu-redesign/audio-dialogs.md)); while it dims the page, it replaces the sentence background. See the [plugin maintenance guide](plugin-maintenance.md) for the plugin source and tests.

**Audio → Dim text** sits below **Surrounding text**. **All around** (the default) dims everything in the reading area except the spoken sentence. **Only ahead** dims the rest of its last line to the right and the lines below it, stopping above the reading footer. Text already read stays at full strength as narration advances. Both modes use the same visibility, initially 40%. At 100% the usual highlight style applies.

On the same line, **Only ahead** refreshes the strip between the old and new sentence ends. Across lines it refreshes the full width between those lines, including both ends. Changing modes repaints the reading area. Sentence changes never count toward the periodic full flash. The plugin’s `tests/kobo-aligned-focus.lua` checks both masks and refresh coverage.

### Daytime narration refresh trial

**Audio → Narration settings → General settings → Daytime narration refresh trial** starts off. When on, it substitutes the stock regional framebuffer method after UIManager processes the original partial request, for eligible grayscale cue changes in Light mode on the same painted text page. The normal cadence, flash promotions, merges and dithering stay in place. The two grayscale scans each cover at most one eighth of the screen and run only on candidate cues. No timer or global e-ink preference is added. Uncheck it to return to stock dispatch. If **Avoid mandatory black flashes in UI** already maps the cue to UI, both settings can use the same waveform. The [runtime patch](../patches/koreader-v2026.07.1-daytime-narration.patch) carries the pinned KOReader UIManager change.

To compare, use an aligned book with plain text in Light mode and play the same short passage and the following page turn with the trial off and on, keeping the same dim, frontlight and full-refresh rate.

## 🛠 Reader preferences

- **Paragraphs.** Keep the publisher's paragraphs. The stock half-em spacing tweak adds vertical separation between paragraphs. In an open EPUB, choose **Text → Typography & styles → Style tweaks → Paragraphs → Spacing between paragraphs → Spacing between paragraphs (half)**. Tap for the open book. Hold to change the global default.
- **Font.** Four unmodified e-ink Bookerly faces from the [Amazon typeface package](https://developer.amazon.com/en-US/alexa/branding/echo-guidelines/identity-guidelines/typography) go under `/mnt/onboard/fonts/` for personal use. Set `cre_font` globally; a book that already saved another face needs its own `font_face` changed. Font binaries stay outside Git and the software bundle.
- **Menus.** `show_bottom_menu=false` switches off **Auto-show bottom menu**. The bottom edge still opens typesetting controls. The [menu order files](../settings/) set the order of the native menus.
- **Rotation.** The screen used to rotate when a book opened or closed. The fix is KOReader's own **Keep current rotation across views** setting, stored as `lock_rotation = true`, which keeps the active orientation between Home and a book. It is a setting, not a patch, so a fresh install needs it switched on again.
- **Library.** Fern sets `filemanager_display_mode` to `mosaic_image` at startup if needed. History and Collections keep their own settings.
- **Kobo Home.** NickelMenu supports text labels for individual commands: ▶ Start SSH, ■ Stop SSH and ▤ Fern. See the [SSH entries](../ssh/local-ssh) and the [reader entry](../nickelmenu/koreader). All three symbols exist in the firmware font set.

## 📚 Cover grid

On Home, **Settings → Library → Cover grid layout** has separate **Portrait** and **Landscape** pages for columns (2–8), rows (2–8), cover spacing (0–24), side margins (0–48) and crop tolerance (0–30%, default 12%). Landscape spacing, margins and crop tolerance inherit portrait values until overridden. Spacing scales with the screen. Portrait starts at 4 × 3, landscape at 5 × 2. Saved row and column values from the stock picker still apply. Set both dimensions here. **File browser settings** retains its other options and shares these dimensions. Default spacing is 8 and side margin is 16. Vertical and horizontal swipes both turn pages by default. Book covers on Home have square corners.

These two **Cover grid layout** options are on by default in both orientations.

- [**Show current book**](../patches/FernCurrentBook.lua) gives the last book opened the first row on page one if its file is on Home. Its cover keeps its original proportions without cropping. The book appears only once, and later pages keep all their rows. The title and author each get up to two lines, with an ellipsis on overflow. The title uses bold italic serif text. Fern draws a warm tint from the cover when it meets the contrast target. Author ink starts at 70% and increases as needed for 5:1 contrast in color and grayscale. Search and Select books use the regular cover grid.
- [**Hardcover**](../patches/FernHardcover.lua) adds depth to book covers and Home ledges. It fits the binding within each cover’s existing space. The Book cover viewer shows it in the fitted view, then uses the original artwork when you zoom or rotate it. The Sleep screen and OPDS streaming keep their original artwork display. Turn Hardcover off for flat covers and the original ledges.

The [cover grid patch](../patches/2-clean-library-grid.lua) removes the stock folded corners, cover frames, badges and progress marks. It center-crops covers that can fill a 2:3 viewport within the crop tolerance; at 0% covers fit without cropping. Square and landscape artwork fits without cropping. The custom spacing applies between covers on both axes, and a separate setting controls the left and right margins. The grid is vertically centered between the bars, with a stable row origin when the last page is short. At tall row counts, narrower covers are centered in their columns so all configured rows fit. Explicit multi-selection still dims selected files. A stock file-browser setting removes the parent-folder tile. New Home downloads use the current rotation on first open when the EPUB has no saved orientation.

The [label patch](../patches/2-exit-options-label.lua) and menu order files place a one-tap **Exit** before **Exit options** in the native main menu. The direct action uses KOReader's stock exit callback, and the submenu keeps the other exit actions.

For updates, rerun:
- `luajit tests/clean-library-grid.lua patches/2-clean-library-grid.lua /path/to/koreader <dir containing assets/>` (`tests/run-host.sh` sets this up)
- `luajit tests/menu-order.lua settings /path/to/koreader/frontend patches/2-exit-options-label.lua`

## 🎨 Home backgrounds

Under **Settings → Library**, **Home background** defaults to Wood and also offers Off, 72 paper patterns and **Solid colors & grain**. The background extends to every edge behind the status bar and Home footer. Other folders keep their own background.

**Show shelves** adds ledges under regular rows of covers, leaving the current book’s separate row clear. Shelves are on by default. **Shelf style** offers Wood (the default) and Grayscale, both with inset ends. Short covers rest on the ledge. Night mode hides the artwork but keeps the row sizes.

In **Shelf style**, choose **Wood color** and **Grain visibility** for Wood. The defaults are **Muted oak** and **Clear**, with slight differences in color and natural grain between ledges. **Shelf angle** defaults to **Deeper** and is available with **Hardcover** on. Books rest halfway across the ledge depth. Hardcover uses soft ivory pages and slightly raises the Reading progress and download ribbons.

Fern reads the previous `library_home_background` preset without rewriting it, preserving the material and grain. Earlier shelf variants use inset ends. Changing the background keeps the shelf choices in `library_show_shelves` and `library_shelf_style`. Turning off shelves keeps the background.

The package targets KOReader v2026.07.1: the [grid user patch](../patches/2-clean-library-grid.lua), [menu order](../settings/filemanager_menu_order.lua), and [artwork and catalog](../assets/home-backgrounds/) go under the reader's patches, settings and assets directories. The [generators](../source/) stay on the Mac. The grid test above covers 84 portrait and landscape configurations, shelf positions, short-cover alignment, missing artwork and Night mode.

## 📊 Reading progress on Home covers

**Settings → Library → Reading progress** toggles a single ivory ribbon in the upper right of each local book on Home. It shows the percentage as text. A finished book has a check inside a seal. The current book and books in the Home folder view use the same ribbon. Books with no saved reading progress show **To read** on two lines. Storyteller uses a matching ivory download badge for available, queued and downloading books. During a download, the badge shows only the percentage. The switch defaults to on and carries over earlier progress display choices. Changing it saves `fern_home_progress`. The [user patch](../patches/2-fern-home-progress.lua) reuses cached progress and reads missing values after painting. See [the host tests](../tests/fern-home-progress.lua).

## 🏠 Home layout

Home and the open reader share one status bar ([kobo-status-bar.lua](../patches/kobo-status-bar.lua)). The battery indicator, Wi-Fi and Bluetooth are on the left, preceded by a Home button in a book. The clock is centered. The right side has light/dark, Orbit for rotation and Search. Orbit tilts the reader glyph when rotation is automatic. In a book, the Home icon changes to a return arrow when the panel opens. The bold serif clock updates on minute boundaries, refreshing the old and new digits while AM/PM and the status icon keep their positions. New Fern installs default to AM/PM. Updates keep the existing time format. Turn off **Settings → Language, time & units → Time and date → 12-hour clock** for 24-hour time. Fern remembers the choice across launches. Wi-Fi and Bluetooth events refresh the changed status area, and the minute timer covers passive changes. Search opens inside the header and filters by title, author and series; in the reader, Search Home returns to Home through the native close path and then opens the keyboard.

Tap the clock on Home or above the panel in a book to open the [clock popup](../patches/KoboClockPopup.lua). It uses the current theme and shows the time, day of the week, date and current month. Weeks start on Monday and today is highlighted. Tap **×** or outside the popup to close it.

The USB trident appears while Fern has a pending USB storage prompt from a computer. It stays hidden during charging. A small dot at the lower-right of Bluetooth shows an active audio connection. Catalog sync, downloads, the Sleep timer and optional SSH startup use a fixed status icon for five seconds. A catalog sync failure stays for ten seconds so you can tap it for details. Expiry repaints just the icon area.

The battery is painted by [KoboBatteryIcon.lua](../patches/KoboBatteryIcon.lua): the percentage inside (or icon only), red below 15%, green with a bolt while charging, and a question mark for an unavailable reading. It uses the firmware-corrected KOReader power interface. See [the battery indicator notes](menu-redesign/theme-notes.md#battery-indicator-approved-december-9).

The Home footer ([kobo-bottom-panel.lua](../patches/kobo-bottom-panel.lua)) has Up and More at the left, a centered page count such as **4** of 18 when there is more than one page, and Sort, Cloud and Sync at the right (see [Storyteller on Home](library-sync.md#-storyteller-on-fern-home)). The Tiles icon opens More, which groups Select books, Screen settings, Network settings and Folder actions. In selection mode the footer shows Cancel and Actions, which opens the native batch actions. Book dialog headers show a cover and author or source when available. Folders show their names, and folder navigation keeps the standard buttons.

The status bar and Home footer use matching monochrome **Round** controls without dividers. The rounded press background follows the icon on the status bar, Home footer and panel, with the same touch targets. The status bar takes the rail’s fill and full-width separator while the panel is open. More uses three dots on the panel rail. The compact battery indicator keeps its charge colors. Wi-Fi and Bluetooth show a black icon when connected, gray while on but disconnected or connecting, and a crossed-out icon when off or unavailable. The Wi-Fi icon shows connection state only. Fern does not infer signal strength.

[Fern’s Round drawings](../icons/lucide-fine/SOURCE.txt) share a visual weight. The Lucide v0.468.0 drawings use a 1.6-unit stroke. The earlier [Material Round set](../icons/material-home/SOURCE.txt) stays in the repository for reference. Home uses KOReader's native **Last read date** sort with reverse disabled.

At launch the Home controls request one full-screen refresh on KOReader's first UI tick, merged with the grid's first paint. Storyteller checks for catalog updates on Home and rebuilds only for a changed catalog or a newly available cover. The cover grid gets a full refresh when shown or changed.

Test with `luajit tests/material-library-icons.lua patches/2-material-library-icons.lua /path/to/koreader icons/lucide-fine`, plus the status bar tests (`tests/kobo-status-bar-*.lua`) and the Home sheet test (`tests/kobo-home-sheets.lua`). `tests/run-host.sh` runs them all.

## ⏱ Physical page buttons

Hold a physical page button for at least 550 ms to go to the first or last page, including on Home; a short press turns one page. [The page-hold patch](../patches/2-physical-page-hold.lua) decides on release from the actual press and release timestamps, so a slow redraw cannot turn a short press into a jump. It suppresses key repeats and keeps the existing view and rotation guards. Endpoint jumps log direction and press duration. While narration plays or is paused with its player in front, the audiobook plugin takes the page buttons for audio first unless that is switched off ([Page buttons while listening](menu-redesign/audio-dialogs.md)). Test with `tests/kobo-physical-page-hold.lua`.

## ⌛ Book opening and color

The [book-opening patch](../patches/2-book-opening-hourglass.lua) replaces KOReader's "Opening file" notice with the **Opening** book card and keeps the notice's lifecycle:

- **Look.** Fern's popup frame (edge, radius, offset shadow, white fill), centred, 960 px wide on the 1264 × 1680 Kobo and scaled with the shorter side. The cover in the popup's book-header slot (132 × 181), then "Opening" in the theme's label token (30 px bold), the title in the serif bold (54 px on 62 px lines, two lines at most, then an ellipsis) and the author in muted sans (38 px). A 14 px bar below the text shows reading progress. 286 px tall with a one-line title, 348 with two. A still clock (Lucide "clock", `kobo-popup-icons/opening-clock.svg`, in the muted token #525849) sits in the top-right corner: 36 px, its right edge at the content's right edge, centred on the "Opening" row. The label row reserves its width, and the title starts 11 px below it (maintainer decision, 2026-12-13).
- **Fallbacks.** No book info (a book Home hasn't indexed yet) or no cover: no cover slot. No title: the file name without its extension. No author: the line drops. A failing book-info read counts as no info. A missing or failing clock icon leaves the card as it was without it. If the card can't be built, the notice is the earlier hourglass notice ("Opening book…", `icons/lucide-fine/hourglass.svg`).
- **One paint.** KOReader's document open blocks the UI loop, so the card gets stock's single forced repaint: one `ui` refresh of the card and its shadow, dithered when a cover shows (as the Continue-reading card). The reader's `full` refresh covers it. A seamless reload keeps stock's invisible notice. No Cancel is possible: the wait is inside the book engine.
- **Night and colors.** Night mode inverts the card; the cover keeps its colors. Without Keep palette hues the label paints its gray, as the popup header rule does; with it, the accent. In grayscale the label is the token's gray.
- **Cover decode.** The cover comes from the panel's two-book cover cache (`kobo-menu-screens.lua`, `package.loaded.kobo_book_info`), so Home's last book and the open book cost nothing. Another book's cover is decoded before the first paint. Every open logs `Fern opening card: shown in N ms (book info M ms, cover cached | cover decoded | no cover | …)`. When an uncached decode takes longer than 100 ms, later opens in that session skip uncached covers and show the title and author only.
- **Reading progress.** The book card reads the saved position through Home’s progress helper before the first paint. Unopened books show an empty track. Completed books show a full bar. Engine updates leave this bar alone.

Remove this patch to restore the stock notice. Tests: `tests/book-opening-card.lua`, `tests/fern-loading-bar.lua` (the slot's lifecycle); renders: `tests/menu-render/scene-opening-card.lua`.

Night mode and color rendering are enabled. The night-mode framebuffer inversion maps the stock white background to black. Cached covers are RGB24, and the custom crop preserves color.
