# 🖼️ Design reference data

[`atlas.html`](../../atlas.html), at the project root, is built from this folder. Its pictures are in `atlas-pictures/`, beside it. When to use and update it: [Design reference](../agents/design-reference.md). Run the commands from the root, with plain Python unless noted.

## 🔄 Commands

| To | Run |
|---|---|
| Rebuild the page after editing the data | `python3 docs/design-reference/reference.py build` |
| Replace a picture, or add the first one (needs Pillow and NumPy) | `python3 docs/design-reference/reference.py picture SCREEN/STATE FILE.png` |
| Mark a picture outdated | `python3 docs/design-reference/reference.py outdated SCREEN/STATE "What changed"` |
| Make one file to share, `atlas-single.html` (ignored by Git) | `python3 docs/design-reference/reference.py single` |
| Check everything (the browser part needs Playwright and its Chromium) | `python3 docs/design-reference/reference.py check` |

- **`picture`** takes the whole screen in its own size, 1264 × 1680 or turned. It finds the bounds of the screen, keeps the old note, and clears the outdated mark once no old picture is left. For the rest, see `picture --help`.
- **A new render** comes from the [render harness](../../tests/menu-render/README.md), which needs an ARM builder that isn’t in Git. Without it, mark the old picture outdated, or put in a screenshot from a Kobo with `--screenshot`.
- **`check`** names what it skips. It finds KOReader’s code as the host tests do: in `KOREADER_STOCK`, or in the tree `tests/setup-host.sh` keeps. It proves that cited lines exist, not what they say: read them.

## 🗂️ Files

| File | What it holds |
|---|---|
| `screens/*.json` | The screens of each section, in order |
| `measurements.json` | Sizes, layers and screen refresh for each kind of window. A screen or a state names its set |
| `reference.json` | The sections; `backdrops`, the states whose pictures stand behind cut ones; and `aliases`, old addresses and where they lead now |
| `looked-at.txt` | The pictures somebody has looked at for private details, by name |
| `page.html`, `page.css`, `page.js` | The page around the data |

- **A screen** has `id`, `name`, `where` (Home, book or both), `builder` (its code), `trigger` (how it opens), `measurements` (its set) and `states`, and can have `behavior`, `opens` and `book_page` (true where the book’s text shows, for the warning about line breaks). A state has `tag`, `condition`, and `pictures` or `missing` (why), and can have its own `reach` (how to get there), `builder`, `behavior` and `measurements`.
- **IDs.** `atlas.html#screen/state` is the address of a state. Keep IDs and tags. If one must go, add an alias.
- **Pictures.** Each is stored once, named by its content, so an unchanged one keeps its name. Never edit the folder by hand: `picture` adds to it, and each build deletes what no state uses. In a picture’s data, `frame` is the whole screen, `bounds` the screen itself and `bands` its rows of ink, in pixels.
- **Nothing private.** Names, accounts, addresses, servers and devices in a picture or a text are invented, and a web address ends in `.example`. Put the invented ones in before the render is made. No scan can read a picture, so look at each new one in full size, then add its name to `looked-at.txt`. The public export and its host test stop at a picture that isn’t listed.
- **Size.** The page is about 1.4 MB, the pictures 32 MB and the single file 44 MB. One changed picture adds its own 5 to 90 KB to Git, and the page about 0.3 MB until Git packs its files.
- **Merge conflicts.** Merge the data, then build: it writes the page anew. If it says a picture is lacking, take it back from the side that has it: `git checkout HEAD -- atlas-pictures/NAME.webp`, or `MERGE_HEAD`.
