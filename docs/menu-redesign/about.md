# 🌿 About Fern

About Fern is a panel page with Fern's version, the KOReader release it runs on, and the credits. The maintainer approved the design on 2026-12-12. Code: [`patches/KoboAbout.lua`](../../patches/KoboAbout.lua). Host test: [`tests/kobo-about.lua`](../../tests/kobo-about.lua). Render: `scene-about.lua` in [the render harness](../../tests/menu-render/README.md).

## 🧭 Entry points

- **Fern pill.** The panel header shows a pill with the frond and a serif **Fern** to the left of **×** on every panel page at Home and in a book, except About Fern itself. When a subpage title would not fit beside the full pill, the pill shows the frond alone. A press tints the pill, outlines it in the accent and fills the frond. A tap opens About Fern as a subpage of the page it was tapped on, and Back returns there.
- **Settings row.** About Fern (frond icon, the version as its value, chevron) is the last row of Home › Settings, after Lookup & search. The Settings page is taller so that all twelve rows fit on one page. In a book it is the last row of More › Settings, on page 2.
- **Help & about.** More › Help & about › About opens the same page in the panel. Stock KOReader menus, used when the panel is off or cannot open, keep the stock About dialog from `2-fern-name.lua`.

## 📄 Page

The page fits on one panel page at the default font size and follows the theme's palette, intensity and night mode.

- **Fern card:** the solid frond on a tile in the theme's tint, **Fern** with the version, "Based on KOReader" with the release, and the repository address `github.com/lucasperretta/fern`.
- **Contributors:** the maintainer by GitHub username only, never the full name, then the open-source projects Fern is built on with their authors and licenses, and the icon, font and license fine print.
- **Models:** two cards, Claude (Anthropic) and Codex (OpenAI), with the models used and what they helped with.
- **Footer:** "Not affiliated with KOReader, Kobo or Rakuten."

The page text lives in `KoboAbout.lua` (`M.CREDITS`, `M.FINE_PRINT`, `M.MODELS`, `M.FOOTER`), and the host test checks it word for word.

## 🔢 Version

The version is never written in the code. `release/build-release.py` writes its `--version` into `.adds/koreader/patches/fern-version.txt` in the package, and the page and the Settings row read that file. A tree without it, such as a development copy, shows "Development build" and no row value. The KOReader release comes from `Version:getCurrentRevision()`, as in the stock About dialog.

## 🔒 Privacy

The page shows only the maintainer's GitHub username, public project names, upstream authors as they credit themselves, licenses, model names and version numbers. The public export's privacy scan flags the bare username. `release/export-public.py` allows it on one exact line, `M.MAINTAINER = "…"` in `patches/KoboAbout.lua` (`APPROVED_LINES`); everywhere else the rule still applies.
