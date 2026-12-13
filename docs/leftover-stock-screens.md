# 🧩 Leftover stock screens

Most of what a reader sees in Fern is drawn in the Fern style: the panel, the sheets, the status popups, framed dialogs and Fern list rows. A few KOReader screens and dialogs still show their stock layout. This page lists them for a future redesign run, most visible first, with where each appears, where it opens in the source and a short suggestion.

Status: **audited on December 12, 2026, read-only.** Nothing here is approved for building. A redesign is a design change, so it needs a rendered preview and the maintainer's approval first (see [Working with the human](../AGENTS.md#-working-with-the-human)). When you work on Fern, suggest redesigning one of these groups to the maintainer.

Source paths:

- `patches/…` and `forks/audiobook.koplugin/…` are in this repo.
- `frontend/…` and `plugins/…` are stock KOReader v2026.07.1.
- `storytellersync.koplugin/…` is the Storyteller Sync plugin.

Line numbers are from the audit date and drift as the files change: search for the named function or widget if a line no longer matches.

## 🎨 What Fern restyles already

- **Top menu and bottom settings.** The Fern panel replaces both (`patches/2-kobo-menu-panel.lua`). Every native submenu it opens is drawn as Fern panel rows (`patches/KoboMenuPanel.lua`).
- **Small dialogs get the Fern popup frame** (`patches/2-fern-dialogs-shared.lua`). This covers info and confirm boxes, button dialogs, text viewers, steppers, date pickers, text inputs with the keyboard, the frontlight dialog, toasts and the Wi-Fi network list. Only the frame changes: inside, the buttons, marks and wording stay stock. That is why several dialogs below are listed even though they are framed.
- **Lists** get Fern rows and the Fern pager (`patches/2-fern-dialogs-lists.lua`, `patches/2-fern-consistency-chrome.lua`, `patches/2-fern-library-browser.lua`).
- **Full-screen windows** get the Fern header, and key/value pages get the Fern pager (`patches/2-fern-consistency-chrome.lua`). The body underneath stays stock.
- **Not restyled at all:** a stock touch menu opened outside the panel, the bottom ConfigDialog, SortWidget, the bodies of BookStatusWidget, Book map, Page browser and Calendar view, the dictionary window, Vocabulary builder, Terminal, the keyboard layout chooser, RadioButtonWidget, ProgressbarDialog and anything marked `_plugin_chrome`.

## 🎧 Bluetooth

