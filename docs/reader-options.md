# 📖 Choosing a reader for Storyteller

Decision record, checked December 8, 2026 for the maintainer's Libra Colour on 6.0.279225. This comparison led to the current setup, KOReader with Audiobook Read-Along (Fern). The coordinator's state file (`STATE.md`) holds the installation and hardware results and the acceptance criteria for the full reading setup.

## 🔤 Pinch notice

With the default gestures in a reflowable book, move two fingers apart or together to change the size one step at a time. The size changes immediately. The page follows when ready. The pinch notice shows the Font and size until 1.2 seconds after you lift. Back during the gesture restores the previous size and place. Custom gesture assignments stay in effect.

## ⚙️ Settings windows

Under **Settings → Screen & light → Frontlight**, tap the left icon for 0% or the right icon for 100% on either ruler. Drag to adjust the light. Lift to see the new level if it changed. Tap the percentage to enter a value. [Brightness at 0%](display.md#-frontlight-on-the-libra-colour) turns off the light.

Gesture overview lists each action under its gesture. Multiswipe recorder shows the directions before Save. In the Night mode warning, select an answer and tap Apply. Cancel leaves Auto warmth in control. Keep alive pauses automatic sleep while the question is open. Cancel leaves the previous choice in effect. Choose Turn off to resume automatic sleep. Coordinates only saves a changed pair. If another window changed the location, cancel and reopen it. The low and high battery alerts limit each other. In a book, **Show bottom menu** opens **Layout**. The native dialog remains available if the panel is off or cannot open.

### 📐 Where the bottom settings went

These are the controls in the two option tables in `frontend/ui/data/`. The first column groups them by their former tabs. Start in Layout. For the pages in the last column, use **More text options** in an EPUB or **More page options** in a PDF. Availability still depends on the book, device and mode.

| EPUB tab | On Layout | On another page |
|---|---|---|
| Rotation | | Page has Rotation and Two Columns. |
| Margins | Margins edits the left and right sides. | Page has Top & bottom margins and Link top and bottom margins. |
| Page view | Line spacing | Page has the view mode. Book style has the render mode. Images has zoom in dots per inch. |
| Size | Size accepts half points when you tap the number. The buttons step by one. | Letters & words has word spacing and expansion. The custom expansion editor also offers CJK scaling. |
| Contrast | | Letters & words has contrast, weight, hinting and kerning. |
| Settings | | Page has the alternate reading display. Book style has embedded styles and fonts. Images has scaling and inversion in Night mode. |

| PDF tab | On Layout | On another page |
|---|---|---|
| Rotation | Rotation | |
| Crop | Cropping has crop mode, margin and automatic straightening. | |
| Fit | Zoom has fit and manual zoom factor. Columns or Rows has zoom mode, count, reading order and both overlaps. | |
| Page view | Line spacing with reflow | Moving through pages has view mode and page gap. Text & language has alignment. |
| Size | Reflow the text, Size and fine adjustment | Text & language has word spacing. |
| Contrast | Contrast | Image quality has saturation, white threshold, watermark removal, background cleanup, hardware or software dithering and render quality. |
| Settings | Columns with reflow | Text & language has document language, forced OCR and writing direction. Image quality has document inversion in Night mode. |

The PDF provider hides speckle size and indentation in both places. Reflow replaces the zoom controls with text controls. The option tables are `creoptions.lua` and `koptoptions.lua`. [Layout](../patches/FernTextPage.lua) groups the settings and the [panel](../patches/KoboMenuPanel.lua) calls the native handlers.

## 🎧 Where playback runs

| Option | What it does for an existing read-along book | Limits on this Kobo |
|---|---|---|
| KOReader and Audiobook Read-Along | Reads the recorded narration and sentence timings from the downloaded EPUB and turns pages locally. Narration played on this device with the [saved Bluetooth changes](audio-bluetooth.md). | Best-supported offline candidate. Recheck chapter boundaries and page turns with **Follow narration page (aligned)**. Also recheck seeks, speed and repeated AirPods Max resumes. Phone handoff uses Storyteller Sync. [Storyteller’s KOReader guide](https://storyteller-platform.dev/docs/reading/koreader/) · [Audiobook Read-Along v0.6.20](https://github.com/stradichenko/audiobook.koplugin/releases/tag/v0.6.20) |
| Phone plays Storyteller, Kobo mirrors the screen | The phone handles the existing alignment, Bluetooth, pagination and Reading position. A local screen stream could display those same pages on the Kobo. | Experiment with Kobo’s browser first. Requires a connection between the devices. Phone layout, refresh delay, ghosting and readability and stream decoding in this Kobo browser need testing. The Kobo would show pixels, so it would have no independent font or pagination controls. Candidate phone senders are [ScreenStream for Android](https://github.com/dkrivoruchko/ScreenStream) and [Cast to Browser for iOS](https://multipinch.com/casttobrowser.html). An [alternative Kobo VNC viewer](https://github.com/noobyme/kobovncviewer) was tested on a Nia. |
| Storyteller Web Reader in the Kobo browser | The server’s web player uses the original alignment and supports custom fonts. Opening the reader is a trial that would require no Kobo installation. | Storyteller recommends Chromium and documents no offline mode. Sign-in, playback through Kobo Bluetooth and e-ink following on this firmware are unverified. [Web reader](https://storyteller-platform.dev/docs/reading/web-reader/) |
| SpokenSync phone app and KOReader plugin | The phone plays the narrator and the Kobo highlights and turns its own pages. | The documented workflow aligns the book again on the phone. The developer discussed investigating Storyteller import. Reuse of the embedded timings and handoff to the maintainer's library are unverified. [Developer demonstration and import discussion](https://www.reddit.com/r/koreader/comments/1yahkek/i_made_a_koreader_plugin_that_keeps_your_ereader/) |
| Native Kobo, Plato or Kobalt | Each can display ebooks. Native Kobo can also play supported audiobooks. | Kobo excludes synchronized narration for reflowable EPUB on its e-ink platform. Plato lists the Libra Colour but documents firmware 4.x. Kobalt lists the Libra Colour and OS 6 beta support. Neither alternative documents timed narration for these books. [Kobo EPUB specifications](https://github.com/kobolabs/epub-spec#kobo-supports-smil) · [Plato](https://github.com/baskerville/plato#supported-firmwares) · [Kobalt](https://github.com/nicoverbruggen/kobalt) |

If phone audio and independent typesetting in KOReader both become necessary, a **custom** phone player or integration could send the active Storyteller sentence ID to a KOReader plugin. Playback time, pause, seek and reconnection would need to be handled. No tested implementation for this setup was found.

Readest also documents playback from embedded timings and offline web reading. The stock Kobo browser’s audio decoding, storage for a large EPUB and Storyteller progress handoff remain unverified. [Readest narration](https://github.com/readest/readest/blob/main/apps/readest-app/docs/read-along-narration.md) · [Web and offline support](https://readest.com/docs/getting-started)

## 📚 Library and display

In a book, Layout keeps Font, Size, Line spacing and Margins above the page. Tap − or + to change this book, or tap a number to enter a value. New books too lets you choose which changes become defaults. A PDF shows page controls and switches to text controls with reflow. **Font settings** and **More text options** open pages beside the categories, with the same choice of scope at their lower edge. **Font settings** goes back to the list of fonts.

- The documented KOReader route uses OPDS v1 for downloads and Storyteller Sync for saved-position handoff. USB is also usable for the first book. A phone and a Kobo exchanging bookmarks does not make the Kobo turn pages during phone playback. Test authenticated download and both handoffs before enabling automatic progress writes. Unattended book delivery remains a separate choice. [Library sync](library-sync.md) · [Sync plugin](https://github.com/Sirozha1337/storytellersync.koplugin)
- Another Storyteller plugin combines browsing, downloads and saved-position sync. It only syncs its own downloads, which matters for a USB copy. The author reports that its default HTTPS transport skips certificate verification. Evaluate those limits before using it with the production account. [Plugin documentation](https://github.com/xrishox/Storyteller-Koreader-Plugin)
- For KOReader, choosing Bookerly as the default is a setting. Fern removes the progress bar and the page count from the [reading footer](display.md). Confirm the font files and identify the owner of each floating icon on screen. CREngine [keeps fitting narration cues together](sentence-pagination.md) automatically in supported read-along books. A cue taller than a page still splits. Focus Reader demonstrates a reading window, and Typoscope already has adjustable opacity. Both use their own navigation. Audiobook Read-Along already retains its active sentence on pause. Adjustable dimming around the **narrated sentence**, including while paused, still needs custom integration. No evidence so far requires a KOReader core fork. [Display and controls](display.md) · [Focus Reader](https://github.com/tvventykeys/focusreader.koplugin) · [Typoscope](https://typoscope.chenna.me/)

## 📤 Export highlights

[2-fern-export-forms.lua](../patches/2-fern-export-forms.lua) puts one page before an export from a book's sheet, the file browser, Recently opened, Collections, File search or a selection. It shows the plugin's own settings: Formats and services, Highlight style, Highlight color, File names and Folder. **Export** then hands the same book or books to the exporter plugin. With no format chosen yet, the page still opens and **Export** stays off until there is one.

- **In the panel** the plugin's page stays, with the style and color filters as pages of switches. All of them on means no filter, as in stock. At least one stays on, because an export always takes something: turning **All** off leaves the first one. The checks always show what is exported.
- **File names** keeps both names (Single book, Multiple books), Info and Default. A name can't be invalid: the plugin replaces characters the storage doesn't take, and an empty name means the default.
- **The result** names each format or service. A failed file names the folder to check, and a failed service its connection and account. **Retry** sends the same highlights again, only where it failed. The chosen formats stay chosen.
- **Gestures** that export the open book or every book still export at once.

Status: host-tested with destinations that only answer, and rendered; not installed or verified on the Kobo. The page needs `FernFileActions.lua`; without it the stock windows open.

## 🏠 Launcher and firmware

| Choice | What changes |
|---|---|
| Keep the installed Qt6 NickelMenu | Already launches applications and runs the verified SSH controls. Start the reader from Kobo Home and keep the launcher constant for the exit comparison. [Installed fork](https://github.com/nicoverbruggen/NickelMenu/releases/tag/fork-v1.5) |
| Nickelite | Adds on-device menu editing. Its maintainer reproduced the return-to-Home problem on a Clara BW with this firmware. Switching alone has no demonstrated benefit for this symptom. [Hardware results](https://github.com/open-source-arena/Nickelite/blob/main/docs/feature-matrix.md) |
| KFMon | Launches an app by opening a library entry. A community installer targets firmware 6. KOReader can choose a full reboot on exit when actually started by KFMon. A reboot and a normal return to Home are separate test results. [KFMon](https://github.com/NiLuJe/kfmon) · [Firmware 6 packaging](https://github.com/open-source-arena/Nickelite/blob/main/dist/kfmon/PROVENANCE.md) · [KOReader launcher](https://github.com/koreader/koreader/blob/master/platform/kobo/koreader.sh) |
| KPM | Adds package installation and updates, with optional key-only SSH. Consider it if maintaining several packages becomes a goal. Current SSH already works independently of the reader. [KPM](https://github.com/wolffshots/kpm) |

The latest stable KOReader release found was **v2026.07.1**. The **v2026.07.2** tag is identical and exists for nightly packaging. The official nightly **393-g225adba** still includes the battery path and return script implicated by the reports. A Clara Colour owner saw the exit hang with external plugins disabled. The proposed normal-return fix remains unverified on this Libra Colour. Inspection of the archived build and firmware shows different startup paths in the reader script and Kobo’s own startup script, which makes the exit script worth testing. A separate battery-path workaround has successful suspend evidence on the same model and firmware. It is custom code. Test battery and exit independently. [Stable](https://github.com/koreader/koreader/releases/tag/v2026.07.1) · [Packaging tag](https://github.com/koreader/koreader/releases/tag/v2026.07.2) · [Nightly](https://build.koreader.rocks/download/nightly/2026.07.2-393-g225adba/) · [Exit issue](https://github.com/koreader/koreader/issues/16484) · [Battery fix proposal](https://github.com/koreader/koreader/pull/16423)

Kobo calls this firmware an optional beta and warns that rolling back deletes local-only books, annotations and reading stats. A downgrade also means reassessing launcher and SSH compatibility. Keep downgrade as a separate decision if current-firmware trials fail. [Kobo’s rollback guidance](https://help.kobo.com/hc/en-us/articles/44033559633175-Learn-more-about-the-Kobo-eReader-beta-software-6-0)

## 🧪 First trial (decided)

The trial chosen, and since carried out, was the official stable `kobov5` build with one entry in the existing NickelMenu, keeping the SSH controls and a backup of the menu config. Its scope was normal exit to Home, touch, unplugged battery against Home and a short sleep/wake, with the library scanner's hidden-folder exclusion keeping app files out of My Books. Reader plugins, book transfer and display changes came in later steps. The web reader and phone mirroring were the alternatives not taken.

## 📑 Reading pages

The pages for moving in a book and for its marks are Fern's own. [FernNavigation.lua](../patches/FernNavigation.lua) draws the first group and [FernMarks.lua](../patches/FernMarks.lua) the second, with the frame of [FernWindow.lua](../patches/FernWindow.lua). [The reading lists patch](../patches/2-fern-reading-lists.lua) and [the annotations patch](../patches/2-fern-reading-annotations.lua) put them in the place of KOReader's methods, so the panel, the sheets and gestures reach them as before. The jumps, the marks and the settings stay KOReader's.

| Page | What it does |
|---|---|
| Chapters | A full page with chapter titles and plain page numbers. The part you are in is open and the others closed. A tap on a part opens or closes it, a tap on its page number goes there, and a tap on a chapter goes to it. A held row shows the whole title. Parts opened stay open until the book closes. |
| Go to page | A number pad with Page and %, the pinned page and the limits of the book. **Go to page** waits for a page the book has. Printed page labels with letters have their own field. |
| Skim | The chapter, the page and one bar, with steps of 1 and 10 pages, chapters and bookmarks. A tap on the title opens Go to page, and a hold goes back to where you started. With **Skim dialog position** set to the top or the bottom it is a thin bar without the title. The bar with the way back ("Back to p. 34") stands above the window, and Skim follows the book when you tap it. |
| Publisher page numbers | The printed pages beside the pages on the screen. |
| Book map | A line per chapter, as long as the chapter, filled up to your page. The flat view keeps ten pages in each row. The levels and the view are kept with the book. |
| Page browser | Pages in a grid with their numbers, and a bar for the whole book. The first tap chooses a page, the second opens it, and a hold adds or removes its bookmark. Its menu has the columns and rows, page numbers for every page or only the first of each row, the chapter levels on the bar, and drawing the next pages ahead. A box switched off and on again brings back what was chosen before. |
| Image viewer, Manual crop | KOReader's own screens, gestures and actions, with Fern's title, buttons, picture bar and window edge. |
| Bookmarks & highlights | A full page grouped by chapter, with All, Highlights, Notes and Bookmarks and their counts. A tap opens a mark's details; **Go to bookmark** moves the book. |
| Browse annotations | The same page for all books, grouped by book. |

- **Moving.** Opening, closing or cancelling any of them moves nothing. Each jump adds the place you left to the location history first.
- **Removing.** A mark or a note goes at once and the Undo bar brings the same one back. Several marks are asked about once, with the choice of deleting only the notes. In another book, Fern reads that book's settings file again right before the change, writes only the marks chosen, and puts everything back if one book cannot be written.
- **Extend selection.** Close the choices to pick another end. Tap the start or choose **Stop selecting** to end selection and remove an unfinished start. If you reopen a book with a start still in it, Fern treats it as an ordinary highlight. Saving a note keeps the start. Only saving the longer range replaces a saved highlight.
- **Drafts.** A note's text is a draft until **Save**. Cancel, Back and a tap outside keep it for that passage until Fern closes, also through Dictionary and Translate. **Discard draft** goes back to the saved note.
- **KOReader's small windows.** The questions, number windows and notices of these tools show in Fern's frame, matched by KOReader's own text (`Nav.question`, `Nav.spinner`, `Nav.notices` and `Nav.help`). KOReader still does the work. A text that changes in a new KOReader version simply shows KOReader's window again: check those tables with each update.
- **When KOReader's screens stay.** With the reader setting `kobo_reader_sheets_off`, without either Fern file, or after a fault while a page is built. Without [KoboUndo.lua](../patches/KoboUndo.lua) the marks keep KOReader's list with its questions.
- **Differences from KOReader's maps.** Book map shows no bookmark or reading time signs, and rows and columns change with the steppers in the menu, no longer by gestures.
- **Rows per page.** When the first book opens, KOReader saves a number of rows for Chapters and for the marks list, copied from the file browser's or 14, and may copy the font size too. Fern notes what was copied (`fern_toc_items_start` and `fern_bookmarks_items_start`) and takes it, and 14, as no choice: the rows stay as designed, with two lines of the text and two of the note for a mark. Any other number of rows, lines or font size counts. A number saved before Fern took that note can't be told from a choice: it counts unless it is 14 or the file browser's number of today.
- **A closed PDF.** Browse annotations changes Fern's record of a mark, not the PDF. Before a highlight goes, the question says that it stays visible in the PDF, when **Write highlights into PDF** was on the last time that book closed.
- **Long lists.** What was measured for a mark, a chapter or a page number is kept while its page is open, and a long text is laid out only as far as it shows.
- **Thumbnails.** Page browser keeps no thumbnail: KOReader's cache holds about five screens of them, and each is asked for again when it is painted. Turning the page cancels what the last one still waited for. One that can't be drawn is asked for once and leaves its box empty until its page comes up again.
- **Under the player.** When the bottom or the minified player appears over one of these pages, the page takes every touch the player hands on.
- **Find in book** opens ranked passages under Book. Fern starts preparing the text when you open Find in book. You can type while it reads. Leaving the page stops unfinished work. Fern keeps the prepared text in memory for later searches until the layout changes or the book closes. Fulltext search and earlier results are under the three dots. Use All to list the matches or the arrows to step through them. Hold a result for its page and chapter path. The list menu filters by chapter, restores all results, finds the current page or returns to the original page.
- **Tests.** `tests/phase9/n.lua` and `tests/phase9/k.lua`, and the pictures of `tests/render/phase9.sh`.

## 🔎 Looking things up

[The lookup patch](../patches/2-fern-reading-lookup.lua) draws the dictionary window, the lookup field, Lookup history, the translation and the windows for links outside the book. [FernVocabulary.lua](../patches/FernVocabulary.lua) draws Vocabulary builder. Both use the frame of [FernWindow.lua](../patches/FernWindow.lua) and the rows, tabs and pager in [FernStatistics.lua](../patches/FernStatistics.lua). KOReader still searches, translates, saves and asks for Wi-Fi. Selected word, with its short entry, and Selected link are unchanged.

| Window | What it does |
|---|---|
| Dictionary | A sheet beside the word with up to three dictionary tabs and one for Wikipedia. The dictionaries that have the word come first; other enabled ones fill the places left and say that they don't list it. The dictionary on screen always has a tab. A tab without a result of its own shows only that, whichever button you press. **Results**, in the header, lists every entry, opens the lookup field and sets the dictionary shown first in this book. **Add to vocabulary builder** is about the word on screen. A word looked up inside an entry opens over it, and Back returns. |
| Wikipedia | A short text first, then **Full article** in the same sheet, with the article's other languages and **Save as EPUB**. Without a connection the tab says so and offers **Connect**. |
| Lookup field | One field for the dictionary and Wikipedia. However you close it, what you typed is there the next time you open it from the same word, or without one, until a search uses it or Fern closes. From another word it shows that word. |
| Translation | The original above the translation in one sheet, with **Copy** and **Save to note**. Without a connection the original stays and **Retry** asks again. A translation longer than a page can be searched. |
| Download a dictionary | The dictionaries of one language with their languages and entries, in three tabs: all, within the language and bilingual. A tap shows the license and asks before it downloads. |
| Dictionaries for this book | Tap the ones to show first, in order. Hold one to turn it off for this book. **Reset** clears both. |
| Vocabulary builder | A full page of saved words with the time of their next review. A tap opens the word, a hold looks it up, and **Review now** goes through the words that are due until you close the dictionary window without an answer. A search takes * and ?. |

- **Waits.** A lookup or translation that takes long shows a clock, one phrase and **Cancel**. An answer that arrives after Cancel, after closing, or after another lookup began is dropped (`routes` in the lookup patch).
- **No doubles.** Saving a word that Vocabulary builder already has shows that word with its dates and changes nothing until you choose.
- **Removing words.** **Remove word** and **Remove all words** ask first. **Quick deletion** removes with one tap, as its row says.
- **When KOReader's windows stay.** With the reader setting `kobo_reader_sheets_off`, or when the KOReader code a window depends on has changed. The log then has a line that starts with "Fern".
- **Left as they are.** The questions while an article is saved as an EPUB, the list that orders dictionaries and the number windows.
- **Tests.** `tests/phase9/o.lua`, `tests/reading/dictionary.lua` and the pictures of `tests/render/phase9.sh`.

## 📊 Book information and statistics

[The book information patch](../patches/2-fern-book-info.lua) draws Book status, the end of a book, Book information and the questions around them, and loads [FernStatistics.lua](../patches/FernStatistics.lua) for Reading statistics and Calendar view. The records stay KOReader's: the book's settings file, the custom metadata and the statistics database, read with KOReader's own functions wherever it has one.

| Window | What it does |
|---|---|
| Book status | A sheet over the page with the cover, time read, rating, status and review. |
| End of a book | A sheet over the last page: mark the book as finished, rate it, open the next file or go to the file browser. **More actions** has the rest. Closing it leaves you on the last page. |
| Book information | The cover above two groups, the book and its file. A tap on a field shows the whole text, with **Set custom**, **Copy original** and **Reset custom** where KOReader allows them. A file name, folder or other value that is cut opens in full. |
| Reading statistics | Two tabs, This book and All books. Three totals, bars for the last seven days, then the details. The lists by day, week and month open from **Time range statistics**. ← goes back to the page a list was opened from, and in a list to the page you left. |
| Calendar view | One month with the time read each day. A tap on a day lists its hours and its books, with the time and pages of each. The page buttons and a swipe go to the day before and after. A tap on the mark of a book hides it in the hours, and a hold on a book asks to reset its statistics of that day. |
| Book metadata archive | The books whose metadata was kept after their files were deleted. A tap on one shows what can be done with it. Opening a book again asks whether to restore its metadata; only **Discard** removes it, and closing the question leaves the archive as it is. |
| Metadata saved by hash | One row for each book whose metadata is in the hash folder, with its author and file. |

- **A day starts at** sets one time for the bars, calendar, lists, totals and a day’s reset. Midnight is the default. At 04:00, reading until 00:35 belongs to the evening before. A saved time that was off stays off until you set it again. The Sleep screen always counts from midnight. Weeks run from Monday through Sunday.
- **Duration format** still sets how times appear in the reading progress shown during sleep. Reading statistics uses words.
- **Asking first.** Resetting a book's statistics, a field or a cover, and removing from the archive, ask first. Cancel writes nothing.
- **Times** read like 2 h 18 min or 7 min.
- **When KOReader's windows stay.** As above.
- **Left as they are.** The text window for HTML and the full-screen cover.
- **Tests.** `tests/phase9/r.lua` and the pictures of `tests/render/phase9.sh`.
