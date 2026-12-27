# 📚 Kobo menu redesign

The maintainer accepted the final look, and the panel shipped in Fern 0.1. This folder holds the approved design, its action inventory and its plan. For the screens as they are today, see the [design reference](../agents/design-reference.md).

## 🗺️ Start here

- Open [the interactive gallery](gallery.html) locally to try Home, an EPUB, a PDF, selection, cancel, Retry, and the Choose a device dialog. Use [the full visual atlas](complete-preview.html) to browse, search or enlarge any of the 473 design sheets, including subscreens.
- [The full plan](FULL-PLAN.md) lists 450 nonempty destinations, conditional actions and native value editors. The counts differ because the atlas also shows worked examples and different states. [Context actions](actions-map.md) and [audio dialogs](audio-dialogs.md) specify the callbacks and state transitions behind those screens.
- The lookup data is checked in. [Panel inventory](inventory.json) maps menu IDs to their source and destination. [Nested settings](nested.json), [additional native controls](supplement.json) and [format choices](format-choices.json) cover submenus and the 24 EPUB and 34 fixed-layout controls. [Context actions](actions.json) and [headphone states](headphones.json) complement that map. Generated names, counts, books and headphones in the preview are examples. Use live KOReader objects in the implementation.

## 🎨 Decisions to preserve

