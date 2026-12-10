# 📚 Kobo menu redesign handoff

Fern is Lucas's fork of KOReader (AGPL-3.0); it keeps KOReader's code, credits and license.

Lucas accepted the final look and asked to hand the redesign to another session. The deliverable here is the design, its action inventory, and its implementation plan. The Lua UI on the Kobo still uses the previous release. The panel implementation is in progress and not yet installed. The separate catalog popup success-dismissal is already installed.

## 🗺️ Start here

- Open [the interactive gallery](gallery.html) locally to try Home, an EPUB, a PDF, selection, cancel, Retry, and the headphone picker. Use [the full visual atlas](complete-preview.html) to browse, search or enlarge any of the 468 design sheets, including subscreens.
- [The full plan](FULL-PLAN.md) lists 447 nonempty destinations, conditional actions and native value editors. The counts differ because the atlas also shows worked examples and different states. [Context actions](actions-map.md) and [audio dialogs](audio-dialogs.md) specify the callbacks and state transitions behind those screens.
- The lookup data is checked in. [Panel inventory](inventory.json) maps menu IDs to their source and destination. [Nested settings](nested.json), [additional native controls](supplement.json) and [format choices](format-choices.json) cover submenus and the 24 EPUB and 34 fixed-layout controls. [Context actions](actions.json) and [headphone states](headphones.json) complement that map. Generated names, counts, books and headphones in the preview are examples. Use live KOReader objects in the implementation.

## 🎨 Decisions to preserve

- Large top-panel titles such as **Library** sit 4 px lower than the approved baseline at the 568 px preview width. Apply the offset to the title text only, using the panel’s design-unit scaling. Preserve its original left alignment, the header height, divider, controls and first row.
- The panel replaces KOReader's top menu at Home and in a book (Lucas, 2026-12-09). On Fern Home, either swipe edge opens the same opaque panel attached to the top status bar; in a book, either edge opens the book panel. A tap on those edges opens the panel too, as stock menus do, and so do the Menu key and the Show menu action. At Home an upward swipe from the bottom edge opens the panel rather than turning the library page; Lucas prefers the menu there. Folders other than Home keep the stock file manager menu. If the panel cannot open, or `kobo_menu_panel_off` is set, the stock menus open instead. Menu search still walks the stock menu tree. Subpages navigate within the panel. Book, passage, download and headphone actions opened outside it use floating sheets.
- Use the final gallery as the visual reference. Keep serif headings, familiar row icons, muted evergreen, warm paper, and visible cover art and wood shelves. Use an icon with a small caption underneath on the narrow category rail. The category has a full-width tap target and a selection mark. Keep a small, labeled native **Exit** at the foot of the rail on every panel page. **×** dismisses the panel. **Home** stays in the reader status bar and invokes a single native book close.
- Preserve the established 42 px status/footer control spacing and intentional control order. Home's first panel prioritizes continuing a book, reading history, collections, annotations and statistics. Sort, Cloud and Sync remain direct Home footer actions. In-book Find searches the open book. Status-bar Search goes to library search.
- Keep commonly adjusted values inline. Group advanced controls by subject. Forward native visibility, enablement, hold actions, defaults, confirmations and plugin-provided children. The same action may have entry points in distinct contexts, such as book chapters and audio track chapters. Reuse its handler.
- The aligned-sentence picker carries the selected sentence and book through the exact headset choice. Ready stereo starts immediately. Scan, pairing, failure, Retry, another pair and Cancel have distinct states. Late completion after cancellation, suspend, Off or a book change must never start playback. General headphone management has no queued sentence. Preserve background radio behavior.
- Keep the approved panel header geometry. Lucas declined an exploratory title-spacing change on 2026-12-09.
- The text-selection menu opens next to the selected text, like stock KOReader, not at the mockups' fixed spot near the bottom (Lucas, 2026-12-09).
- Respect the existing cover repaint, regional press feedback, rounded corners, and idle-reading refresh rules. Opening a review example is never grounds to change or write a real bookmark, download, network setting or headset state.

