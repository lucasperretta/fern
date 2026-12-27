# 🧩 Leftover stock screens

Most of what a reader sees in Fern is drawn in the Fern style: the panel, the sheets, the status popups, framed dialogs and Fern list rows. A few KOReader screens and dialogs still show their stock layout. This page lists them for a future redesign run, most visible first, with where each appears, where it opens in the source and a short suggestion.

Status: **audited on December 12, 2026, read-only.** Nothing here is approved for building. A redesign is a design change, so it needs a rendered preview and the maintainer's approval first (see [Working with the human](../AGENTS.md#-working-with-the-human)). When you work on Fern, suggest redesigning one of these groups to the maintainer.

Source paths:

- `patches/…` and `forks/audiobook.koplugin/…` are in this repo.
- `frontend/…` and `plugins/…` are stock KOReader v2026.07.1.
- `storytellersync.koplugin/…` is Storyteller Sync.

Line numbers are from the audit date and drift as the files change: search for the named function or widget if a line no longer matches.

## 🎨 What Fern restyles already

- **Developer tools.** [Maintenance](../patches/2-fern-maintenance.lua) groups System statistics by section. Terminal emulator, Text editor and the News downloader feed editor use Fern headers and buttons with their native fields. Edit Fern defaults opens the shared list. Hold either editor’s title to see the full path or filename. Edit alias keeps both fields open if a write fails. Advanced settings still warns before editing and asks before saving changes.
- **Manage plugins** and **Manage patches** show enabled counts by group and stage. Hold a plugin for its details and actions. **Profiles** keeps its actions and conditions in the panel.
- **Language support** opens at the selected entry when a provider supplies one. **Keyboard shortcuts** shows each key beside its assignment in the keyboard’s own groups.
- **Book style tweak** keeps the editor’s controls, including Suggestions and Find. **Hyphenate** shows an invalid entry below the field. **Footnote size** switches between a fixed size and a size relative to the book.
- **Top menu and bottom settings.** The Fern panel replaces both (`patches/2-kobo-menu-panel.lua`). Every native submenu it opens is drawn as Fern panel rows (`patches/KoboMenuPanel.lua`).
- **Small dialogs are Fern windows** (`patches/2-fern-dialogs-shared.lua`, drawn by `patches/FernFields.lua`; [measurements](menu-redesign/theme-notes.md#-shared-windows-and-numbers)). This covers info and confirm boxes, button dialogs, text viewers, steppers, date and time pickers, radio lists, text inputs with the keyboard, the keyboard layout list and toasts, also when a plugin opens them. The wording and the actions stay stock. The frontlight dialog, the Wi-Fi network list and the picture view keep their earlier look.
- **Keyboard.** Holding a letter opens its other characters on the same white background as the keyboard. The held key has a tint. If the popup shifts at the screen edge, lifting your finger leaves it open for a tap.
- **Lists** get Fern rows and the Fern pager (`patches/2-fern-dialogs-lists.lua`, `patches/2-fern-consistency-chrome.lua`, `patches/2-fern-library-browser.lua`).
- **Full-screen windows** get the Fern header, and key/value pages get the Fern pager (`patches/2-fern-consistency-chrome.lua`). The body underneath stays stock.
- **Arrangement lists and the file windows** are drawn by `patches/FernFileActions.lua` ([Library sync](library-sync.md#-files-and-lists)).
- **Not restyled at all:** a stock touch menu opened outside the panel, the bottom ConfigDialog, ProgressbarDialog and anything marked `_plugin_chrome`.

## 🎧 Bluetooth

✅ **Completed for version 0.2 on the host.** The Bluetooth popup opens [Bluetooth settings in the Fern panel](menu-redesign/audio-dialogs.md#-bluetooth-settings) at Home and in books. The scan, results, connection, device options, Choose headphones and Rename device dialogs use the shared Fern styling. The plugin keeps its playback and pairing flows. Physical checks remain open.

## 🖥️ Full screens reachable by a normal tap

| Screen | Where it appears | Opens at | Suggestion |
|---|---|---|---|
| **System statistics:** a key/value page | Panel › More › Help & about › System statistics | `plugins/systemstat.koplugin/main.lua:296` | As Book information, or remove the row |
| **Terminal emulator** | Panel › More › Maintenance › Terminal | `plugins/terminal.koplugin/main.lua:499` | Kept with its native actions. |
| **Service and tool plugins:** Book shortcuts, QR clipboard, Move to archive. Their lists have Fern rows; their own windows and pickers stay stock | Panel › More › Libraries & services, Reading tools, Maintenance | Each plugin's `main.lua`; groups in `patches/kobo-menu-plan.lua` | Exclude the ones Fern doesn't support; give the rest the shared list and sheet treatment |
| **Advanced settings** and **Developer options:** a warning, raw setting names, a raw input | Home panel › More › Maintenance | `frontend/apps/filemanager/filemanagermenu.lua:528`, `:535` | Kept with its native actions. |

## 💬 Small dialogs with stock wording and steps

Rows marked **yes** open as Fern windows. Their wording and order of steps are still stock. Rows marked **no** look fully stock.

| Dialog | Where it appears | Opens at | Frame | Suggestion |
|---|---|---|---|---|
| **Text-to-speech speed popup** (− 0.1 / + 0.1, presets, Close), stock on purpose until now | Audio › Start Text-to-Speech › speed button | `forks/audiobook.koplugin/audiobookplayer.lua:1165-1215` (`_plugin_chrome` `:1214`) | **no** | The **Playback speed** sheet for audiobooks (`forks/audiobook.koplugin/speeddial.lua`) |
| Narration setting editors, "Resume from …?" | Audio › Narration settings | `forks/audiobook.koplugin/main.lua` SpinWidgets (around `:1167`, `:1228`, `:1463`) | yes | Inline panel steppers, as Text uses |
| View HTML, QR code | Text tools | `plugins/qrclipboard.koplugin/main.lua:47` | yes | A sheet page |
| **Folder menu** (Home, Set as home folder, Folder shortcuts…) | Home: hold the battery slot, which is easy to trigger by accident. Other folders: hold the back icon | `patches/kobo-status-bar.lua:780-783` → `patches/2-material-library-icons.lua:247` → `frontend/apps/filemanager/filemanager.lua:1350` | yes | A Home sheet like Folder actions |
| Open with… (engine radio list) | Book hold › More › Files › Open with… | `frontend/apps/filemanager/filemanager.lua:1471` | likely | A sheet page with ✓ rows |
| Export highlights format chooser | Home book sheet › More actions › Export highlights; Reading tools › Export | `frontend/apps/filemanager/filemanagercollection.lua:1669`; `plugins/exporter.koplugin/main.lua:179` | yes | Sheet rows |
| Restart prompt, Version box, Report a bug box | Settings that need a restart; Help & about | `frontend/ui/uimanager.lua:1641`; `frontend/ui/elements/common_info_menu_table.lua:122`, `:131` | yes | The Fern About page (`patches/KoboAbout.lua`) could hold Version |
| **Auto warmth** schedule pickers | Settings › Screen › Auto warmth | `plugins/autowarmth.koplugin/main.lua:257` | **no** | A panel page with ✓ rows |
| ✅ Storyteller: server address, sync interval, **Link this book**, sign-in and sync errors, built on the host | Accounts › Storyteller | `patches/FernStorytellerAccount.lua`, `patches/FernBookLink.lua`, `patches/2-fern-reading-sync.lua` | yes | The plugin's own dialogs open only without these files |

Judged fine as they are: note, go-to-page, search and other shared text inputs; the panel's custom value editors; rename, new folder and delete confirmations; the collection chooser; the USB Share confirm; the Wi-Fi on, password and forget dialogs; panel row help; audio file pickers; and the few toasts Fern still lets through.

## 🚪 Fallback and hidden paths

These show stock screens only when something fails, a hidden setting is on, or a user binds an unusual gesture. When you touch the code nearby, suggest a fix: a new look needs a preview and the maintainer's approval first. Keep the fallbacks themselves.

| Screen | When | Opens at | Note |
|---|---|---|---|
| Stock touch menu for Screen, Network or Bluetooth | Only if the panel is disabled or unavailable | `patches/KoboStatusPopups.lua:116-128` | Keep this fallback for the native settings |
| The full stock top menu | Panel error, or the hidden `kobo_menu_panel_off` setting | `patches/2-kobo-menu-panel.lua:263-276`; reader `patches/2-material-library-icons.lua:627` | No UI sets that setting |
| The stock bottom ConfigDialog | Only if the panel is off or unavailable | `patches/2-kobo-menu-panel.lua` | Show bottom menu opens [Layout](reader-options.md#-where-the-bottom-settings-went) |
| Stock selection, highlight and lookup dialogs | The hidden `kobo_reader_sheets_off` setting | The `patches/2-fern-reading-*.lua` patches and `patches/2-kobo-reader-sheets.lua` | — |
| Stock reading position, folder hold, frontlight and network info dialogs | Only if the Fern sheet or popup fails to build or load | `patches/2-fern-position-sheet.lua:639-643`; `patches/2-fern-library-browser.lua:530-545`; `patches/2-material-library-icons.lua:33-47` | — |
| Stock file search | Status-bar Search without the Storyteller Home controller | `patches/2-material-library-icons.lua:173-178` | — |
| Single sleep-timer stepper | Plugin state without the Fern timer dialog | `forks/audiobook.koplugin/audiobookplayer.lua:1754` | — |
| Multiswipe gesture targets (Book status, Skim, Frontlight dialog…) | Multiswipes are off by default | `plugins/gestures.koplugin/defaults.lua` | — |

The stock frontlight dialog (`patches/KoboStatusPopups.lua:144-147`) opens on the Libra Colour only when the Frontlight window’s file is missing. Without the Bluetooth popup’s file, the Bluetooth icon opens Bluetooth settings.