- Large top-panel titles such as **Library** sit 4 px below the approved gallery baseline at the 568 px preview width (approved). The offset applies to the title text only, in the panel's design units; the left alignment and the approved header geometry (height, divider, controls and first row) stay. The maintainer declined a further title-spacing change on 2026-12-09.
- The panel replaces KOReader's top menu at Home and in a book (maintainer decision, 2026-12-09). On Home, either swipe edge opens the same opaque panel attached to the top status bar; in a book, either edge opens the book panel. From the top edge the panel opens while the finger still moves down, on Home as in a book, so a slow drag opens it too. On Home the rest of that touch, the lift included, does nothing. A folder's panel and the bottom edge of Home open when the finger lifts. Test: `tests/home/panel-drag.lua` (host-tested; not yet checked on a Kobo). A tap on those edges opens the panel too, as stock menus do, and so do the Menu key and the Show menu action. At Home an upward swipe from the bottom edge opens the panel rather than turning the library page; the maintainer prefers the menu there. Every other folder of the file browser opens the same panel, with the same tabs and openers, attached under that folder's header (Home, path, +), which stays visible above the status bar's divider; a tap on the header's Home or + closes the panel and reaches that control, and a tap elsewhere on the header just closes the panel (maintainer decision, 2026-12-11: no leftover KOReader menu). If the panel cannot open, or `kobo_menu_panel_off` is set, the stock menus open instead. Menu search is a window over the panel that lists the panel's own rows ([Panel routes](actions-map.md#-panel-routes)). Subpages navigate within the panel. Book, passage, download and headphone actions opened outside it use floating sheets.
- Use the [design reference](../agents/design-reference.md) for current screens. Keep serif headings, familiar row icons, muted evergreen, warm paper, and visible cover art and wood shelves. Use an icon with a small caption underneath on the narrow rail. The category has a full-width tap target and a selection mark. Keep a small, labeled native **Exit** at the foot of the rail on every panel page. **×** dismisses the panel. **Home** stays in the reader status bar and invokes a single native book close.
- Preserve the established 42 px status/footer control spacing and intentional control order. Home's first panel prioritizes continuing a book, Recently opened, collections, annotations and statistics. Sort, Cloud and Sync remain direct Home footer actions. In-book Find searches the open book. Tap **Search** in the status bar to search the library.
- Keep commonly adjusted values inline. Group advanced controls by subject. Forward native visibility, enablement, hold actions, defaults, confirmations and plugin-provided children. The same action may have entry points in distinct contexts, such as book chapters and audio track chapters. Reuse its handler.
- The aligned-sentence picker carries the selected sentence and book through the exact headset choice. Ready stereo starts immediately. Scan, pairing, failure, Retry, another pair and Cancel have distinct states. Late completion after cancellation, suspend, Off or a book change must never start playback. General headphone management has no queued sentence. Preserve background radio behavior.
- The text-selection menu opens next to the selected text, like stock KOReader, not at the mockups' fixed spot near the bottom (maintainer decision, 2026-12-09).
- Respect the existing cover repaint, rounded corners, and idle-reading refresh rules. Opening a review example is never grounds to change or write a real bookmark, download, network setting or headset state.

- The panel header carries a Fern pill that opens [About Fern](about.md), and About Fern is the last row of Settings at Home (twelve rows on one page) (maintainer decision, 2026-12-12).
- Cover grid layout has no picture of the grid: Home itself changes behind the open panel, once per pause in the taps on Columns and Rows (maintainer decision).
- In a book, Settings is its own rail tab just above More (Book, Text, Audio, Settings, More), as at Home. Both Settings tabs use the gear icon (maintainer decision, 2026-12-13). The design gallery and atlas still show the earlier rail.

The [minified player addition](#-return-to-narration-acceptance) extends this design. The minified player's pill layout and the volume indicator are specified in [corner-player.md](corner-player.md). Reuse the existing return-to-narration action and test disappearance on both manual and automatic page convergence.

## 🔧 Changing the panel

The design audit used model 390, firmware 6.0.279225 and KOReader kobov5 v2026.07.1. Installed hashes are install records, kept under `private/` (maintainer-only, not in Git).

Where things live:
- **Menu providers:** [reader order](../../settings/reader_menu_order.lua), [file browser order](../../settings/filemanager_menu_order.lua), and the pinned frontend menu-order and CRE/KOPT option tables. Bind existing handlers to destinations before changing their presentation, including dynamic plugins.
- **Rail and page navigation:** [material library controls](../../patches/2-material-library-icons.lua), [shared status bar](../../patches/kobo-status-bar.lua) and [Home footer](../../patches/kobo-bottom-panel.lua). Back pops the current panel subpage; Exit and native close are tested separately.
- **Contextual flows:** [the shared popup](../../patches/KoboPopup.lua), [book actions](../../patches/storyteller-home/StorytellerBookActions.lua) and the Audiobook Read-Along picker. Keep the Home module short-name fallback, and the 700 ms success-only close of the window of Sync.

Before installing a panel change:
1. Compare registered actions before and after on Home, EPUB and fixed layout. Check disabled states, held actions and generated choices, including an unfamiliar plugin. Test portrait, landscape, larger text, Light and Dark, physical keys, touch targets, reader close, idle refresh, and no late work after dismissal. Verify narration on both ready and missing routes and exact-job cancellation on downloads.
2. Install with the `fern-device` skill.

Browser checks of the previews do not verify physical e-ink legibility or audio routing.

## 🤝 Implementation contracts

How work is coordinated, committed and tested: [AGENTS.md](../../AGENTS.md). Real-widget renders: [the render harness](../../tests/menu-render/README.md).

Shared contracts:
- **Panel modules:**
  - `patches/KoboMenuPanel.lua`: panel widget, rows, steppers and `M.build`.
  - `patches/kobo-menu-screens.lua`: per-tab content.
  - `patches/FernTextPage.lua`: Layout in a book. Its tab carries `mount_text`, and the panel shows the page instead of the rail and rows. The pages behind it are ordinary panel pages that end with the **This book only** strip (`text_strip`) and cover a line of the book the lower edge would cut (`text_cut`). Without the file, Layout lists stock’s options.
  - `patches/2-kobo-menu-panel.lua`: gesture hooks and status bar attachment.
  - `patches/KoboAbout.lua`: the About Fern page and its Settings row, loaded by the panel; `fern-version.txt` beside it is the release's version stamp ([about.md](about.md)).
  - `patches/FernMenuSearch.lua`: Menu search, loaded by the panel ([Panel routes](actions-map.md#-panel-routes)).
  - `patches/FernStorytellerAccount.lua`: the Storyteller page of More › Libraries & services on Home, loaded by the panel ([Storyteller in Home's panel](../library-sync.md#-storyteller-in-homes-panel)). In a book the same row is the plugin's own entry.
- **Panel exports:**
  - `package.loaded.kobo_menu_panel.show(host, ui, menu_module)` and `.close(ui)` open and close the panel.
  - `package.loaded.kobo_reader_chrome` exposes the reader status bar and its single native close (`goHome`).
- **Generated plan:** `patches/kobo-menu-plan.lua` comes from `tools/menuplan.py`. Never edit it by hand: edit `inventory.json` (destinations, their menu ids and exclusions) or `format-choices.json` (the EPUB and fixed-layout controls that each need a destination), then run `python3 tools/menuplan.py` from this directory. It needs only Python 3, stops if a format control has no destination, and also rewrites the generated glyphs in `patches/kobo-menu-icons/`.
- **Floating sheets:** `patches/KoboActionSheet.lua` provides them (`package.loaded.kobo_action_sheet`) and is used by the reader sheets. The Home sheets use their own helper in `2-kobo-home-sheets.lua`, built with the same visual language.
- **Taps and holds draw no mark** (maintainer decision, December 2026). A control changes only when its state or value does, so a tap costs no refresh of its own, neither on touch nor on release. The Home control in a book is the exception the maintainer chose: [its square turns black while pressed](../display.md#home-control-pressed). `patches/2-fern-consistency-press.lua` does the same for stock's buttons, rows, checkboxes and keyboard: it reads `flash_ui` and `flash_keyboard` as off, whatever is saved, takes their two switches out of E-ink settings, and keeps stock's repaint right after the action, because messages shown just before slow work are drawn by it. **Hold to unlock** still fills while held, because the fill shows how much of the hold is left. `patches/KoboPressFeedback.lua` keeps only the measuring the status bar places its icons by.
- **Theme:** `patches/KoboTheme.lua` is the one source of colors (`package.loaded.kobo_theme`); every consumer reads `Theme.resolved()` when it paints. `kobo-theme-menu.lua` builds the Theme & colors pages, `2-kobo-theme.lua` covers the stock reading footer and highlights, and `2-fern-name.lua` with `kobo-menu-icons/fern.svg` shows the Fern name. Ship them together with the panel, sheets and `kobo-menu-icons/`. Details: [theme notes](theme-notes.md#-implementation).
- **Headphones:** `ui.audiobook:openHeadphonePicker()` opens the picker of Audiobook Read-Along, which never queues narration. The native Bluetooth settings menu has one row in the panel, under Settings › Connections.
- **Batch contents:**
  - Ship the plugin's `main.lua`, `btui.lua`, `audiobookplayer.lua`, `mediasync.lua`, `btmediacontrol.lua`, `headphonepicker.lua`, `headphonedialog.lua` and `icons/kobo-menu/` together. Never deploy the plugin's `btmanager.lua`; the installed copy carries the pinned AirPods and route patches.
  - Update the device-side short-name copies `STHOME/BOOKACT.LUA` and `STHOME/SEARCH.LUA` in the Kobo's patches folder alongside their long-named Storyteller files: Home falls back to them when FAT loses a long name, as it already did once. They exist only on the device, not in this repository; the [USB manifest example](../usb.md#-manifest) shows how to pin one.
  - List files individually, not as trees: the Kobo's `patches/storyteller-home/` folder holds FSCK debris that fails tree preflight. Pin every live file at dry-run, including those with no USB record.

## 🔄 Rebuild the previews

The standalone HTML files open directly. To rebuild from this directory, use Python 3 with Pillow installed:

```sh
python3 tools/fullplan.py
python3 tools/atlas.py
python3 tools/build.py
```

Edit the relevant source HTML and JSON before regenerating. The gallery embeds the three interactive HTML sources. The atlas uses those visual assets, the project shelf texture and the template under tools. The optional nested.py extractor takes an extracted KOReader tree as its argument; use the pinned release for a like-for-like refresh. The committed input data is enough for all three normal build commands. Run them in that order: `fullplan.py` writes `full-plan-data.json`, an untracked intermediate that `atlas.py` reads.

## 🎧 Return to narration acceptance

- The control shows only when this book has a narration target and the visible page differs from the narrated one.
- Tapping it returns the view and keeps the playback position and pause state.
- It hides as soon as the positions agree: after a tap, a manual page turn, or narration catching up.
- It updates on page turns, cue changes and player lifecycle events.
- A visibility change repaints the old and new bounds together, coalesced with any page refresh. An idle matched page requests nothing.
- Test entering and leaving the mismatched page by each path, paused playback, and closing or switching books.
- On the device, check for ghosting.
