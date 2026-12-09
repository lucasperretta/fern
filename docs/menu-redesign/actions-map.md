# Contextual actions and destinations

This is a design inventory for the Libra Colour. It uses the KOReader v2026.07.1 kobov5 package, local audiobook fork and installed Home integration. Each destination below is a floating popup, native picker, direct action or confirmation launched from a contextual control. The swipe panel itself stays docked. Preview labels have been shortened where the native callback and scope can remain identical.

## Reader selection

| Source or gesture | Priority actions | Additional actions and conditions |
| --- | --- | --- |
| Selected passage in a narrated book | Play narration from here (original, aligned audio), Highlight, Add note, Dictionary | More contains Copy when clipboard exists, Translate, Find in book, Extend selection, Read aloud with text-to-speech, Wikipedia and Text tools. For books without original narration, promote the available voice action; preserve provider errors and setup routes when availability is uncertain. |
| Single word | Respect the existing single-word dictionary preference. When the selection menu is requested, put Dictionary first. | Include Hyphenate only for an eligible single word with a usable user dictionary. Preserve configured long-press actions, including direct actions that bypass menus. |
| Selected link | Follow link first; retain the regular selection actions. | Eligibility comes from the original link action. |
| Text tools | Applicable registered actions | View HTML for CRE documents, Generate QR code when that plugin registers it, and Start/Edit TOC chapter in handmade TOC editing mode. Preserve its hold shortcut. On platforms supporting native Share Text, include it in More. Additional registered actions retain their label, enabled/visible callbacks, handler and hold behavior. |
| Tap saved highlight | Note, Style, Color, Adjust selection | More includes Details, selection-action menu for the saved item, Extend and Delete highlight. Retain stock per-action eligibility for a saved item; Color is disabled for invert, and a text-edited highlight disables boundary adjustment. Keep all four start/end controls and their native hold behavior for character movement. |
| Tap saved note / overlapping highlights | Edit note and Highlight menu; show eligible highlights to choose when they overlap. | Keep distinct Delete note and Delete highlight actions. An edited note remains tied to its original annotation. |
| Dictionary result | Definition, previous/next result, Highlight, Find in book, original narration when relevant | More includes Translate, Wikipedia, Text selection, Follow link when present, read aloud with the alternate voice, result/dictionary chooser and registered dictionary buttons. Keep previous/next hold behavior (first/last), lookup/search field, word history, search presets, vocabulary and existing hold callbacks. Wikipedia adds full article, language and Save as EPUB where available. Preserve existing configured language/dictionary selection and native nested result stack. |
| Lookup or annotation editors | Definition, translation, note text, style, color or annotation detail as the subject of the popup. | Native input, selection, scrolling, text copy, lookup history and actions registered by plugins keep their callbacks. Preserve link/OCR/RTL eligibility on supported documents. |

## Home

| Origin | First visit | Additional destinations or behavior |
| --- | --- | --- |
| Hold local book | Open book, Add to collection, Book details, Select books, More actions | Book details has information, cover and description as supplied. More has reading status (Reading/On hold/Finished), annotations (browse bookmarks/export highlights), file actions, and cover/metadata (ignore or unignore cover and metadata, refresh cached information and any registered buttons). File actions preserve Open with, Rename, Cut, Copy, conditional Paste, Reset, Delete local book, and the native gated Convert/Execute actions. Normal tap still opens the book. |
| Cloud book | Download book, Book details | Download is explicit. During a transfer show progress and Cancel download; confirmation is scoped to the same job and book. Preserve failed download and changed-job states. A cloud-only item cannot enter file selection. |
| Selection footer | Cancel, selection count, Actions | Actions shows Add to collection, Reading status, View selected books and Selection & file options. In options keep Select all files in folder, Deselect all, Exit selection, browse bookmarks/export highlights, Move, Copy, New folder, folder shortcuts, Delete selected files, Refresh cached book information and Reset document settings. Respect existing bulk confirmation for status, file deletion and resets. Selection scope uses eligible local paths in the current folder, independent of their current page. Direct actions disable at zero items. |
| Footer Sort | Six choices, current choice checked, tap to apply | Last read, Recently added, Title A–Z, Title Z–A, Author A–Z, Series order; each group remains sorted separately. Folder sorting outside Home keeps its native scope. |
| Footer More | Select books, Folder actions | Existing Screen settings, Advanced Screen settings and Network settings stay accessible. Folder actions retain all native buttons: selection, New folder, Paste when available, set/go to Home folder, random document (including existing hold callback), folder shortcuts and add/remove shortcut, extract book information, conditional import and storage switch. |
| Footer Cloud | Single tap toggles remote books | Keep the existing direct action and selected/offline state. |
| Footer Sync | Account and catalog state, existing action | Unknown state sends no request just by opening. Preserve in-progress/healthy/retry, offline cached access and confirmed login or permission guidance. This menu does not move the reader position. |
| Search, quick settings, book actions | Use the approved search row, Wi-Fi, Bluetooth and Screen popups. | Keep manual radio and screen actions, exact active job, cancellation, exit and native advanced-menu handoffs. Outer screen restores focus, covers and e-ink cleanup using the existing behavior. |

## Source locations to check when implementing

- Stock frontend: apps/reader/modules/readerhighlight.lua (registered selection button map, saved note/highlight dialogs and anchor positioning), readerhandmade.lua (TOC editor), ui/widget/dictquicklookup.lua (lookup result and registered buttons), apps/filemanager/filemanager.lua (getPlusDialogButtons and select mode), filemanagerutil.lua and filemanagercollection.lua.
- Stock plugins: qrclipboard.koplugin/main.lua, coverbrowser.koplugin/main.lua.
- Local fork: audiobook.koplugin/main.lua (15_read_aloud, 16_play_aligned, dictionary registrations and original context snapshots).
- Local Home patches: kobo-bottom-panel.lua, 2-clean-library-grid.lua, storyteller-home/StorytellerHome.lua and StorytellerBookActions.lua.

Implementation must build contextual lists from active factories and retain unknown extension actions in More, keeping availability, label changes, hold/tap handlers, selection identity, saved settings and native confirms. The standalone preview demonstrates navigation and visual hierarchy with sample data. It does not execute real file, account, sync, lookup or playback actions.

### Catalog completion and playback

When a catalog request initiated or joined by the displayed Sync popup completes successfully for its current account/server, show the success row for 700 ms, then dismiss. A cached success alone cannot trigger dismissal. Failure, permission, login, offline and idle states stay visible. Closing or replacing a popup cancels its timer; an old completion cannot dismiss a new window. Opening when the installed handler already requests a refresh reuses that single request. The success/failure/recovery examples use disposable timers and sample outcomes.

For original narration, both a double-tap on the aligned sentence and Play narration from here keep the selected position. They begin playback directly when the matching output is ready. If the output is unavailable, they open the headphones chooser in the same gesture flow. Escape or close always cancels the example without device operations.
