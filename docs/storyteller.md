# 🎧 Storyteller setup

[Storyteller](https://storyteller-platform.gitlab.io) is a self-hosted server that aligns an audiobook with its ebook and produces a read-along EPUB: the text, the original narration, and the timing that ties each sentence to its audio. Fern is built around those books.

Fern does not include a Storyteller server or any books. You run the server; Fern connects to it.

**Contents:** [What you need](#-what-you-need) · [Connect](#-connect-fern-to-your-server) · [Library and downloads](#-library-and-downloads) · [Reading position](#-reading-position) · [Where settings live](#-where-settings-live) · [Verify](#-verify) · [OPDS](#-optional-opds-catalog) · [Without a server](#-without-a-server) · [Troubleshooting](#-troubleshooting)

## 🧰 What you need

| | |
|---|---|
| **Server** | Storyteller 2.11.4 or newer. Position sync needs that version's API. |
| **Address** | An `https://` address the Kobo can reach on your Wi-Fi, for example `https://storyteller.example.com`. The certificate must be one a browser trusts without a warning. Self-signed certificates are rejected. |
| **Account** | Your Storyteller account, signed in on a phone or computer. You approve the Kobo from there. |
| **Books** | At least one book that Storyteller has finished aligning. |
| **On the Kobo** | Fern installed ([install.md](install.md)) and Wi-Fi connected. You connect from Home, so the Kobo can be empty. |

## 🔗 Connect Fern to your server

No password is typed on the Kobo. You enter the server address, the Kobo shows a code, and you approve it in a browser where you are already signed in.

1. On Home, swipe down from the top edge to open the panel, then **Accounts → Storyteller**. The same page is in a book's panel.
2. Tap **Server URL** and enter your server's address, starting with `https://`. Leave out any path after the host.
3. Tap **Sign in**. The Kobo shows a QR code, a web address and a short code.
4. Scan the QR code with your phone, or open the address on a computer, and approve the device. Check that the code on the page matches the one on the Kobo.
5. The Kobo confirms the sign-in within a few seconds, and Home then loads your server's books. Keep the sign-in window open until then. Closing it ends the sign-in. If the code expires, tap **Get a new code**.

To disconnect, use **Sign out** on the same page, and revoke the device in Storyteller's settings if the Kobo was lost or sold.

> [!NOTE]
> If you installed with an AI agent, it may already have filled in the server address. You still do steps 3 to 5 yourself.

## 📚 Library and downloads

On Home, your Storyteller books appear after the books already on the Kobo. In **Last read** order, the ones you are reading in Storyteller sit among them instead.

| Control | What it does |
|---|---|
| **Sync** | Fetches the current list of books and covers from the server, sends places that could not be sent when a book closed, and shows the sync status. The sync icon turns beside the clock until it is done |
| **Search** | Finds a book by title, author or series among your Storyteller books and those in the Home folder and the folders inside it |
| **Sort books** | Orders the shelf: last read, recently added, title, author or series order |
| **Cloud** | Shows or hides books that are on the server but not on the Kobo |
| **More** | Home's other actions |

- Home also fetches the list on its own when you open it, and when Wi-Fi connects or the Kobo wakes while Home is on screen (not under History). Opening a book stops a fetch still running.
- The Sync badge means something needs you: sign in again, a permission or server error, or a server that stayed unreachable after Fern tried again. A dropped or slow connection alone shows no mark; Fern tries once more a few seconds later, or when Wi-Fi next connects, without turning Wi-Fi on. Tap **Sync** to refresh. If it needs Wi-Fi, it starts connecting quietly. Tap **Sync** again while it connects to open the window with **Cancel**.
- **Last read** places each book by the last time you read it, on the Kobo or on another device. A book that is not on the Kobo joins in while its status on the server is Reading and the server knows when you last read it. Older servers don’t send that time with the list, and those books stay at the end. The order follows the list Home last fetched. Fern never copies a status from the server to a book.
- A book that is on the server only has a download badge on its cover. **Tap it** to download. Hold it for its sheet, with **Download book** and **Book details**.
- Books download one at a time. Tap as many as you like: the rest wait in the download queue and continue by themselves, in the order tapped, also after a restart or a wake once Wi-Fi connects.
- Progress shows on the cover. Tap a downloading or waiting cover for its sheet. A downloading book has **Cancel download**, which stops it at once and discards the partial file. A waiting book has **Download next**, which moves it ahead of the other waiting books, and **Remove from queue**.
- A download that was interrupted by sleep, a dropped connection or closing Fern resumes where it stopped. If the book changed on the server in the meantime, it starts over.
- If the server closes a download or is briefly unavailable while Wi-Fi stays connected, Fern tries it again by itself after 5 seconds, then 20, then 60, each time from where the download stopped. A try that gets further into the book than any before it starts the count again; data the server sends a second time does not. After three tries in a row that get no further, the other waiting books download first. Fern tries the book again when one of them finishes, Wi-Fi connects, the Kobo wakes, Fern opens, or you tap another book to download. Fern never turns Wi-Fi on for this.
- Each file is checked against the size and checksum the server reports before it joins your library, so a partial file is never opened.
- A downloaded book keeps its Storyteller cover and stays linked to the server copy for position sync.
- If your sign-in expires, the download queue stops and keeps its books. It goes on once the server accepts the sign-in again. Fern asks the server when Home fetches the list, when you tap **Sync** or **Download next**, and when you tap another book to download. If you have to sign in again, use **Sign in** in the **Storyteller Sync** window on Home: once your server confirms that it is the same account on the same server address, the waiting books come back and go on by themselves. This works only if Fern learned your account from the server while the old sign-in still worked, which it tries when a download starts. If it never did, the books don’t come back: tap them again. With another account they are dropped, and until the server has answered Home shows nothing of them. While your sign-in still works, **Sign out** ends the queue at once. To drop waiting books after it has expired, use **Remove from queue** on them before **Sign out**.
- **To free space,** open **Storage** in the panel's **Home** tab. It lists your books from the largest to the smallest, and **Remove** takes a download off the Kobo. Or hold a downloaded book and tap **More actions → Remove download**. Fern asks once and shows how much space that frees. The book file goes, and so do its temporary copies: the narration Fern unpacked to play it. Your place, highlights, bookmarks, notes, Reading status, custom cover, collections and the book's place in Recently opened are kept, and the cover offers the download again. A new download goes to the same folder and everything is there as before. While the book is away, its collections and Recently opened show it with the download badge, and a tap downloads it. Both are there only for a book Fern downloaded itself, unchanged since then, that the server still has; a book you copied over USB never has them. If you put another file with the same name in the book's place meanwhile, Fern leaves the file alone but shows it as the book, with your highlights, and offers no download. Remove or rename that file over USB to get the download back; deleting it on the Kobo deletes your place and highlights too. Close the book, stop its narration or let its download finish first.
- **Delete local book…**, under **More actions → Files & folders**, deletes the book with your place, highlights and notes on the Kobo. The book stays on the server and returns to the cloud list.
- **More in this series,** in **Book details** on the same sheet, shows the other books of the series on the Kobo and on the server, in series order. A book in several series is listed only for its first one. Tap a book to open or download it.

Read-along EPUBs are large because they contain the audio. Check free space before downloading a long series.

## 🔖 Reading position

In a book, **Accounts → Storyteller** has the sync settings. **Automatically sync** and **Sync every # pages** are on the same page on Home; the other rows act on the open book.

- **Sync on open and close** (on by default). Opening a book compares the Kobo's place with the server's; closing it sends yours. A book without a match opens at once, and Fern looks for its match while you read.
- If the two differ when you open a book, the position sheet near the bottom of the page says which one is ahead and by how much. Tap where to read from (**Stay at …**, **Jump ahead to …** or **Go back to …**), or **Decide later**. Nothing moves until you choose.
  - When both are at about the same percentage, or Fern can't tell which way the Storyteller place lies, the sheet shows both places and the buttons read **Keep Kobo** and **Use Storyteller**.
  - If a place has no usable percentage, the older **Choose a reading position** box appears instead, with the same three choices.
- **Automatically sync** (on once you sign in, until you switch it off; Fern keeps your choice). Together with **Sync on open and close**, the opening check comes first; once you have chosen, or the places matched, Fern also saves your place every few page turns and checks again when the Kobo wakes and when Wi-Fi connects. If the server's place moved meanwhile, you get the same choice; your place is never sent over it. Nothing automatic runs while the choice is open. If the opening check couldn't reach the server, or you chose **Decide later**, nothing is sent until the two places have been compared. With **Sync on open and close** off, it syncs when a book opens, on wake and when Wi-Fi connects, and sends your place every few page turns. Either way it keeps Wi-Fi busier.
- **Sync now**, **Push progress now** and **Pull progress now** do it by hand. **Sync now** starts connecting without a question if Wi-Fi is off. Tap **Cancel** on the row while it connects to stop the attempt.

Sync needs Wi-Fi. When both **Automatically sync** and **Sync on open and close** are on, opening a linked book can turn Wi-Fi on quietly while you read. Fern checks the book’s place and tries to save waiting positions from other books. If Fern turned Wi-Fi on for this check, it turns it off after two minutes without use unless another task needs it. Your saved Wi-Fi choice stays the same. If the Kobo stays offline, Fern compares the places when Wi-Fi returns. A place that could not be sent stays on the Kobo and is offered the next time the book opens. Or tap **Sync** on Home: it sends the places of books you closed without a connection, unless Storyteller has a new place for them by then. In that case nothing changes and the book asks when you open it. If you had already chosen **Stay at …** or **Keep Kobo**, Fern sends it without asking again, unless Storyteller has a new place by then or the book opens at another one.

## 💾 Where settings live

| Path on the Kobo | What it holds |
|---|---|
| `.adds/koreader/settings.reader.lua` | The setting `storyteller_sync`: `server_url`, `auth_token` and the sync options. Also `storyteller_home_show_remote` and `storyteller_home_sort` for Home, and `storyteller_waiting`, the books whose place **Sync** still has to send |
| `.adds/koreader/cache/storyteller-home/` | The book list and covers. No credentials |
| `.adds/koreader/settings/fern-removed-downloads.json` | Only while a book is away after **Remove download**: its path, its collections and when you opened it, so a new download puts it back. Keep this file while books are away |
| `<book>.sdr/` next to each book | The link between that file and its Storyteller book (`storyteller_book_uuid`, `storyteller_book_title`), with your position, highlights and notes |
| `.adds/koreader/settings/opds.lua` | Only if you add an OPDS catalog: its address, username and API token |

> [!WARNING]
> **The sign-in token is stored in plain text.** `auth_token` in `settings.reader.lua` is not encrypted, and neither is an OPDS token in `opds.lua`. Anyone who can read the Kobo's drive, over USB or from a backup, can use it to act as you on your Storyteller server. Keep backups of `.adds/` private, sign out before lending or selling the Kobo, and never attach these files to an issue.

The token is created when you approve the device’s sign-in. It is not your password, and it can be revoked from Storyteller without changing your password.

## ✅ Verify

| Check | Expected |
|---|---|
| **Accounts → Storyteller**, on Home or in a book | Shows a **Sign out** entry, and **Server URL** opens with your server address |
| Home, after tapping **Sync** | Server books appear with covers and a download mark |
| Tap a cloud book | It downloads, then opens like any other book |
| Open a read-along book and double-tap a sentence | Narration starts there, and the sentence stays in focus |
| Close the book, open it on another device | The other device offers your new place |

## 📡 Optional: OPDS catalog

Storyteller also serves an OPDS catalog, which KOReader can browse from **Accounts → Catalogs & articles → OPDS catalog**. Fern's Home library does not need it. It is useful for searching the whole server by other fields.

- **Address:** your server address followed by `/opds/v1`
- **Username:** your Storyteller username or email
- **Password:** a Storyteller **API token**, created in Storyteller's preferences. Do not use your account password.

KOReader stores these in plain text in `.adds/koreader/settings/opds.lua`.

## 📁 Without a server

Fern works without Storyteller. Copy read-along EPUBs made by Storyteller, or any EPUB with media overlays, to the Kobo over USB and open them from Home. Narration, narration highlight, Return to narration and the headphone controls all work. Only the Home library, downloads and position sync need the server.

## 🩺 Troubleshooting

| Problem | Try |
|---|---|
| There is no Storyteller entry in the panel | Look under **Accounts**, on Home or in an EPUB. If it is missing on Home, `.adds/koreader/plugins/storytellersync.koplugin/` was not installed or the plugin is switched off |
| The server address is missing | Enter the address under **Server URL**, then tap **Sign in** |
| Sign-in fails right away | Wi-Fi is off, the address is wrong, or the certificate is not trusted. Open the address in a browser on the same network; it must load without a warning |
| The code page opens at a strange address | Some servers report an internal address. Fern rewrites it to the address you entered; use the QR code on the Kobo |
| The code expires | Tap **Get a new code** and approve it before it expires |
| Home shows no Storyteller books | Tap **Sync**. Check that **Cloud** is on. A server older than 2.11.4 is not supported |
| Covers are missing | They arrive after the list. Tap **Sync** again on a good connection |
| A download fails or never finishes | Check Wi-Fi and free space, then tap the cover again. It resumes from where it stopped |
| A download restarts from zero | The book was re-aligned or replaced on the server since the download began |
| The position prompt appears every time | You are reading the same book on two devices without closing it on one. Choose the newer place; closing the book sends it |
| Narration and text drift apart | Try **Return to narration**. If one book is off throughout, re-align it in Storyteller |
| After a server move | Enter the new address under **Server URL** and sign in again. Fern checks the linked edition against the new account and server. It keeps the old link for the previous account |

For an issue report, give the Storyteller version, the Fern version and what the screen said. **Never include the server address, username, token or the settings files.**
