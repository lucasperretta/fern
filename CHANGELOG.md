# 📝 Changelog

What changed in Fern, grouped by area. Fern follows [semantic versioning](https://semver.org) for its install package: a new KOReader base or a change that needs a fresh install raises the major version; new features raise the minor version; fixes raise the patch version.

Base for every entry below: KOReader v2026.07.1 (kobov5), Audiobook Read-Along v0.6.20, NickelMenu fork-v1.5, Storyteller Sync 1.2.0. Compatible with the Kobo Libra Colour on firmware 6.0.x.

Each release has a section headed with its version and date. How to release: [docs/development.md → Release package](docs/development.md#-release-package).

## 0.4.0 (2026-12-29)

### ✨ Highlights

- In Storyteller 3 read-along books, a sentence that would split starts on the next page if it fits there, even before **Play**. During narration, verse stays on the current page when it fits, so the page turns back and forth less often.
- Large books open without scanning every recording. Fern prepares the first audio part as narration loads, copies the rest as you listen and jumps sooner to parts it hasn't copied yet.
- On black-and-white pages in Light mode, Fern refreshes only the letters that change as you listen, as long as the surrounding text is dimmed. The usual refresh applies in Night mode, on color pages or when a window other than the player covers the text.
- Page buttons now act as soon as you press them. They turn pages in books and on Home, or skip sentences by default while you listen. To restore long presses, turn off **Audio → Page & headphone buttons → Act on button down**.
- Fern's English keyboard has separate keys, a number row on every page and a wide spacebar. Hold a letter for accents. One key hides the keyboard, and the **123** page has cursor arrows. Taps leave no lingering marks.
- **Book → Find in book** shows exact matches first, then passages with spelling or word order changes. For very large books, try **Fulltext search**.
- Browse **Collections & favorites** and **Recently opened** on Home's shelves. Search, filter or hold a cover for its usual actions. **Select books** works in **Recently opened** too.
- Queue several Storyteller books with a tap on each cover. Downloads resume one at a time when Wi-Fi returns, even after sleep or a restart. Tap a waiting cover for **Download next** or **Remove from queue**.

### 🎧 Read-along

- With a page button set to change **Volume**, the change stops when you let go, even if the screen rotates.
- **Cancel** appears on the page and in **Original narration** while narration loads. Tapping **Play** again keeps the first request. Double-tap another word in the same audio part to change where narration starts without restarting the copy.
- After a change to text size, margins or spacing, the page follows narration at the right line, even mid-sentence. While paused, the spoken sentence stays in view.
- The highlight follows the right sentence after a pause or jump with **Narration timing offset** set. In repeated passages, Fern follows the copy you hear.
- Double-tapping a word or choosing **Play narration from here** works even when two chapter files have the same name.
- A jump into another audio part starts where you asked, and the player shows the new times right away. At a chapter boundary, **Back** and **Skip** count from what you hear, even during the music before a chapter. A pause at the end of an audio part stays paused.
- Fern saves your place in the recording when the Kobo sleeps. Without a cover, the listening lock screen now stays black in Light mode too.
- Tap **Sleep timer** to see when narration will pause, add time or stop it. A timer started on Home follows you across books. One started in a book survives layout changes and ends when you close it. If time runs out while narration loads, playback stays stopped. If it runs out during sleep, the timer clears on wake.
- **Playlist** puts **Shuffle** and **Loop** above the tracks. Track and chapter lists mark what's playing and turn pages correctly even when you hide the player.
- In Night mode with color on, **Play**, **Pause** and the progress dot are lighter on the bottom player. The volume indicator now pairs a speaker with the percentage.
- The switch for uninterrupted speed changes is gone. Changing speed pauses narration briefly and resumes in place.
- Fern has removed unused text-to-speech controls and the optional larger version of the classic bar. Audio files still open in the bottom player. Tap the downward arrow to show the classic bar.

### 📖 Reading

- Pinch or spread to resize text and see the font and size. **Show bottom menu** opens **Layout**. Tap a number to edit it or use **−** and **+**. **New books too…** lets you choose new defaults.
- In EPUBs, link the top and bottom margins under **Layout → More text options → Page**. In PDFs, **Reflow the text** adds text controls to **Layout**.
- Enter a decimal for **Size** in **Layout**. Selecting **Hyphenation** turns off **Soft hyphens only**, and vice versa.
- **Chapters** opens at your chapter with plain page numbers. Tap a section to expand it or its page number to jump there. The **Dot leaders** setting is gone. **Go to page** has a keypad and agrees with **Skim** on PDF percentages. Drag to the end of **Skim** to reach the last page even if you move slowly, or tap its return arrow to go back.
- **Book map** opens faster when you come from **Page browser** and starts at the page you were browsing. It shows pages before the first chapter. Tap a chapter to open it and close the navigation sheets. **Page browser** marks your page in a grid of larger previews with a bar for the whole book.
- **Bookmarks & highlights** groups marks by chapter, shows notes below highlights and lets you remove several marks at once. Long marks in landscape leave **Search** and **Select** visible.
- Extending an EPUB highlight keeps its note, style, color and creation date. Adding a bookmark keeps **Extend selection** at its starting mark. Removing that mark ends **Extend selection**.
- **Extend selection** keeps your saved highlight and note while you choose a new end, including if you reopen the book before saving the longer highlight.
- A note stays in draft while you look up a word or translate a passage. **Discard draft** restores the saved note.
- The dictionary's **Full entry** opens on the first tap even after you've spent time reading the definition. Switch dictionaries or open Wikipedia, change the article language or choose **Save as EPUB**. Look up a word in an entry and go back without losing your place.
- In Wikipedia, **Retry** and **Connect** request the same article in its original language. **Back** keeps the summary open while a request is pending.
- **Translate** shows the original above the translation, with **Copy** and **Save to note**. Offline, you can retry without retyping. Canceled lookups and translations stay closed.
- **Look up** keeps your draft for the same word until you search. **Dictionaries for this book** lets you put your preferred dictionaries first.
- **Vocabulary builder** lists review times. Choose **Review now** to practice the words that are due. Fern asks before removing a word.
- At the end of a book, rate it, mark it finished or open the next file from a sheet over the last page.
- **Reading statistics** shows the past week for this book or all your books. Tap a day in **Calendar view** to see books, pages and time read. **A day starts at** sets the same cutoff for lists and the calendar.
- The alarm in **Reading timer** keeps its deadline as you switch books or return to Home. It reminds you without pausing narration.
- The reading footer starts off on new installs. Updates also remove the progress bar and page count but keep other indicators. With **Lock status bar** off, tap the foot of the page to show them. **Chapter ticks** still applies to **Skim**.

### 🏠 Home and library

- With color on in Light mode on Kobo Libra Colour, Home draws its background and shelves with fewer stray dots and less banding during page turns.
- **Search** reaches every folder under Home. Results update 1.5 seconds after you stop typing, or as soon as you close the keyboard with **Search**. In Light mode, Home keeps its colors and cover shading. With color and hardware dithering on and full refreshes allowed, it refreshes only changed areas until one full refresh after the results settle. Curly quotes and dashes no longer throw off searches or title order.
- When you remove the current book from **Recently opened**, Fern saves your place and returns to Home.
- Home shows the listening time left for the current book when Fern has the timing and your saved place. A light edge separates its cover from dark backgrounds.
- A Hills cover shows the book's title over two hills while artwork is missing, unreadable or still loading. **Continue reading** keeps its card.
- **Last read** includes books you're reading in Storyteller, even before you download them. If the server supplies reading times, Home uses your latest activity on either device.
- Hold a book and open **Book details → More in this series** to see the other books in order. Books already on the Kobo open directly. The Home book sheet also updates its heading as the title becomes available.
- **Reading status** is on the first sheet when you hold a book. Choose **Reading** or **On hold** before you start to show **0%** instead of **To read**. **Reset reading progress** takes effect immediately and keeps highlights and bookmarks.
- In **More actions → Select books**, the book you held already shows a check. Tap its cover once to deselect it. **Actions** stays legible on different backgrounds. For books with marks, **More actions** also offers **Browse bookmarks** and **Export highlights**.
- **Browse annotations** counts the displayed marks once per redraw across all books. Choose highlight export options on one page. If a destination fails, **Retry** sends highlights only there.
- **Save as collection** turns Search results into a collection. **Sort A to Z** puts numbered collections in order, and a flag marks the one that opens first. Moving a book preserves the order and keeps it in the original collection until it has been added to the destination.
- Missing books stay in lists as **Deleted** until you clear them with **Remove deleted files…**. **Undo** restores a book removed from a list.
- **Home → Storage** shows free space and lists your largest books first. Tap **Remove** there or **More actions → Remove download** after holding a book to see how much space you'll free before you confirm.
- An unchanged Storyteller download can be removed with its temporary copies. Highlights, notes, bookmarks, reading status, its custom cover and collections stay, as does its entry in **Recently opened**. The book must still be in the catalog and closed, with no download running.

### 📚 Storyteller

- Open **Accounts → Storyteller** on Home or in a book. **Server URL** checks the address. Keep **Sign in** open until you approve the code. Home then loads your books. **Sign out** asks first.
- **Link this book** uses file size to mark **Your file** among matching titles. **Unlink this book** prevents another automatic match by title. Fern rechecks links when you switch accounts or servers.
- With **Sync on open and close** on, an unmatched book opens while Fern looks for its Storyteller edition. If you leave before the match completes, Fern keeps the page for your next opening.
- If you enable both **Automatically sync** and **Sync on open and close**, opening a linked book can turn on Wi-Fi even after you switched it off. Keep reading as Fern checks your place and saves waiting positions from other books. Wi-Fi turns off again when idle. Your saved setting stays the same.
- **Sync** on Home and **Sync now** in a book turn on Wi-Fi without asking. The sync icon turns beside the clock. You can cancel while connecting. In a book, the result appears on the same row.
- With **Sync on open and close** on, you can usually keep reading during **Sync now**. Fern compares again if you turn a page or change the layout. The position sheet can open during narration. It waits if the listening lock screen is up.
- **Sync** on Home sends reading positions that couldn't be saved when you closed a book. They survive **Remove download** and reopening the book, and a late reply won't send you back to the first page you had open. Fern remembers **Stay at …** or **Keep Kobo** after a failed save and asks again on reopen if the server position changed.
- In continuous view, Fern sends your place as you read when **Automatically sync** and **Sync on open and close** are on.
- After sign-out, Fern sets aside the old account's pending replies, covers and download failures. Signing back into the same verified account keeps your book links, waiting positions and **Keep Kobo** choices.
- An arrow above the download percentage distinguishes it from reading progress. **Cancel download** immediately discards the partial file, even if the book has left the catalog. Fern also clears incomplete downloads that can no longer resume.
- Fern retries downloads after connection drops or brief server outages. If your sign-in expires, use **Sign in** in the **Storyteller Sync** window. The queue resumes if the same server confirms the account Fern knew before. Otherwise, tap the books again.
- If a download fails, Home names the book and offers the next step. For an unreadable file, **Choose another edition** appears if the catalog has another copy.
- Book cards show saved Storyteller covers right away. Home requests larger covers over Wi-Fi and keeps the old ones until replacements arrive. Fern retries refused covers later or when you tap **Sync**.
- Home compares titles, author names and edition sizes to avoid duplicate books. If a file disappears, its sheet lists Storyteller only when the book is in your catalog.

### 🌙 Sleep and light

- **Wake up on page-turn button press** now defaults to on, even after an update without a saved choice. Turn it off under **Settings → Sleep & power → Sleep cover & waking**.
- **Settings → Sleep screen → Sleep screen cover** keeps your **Cropping** choices. **Around the cover** defaults to **Blurred cover**. Adjust **Blend sides**, **Blur** or **Cover shadow** and tap the preview to see it full screen with the light off.
- **AI sides** extends a cover to the edges. **AI whole cover** redraws it, so details and lettering can change. Both are optional. When the Kobo is idle and online, they send covers of books you've opened to a paid image service. **Check the result** can incur extra charges. Anyone with the Kobo can read the API key you enter in **AI setup**.
- Under **Settings → Sleep screen → Wallpaper**, choose **Show chapter's first page on sleep screen**. Your place stays put, and a removed bookmark disappears from the chapter page. Until it's ready, the current page stays visible. Home and power off use the cover. A missing picture leaves a black background.
- Fern prepares Sleep screen covers while idle, even for very large libraries while charging. Preparing covers no longer skips pictures in a wallpaper rotation.
- **Frontlight** shows **Brightness** and **Warmth** together. Drag to adjust or tap the percentage to edit it. Tap the left icon for 0% or the right one for 100%. At 0% Brightness the light is off.

### 🎨 Menus and themes

- The panel opens as you swipe down from the top of Home. It starts on **Home** or **Book**. In a book, tap or hold the house to go Home. Slide your finger off the house to stay in the book.
- Both panels have **Audio** and **Accounts**. **Menu search** finds settings as you type. Tap a result to open its page. **More → Annotations & files → File search** shows the folder for each result.
- Change **Home → Rows & columns** and watch the covers rearrange behind the panel when you pause. **Show current book** is on **Home**. **Hardcover** is under **Covers & shelves**.
- **Night mode** moves to **Theme & colors**. Both modes use the same color grid. **Set Light and Night separately** gives Night mode its own palette. Plain bars, shelves and new highlights follow the palette by default. Existing highlights and saved preferences stay as they were.
- **Show shelves** now works in Night mode. **Wood color** defaults to **Soft walnut**. The former wood finish is called **Honey oak**. **Hardcover** adds a wider page edge and darker lines along the top.
- Most taps no longer flash a button, row or key. The house in a book still darkens when pressed, and **Hold to unlock** still fills. The switches for tap effects are gone. Moving through **Settings** refreshes just the panel.
- The clock is larger and status signs sit closer to it. On Home, clock and Bluetooth updates flicker less. With color on in Light mode, the 12-hour clock leaves the hour in place as the minutes change. Timed notices can clear just their own area.
- Page buttons turn through long help and lists. Dialog buttons fit long labels. Number and time editors open with long titles. Messages and questions center again after rotation.
- Taps above the keyboard reach the form, and closing the form closes the keyboard. Hold a field for **Snippets**, **Show whole text** and other clipboard actions. Hold **123** or **ABC** on the English keyboard, or the globe on layouts that have one, to open **Keyboard layout** and **More layouts**.
- When arranging dictionaries, collections or reading footer items, use the arrows on each row. **Save** keeps the new order and **Cancel** leaves it alone.

### 📶 Bluetooth and Wi-Fi

- Open **Settings → Connections → Bluetooth settings** from Home or a book. The Bluetooth popup lists the active device first. Retry pairing, edit a nickname after a failed save or close **Choose a device** to cancel pairing. **Forget device…** asks first.
- Fern retries when Bluetooth is slow to respond. Turning Bluetooth off and back on quickly or closing a book just after switching it on no longer cancels the request. The status bar keeps showing connected headphones across book changes.
- If Fern turned Bluetooth on just for playback or a scan, canceling the request turns it back off. This includes closing **Choose a device** without picking one.
- Turn on **Background Bluetooth wake trial** to turn pages while Bluetooth starts after sleep. Playback, Bluetooth controls and opening or closing books may still wait. The trial is off by default. If Bluetooth stops responding, disable the trial and restart the Kobo.
- Tap a saved network in the Wi-Fi popup to reconnect. Closing the popup leaves a scan running, and **Disconnect** clears the old network name. **Show password** starts off each time. Fern asks before forgetting a network.
- Fern renews the network address during long sessions after launch from Kobo Home. After **Exit**, Kobo Home may take longer to reconnect.
- If a Wi-Fi scan finds nothing after sleep, Fern gives Bluetooth more time to settle and checks again before retrying. It leaves connected headphones alone. Unplugging USB during sleep now triggers a check that Bluetooth has shut down.
- Wi-Fi checks its status in the background and clears the network name when the connection drops. If sleep interrupts the launch check, Wi-Fi comes back on wake after Bluetooth has time to reconnect.
- If Wi-Fi can't turn off, Fern delays sleep. Fern saves the radio log before a Wi-Fi restart and restarts only for a confirmed radio fault. After wake, a tap or narration cancels a pending restart.
- Bluetooth can reconnect after sleep even with a dialog open. Turn it off during wake to cancel the reconnect. An inconclusive headphone check keeps paused narration ready.

### 🔋 Battery and speed

- Tap the battery indicator for time left or time to full when enough history is available. **Battery statistics** compares awake and sleeping use. Fern distinguishes a connected cable from charging, shows zero charge correctly and prevents alert limits from crossing.
- Fern checks the audio clock and headphones together. The player redraws only times that change and stops ticking on pause. **Back** and **Skip** still update your paused position.
- Fern does less work looking for headphone buttons. During a long pause on the listening lock screen, it skips connection checks that can no longer bring sleep forward.
- Highlighting the same sentence again skips a refresh on an unchanged page, except with **Highlight style** set to **Invert colors** and **Surrounding text** at full strength.
- Full-page lists stop updates to the clock and download badges behind them. Bluetooth and reading progress can share a screen refresh on Home. Color updates from the status bar wait for the previous refresh.
- Returning to Home takes one full refresh. Fern reuses covers as you return to pages on Home or in a folder. Home and the panel can open with the last known Wi-Fi and Bluetooth icons while Fern checks the connections.
- Closing books frees memory. Fern no longer inherits open files from Kobo Home. It saves changes to settings soon after you make them, even if you keep reading.

### 📁 Files and tools

- Taps and swipes work again in folders on Home. Covers keep their colors at night and update after file changes. The file browser shows parent folders when there's room. **Add to folder shortcuts** opens the name field in front.
- **Choose this folder** selects the current folder. **New folder** flags names already in use. Copying or moving replaces files only with the box checked. Preview custom covers before applying them. **Folder defaults** has its own editor and saves without an error.
- OPDS shows download choices and queued books in Fern windows. A warning marks a streamed page that couldn't load. **Progress sync** shows both positions before you choose.
- **Cloud storage** and **Cloud storage+** keep separate server lists. You can see progress, cancel or retry an individual download.
- **Audiobookshelf** remembers your place in lists and retries downloads at the file that failed. Offline, it resumes a book in the right file when it can verify the file lengths. Playback positions stay with their account. **Sync progress now** reports when the server doesn't answer.
- **Gesture overview** and **Keyboard shortcuts** show the assigned actions. Adjust the Japanese text scan length under **Language support**.
- **Fulltext search** has larger arrows and sheets for result options and the chapter path. **Text editor**, **News downloader** and **Terminal emulator** keep their buttons above the keyboard.
- **Manage plugins** and **Manage patches** show how many are enabled. Canceling changes to the order of actions also discards changes to separators.
- **System statistics** groups related values. **Report a bug** explains how to collect a log. A failed save in **Terminal emulator** keeps your alias draft open.
- **SSH access** checks its status in the background so pages and narration don't wait for it.

### 🧰 Installation

- Audiobook Read-Along updates with Fern. It no longer offers separate updates that could replace Fern's version.
- Fresh installs keep **Color rendering** on and skip the old color notice.
- A gray frond appears while you share storage over USB. **Start USB storage** reads the battery and charger on firmware 6 so sharing can start without the old one-minute wait.

## 0.3.1 (2026-12-14)

- AM/PM and status icons keep their positions when clock digits change. The USB trident marks a pending storage prompt, and a dot on Bluetooth marks an audio connection.
- Catalog sync, downloads, the Sleep timer and optional SSH startup use timed status icons. A failed catalog sync stays visible longer so you can tap it for details.
- Press feedback restores transparent buttons and adjacent panel rows. Quick taps on the Kobo Libra Colour can open controls without a separate feedback refresh.

## 0.3.0 (2026-12-14)

- If you switched Wi-Fi or Bluetooth off, tap its icon on Home once to turn it on and again for controls. Disconnect and sleep keep their usual behavior.
- When both radios need to start after sleep, Bluetooth gets the first six seconds. If a wake scan finishes with no networks, Fern can retry Wi-Fi once with Bluetooth held off, then restore it. This requires idle Bluetooth with no connected device and no headphone or audio work. A failed Wi-Fi connection no longer prevents the next wake from trying again.
- **Cancel** stops a network scan without dropping an existing connection. The Wi-Fi and Bluetooth popups and scan notices show black symbols on a box tinted with your theme.

- The status bar and Home footer use matching Round controls and a compact battery indicator with the same charge colors. Orbit shows rotation and Tiles opens More in the Home footer. The panel rail uses three dots for More. The Home background reaches every edge. When the panel opens, the status bar takes the rail’s fill and separator.
- Tap the clock in the status bar to see the time, date and current month. Weeks start on Monday and today is highlighted. **12-hour clock** defaults to AM/PM on new installs. Updates keep the existing time format.
- **Reading progress** uses a single ivory ribbon. It defaults to on, keeps your previous choice to show or hide progress, shows **To read** on local books with no saved reading progress, and marks finished books with a seal.
- From a book’s Home actions, choose **Reading status → Reset reading progress…** to start it from the beginning. Resetting keeps highlights and bookmarks.
- Storyteller’s Home download badges use the same ivory ribbon as Reading progress. An active download shows only its percentage.
- The Home footer shows the current page in bold, as in **4** of 18. The count disappears when there is only one page.
- Home now uses the cover grid automatically. The Display mode setting is gone.
- **Settings → Library → Cover grid layout** now includes **Show current book** and **Hardcover**, both on by default. The last book opened appears once on page one with its full cover and up to two lines each for the title and author. Hardcover adds depth to covers and ledges. Set rows and columns in Cover grid layout, which replaces the duplicate dimensions in File browser settings. The defaults are 4 × 3 in portrait and 5 × 2 in landscape.
- **Show shelves** and **Shelf style** are separate from **Home background** under **Settings → Library**. Home starts with a Wood background and Wood shelves. Choose **Wood color**, **Grain visibility**, and **Shelf angle** in Shelf style. The defaults are **Muted oak**, **Clear**, and **Deeper**. Hardcover uses soft ivory pages and raises the Reading progress and download ribbons slightly.
- In a book, Settings is now its own tab on the left of the panel, just above More, as it is at Home. Both Settings tabs have a gear icon.
- Linked books now show their Storyteller cover throughout Fern, including on the book card, in folders and on the listening lock screen.
- The card shown while a book opens has a small clock in its top-right corner.
- Fern downloads larger Storyteller covers over Wi-Fi for books on the Kobo. The listening lock screen, Sleep screen, Book details and cover viewer use them when available.
- Settings puts frequent controls first and searches the menu you see. Cover grid layout uses one page for both orientations. Cover export is removed.
- **Sleep screen → Book cover cropping** uses Home’s portrait crop limit by default. Choose **Never crop**, **Always crop** or **Always crop this book** for a single book.
- Fern removes the text-to-speech controls from Audio, the dictionary, and selected passages. Saved playback gestures continue to control recorded narration.
- **Audio → Dim text** adds **Only ahead**. Text you've already heard stays dark, and only the text after the spoken sentence fades. **All around** stays the default.
- Automatic reconnect leaves AirPods alone when Fern detects music or a call on another device. Press Play or Connect to take them.
- If you press Play and headphones finish connecting while **Choose a device** is open, the dialog closes and narration starts without a second tap.
- Headphone buttons keep working after the Kobo sleeps and wakes, when the headphones were connected before Fern started.
- Bluetooth uses device wording for pairing and scanning. The Audio panel opens it under **Devices**.
- Launching Fern suppresses the redundant “Bluetooth is already enabled.” notice.
- Fern opens even when Kobo Home can't report its rotation, instead of showing "Could not read the Kobo Home screen orientation".

## 0.2.0 (2026-12-12)

### 🎧 Read-along

- The bottom player puts chapters, playback speed and the Kobo's volume within reach. Tap the title to open the chapter list, or minify the player and tap its up chevron to expand it again.
- **Player opens as** lets you choose the bottom player, the minified player or the last view you used. **Keep player space** reserves room for the minified player if you want it.
- Change speed and volume during playback. Choose separate actions for pressing and holding the page buttons, including sentence skips, volume and play/pause. Narration keeps playing when you rotate the Kobo.
- Choose what your headphones' back and forward buttons do in **Headphone buttons**: skip by sentence, or by 15 or 30 seconds. With sentences, back restarts the current sentence, or goes to the previous one in the first three seconds.
- While listening, press the power button briefly or close the sleep cover to lock the screen and turn off the frontlight. Tap the sun to turn it back on at your last brightness and warmth. The cover uses the same corner rounding as on Home. The player stays available. Tap **Lock** to guard against stray taps. Press and hold **Hold to unlock** to use the controls again. The Kobo can go to sleep after playback has been paused for a while.
- Volume changes take effect without a pause. The player shows the new volume after you use the buttons on your headphones.
- The narration highlight no longer refreshes through an open menu or dialog as it moves on the same page.

### 📖 Reading and menus

- The book card shows the title, author, cover and your reading progress while the book opens. Other long waits in the reader use a slim bar at the top edge.
- Updated reading, folder and dialog screens bring common actions closer to where you tapped. Undo can recover a deleted highlight, note or bookmark.
- Tap **Fern** in the panel header or open **About Fern** in More to see the Fern version, the KOReader base and project credits.

### 🎧 Bluetooth

- Bluetooth settings open inside the Fern panel. Pair new headphones there, or open a paired device's **⋯** menu to rename it in Fern. You can restore its original name from the same menu.
- Pairing errors now show in the panel. Playback pauses when your headphones or speaker disconnect, and their media buttons work again after reconnecting.

### 📚 Storyteller

- If a download times out before any data arrives, Fern tries once more before showing an error.
- **Sync on open and close** and **Automatically sync** are both on by default once you sign in. Fern checks the reading position on open first, then syncs when the Kobo wakes or Wi-Fi connects and saves your place every few page turns. It waits while you choose between positions.
- Home refreshes the catalog when Wi-Fi connects and when the Kobo wakes to Home. The Sync badge appears when a problem persists or needs your attention.
- If you had turned **Automatically sync** off before updating, turn it off once more in 0.2 to keep that choice.

### 🎨 Home and themes

- Turn on reading progress to see how far you've read on your Home covers. A small progress ring shows active downloads.
- Scroll bars sit against the edge of Fern's popups, sheets and lists and follow the active theme. You can undo **Restore the default look** in **Theme & colors**.

### 🔧 Fixes

- Fixed issues with dictionary lookups, closing footnotes, menu search and pairing scans.
- Improved Wi-Fi recovery after sleep and made USB connection prompts easier to reach.
- Fern opens in the orientation you were using on Kobo Home.

## 0.1.0 (2026-12-09): first public release

Everything Fern is today. The sections after this one tell how it got here.

### 🎧 Read-along

- Bluetooth audio on the Libra Colour through the system's PulseAudio, with a stereo route check before playback starts.
- The page follows the narrator by the audio stream's own clock, so highlight and sound stay together at any speed.
- Sentence focus: the sentence being read stays in full ink and the rest of the page dims. **Surrounding text** in the panel's Audio tab sets how visible the rest of the page stays: 40% by default, 100% for normal text. A level you set before keeps its look.
- Double-tap a sentence to play from it.
- A corner player that collapses out of the way, with Play/Pause, Back and Skip (15 or 30 seconds).
- A speed button on the narration player and the corner player. Tap it for your next quick speed; hold it for a speed dial from 0.5× to 3×, with your own list of two to eight quick speeds and, when the book's length is known, the time left at that speed. The speed applies a moment after your last tap, the highlight and page turns stay with the narrator, and one speed carries across books. The same dial is in the panel's Audio tab, where the corner button can also be hidden. Text-to-speech keeps its own speed control.
- **Return to narration** after browsing away from the narrator's page.
- While narration plays or is paused, the page buttons control the audio: top for volume up, bottom for volume down; hold the top one to play or pause and the bottom one for your next quick speed. **Page buttons control audio** in the panel's Audio tab turns this off, and the buttons then turn pages as before. Without narration they always turn pages.
- Headphone next, previous, fast-forward and rewind skip by the player's Back and Skip seconds.
- Bluetooth powers on by itself when a read-along book opens and after the Kobo wakes; headphones reconnect once, not repeatedly.
- An hourglass instead of a dialog while audio starts, and no "Loading audiobook" notice on a simple re-position.
- Chapter titles in the player.
- Whole narrated sentences on a page, through a patched build of CREngine with an ARM alignment fix.
- A daytime narration refresh trial, off by default.

### 🎧 Headphone picker

- One window to choose, pair, reconnect and retry, with paging for long lists and a Cancel that works mid-attempt.
- A sentence chosen before pairing starts playing as soon as audio is ready.

### 📚 Storyteller

- The server's library on Home, after local books, with covers, Search, Sort and a Cloud toggle.
- Tap to download: two at a time, resumable, verified before the book appears; cancel from the cover.
- Downloaded books keep their Storyteller cover and their link to the server copy.
- Position sync on open and close, with **Keep Kobo**, **Use Storyteller** and **Decide later** when the two differ.
- Locking the Kobo in a linked book also saves the position, silently, behind the sleep screen. With Wi-Fi on, any change is saved before Wi-Fi turns off. With Wi-Fi off, a new chapter or a move of three pages or more turns Wi-Fi on quietly for up to about 15 seconds, then off again; your Wi-Fi setting doesn't change. If Storyteller changed meanwhile, nothing is written and the next open offers both positions.
- New Storyteller books open in the current screen orientation.

### 📋 Menus

- The panel: one menu from the status bar on Home and in books, with a category rail (Library, Settings, More; Book, Text, Audio, More).
- Steppers for font size, line spacing, margins and other values, with a sample line of text.
- Every KOReader menu item and reader option has a place; tests fail if one is left out.
- Reader sheets for a selected passage, a word, a link, a saved highlight and a saved note, placed beside the selection.
- Home sheets for a book, a Storyteller book, a multi-selection, folders, Sort and More.
- A shared status bar on Home and in the panel, with popups for Wi-Fi, Bluetooth and the light.
- Press feedback that tints instead of inverting, tuned for e-ink.

### 🏠 Home

- A clean cover grid: no badges, frames or progress marks; similar covers cropped to one size.
- Rows, columns, margins and gutters for portrait and landscape, with vertical paging.
- Shelves (wood and grayscale) and 72 paper backgrounds.
- Battery and light controls on Home; a clock that updates without refreshing the page.

### 🎨 Theme & colors

- 28 palettes in four families, at three intensities chosen for the Kaleido screen.
- Choose where color applies, tint backgrounds and bars, let shelves and new highlights follow the palette, boost contrast, and set a separate night palette.
- A battery indicator with the percentage inside, three number-contrast styles, red below 15% and green while charging, updated within seconds of plugging in or unplugging.

### 🌿 Kobo Home and launch

- A **Fern** tab in the Kobo Home bar: tap to open, hold for the NickelMenu list (NickelMenu fork, one opt-in option).
- Launch turns on Bluetooth and Wi-Fi, joins the saved network silently and waits briefly for an address. If you turned Wi-Fi off in Fern, it stays off.
- Wi-Fi returns quietly after sleep.
- Wi-Fi is never powered off mid-connection, which could leave the radio stuck until a restart; if it gets stuck anyway, Fern says so and asks for a restart instead of retrying silently.
- A short launch trace for diagnosing slow starts, with no network names or addresses in it.

### 🔧 Firmware 6 fixes

- Correct battery level and charging state on the Libra Colour (firmware 6 moved the battery interface).
- KOReader starts from NickelMenu and returns to Kobo Home without hanging.
- Wi-Fi can be turned on from inside the reader on this model.
- Hold a page button to jump to the first or last page; a short press never jumps.
- Hidden render indicators and a clearer exit menu label.

### 🧰 Project

- Host test suite with one runner, and a QEMU render harness that draws the menus with real KOReader widgets.
- Reproducible builds for the renderer module and the NickelMenu fork.
- A reversible USB transfer tool with exact rollback.
- A release package builder with pinned inputs, checksums and an install guide, and an install guide written for AI agents.

## 🌱 Before the first release

Fern grew in a few steps on one device. These were never packaged.

1. **Read-along baseline.** Stock KOReader and the audiobook plugin on firmware 6: fixed the battery reading and the hang on exit, got narration playing over Bluetooth, and settled the reading layout.
2. **Whole sentences.** A reproducible ARM build of the EPUB renderer with the page-break hint, checked page by page against the stock renderer for identical text.
3. **Home.** The undecorated cover grid, shelves and backgrounds, Home controls, and grid settings.
4. **Storyteller.** Login, the library on Home, downloads with resume, and position sync on open and close.
5. **Launch and radios.** Wi-Fi and Bluetooth brought up before the reader starts, quiet Wi-Fi after sleep, automatic Bluetooth for read-along books, and reliable headphone reconnection.
6. **Menu redesign.** The panel, the reader and Home sheets, the status bar, press feedback, and full coverage of KOReader's settings.
7. **Fern.** The name, the frond mark, the Home tab, Theme & colors and the battery indicator.
