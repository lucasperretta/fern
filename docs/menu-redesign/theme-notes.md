# 🎨 Theme & colors

## 🧭 Choosing a palette

Open **Settings → Theme & colors** on Home or in a book. The Settings row shows the active color. **Light** and **Night** change the actual display mode. The two buttons are the one place for Night mode in the panel. Without the page’s file, its stock row stands in Settings. Choose a square to apply its palette immediately. The selected square has a check mark and a border. **Menu search** finds the page through “Night mode” and “Palette”.

The grid has four columns in portrait and six in landscape. In landscape the rows below it stand in two columns, and so do the ten rows of **Where colors apply**. When many colors of your own or larger text leave too little room, the page keeps one column and turns into pages. The first twelve choices are Sage, Pistachio, Lavender, Rose, Ochre, Sky, Berry, Teal, Walnut, Pumpkin, Indigo and Oak. A color saved in an earlier version stays available alongside them. **Add a color** saves up to twelve named colors. Select one and choose **Edit color** to change or delete it. Save opens the page containing the selected square. Returning all three controls to their starting values keeps the exact color and shelf material. Landscape labels use at most two lines. Cancel discards the draft. Undo brings a deleted color back.

**Intensity** compares Medium, Strong and Vivid. With **Set Light and Night separately** on, both mode buttons show their own color dots. The grid and Intensity name the mode they affect. Turn it off to use the Light choices in both modes. Turning it back on recalls the last separate Night choices.

**Where colors apply** counts the enabled switches. Four control accents, two control surfaces, and the others control plain bars, shelves, new highlights and Contrast boost. Eight start on with fresh settings. If the reader has saved a default highlight color and never set **Highlights follow the palette**, that switch starts off and the saved color wins. Either explicit switch choice takes precedence. Wood palettes keep real wood. Saved marks keep their colors. A saved Off stays off. If an older version cleared a switch when it was off, there is no stored value to distinguish that from a fresh install.

**Battery style** and **Number contrast** use their own settings. **Icon only** hides **Number contrast**. **Restore the default look** appears only when the active settings differ from the defaults. Remembered Night choices alone leave it hidden. It resets the theme without deleting named colors or changing the battery indicator. Undo restores the previous settings.

## ⚙️ Settings and defaults

Settings are stored in `G_reader_settings`. An unset key means its default. The default intensity is Strong, because Medium barely shows the palette on the Kaleido screen; Sage at Medium is still the look from before the theme. The Soft level was removed, and a stored `soft` reads as the default.

| Key | Values | Default |
|---|---|---|
| `kobo_theme_palette` | a palette id below | `sage` |
| `kobo_theme_intensity` | `medium`, `strong`, `vivid` | `strong` |
| `kobo_theme_accent` | table `{icons, rail, checks, labels}` of booleans | all `true` |
| `kobo_theme_surfaces` | boolean: tint the selected tab, cards and steppers | `true` |
| `kobo_theme_background` | boolean: menus and sheets use a wash of the palette, `mix(paper, tint, 0.3)` | `false` |
| `kobo_theme_bars` | boolean: the top and bottom bars (reader and Home) use the tint | `true` |
| `kobo_theme_shelves` | boolean: Home shelves follow the palette | `true` |
| `kobo_theme_highlight` | boolean: new highlights default to the palette's pastel | `true` unless a default highlight color is saved |
| `kobo_theme_contrast` | boolean: accent text and icons are mixed 35% toward ink | `false` |
| `kobo_theme_night_color` | Night palette ID, or `false` to share the Light palette | unset |

The optional `kobo_theme_night_intensity` and `kobo_theme_night_kept` hold the separate strength and remembered palette. The `kobo_theme_colors` list holds up to twelve names and RGB keys. A converted Night color reuses a matching RGB or takes a free slot. With no room, `kobo_theme_night_extra` holds it as the selected color without an extra square. It can still be edited and renamed. Saving an edit when a slot becomes available moves the color into that slot and clears the separate entry. When an existing color matches the converted wood palette, `kobo_theme_night_wood` preserves the Night ledge material without changing Light. The `kobo_theme_pastels` table keeps old highlight colors readable across restarts after an edit or deletion. The `day_other` and `night_other` keys under the same prefix retain earlier choices outside the grid. The `day_before` and `night_before` keys identify the color to return to after Delete.

