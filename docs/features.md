# ✨ Using Fern

A short tour of what Fern adds, and where to find it. Everything KOReader does is still there; Fern changes how you reach it.

**Contents:** [The panel](#-the-panel) · [Read-along](#-read-along) · [Headphones](#-headphones) · [Sheets](#-sheets) · [Home](#-home) · [Status bar](#-status-bar) · [Theme & colors](#-theme--colors) · [Battery](#-battery-indicator) · [Fern tab and launch](#-fern-tab-and-launch) · [Page buttons](#-page-buttons)

## 📚 The panel

On Home or in a book, swipe down from the top edge to open the panel. Use the tabs on the left to switch categories.

| Where | Rail | What is there |
|---|---|---|
| Home | **Library** | Continue reading, recently opened, collections and favorites, annotations, reading statistics |
| | **Settings** | Library, Screen, Theme & colors, Connections, Controls, Sleep & power, Audio, Documents, Language, Device, Lookup |
| | **More** | Storyteller and other libraries, reading tools, maintenance, help, power options |
| In a book | **Book** | Original narration, Chapters, Bookmarks & highlights, Find in book, Go to page, Book details |
| | **Text** | Font, size, line spacing and margins with − and + buttons; every other text option one level down |
| | **Audio** | Play, Speed, Sleep timer, Chapters, Headphones, Narration settings |
| | **Settings** | Screen, Theme & colors, connections, controls, sleep and power, and more |
| | **More** | Storyteller, reading tools, exit |

- The status bar matches the rail’s fill and separator while the panel is open. In a book, the return arrow leads to Home. The three-dot icon opens **More**. **Exit** is at the bottom of the rail.
- Tap **Fern** in the panel header or choose **More → About Fern** for the version and credits.
- The scroll bar at the edge of a popup or sheet shows how much more you can scroll.
- The panel closes when you tap outside it or tap ✕.
- Every KOReader setting has a place in the panel. Nothing was removed. A setting that Fern does not know, for example from a plugin you add, appears under **More**.
- KOReader's bottom menu in a book is folded into **Text**.

## 🎧 Read-along

Open a book that carries narration, such as a Storyteller EPUB. See [storyteller.md](storyteller.md) for getting those books onto the Kobo.

| Do this | And |
|---|---|
| **Double-tap a word** | Narration starts at the sentence containing the word. If audio needs a connection, **Choose a device** opens first |
| Listen | The sentence being read stays in full ink and the rest of the page dims. Pages turn with the narrator |
| Turn pages yourself | Narration continues. A **Return to narration** control appears; tap it to jump back to the narrator's page |
| Use the minified player | Tap Play/Pause or use the Speed button, Back and Skip. Tap the up-chevron button to open the bottom player |
| Press next or previous on your headphones | **Headphone buttons** skips by sentence by default, or by 15 or 30 seconds. With sentences, back restarts the current sentence, or goes to the previous one in the first three seconds. Fast-forward and rewind keep the player's skip intervals. |
| Use the bottom player | Tap the title for Chapters, drag the progress pill to seek, or adjust speed, Sleep timer and Volume |
| Press the power button briefly while narration plays | The listening lock screen keeps narration playing with the light off, the cover visible and the bottom player open. Press again to return to the current sentence |
| Tap the sun on the listening lock screen | Turn the frontlight on or off without changing the saved brightness or warmth |
| Tap **Lock** | The touch controls dim. Press and hold **Hold to unlock** to use them again |

In **Audio → Narration settings → General settings**, **Player opens as** offers **Bottom player**, **Minified player**, **No player** and **Last used**. With **No player**, the page buttons can still control audio. Use **Audio → Narration settings → Open the player** to bring up the bottom player. **Keep player space** reserves room for the minified player before playback and has no effect with **No player**.

Good to know:

- **Whole sentences.** With the style tweak *Keep narrated sentences on one page* on, a narrated sentence that would be cut by a page break moves to the next page. Turn it on once for all books ([first run](install.md#-first-run)). It needs Fern's renderer, which loads only on KOReader v2026.07.1.
- **Bluetooth turns itself on** when a read-along book opens. Switch that off in the narration settings if you read those books silently.
- **Speed**, **Sleep timer** and **Chapters** are in the **Audio** tab.
- **Audio → Dim text** defaults to **All around**. Choose **Only ahead** to leave text you’ve already heard at full contrast. **Surrounding text** still controls how much the other text fades.
- **Daytime narration refresh trial** is an optional trial that refreshes the page differently in bright light. It is off unless you enable it in the narration settings.
- Audio goes to Bluetooth headphones or speakers in stereo. The Kobo has no speaker.

## 🎧 Headphones

**Audio → Headphones** in a book and **Settings → Audio → Bluetooth** on Home open Bluetooth settings.

- Tap a paired device to connect or disconnect.
- For a new device, tap Bluetooth in the status bar, choose **Pair new headphones…**, then tap **Pair** beside its name.
- If a connection fails in **Choose a device**, tap **Retry** or **Choose another pair**.
- If Play or a double-tap opened **Choose a device**, the dialog closes and narration starts once any headphones are ready, even during a scan or pairing. Cancel to stop waiting.
- Fern leaves saved AirPods alone when it detects playback or a call on another device. If that happens on wake, the player closes. Paused or free AirPods can reconnect automatically. Use **Play** or **Connect** to take them.

If there is no sound, check whether the headphones are connected to another device, then reconnect from the Bluetooth popup.

## 📋 Sheets

A sheet is a short list of actions that opens beside what you touched.

| Touch | Sheet |
|---|---|
| Hold and drag over text | **Selected passage**: play narration from here, highlight, add note, dictionary, more |
| Hold a word | **Selected word**: dictionary, highlight, add note, play narration from here |
| Tap a highlight | **Saved highlight**: its text, add note, style, color, adjust selection |
| Tap a note | **Saved note** |
| Tap a link | **Selected link**: follow it, or other actions for it |
| Hold a book on Home | Open, add to collection, book details, select books, more |
| Hold a Storyteller book | Download, book details |
| Select several books | Add to collection, reading status, more |

**More actions** in any sheet holds the less common ones, including anything a plugin adds.

## 🏠 Home

Home shows folders, local books and Storyteller books in a cover grid.

- The ivory download badge marks Storyteller books that are available, queued or downloading. During download it shows the percentage.
- **Settings → Library → Reading progress** is on by default and shows an ivory ribbon with the percentage on local books. Books with no saved reading progress show **To read** on two lines. A check inside a seal marks finished books.
- **Settings → Library → Cover grid layout** sets rows and columns for each orientation. Portrait defaults to 4 × 3 and landscape to 5 × 2. The same dimensions apply in the file browser, and its other settings remain available there. Two more options are on by default.
  - **Show current book** gives the last book you opened its own row on the first page if the book is on Home. Its cover stays uncropped. The title and author each get up to two lines, with an ellipsis when needed. The book appears only once, and later pages have the usual number of rows.
  - **Hardcover** adds depth to book covers and Home ledges. Turn it off for flat covers and the original ledges. The Sleep screen keeps its original cover display.
- Under **Settings → Library**, **Show shelves** is on by default and puts ledges below regular rows of covers. **Shelf style** offers Wood (the default) and Grayscale, both with inset ends. It also has **Wood color**, **Grain visibility**, and **Shelf angle** controls. **Home background** starts at Wood and can be changed independently to a plain surface, grain or one of 72 paper patterns.
- **Storyteller.** Books on your server follow the books on the Kobo. Use **Search** in the status bar. The Home footer has **Sort books**, **Cloud** and **Sync**.
- Tap a folder to open the Home folder view over the grid. Go up from Home to use the file browser.

## 📶 Status bar

Home and the panel in a book share the same status bar. On Home, the background extends to every edge behind the status bar and Home footer. Both use matching Round controls without dividers. Orbit shows rotation, with a tilted reader when rotation is automatic. Tiles opens More in the Home footer. The compact battery indicator keeps its charge colors.

Wi-Fi and Bluetooth icons are black when connected, gray when on but disconnected or connecting, and crossed out when off or unavailable. The Wi-Fi icon shows connection state only. Fern does not estimate signal strength.

Tap the clock to see the time, date and current month with today highlighted. Tap **×** or outside the clock popup to close it. For 24-hour time, turn off **Settings → Language, time & units → Time and date → 12-hour clock**. AM/PM is the default for new installs. Updates keep the existing time format.

Tap the Wi-Fi, Bluetooth or light icon for its controls. If you switched Wi-Fi or Bluetooth off in Fern, the first tap on Home turns it on. Tap again to open its controls.

In the Bluetooth popup, the **⋯** next to a paired device offers **Rename…**. The new name shows everywhere in Fern, and only in Fern: Kobo Home and your other devices keep the original. Save an empty name, or tap **Reset to original name**, to go back. Forgetting the device keeps its name in Fern, so it comes back if you pair the same device again.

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
- With the [first-run settings](install.md#-first-run), Fern tries to reconnect quietly after sleep. When both radios need to start, Bluetooth gets the first six seconds. If a wake scan finishes with no networks, Fern can hold Bluetooth off for one Wi-Fi retry and restore it afterward. It does this only if Bluetooth is idle, no device is connected and no headphone or audio work is underway.

If holding the tab does not open the list on your device, see [Rollback](install.md#-rollback).

## 🔘 Page buttons

- A short press turns one page, as always.
- **Hold** a page button for half a second and release to jump to the first or last page of the book.
- **Audio → Page buttons control audio** is on by default. While narration plays or is paused with the player in front, **Button press** defaults to **Sentence** and **Button hold** to **Volume**. Hold the upper button in portrait or the right button in landscape to raise the volume.
- Volume changes in ten steps. The bottom player shows the level inline. The volume indicator above the minified player clears after two seconds.
- Choose **Button press** or **Button hold** to assign another action, such as **Back to narration** or **Bookmark sentence**.