✅ **Completed for version 0.2 on the host.** The Bluetooth popup opens [Bluetooth settings in the Fern panel](menu-redesign/audio-dialogs.md#-bluetooth-settings) at Home and in books. The scan, results, connection, device options, Choose headphones and Rename device dialogs use the shared Fern styling. The plugin keeps its playback and pairing flows. Physical checks remain open.

## 🖥️ Full screens reachable by a normal tap

| Screen | Where it appears | Opens at | Suggestion |
|---|---|---|---|
| **The whole stock top menu**, opened at the chosen search result, after a stock search field, results list and "go there?" confirm | Panel › More › Help & about › **Menu search** › type › pick a result (Home and book) | `patches/KoboMenuPanel.lua:1774-1785` calls the stock `onMenuSearch`; search UI `frontend/ui/widget/touchmenu.lua:1215` (input `:1305`, results `:1267`, confirm `:1231`) | Search the panel's own tree and open the hit with `Panel:openMenu(path)` (`patches/KoboMenuPanel.lua:1791`), or drop the Menu search row from `patches/kobo-menu-plan.lua` |
| **Battery statistics:** a full-screen key/value page | Tap the battery icon in the status bar; Settings › Sleep & power › Battery statistics | `patches/kobo-status-bar.lua:418` sends `ShowBatteryStatistics` → `plugins/batterystat.koplugin/main.lua:198`, `:220` | A Battery status popup like Wi-Fi and Screen, with a few label and detail rows |
| **Dictionary window:** definition box and a stock button grid; Wikipedia results use it too | Hold a word › Dictionary › Full entry ›; select a passage › Dictionary; Dictionary or Wikipedia lookup from the panel; links inside a definition | `frontend/apps/reader/modules/readerdictionary.lua:1513`; Fern adds only "Back to word" (`patches/2-kobo-reader-sheets.lua:770`) | Extend the Fern lookup subpage (`patches/2-fern-reading-lookup.lua`) to passages and the lookup field; make Full entry a scrolling sheet page |
| **Book status:** cover, stats, rating, review box, status buttons | Panel › Book › Book details › Book status | `frontend/apps/reader/modules/readerstatus.lua:28` | Reuse the Home book sheet's Status page (`patches/storyteller-home/StorytellerBookActions.lua:313-318`) as a reader sheet |
| **Book information:** a key/value list | Panel › Book › Book details › Book information; Home book hold › Details › Information; folder file hold | `frontend/apps/filemanager/filemanagerbookinfo.lua:275`; Home path `patches/storyteller-home/StorytellerBookActions.lua:304` | Label and detail rows in a popup or in the Home sheet's Details page |
| **Reading statistics** key/value pages and the **Calendar view** month grid | Home panel › Library › Reading statistics; book More › Reading tools › Statistics | `plugins/statistics.koplugin/main.lua:1262-1383` (`:1305`), calendar `:2749` | Panel or sheet rows; the calendar needs its own design (low priority) |
| **Book map** and **Page browser** thumbnail screens (Fern header only) | Panel › Book › Navigation tools | `frontend/apps/reader/modules/readerthumbnail.lua:95`, `:104` | Leave as is, or give them a Fern toolbar later |
| **Vocabulary builder** | Panel › More › Dictionaries & translation; the dictionary window's Vocabulary button | `plugins/vocabbuilder.koplugin/main.lua:2079-2085` | Low use: hide it with the menu plan's `excluded` list, or keep it |
| **Arrange lists** (SortWidget with ▲▼ and ✓/✗) | Audio › Narration settings › Player › Arrange the bar's buttons; arranging collections, dictionaries, status bar items and gesture actions | `forks/audiobook.koplugin/main.lua:601-615`; stock `frontend/apps/filemanager/filemanagercollection.lua:779`, `:1453`, `frontend/apps/reader/modules/readerdictionary.lua:699`, `:995`, `frontend/apps/reader/modules/readerfooter.lua:1506`, `frontend/dispatcher.lua:856` | One shared Fern reorder page with up and down controls on each row, built once for every caller |
| **System statistics:** a key/value page | Panel › More › Help & about › System statistics | `plugins/systemstat.koplugin/main.lua:296` | As Book information, or remove the row |
| **Terminal emulator** | Panel › More › Maintenance › Terminal | `plugins/terminal.koplugin/main.lua:499` | Power-user only: keep it or exclude it |
| **Service and tool plugins:** OPDS, Cloud storage, News downloader, Wallabag, Calibre, Text editor, Profiles, Book shortcuts, Read timer, QR clipboard, Move to archive. Their lists have Fern rows; their own windows and pickers stay stock | Panel › More › Libraries & services, Reading tools, Maintenance | Each plugin's `main.lua`; groups in `patches/kobo-menu-plan.lua` | Exclude the ones Fern doesn't support; give the rest the shared list and sheet treatment |
| **Advanced settings** and **Developer options:** a warning, raw setting names, a raw input | Home panel › More › Maintenance | `frontend/apps/filemanager/filemanagermenu.lua:528`, `:535` | Debug only: exclude them in `patches/kobo-menu-plan.lua` |
| **Quickstart guide:** KOReader's own HTML guide, opened as a book | Panel › More › Help & about | Native item `quickstart_guide` (`patches/kobo-menu-plan.lua:38`, `:275`) | A short Fern guide, or drop the row |

## 💬 Small dialogs that are still stock inside

Framed ones have the Fern popup frame but a stock button stack and wording inside. **Unframed** ones look fully stock.

| Dialog | Where it appears | Opens at | Frame | Suggestion |
|---|---|---|---|---|
| **Text-to-speech speed popup** (− 0.1 / + 0.1, presets, Close), stock on purpose until now | Audio › Start Text-to-Speech › speed button | `forks/audiobook.koplugin/audiobookplayer.lua:1202-1252` (`_plugin_chrome` `:1251`) | **no** | The **Playback speed** sheet for audiobooks (`forks/audiobook.koplugin/speeddial.lua`) |
| Sleep timer hours and minutes picker; "Stop the timer?" confirm | Sleep control on the bottom player; Audio › Sleep timer | `forks/audiobook.koplugin/main.lua:3725-3731`; `forks/audiobook.koplugin/audiobookplayer.lua:1789` | yes | A Fern stepper sheet; the hours column still shows stock ▲▼ |
| Narration setting editors, "Resume from …?", Audiobookshelf sign-in | Audio › Narration settings; Audiobookshelf | `forks/audiobook.koplugin/main.lua` SpinWidgets (around `:1107`, `:1138`, `:1417`); `forks/audiobook.koplugin/absbrowse.lua:311-315` | yes | Inline panel steppers, as the Text tab uses |
| Translation window | Selection sheet › Translate; Translate page | `frontend/ui/translator.lua:637`, `:821` | yes | A Fern translation subpage |
| Highlight details, View HTML, QR code | Saved highlight › More › Details; text tools | `frontend/apps/reader/modules/readerbookmark.lua:1202`; `plugins/qrclipboard.koplugin/main.lua:47` | yes | A sheet page |
| End-of-book dialog | Turning past the last page | `frontend/apps/reader/modules/readerstatus.lua:119` | yes | A sheet with the same choices |
| Handmade TOC and style tweak editors | More › Settings › Reading navigation; Text › Style tweaks | `frontend/apps/reader/modules/readerhandmade.lua:108`; `frontend/apps/reader/modules/readerstyletweak.lua:1009` | yes | Low use; fine as is |
| **Folder menu** (Home, Set as home folder, Folder shortcuts…) | Home: hold the battery slot, which is easy to trigger by accident. Other folders: hold the back icon | `patches/kobo-status-bar.lua:780-783` → `patches/2-material-library-icons.lua:247` → `frontend/apps/filemanager/filemanager.lua:1350` | yes | A Home sheet like Folder actions |
| Open with… (engine radio list) | Book hold › More › Files › Open with… | `frontend/apps/filemanager/filemanager.lua:1471` | likely | A sheet page with ✓ rows |
| Export highlights format chooser | Book hold › More › Annotations › Export highlights; Reading tools › Export | `frontend/apps/filemanager/filemanagercollection.lua:1669`; `plugins/exporter.koplugin/main.lua:179` | yes | Sheet rows |
| Restart prompt, Version box, Report a bug box | Settings that need a restart; Help & about | `frontend/ui/uimanager.lua:1641`; `frontend/ui/elements/common_info_menu_table.lua:122`, `:131` | yes | The Fern About page (`patches/KoboAbout.lua`) could hold Version |
| **Keyboard layout chooser** | Any text field › hold or tap the 🌐 key | `frontend/ui/widget/virtualkeyboard.lua:111`, `:347` | **no** | A popup list with ✓ |
| **Auto warmth** schedule pickers | Settings › Screen › Auto warmth | `plugins/autowarmth.koplugin/main.lua:257` | **no** | A panel page with ✓ rows |
| **Cloud storage download progress bar** | Cloud storage › download | `plugins/cloudstorage.koplugin/cloudstorage.lua:684` | **no** | The Fern loading bar (`patches/FernLoadingBar.lua`) |
| Storyteller server address input, sync period stepper, book-link list, sign-in and sync errors | More › Storyteller | `storytellersync.koplugin/main.lua:176`, `:242`; `storytellersync.koplugin/StorytellerBookLink.lua:125`; `storytellersync.koplugin/StorytellerSyncEngine.lua` | yes | Show errors inline, as the sync rows already do (`patches/2-fern-reading-sync.lua`) |

Judged fine as they are: note, go-to-page, search and other shared text inputs; the panel's custom value editors; rename, new folder and delete confirmations; the collection chooser; the USB Share confirm; the Wi-Fi on, password and forget dialogs; panel row help; audio file pickers; and the few toasts Fern still lets through.

## 🚪 Fallback and hidden paths

These show stock screens only when something fails, a hidden setting is on, or a user binds an unusual gesture. Fix them when you touch the code nearby.

| Screen | When | Opens at | Note |
|---|---|---|---|
| Stock touch menu for Screen, Network or Bluetooth | Only if the panel is disabled or unavailable | `patches/KoboStatusPopups.lua:94-104` | Keep this fallback for the native settings |
| The full stock top menu | Panel error, or the hidden `kobo_menu_panel_off` setting | `patches/2-kobo-menu-panel.lua:263-276`; reader `patches/2-material-library-icons.lua:627` | No UI sets that setting |
| The stock bottom ConfigDialog | Only through the `ShowConfigMenu` key or a gesture a user binds to it | `patches/2-kobo-menu-panel.lua:448-465` | Route it to the panel's Text tab to close the gap |
| Stock selection, highlight and lookup dialogs | The hidden `kobo_reader_sheets_off` setting | The `patches/2-fern-reading-*.lua` patches and `patches/2-kobo-reader-sheets.lua` | — |
| Stock reading position, folder hold, frontlight and network info dialogs | Only if the Fern sheet or popup fails to build or load | `patches/2-fern-position-sheet.lua:639-643`; `patches/2-fern-library-browser.lua:530-545`; `patches/2-material-library-icons.lua:33-47` | — |
| Stock file search | Status-bar Search without the Storyteller Home controller | `patches/2-material-library-icons.lua:173-178` | — |
| Single sleep-timer stepper | Plugin state without the Fern timer dialog | `forks/audiobook.koplugin/audiobookplayer.lua:1815` | — |
| Multiswipe gesture targets (Book status, Skim, Frontlight dialog…) | Multiswipes are off by default | `plugins/gestures.koplugin/defaults.lua` | — |

The stock frontlight dialog (`patches/KoboStatusPopups.lua:153-162`) is not reachable on the Libra Colour, which has a natural-light mixer instead.