A `kobo_theme_press` saved by an earlier version stays in the file and is not read. A setting at its default clears its key, except that the highlight switch keeps both explicit answers. An unknown stored value reads as the default without being rewritten. The two battery rows store `kobo_battery_style` and `kobo_battery_contrast` (see [Battery indicator](#battery-indicator-approved-december-9)).

When an accent option is off, that element draws in ink (`#252a24`), and card labels use muted (`#525849`). With surfaces off, the panel uses neutral paper grays (rail `#f1f1ed`, selected tab `#e6e6e2`, card `#f3f3ef`, lines `#b4b5ad`).

## 🧮 Tokens

Each palette defines two colors: an **accent** and a **tint**. The tint is its Medium-intensity surface color. Everything else is derived in sRGB with `mix(a, b, t) = a + (b − a)·t`; paper is `#fffdf6` and ink is `#252a24`:

| Token | Derivation | Used by (`colors()` in KoboMenuPanel.lua) |
|---|---|---|
| accent | accent, with saturation scaled ×1, ×1.12 or ×1.25 by level (Medium, Strong, Vivid) | `green`: row and rail icons, rail mark, ✓, card label |
| tint | `mix(white, tint, f)`, f = 1 / 1.5 / 2, clamped | `rail_active`, dialog active fill |
| card | `mix(paper, tint, 0.45)` | `card` |
| card line | `mix(tint, accent, 0.35)` | `card_line` |
| rail | `mix(paper, tint, 0.5)` | `rail` |
| rail line | `mix(tint, accent, 0.22)` | `rail_line` |
| step / step line | `mix(paper, tint, 0.35)` / `mix(tint, accent, 0.4)` | `step`, `step_line` |
| rail glyph | `mix(accent, ink, 0.6)` | active rail icon (`#243f32` for Sage at Medium) |

Sage at Medium overrides the derived values with the exact constants from before the theme: tint `#e1eadc`, card `#f2f3e9`, card line `#a8b19f`, rail `#f0f1e8`, rail line `#afb8a7`, rail glyph `#243f32`, step `#f3f4eb`, step line `#9ca793`. The unchanged neutrals stay as they are for every palette: ink, muted, `row_line`, `head_line`, `edge`, `exit_line` and `disabled`. At Medium every accent has at least 5:1 contrast on paper (the lowest is Ochre at 5.16); at Strong and Vivid a few fall to about 4.8 (Ochre, Pistachio, Pumpkin). Glyphs and fills are not text: they are held to the 3:1 floor for marks, and every accent keeps at least 4.5:1 on paper. Accent text (card and section labels, the `label` token) is the accent mixed toward ink just enough for 5:1 on paper and on a card; fills and glyphs keep the accent, and palettes that already pass (Sage at Strong among them) are unchanged. The same 5:1 floor holds in Night mode, measured on the colors as they show after the inversion (on paper, a card and the Background-tint wash): Rose, Periwinkle and Lavender step a little further toward ink there, and every other label is the day one. Reaching 5:1 by mixing toward ink costs a little chroma: those labels are slightly less colorful than the accent, a trade recorded on purpose (color reads weaker on Kaleido than contrast does). The sheet outline, header rule and row rule (`edge`, `head_line`, `row_line`) are shared theme tokens that every floating sheet paints; they are fixed sage grays and do not follow the palette. The panel uses the same outline and row rule and the sheets' muted text (`#525849`), but keeps its darker header rule (`#747d6e`) on purpose: it sits on the tinted rail and card. Primary button fills (the Playback speed sheet, the Speed page's main button and the Choose a device dialog) follow one rule, `Theme.primaryFill`: the accent darkened toward ink only as far as white text on it needs for 5:1, and in Night mode as far as the text needs as it shows after the inversion (Rose, Periwinkle and Lavender step a little further there); the default pine is unchanged. Floating popups have a neutral frame with a themed header rule: a 2-unit black outline, `COLOR_GRAY` row rules, a sans title and 16-unit row labels, under the sheets' one-unit `head_line` header rule. Whether they keep that frame is still open (the outline and the title and row size are pending decisions). Row labels are medium weight in the panel and regular on every sheet; this split is recorded as it is, not yet approved as a rule. Pressed text stays dark because the tint is a multiply.

In Night mode the selected fill for every built-in palette reaches at least 1.2:1 contrast against both paper and cards when tinted surfaces are enabled. Only fills below that threshold change. For custom colors, Fern checks the displayed colors in each mode. It moves marks toward black in Light and white in Night until they reach 3:1 contrast on the paper, card, rail and selected fill. With tinted surfaces on, the selected fill moves toward the readable accent until it reaches 1.2:1 against the paper and the card. These adjustments leave the saved color and its square unchanged.

## 🖌️ Icon recoloring

`tools/menuplan.py` writes the `ink`, `green` and `muted` SVG sets (plus the `soft`, `rail` and `rail-active` panel tones), and the panel's `icon()` loads `kobo-menu-icons/<tone>/<name>.svg`. The generated colored sets are the Sage at Medium look; any other palette paints the ink set in its accent at runtime.

Decision: runtime tint, built as `Theme.tintedIcon` (see [Implementation](#-implementation)); per-palette generated icon sets were rejected because they would add about 1,600 files to ship and verify over USB.

The panel and each theme painter rotate RGB hues once before the screen inverts the pixels. This reverses lightness while keeping the hue. A consumer takes the raw palette token and calls `Theme.color` or `Theme.display` once. The panel does the same conversion in its own painter. Book covers, wood and saved highlights have separate painters.

## 🌗 E-ink, grayscale and night

- **Kaleido 3:** the color filter shows roughly a third of a pastel's saturation, on a darker, warmer paper. Light tints can read as white, and Medium is gentle. Strong is the recommended level for pastels. The preview's Kaleido look is a CSS approximation (`saturate(.42) contrast(.9) brightness(.965)`); only the device can confirm it.
- **Grayscale (color rendering off):** icons use the ink set. Surfaces turn into their luma grays (Rec. 601, as the panel's `color()` does), so palettes differ only slightly.
- **Night mode** keeps Sage green, Indigo blue and Oak brown. With a separate Night palette, an upgrade preserves the hue the reader saw. For example, if Sky appeared orange, Fern saves that orange as **Sky at night**. If Sky already appeared blue, it stays Sky. Both keep the original intensity. Without a separate choice, Night mode follows Light.

## 🌈 Palettes

The registry retains all 28 original palettes for saved choices and highlights. The accent is the Medium value; Strong and Vivid also raise accent saturation by 12% and 25%. Card and card line are at Medium.

### Greens & sage

| Palette | Accent | Tint (Medium) | Card | Card line | Tint Strong | Tint Vivid |
|---|---|---|---|---|---|---|
| Sage (default) | `#3c6252` | `#e1eadc` | `#f2f3e9` | `#a8b19f` | `#d2e0ca` | `#c3d5b9` |
| Moss | `#566a2c` | `#e4eacc` | `#f3f4e3` | `#b2bd94` | `#d6e0b2` | `#c9d599` |
| Eucalyptus | `#3b6563` | `#d9e9e4` | `#eef4ee` | `#a2bbb7` | `#c6ded6` | `#b3d3c9` |
| Mint | `#2e6a54` | `#d3eee0` | `#ebf6ec` | `#99c0af` | `#bde6d0` | `#a7ddc1` |
| Olive | `#5f612e` | `#e9e8cb` | `#f5f4e3` | `#b9b994` | `#dedcb1` | `#d3d197` |
| Pistachio | `#4f7330` | `#e2efcc` | `#f2f7e3` | `#afc495` | `#d4e7b2` | `#c5df99` |

### Rainbow pastels

| Palette | Accent | Tint (Medium) | Card | Card line | Tint Strong | Tint Vivid |
|---|---|---|---|---|---|---|
| Rose | `#994a5c` | `#f6dbe1` | `#fbeeed` | `#d5a8b2` | `#f2c9d2` | `#edb7c3` |
| Coral | `#a24f3b` | `#f8ddd3` | `#fcefe6` | `#daab9e` | `#f4ccbd` | `#f1bba7` |
| Apricot | `#985a1f` | `#fae4cc` | `#fdf2e3` | `#d8b48f` | `#f8d6b2` | `#f5c999` |
| Butter | `#7a6513` | `#f6ecc0` | `#fbf5de` | `#cbbd83` | `#f2e2a0` | `#edd981` |
| Sky | `#37658a` | `#d9e7f3` | `#eef3f5` | `#a0bace` | `#c6dbed` | `#b3cfe7` |
| Periwinkle | `#4b5795` | `#dfe2f6` | `#f1f1f6` | `#abb1d4` | `#cfd4f2` | `#bfc5ed` |
| Lavender | `#6a5292` | `#e7def3` | `#f4eff5` | `#bbadd1` | `#dbceed` | `#cfbde7` |
| Orchid | `#85507b` | `#f1dbec` | `#f9eef2` | `#cbaac4` | `#eac9e2` | `#e3b7d9` |

### Woods & earth

| Palette | Accent | Tint (Medium) | Card | Card line | Tint Strong | Tint Vivid |
|---|---|---|---|---|---|---|
| Oak | `#7a5532` | `#efe2cf` | `#f8f1e4` | `#c6b198` | `#e7d4b7` | `#dfc59f` |
| Walnut | `#5f4330` | `#e6d9cd` | `#f4ede4` | `#b7a496` | `#dac6b4` | `#cdb39b` |
| Cherry wood | `#8a4431` | `#f0d9cf` | `#f8ede4` | `#cca598` | `#e8c6b7` | `#e1b39f` |
| Birch | `#75664a` | `#eee8d8` | `#f7f4e8` | `#c4baa6` | `#e6dcc4` | `#ddd1b1` |
| Terracotta | `#a04b30` | `#f5d9cb` | `#faede3` | `#d7a795` | `#f0c6b1` | `#ebb397` |
| Ochre | `#8a661a` | `#f3e4c0` | `#faf2de` | `#ceb886` | `#edd6a0` | `#e7c981` |
| Clay | `#87584a` | `#eedbd3` | `#f7eee6` | `#caada3` | `#e6c9bd` | `#ddb7a7` |
| Stone | `#4d5a61` | `#e0e6e8` | `#f1f3f0` | `#adb5b9` | `#d0dadc` | `#c1cdd1` |

### Bold & deep

| Palette | Accent | Tint (Medium) | Card | Card line | Tint Strong | Tint Vivid |
|---|---|---|---|---|---|---|
| Forest | `#1f5a3c` | `#cfe6d6` | `#e9f3e8` | `#91b5a0` | `#b7dac2` | `#9fcdad` |
| Teal | `#0d6b70` | `#c9ebea` | `#e7f5f1` | `#87bebf` | `#aee1e0` | `#93d7d5` |
| Indigo | `#2e4a8f` | `#d3ddf6` | `#ebeff6` | `#99aad2` | `#bdccf2` | `#a7bbed` |
| Berry | `#8c2c58` | `#f4cfe0` | `#fae8ec` | `#d096b0` | `#eeb7d0` | `#e99fc1` |
| Pumpkin | `#ab4f17` | `#fbd9c0` | `#fdedde` | `#dfa985` | `#f9c6a0` | `#f7b381` |
| Plum | `#5e2f6e` | `#e6d3ee` | `#f4eaf2` | `#b69ac1` | `#dabde6` | `#cda7dd` |

## Additions approved December 9

- **Background tint:** menus and sheets use a soft wash of the palette color instead of white.
- **Colored bars:** the top and bottom bars, in the reader and at Home, use the palette color.
- **Shelves follow palette:** Home shelves take a matching tone; wood palettes keep real wood colors.
- **Highlights follow palette:** the default highlight color becomes a matching pastel; existing highlights keep their colors.
- **E-ink contrast boost:** a switch that darkens tinted text and icons slightly.
- **Separate night palette:** a second palette used automatically in night mode.

## 🪟 Shared windows and numbers

[FernWindow.lua](../../patches/FernWindow.lua) supplies the frame, questions, notices and main action. [FernNumber.lua](../../patches/FernNumber.lua) uses the same frame for number entry. [FernFields.lua](../../patches/FernFields.lua) draws KOReader's own messages, questions, choices, pickers, forms and text viewer in the same frame, for every caller. The status popups and other popups built on `KoboPopup` keep their own frames.

In panel rows with a number editor, tapping the number opens the same window as tapping the label. **−** and **+** apply a step at once. Their touch areas extend beyond the drawn buttons to reach 44 design units each where space permits.

| Part | Measurements |
|---|---|
| Reading window | 1072 px wide, 4 px outline, 28 px corner radius, 32 px inset. The title uses 54 px serif type and the body uses 38 px sans serif. Actions are at least 96 px high with an 18 px gap. |
| Status question | In 420 units across the short edge, 352 wide upright or 372 in landscape, with a 2-unit outline, 8-unit radius, 14-unit inset and a 52-unit header. |
| Number row | In 568 units across the short edge, 48 high with 44 × 38 step buttons. The bold label uses 16 units and the underlined value uses 15. |
| Number entry | 1072 px wide upright or 1360 in landscape. The keypad uses 108 px keys with 14 px gaps. It reserves room for a warning and, when applicable, Reset so Set never moves while typing. |
| KOReader dialog | 1072 px wide, or the screen less 64 px. Choices are rows with a check in the selection color. A button with a width of its own, such as − and + beside a label, keeps it. The text window uses the serif, unless Monospace font is on. Text and rows that don't fit go on pages, with a pager above the actions. The last answer is filled beside a plain Cancel, Close or Back. Otherwise it is filled only if its label says it is the main one and no other answer does. Answers whose words don't fit side by side stand one below the other. A line of 4 px shows the row or button chosen with arrow keys. |
| Form | Title and field first, then the options, with the actions above the keyboard. With several fields, each has its name above it, from its hint when the caller gives none. In landscape the title shares its line with the actions, and further buttons stand in a line under the field. Options that don't fit go on pages. Fields use 36 px type and descriptions 34 px. |

The active Palette supplies the icons, selection, help headings and single filled action. The status question's secondary outline mixes the accent 43% toward ink and the result 16% toward the tint. The warning background mixes paper 36% toward the tint. Both follow the same Night mode settings as the rest of the window.

## 🧩 Implementation

The original theme shipped in Fern 0.1. The new grid still needs a device test for legibility and ghosting.

- **One module.** [KoboTheme.lua](../../patches/KoboTheme.lua) holds the palettes, the token math and the settings, and is shared as `package.loaded.kobo_theme`. Consumers call `Theme.resolved()` when they paint, so a change shows on the next paint without a restart. The menu repaints the panel. It requests a full repaint only for changes visible outside it. In a book, the bar tint matters only with a visible reading footer, and shelves never count. Home still checks both bars and shelves. The battery indicator’s Soft fill follows the palette in either location.
- **Fail-safe load.** The panel, sheets and Status Bar load the theme through [KoboThemeLoad.lua](../../patches/KoboThemeLoad.lua). If `KoboTheme.lua` is missing, raises or returns no module, they get a stand-in that paints the pre-theme look (Sage at Medium, not the Strong default), logs once and never raises; the Theme & colors menu and `2-kobo-theme.lua` stay off. Ship both files together.
- **Consumers:**
  - Panel: [KoboMenuPanel.lua](../../patches/KoboMenuPanel.lua).
  - Sheets and popups: [KoboActionSheet.lua](../../patches/KoboActionSheet.lua), [2-kobo-home-sheets.lua](../../patches/2-kobo-home-sheets.lua) and [KoboPopup.lua](../../patches/KoboPopup.lua). An open sheet keeps its colors until it is opened again.
  - Shelves: [2-clean-library-grid.lua](../../patches/2-clean-library-grid.lua).
  - Reading footer, highlights and the battery's Soft fill hook: [2-kobo-theme.lua](../../patches/2-kobo-theme.lua).
- **Menu.** [kobo-theme-menu.lua](../../patches/kobo-theme-menu.lua) builds the pages from [kobo-menu-screens.lua](../../patches/kobo-menu-screens.lua). The grid uses one panel row per group of four or six squares so extra colors and long names can move to the next page. The two battery rows follow **Where colors apply**.
- **Icons.** Sage at Medium uses the generated `green`, `rail` and `rail-active` sets, which keep that look pixel-identical to the look from before the theme. Every other look, the default Sage at Strong included, paints the `ink` glyph through a cached alpha mask (`Theme.tintedIcon`).
- **Night mode.** The first upgrade reads the old Night palette and its hue preference without rewriting either, so an earlier build can still use them. The new selection is written last. Its presence, including an explicit `false` after sharing or reset, prevents another conversion. The Settings row follows the active palette.
- **Status bar and rail.** While the panel is open on Home or in a book, the status bar uses the rail fill and a matching full-width separator. In a book the divider also lines up with the rail and the house with a door leads to Home; its square [turns black while pressed](../display.md#home-control-pressed). The ordinary Home status bar shows the Home background through it. The status bar and Home footer use matching Round icons (59 px at a 1264 px short edge). The status bar uses a bold serif clock (51 px) and a compact battery indicator (54 px high) at the same scale. Orbit shows rotation, and Tiles opens More in the Home footer and panel rail.
- **Colored bars.** The Status Bar ([kobo-status-bar.lua](../../patches/kobo-status-bar.lua)) and the reading footer paint on the tint, with the divider in the palette's line color. The Home footer ([kobo-bottom-panel.lua](../../patches/kobo-bottom-panel.lua)) and the status bar outside the panel can show the bar tint when the Home background supplies no fill. Their icons keep their alpha. If the battery mark's file cannot load, the Status Bar shows the plain percentage instead.
- **Shelves.** The palette applies only to the ledges under the books. Wood palettes (Oak, Walnut, Cherry wood, Birch) use wood. Other palettes tint the grayscale ledges. All five choices under **Solid colors & grain** retain their own pictures, including with **Show shelves** off.
- **Highlights.** Each palette has a fixed pastel, `mix(white, tint, 2)`, registered as the highlight color name `fern-<palette>`. With the option on, a book whose color for new highlights is still the stock default uses the current palette's pastel, and the color picker lists it first. A Night mode change updates this default in PDFs as well as EPUBs. After a custom color is edited or deleted, bookmarks and filters call its retired shade **Own color**. A highlight stores its color name when it is made, so it never changes later, and a color picked for a book is kept. The followed color is not written to the book's settings, and stock's long press "set as default for new books" never saves a `fern-` color globally (the previous default stays; one saved earlier is cleared at startup). Stock KOReader without these patches draws a `fern-` highlight in gray.
  - Stock writes the color for new highlights into every book's settings, so a stored stock default cannot tell a pick from a default. A pick made with these patches is marked in the book's settings (`kobo_theme_highlight_picked`), so a book where the reader picked the stock default itself keeps it. A stock-default pick made before these patches, or with them removed, is not marked and follows the palette.
- **Scroll bars (R84).** [FernScrollBar.lua](../../patches/FernScrollBar.lua), loaded at start-up by [2-fern-scroll-bars.lua](../../patches/2-fern-scroll-bars.lua), paints every vertical scroll bar as a rounded track in the tint with a rounded thumb in the accent, with no outline. Color follows the colored bars' rule: RGB in both modes and the tokens' grays with Color rendering off. In the Fern popups and sheets the bar sits on the frame's side edge: the status popups and Home sheets (`M.edge` on their scroll box, which now reaches the frame's inner edge; the body keeps the width and right padding it has when it fits), the footnote sheet and Full entry (`M.push`: the parent's right padding moves into the gap before the bar), and the Item font list (`M.edge`). A message given a height keeps its bar. The text viewer, other long messages and long choices are on pages and have none. A multi-line input field keeps its bar inside the field; stock windows outside the popup frame keep stock's place and take the colors. Nothing else marks the scroll position. The shared popup and Home sheets give the full body height to the scrolling content. Tests: `tests/panel/scroll-bars.lua` and the `scene-scroll-bars.lua` scene.
- **Battery Soft fill.** The mark asks `Theme.batterySoft()`: the palette tint at the level's strength plus 0.8 (2 at most), and a dark tone of the accent at night. Sage at Medium keeps the mark's approved `#c9d8c2`.
- **Fern name.** [2-fern-name.lua](../../patches/2-fern-name.lua) sets the file browser title to Fern and replaces the About text: Fern, "Based on KOReader" with its version, the AGPL notice and KOReader's address, with the frond ([fern.svg](../../patches/kobo-menu-icons/fern.svg), a copy of `docs/brand/fern-inactive.svg`, kept in the icon folder so it ships with it). Home shows the Status Bar where stock shows the title, so the name appears in About and wherever the stock title bar is used. If the frond can't be drawn, About shows its text alone. The same patch replaces KOReader's logo in two more places. A streamed OPDS page that can't be loaded is a white page with a warning icon. The browser tab icon of the HTTP inspector's page is the frond, set through KOReader's own hook for plugins. Tests: `tests/panel/fern-name.lua`, `tests/panel/no-koreader-logo.lua`.
- **Tests:** `tests/phase9/y.lua`, `tests/panel/theme.lua`, `tests/panel/theme-fallback.lua`, `tests/panel/status-bar-theme.lua`, the shelf checks in `tests/home/grid-background.lua`, the panel tests, and the `scene-theme.lua` scene of [the render harness](../../tests/menu-render/README.md).

## Battery indicator (approved December 9)

Preview: [battery.html](battery.html), generated by [tools/battery-proposal.py](tools/battery-proposal.py).

- The separate percentage beside the icon is removed.
- Redesigned battery: a wider rounded body (40×18 grid) with a continuous fill that follows the real level.
- **Style** setting: *Percentage inside* (default) or *Icon only*.
- **Number contrast** setting, for Percentage inside: *Split color* (default: black over empty, paper color over the fill, split at the fill edge), *Soft fill* (light theme tint, always black digits) or *Outlined number*.
- Below 15% the fill is red. While charging, and when charged on the charger, the fill is green with a bolt.
- In grayscale the bolt and the fill length carry the meaning. In night mode red and green are pre-compensated so they show true after inversion.

Implementation (shipped in Fern 0.1): [KoboBatteryIcon.lua](../../patches/KoboBatteryIcon.lua) paints the mark with Blitbuffer in the battery slot of [the Status Bar](../../patches/kobo-status-bar.lua). Ship both files together. The old `battery_android_frame_*` icons are no longer used.

| Key (`G_reader_settings`) | Values | Default |
|---|---|---|
| `kobo_battery_style` | `inside` (percentage inside), `icon` (icon only) | `inside` |
| `kobo_battery_contrast` | `split`, `soft`, `outline`; applies to `inside` only | `split` |

- An unset or unknown value means the default. The bar reads both keys on every refresh and paint, so a menu row only has to save the key and repaint the bar.
- Size: 20 design units tall (60 px on the Libra Colour, 131 px wide), inside the 62 units the icon and label used. The width is fixed, so the Wi-Fi and Bluetooth marks no longer move with the level.
- Digits are bold Noto Sans (the bar's `cfont`): 35 px for one or two digits and 32 px for `100`, against the clock's 36 px.
- The mark repaints only when the shown level, whether a charger is connected (charging and charged count as one), one of the two settings, night mode or the tint changes, and refreshes the battery's own touch region as before.
- The mark is transparent: it is composed with alpha and blended over whatever the bar painted, so colored bars show through around it. The bar paints its background first.
- It never breaks the bar. Composing and painting run protected: if the number can't be composed, the mark paints as a plain outline and fill; if even that fails, nothing is painted. Each kind of failure is logged once and kept in `Battery.last_error`. `Battery.create(height)` returns the mark, or nil and the error, and the bar then shows the plain percentage.
- In Outlined number, pockets of fill narrower than about 6 px become paper, so no stray dots or slivers sit beside the digits.
- Colors live in `Battery.palette`: red `#cc2b1c` and green `#2a9644` (the preview's hues with more saturation for the Kaleido filter), Soft fill sage `#c9d8c2`, and `#4d5e49` at night. Theme hook: set `Battery.softTint` to a function returning the day and night tints, each three numbers from 0 to 255 (anything else falls back to the palette default); the module is also at `package.loaded.kobo_battery_icon`.
- Color is used only with color rendering on and a 32-bit target. Otherwise red, green and the tint become their grays.
- Night: ink and paper invert as the rest of the bar does. Red, green and the tint are painted as complements, like stock highlight colors, so both the inverted buffer and the Libra Colour's hardware inversion show them true. Only the device can confirm the hues on the Kaleido panel.
- Tests: `tests/panel/status-bar-battery.lua`, `tests/panel/battery-mark.lua`, `tests/panel/battery-outline.lua`, and the `scene-battery.lua` scene of [the render harness](../../tests/menu-render/README.md).
