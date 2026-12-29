# ✨ Using Fern

A short tour of what Fern adds, and where to find it.

**Contents:** [The panel](#-the-panel) · [Read-along](#-read-along) · [Headphones](#-headphones) · [Sheets](#-sheets) · [Home](#-home) · [Status bar](#-status-bar) · [Theme & colors](#-theme--colors) · [Battery](#-battery-indicator) · [Fern tab and launch](#-fern-tab-and-launch) · [Page buttons](#-page-buttons)

## 📚 The panel

On Home or in a book, swipe down from the top edge to open the panel. Use the tabs on the left to switch categories.

| Where | Rail | What is there |
|---|---|---|
| Home | **Home** | Continue reading, Recently opened, Collections & favorites, Rows & columns, Show current book, Reading progress, Covers & shelves, Storage |
| In a book | **Book** | Chapters, Go to page, Find in book, Bookmarks & highlights, Book details |
| | **Layout** | Font, Size, Line spacing and Margins |
| Both | **Audio** | Playback & recordings, Sleep timer, Player settings and Page & headphone buttons. In a read-along book, it also has Original narration and Audio chapters |
| | **Accounts** | Storyteller, Audiobookshelf and other services |
| | **Settings** | Theme & colors, Screen & light, Sleep screen, Connections, Controls, Sleep & power, System & language and document settings |
| | **More** | Menu search, Reading statistics, Reading timer, annotations and files, plugins, support and About Fern |

- The status bar matches the rail’s fill and separator while the panel is open. In a book, the house leads to Home with a tap or a long press and turns black while you press it. The three-dot icon opens **More**. **Exit** is at the bottom of the rail.
- In **Book → Find in book**, type a word or phrase. Exact phrases appear first. **Near match** marks a less exact result. **Similar words** groups spelling suggestions. Swipe for more, hold for the chapter or tap to read there. The three dots open options for the current chapter, earlier results and **Fulltext search**, including case, accents and regular expressions.
- On Fern's English keyboard, hold a letter for alternate characters or tap **123** for symbols.
- Tap **Fern** in the panel header or choose **More → About Fern** for the version and credits.
- The scroll bar at the edge of a popup or sheet shows how much more you can scroll.
- The panel closes when you tap outside it or tap ✕.
- Settings from a plugin you add appear under **More** when Fern has no other place for them.
- The panel’s **Layout** page holds the type and page settings for the open book. The bottom settings gesture opens it directly. In a reflowable book, − and + change **Size** by one.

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
| Press the power button briefly while narration plays | The listening lock screen keeps narration playing with the light off, the cover visible and the bottom player open. A book without a cover shows black. Press again to return to the current sentence |
| Tap the sun on the listening lock screen | Turn the frontlight on or off without changing the saved brightness or warmth |
| Tap **Lock** | The touch controls dim. Press and hold **Hold to unlock** to use them again |

In **Audio → Player settings**, **Player opens as** offers **Bottom player**, **Minified player**, **No player** and **Last used**. With **No player**, the page buttons can still control audio. Use **Audio → Open the player** to bring up the bottom player. **Keep player space** reserves room for the minified player before playback and has no effect with **No player**.

Good to know:

- **Whole sentences.** In read-along books made by Storyteller 3, Fern moves a narration cue to the next page when it would otherwise split and fits there. Longer cues can span pages. This works before Play, during narration and while paused. It needs Fern’s renderer, which loads only on KOReader v2026.07.1.
- **Bluetooth turns itself on** when a read-along book opens. Turn off **Auto-enable for read-along** in **Settings → Connections → Bluetooth settings** if you read those books silently.
- **Playback speed** is under **Audio → Playback & recordings**. **Audio chapters** and **Sleep timer** are on **Audio**. Choose a length and tap **Start timer**. While it runs, reopen **Sleep timer** to add time or choose **Stop timer**.
- **Audio → Narration highlight → Dim text** defaults to **All around**. Choose **Only ahead** to leave text you’ve already heard at full contrast. **Surrounding text** still controls how much the other text fades.
- **A calm page in Light mode.** As narration moves on, Fern redraws only the letters that change while **Surrounding text** dims the rest. In Night mode, on pages with color and while a window other than the player is over the page, the usual refresh stays. In either mode, highlighting the same sentence again leaves the screen alone when nothing on the page changed. Only **Highlight style** at **Invert colors** with **Surrounding text** at 100% is refreshed each time.
- **Background Bluetooth wake trial** is an optional trial at the end of Bluetooth settings. When the Kobo wakes, Bluetooth turns on in the background, so page turns don’t wait for it. Bluetooth’s own controls, Play and opening or closing a book in that moment still do. It is off unless you turn it on.
- Audio goes to Bluetooth headphones or speakers in stereo. The Kobo has no speaker.

## 🎧 Headphones

**Settings → Connections → Bluetooth settings** opens the Bluetooth page, on Home and in a book.

- Tap a paired device to connect or disconnect.
- For a new device, tap Bluetooth in the status bar, choose **Pair new device…**, then tap **Pair** beside its name.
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
| Hold a book on Home | Open, add to collection, Reading status, Book details and More actions. **Select books** is under **More actions** |
| Hold a Storyteller book | Download, book details |
| Select several books | Add to collection, reading status, more |

**More actions** in any sheet holds the less common ones, including anything a plugin adds.

## 🏠 Home

Home shows folders, local books and Storyteller books in a cover grid.

If artwork is missing, unreadable or still loading, Fern draws a Hills cover with the title and, when available, the author. Without a title it uses the file name. The same cover appears in lists and book cards. It gives way to the real picture when available. Fern never saves it as the book’s artwork or uses it on the Sleep screen or listening lock screen.

- The ivory download badge marks Storyteller books that are available, queued or downloading. When the download size is known, it shows an arrow above the percentage.
- **Home → Reading progress** is on by default and shows an ivory ribbon with the percentage on local books. Books with no saved reading progress show **To read** on two lines. Choosing Reading or On hold as Reading status changes **To read** to **0%**. A check inside a seal marks finished books.
- **Home → Rows & columns** sets rows and columns for each orientation. The covers behind the open panel follow once you pause. Portrait defaults to 4 × 3 and landscape to 5 × 2. The same dimensions apply in the file browser, and its other settings remain available there. Two related options are on by default.
  - **Show current book** on the Home panel gives the last book you opened its own row on the first page if the book is on Home. Its cover stays uncropped. The title and author each get up to two lines, with an ellipsis when needed. The book appears only once, and later pages have the usual number of rows.
  - **Hardcover** under **Home → Covers & shelves** adds depth to book covers and Home ledges. Turn it off for flat covers and the original ledges. The Sleep screen keeps its original cover display.
- Under **Home → Covers & shelves**, **Show shelves** is on by default and puts ledges below regular rows of covers. **Shelf style** offers Wood (the default) and Grayscale, both with inset ends. It also has **Wood color**, **Grain visibility**, and **Shelf angle** controls. **Home background** starts at Wood and can be changed independently to a plain surface, grain or one of 72 paper patterns.
- **Storyteller.** Books on your server follow the books on the Kobo. **Search** in the status bar finds them and the books on the Kobo, also those in folders inside the Home folder. The Home footer has **Sort books**, **Cloud** and **Sync**.
- Tap a folder to open the Home folder view over the grid. Go up from Home to use the file browser.

## 📶 Status bar

Home and the panel in a book share the same status bar. On Home, the background extends to every edge behind the status bar and Home footer. Both use matching Round controls without dividers. Orbit shows rotation, with a tilted reader when rotation is automatic. Tiles opens More in the Home footer. The compact battery indicator keeps its charge colors.

Wi-Fi and Bluetooth icons are black when connected, gray when on but disconnected or connecting, and crossed out when off or unavailable. The Wi-Fi icon shows connection state only. Fern does not estimate signal strength.

Tap the clock to see the time, date and current month with today highlighted. Tap **×** or outside the clock popup to close it. For 24-hour time, turn off **Settings → System & language → Time and date → 12-hour clock**. AM/PM is the default for new installs. Updates keep the existing time format.

Tap the Wi-Fi, Bluetooth or light icon for its controls. When Wi-Fi is off, the first tap turns it on and connects, on Home and in a book. With no saved network nearby, the network list opens. If you switched Bluetooth off in Fern, the first tap on Home turns it on. Tap again to open the controls.

In the Bluetooth popup, the **⋯** next to a paired device offers **Rename…**. The new name shows everywhere in Fern, and only in Fern: Kobo Home and your other devices keep the original. Save an empty name, or tap **Reset to original name**, to go back. Forgetting the device keeps its name in Fern, so it comes back if you pair the same device again.

## 🎨 Theme & colors

**Settings → Theme & colors.**

| Setting | What it does |
|---|---|
| **Light**, **Night** | Show each mode and switch the display to it. Night mode keeps the hue of the palette |
| **Palette** | One grid of twelve named colors. The default is Sage. A color you chose earlier stays in the grid |
| **Add a color**, **Edit color** | Up to twelve colors of your own, each with a name, set by Hue, Strength and Lightness |
| **Intensity** | Medium, Strong (the default) or Vivid. A color e-ink screen shows about a third of a pastel's color, so stronger levels are what make a tint visible on the Libra Colour |
| **Set Light and Night separately** | Gives Night mode its own palette and intensity |
| **Where colors apply** | Ten switches: icons, the selected tab mark, checks, card labels, the selected tab and cards, backgrounds, the top and bottom bars, shelves, highlights and **Contrast boost** |
| **Color the top and bottom bars** | Plain bars and the reading footer take the palette's color. On by default |
| **Shelves follow the palette** | The ledges on Home take the palette's color. Wood palettes keep the real wood. On by default |
| **Highlights follow the palette** | New highlights use the palette. Saved ones keep their color. On by default, unless you chose a highlight color for all books |
| **Restore the default look** | Sage at Strong, with every other choice on this page back at its default |

With color rendering off, palettes become shades of gray.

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

- A press turns one page the moment the button goes down, in a book and on Home. Keeping it down does nothing more.
- **Audio → Page & headphone buttons → Act on button down** is on by default. Turn it off if you want to hold the page buttons: a press then acts when you let go, and **holding** a button for half a second jumps to the first or last page of the book or of Home.
- **Audio → Page & headphone buttons → Page buttons control audio** is on by default. While narration plays or is paused with the player in front, **Button press** defaults to **Sentence**, and the sentence changes as soon as the button goes down. **Button hold** defaults to **Volume** and is gray until you turn **Act on button down** off. Then hold the upper button in portrait or the right button in landscape to raise the volume.
- Volume changes in ten steps. The bottom player shows the level inline. The volume indicator above the minified player clears after two seconds.
- Choose **Button press** or **Button hold** to assign another action, such as **Back to narration** or **Bookmark sentence**.