The [compact-player addition](#-return-to-narration-acceptance) extends this handoff. Reuse the existing return-to-narration action and test disappearance on both manual and automatic page convergence.

## 🛠️ Implementation sequence

1. Read the current state file (the maintainer's local `STATE.md`, not in Git) and compare installed hashes to the current project. The design audit used model 390, firmware 6.0.279225 and KOReader kobov5 v2026.07.1. The launch and audio fixes have separate revisions and deployment states.
2. Start with the actual menu providers: [reader order](../../settings/reader_menu_order.lua), [file manager order](../../settings/filemanager_menu_order.lua), and the pinned frontend menu-order and CRE/KOPT option tables. Capture the registered actions per host and format, including dynamic plugins. Bind existing handlers to destinations before changing their presentation.
3. Integrate the attached rail and page navigation with [material library controls](../../patches/2-material-library-icons.lua), [shared status bar](../../patches/kobo-status-bar.lua) and [Home bottom panel](../../patches/kobo-bottom-panel.lua). Both edges and the Menu key open the panel at Home and in a book; folders other than Home keep the stock menu. Back pops the current panel subpage. Test Exit and native close independently.
4. Implement the contextual flows with [the shared popup](../../patches/KoboPopup.lua), [press feedback](../../patches/KoboPressFeedback.lua), [book actions](../../patches/storyteller-home/StorytellerBookActions.lua) and the installed audiobook picker. Preserve the Home module short-name fallback and update the short copy if its canonical source changes. Maintain the installed catalog popup's 700 ms success-only dismissal.
5. Compare registered actions before and after on Home, EPUB and fixed layout. Check disabled states, held actions and generated choices, including an unfamiliar plugin. Test portrait, landscape, larger text, Light and Dark, physical keys, touch targets, reader close, idle refresh, and no late work after dismissal. Verify narration on both ready and missing routes and exact-job cancellation on downloads.
6. Get fresh review of the combined runtime against the installed baseline. Capture the exact preimages, modes, sidecars and absent paths, rehearse rollback, transfer once, and verify device readback. **Leave USB mounted** while follow-up installations are pending. Coordinate release of the USB volume with Lucas before hardware tests.

The browser checks covered Home and reader rail navigation, Settings and Back, EPUB/PDF settings, selection, transfers, cancel/retry and the full atlas. At 360 px the captioned rail fit in 43 px; targets were at least 44 px tall in the interactive panel. Browser measurements do not verify physical e-ink legibility or audio routing.

## 🤝 Implementation status and contracts

[AGENTS.md](../../AGENTS.md) describes how the work is coordinated and reviewed. Delegates in a shared checkout don't commit. The coordinator commits each reviewed piece.

Tooling:
- LuaJIT: `/private/tmp/kobo-paused-exit.0Kh6OI/LuaJIT-2.1/src/luajit`.
- Pinned stock tree: `/private/tmp/kobo-stock-baseline.AYxSSK/koreader`.
- Host tests: `tests/run-host.sh` (add `--fork` for the audiobook plugin).
- Real-widget renders: [the render harness](../../tests/menu-render/README.md).

Shared contracts:
- **Panel modules:**
  - `patches/KoboMenuPanel.lua`: panel widget, rows, steppers and `M.build`.
  - `patches/kobo-menu-screens.lua`: per-tab content.
  - `patches/2-kobo-menu-panel.lua`: gesture hooks and status bar attachment.
- **Panel exports:**
  - `package.loaded.kobo_menu_panel.show(host, ui, menu_module)` and `.close(ui)` open and close the panel.
  - `package.loaded.kobo_reader_chrome` exposes the reader status bar and its single native close (`goHome`).
- **Generated plan:** `patches/kobo-menu-plan.lua` comes from `tools/menuplan.py`. Never edit it by hand.
- **Floating sheets:** `patches/KoboActionSheet.lua` provides them (`package.loaded.kobo_action_sheet`) and is used by the reader sheets. The Home sheets use their own helper in `2-kobo-home-sheets.lua`, built with the same visual language.
- **Press feedback:** `patches/KoboPressFeedback.lua` paints the theme's tint on press (sage by default). Each consumer loads its own copy and sets `Press.zone` (`panel`, `sheet`, `popup`, `status` or `library`), which the theme's "where colors apply" scope reads. The color press is an approved trial, and Lucas may revert it after seeing it on e-ink.
- **Theme:** `patches/KoboTheme.lua` is the one source of colors (`package.loaded.kobo_theme`); every consumer reads `Theme.resolved()` when it paints. `kobo-theme-menu.lua` builds the Theme & colors pages, `2-kobo-theme.lua` covers the stock reader footer and highlights, and `2-fern-name.lua` with `kobo-menu-icons/fern.svg` shows the Fern name. Ship them together with the panel, sheets and `kobo-menu-icons/`. Details: [theme notes](theme-notes.md#-implementation).
- **Headphones:** `ui.audiobook:openHeadphonePicker()` opens the audiobook plugin's picker, which never queues narration. The Audio tab's Headphones row stays on the native Bluetooth settings menu.
- **Batch contents:**
  - Ship the plugin's `main.lua`, `btui.lua`, `audiobookplayer.lua`, `mediasync.lua`, `btmediacontrol.lua`, `headphonepicker.lua`, `headphonedialog.lua` and `icons/kobo-menu/` together. Never deploy the plugin's `btmanager.lua`; the installed copy carries the pinned AirPods and route patches.
  - Update `patches/STHOME/BOOKACT.LUA` and `SEARCH.LUA` alongside their long-named Storyteller files: Home falls back to them when FAT loses a long name, as it already did once.
  - List files individually, not as trees: `patches/storyteller-home/` holds FSCK debris that fails tree preflight. Pin every live file at dry-run, including those with no USB record (`btmediacontrol.lua` and the December 8 patches).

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
