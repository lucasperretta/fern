# ✨ Using Fern

A short tour of what Fern adds, and where to find it. Everything KOReader does is still there; Fern changes how you reach it.

**Contents:** [The panel](#-the-panel) · [Read-along](#-read-along) · [Headphone picker](#-headphone-picker) · [Sheets](#-sheets) · [Home](#-home) · [Status bar](#-status-bar) · [Theme & colors](#-theme--colors) · [Battery](#-battery-indicator) · [Fern tab and launch](#-fern-tab-and-launch) · [Page buttons](#-page-buttons)

## 📚 The panel

Tap the status bar at the top of the screen, on Home or in a book. One panel drops down. The rail on its left switches category.

| Where | Rail | What is there |
|---|---|---|
| Home | **Library** | Continue reading, recently opened, collections and favorites, annotations, reading statistics |
| | **Settings** | Library, Screen, Theme & colors, Connections, Controls, Sleep & power, Audio, Documents, Language, Device, Lookup |
| | **More** | Storyteller and other libraries, reading tools, maintenance, help, power options |
| In a book | **Book** | The narration card, chapters, bookmarks and highlights, find, go to page, book details |
| | **Text** | Font, size, line spacing and margins with − and + buttons; every other text option one level down |
| | **Audio** | Play, speed, sleep timer, chapters, headphones, narration settings |
| | **More** | Settings, Storyteller, reading tools, exit |

- **Exit** is at the bottom of the rail.
- The panel closes when you tap outside it or tap ✕.
- Every KOReader setting has a place in the panel. Nothing was removed. A setting that Fern does not know, for example from a plugin you add, appears under **More**.
- KOReader's bottom menu in a book is folded into **Text**.

## 🎧 Read-along

Open a book that carries narration, such as a Storyteller EPUB. See [storyteller.md](storyteller.md) for getting those books onto the Kobo.

| Do this | And |
|---|---|
| **Double-tap a sentence** | Narration starts at that sentence. If no headphones are connected, the picker opens first |
| Listen | The sentence being read stays in full ink and the rest of the page dims. Pages turn with the narrator |
| Turn pages yourself | Narration continues. A **Return to narration** control appears; tap it to jump back to the narrator's page |
| Tap the corner player | Play or pause in its circle; **Return to narration**, the speed, **Back** and **Skip** in one pill beside it. It collapses to a small control so the page stays clear |
| Press next or previous on your headphones | Skips forward or back by the player's Back and Skip seconds (15 or 30). Fast-forward and rewind do the same |
| Put the Kobo to sleep and wake it | Bluetooth comes back and your headphones reconnect on their own |

Good to know:

- **Whole sentences.** With the style tweak *Keep narrated sentences on one page* on, a narrated sentence that would be cut by a page break moves to the next page. Turn it on once for all books ([first run](install.md#-first-run)). It needs Fern's renderer, which loads only on KOReader v2026.07.1.
- **Bluetooth turns itself on** when a read-along book opens. Switch that off in the narration settings if you read those books silently.
- **Speed, sleep timer and chapters** are in the **Audio** tab.
- **Daytime narration refresh** is an optional trial that refreshes the page differently in bright light. It is off unless you enable it in the narration settings.
- Audio goes to Bluetooth headphones or speakers in stereo. The Kobo has no speaker.

## 🎧 Headphone picker

**Audio → Headphones** opens one window for everything Bluetooth.

- Devices you paired before are listed first. Tap one to connect.
- To add headphones, put them in pairing mode and tap them when they appear. The list pages if there are many.
- If a connection fails, the window says why and offers **Retry**. **Cancel** stops an attempt that is taking too long.
- If you opened the picker by double-tapping a sentence, that sentence starts playing as soon as audio is ready.

If there is no sound: check that the headphones are not connected to your phone, open the picker, and reconnect. If the list stays empty, exit Fern and open it again from the **Fern** tab, which powers Bluetooth on first.

## 📋 Sheets

A sheet is a short list of actions that opens beside what you touched.

| Touch | Sheet |
|---|---|
| Hold and drag over text | **Selected passage**: play narration from here, highlight, add note, dictionary, more |
| Hold a word | **Selected word**: dictionary, highlight, add note, play narration from here |
| Tap a highlight | **Saved highlight**: its text, add note, style, color, adjust selection |
| Tap a note | **Saved note** |
| Tap a link | **Link**: follow it, or other actions for it |
| Hold a book on Home | Open, add to collection, book details, select books, more |
| Hold a Storyteller book | Download, book details |
| Select several books | Add to collection, reading status, more |

**More actions** in any sheet holds the less common ones, including anything a plugin adds.

## 🏠 Home

Home is KOReader's file browser in cover view, restyled.

- **Covers** fill a clean grid, with no badges, frames or progress marks.
- **Layout.** Choose rows and columns separately for portrait and landscape under **Settings → Library → Cover grid layout**.
- **Shelves and backgrounds.** Under **Settings → Library**, pick wooden or grayscale shelves or one of 72 paper patterns. On a shelf, each row of covers stands on a ledge.
- **Storyteller.** Books on your server follow the books on the Kobo. **Sync**, **Search**, **Sort** and **Cloud** sit in the bar at the bottom.
- **Folders** still work. Home is the folder KOReader calls the Home folder.

## 📶 Status bar

The same bar shows on Home and above the panel in a book: clock, battery, Wi-Fi, Bluetooth and the light.

Tap an item for its popup, such as Wi-Fi networks, Bluetooth headphones, or brightness and warmth. The bar reports state without turning anything on.

## 🎨 Theme & colors

**Settings → Theme & colors.**

| Setting | What it does |
|---|---|
| **Palette** | 28 palettes in four families: Greens & sage, Rainbow pastels, Woods & earth, Bold & deep. The default is Sage |
| **Intensity** | Medium, Strong (the default) or Vivid. A color e-ink screen shows about a third of a pastel's color, so stronger levels are what make a tint visible on the Libra Colour |
| **Where colors apply** | Everywhere, menus and sheets, top panel only, or nowhere (classic gray) |
| **Accent color** | Tints the selected tab and cards |
| **Soft surfaces** | Tints menu and sheet backgrounds instead of white |
| **Backgrounds and bars** | A soft wash of the palette on backgrounds, and color on the status bar and reading footer |
| **Shelves follow the palette** | Home's shelves take the palette's color. Wood palettes keep the real wood |
| **Highlights follow the palette** | New highlights use the palette. Saved ones keep their color |
| **Contrast boost** | Darkens tinted text and icons slightly, for e-ink |
| **Night palette** | Same as day, or a separate palette used automatically in night mode. Colors are shifted beforehand so they survive the inversion |
| **Restore the default look** | Sage, Strong, everywhere |

With color rendering off, palettes become shades of gray and the press tint darkens by the intensity amount.

## 🔋 Battery indicator

A wider battery in the status bar, with a fill that follows the real level.

- **Battery style:** percentage inside the battery, or icon only.
- **Number contrast:** split color, soft fill or outlined number, so the percentage stays readable at any level.
- **Red** below 15%. **Green with a bolt** while charging.
- It stays readable in grayscale and in night mode.

Both settings are under **Theme & colors**.

## 🌿 Fern tab and launch

Kobo Home has a **Fern** tab.

- **Tap** opens Fern. Bluetooth and Wi-Fi turn on, the Kobo joins your saved network without asking, and Fern waits a few seconds for the connection before it appears.
- **Hold** for about a second opens the NickelMenu list, with any other entries you have.
- After a tap, more taps are ignored for ten seconds, so an impatient second tap does not start Fern twice.
- **Exit** in the panel returns to Kobo Home.
- After sleep, Wi-Fi comes back without dialogs, if you set the three options in the [first-run list](install.md#-first-run).

If holding the tab does not open the list on your device, see [Rollback](install.md#-rollback).

## 🔘 Page buttons

- A short press turns one page, as always.
- **Hold** a page button for half a second and release to jump to the first or last page of the book.
- While narration plays or is paused and its player is in front, the buttons control the audio instead (on by default, **Page buttons control audio** in the Audio tab): the upper button (the right one in landscape) raises the volume and its hold plays or pauses; the other lowers it and its hold steps to the next quick speed. Volume moves in ten even steps. Each change shows a volume indicator above the player (a rounded bar, a speaker icon and the level, up to 100%); it hides by itself after 2 s with one refresh that clears the page. Two selects under that switch change this: **Button press** can move to the next or previous sentence instead, and **Button hold** can change the volume, repeating while held. With the player hidden, they turn pages; use **Return to narration** to rejoin the narrator.
