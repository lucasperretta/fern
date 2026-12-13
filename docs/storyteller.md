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
| **On the Kobo** | Fern installed ([install.md](install.md)), Wi-Fi connected, and any one EPUB on the device. The Storyteller menu lives inside a book, so you need a book to open the first time. Copy one over USB if the Kobo is empty. |

## 🔗 Connect Fern to your server

No password is typed on the Kobo. You enter the server address, the Kobo shows a code, and you approve it in a browser where you are already signed in.

1. Open any EPUB in Fern.
2. Tap the status bar to open the panel, then **More → Storyteller → Account**.
3. Tap **Server URL** and enter your server's address, starting with `https://`. Leave out any path after the host.
4. Tap **Login**. The Kobo shows a QR code, a web address and a short code.
5. Scan the QR code with your phone, or open the address on a computer, and approve the device. Check that the code on the page matches the one on the Kobo.
6. The Kobo confirms the login within a few seconds. The code expires after about ten minutes; tap **Login** again for a new one.

To disconnect, use **Logout** in the same menu, and revoke the device in Storyteller's settings if the Kobo was lost or sold.

> [!NOTE]
> If you installed with an AI agent, it may already have filled in the server address. You still do steps 4 to 6 yourself.

## 📚 Library and downloads

Go to Home. With cover view on (**Settings → Library → Display mode → Mosaic with cover images**), your Storyteller books appear after the books already on the Kobo.

| Control | What it does |
|---|---|
| **Sync** | Fetches the current list of books and covers from the server, and shows the sync status |
| **Search** | Finds a title among local and Storyteller books |
| **Sort books** | Orders the shelf: last read, recently added, title, author or series order |
| **Cloud** | Shows or hides books that are on the server but not on the Kobo |
| **More** | Home's other actions |

- Home also fetches the list on its own when you open it, and when Wi-Fi connects or the Kobo wakes while Home is on screen (not under History). Opening a book stops a fetch still running.
- The Sync badge means something needs you: sign in again, a permission or server error, or a server that stayed unreachable after Fern tried again. A dropped or slow connection alone shows no mark; Fern tries once more a few seconds later, or when Wi-Fi next connects, without turning Wi-Fi on. Tap **Sync** to see the full status, including a network error Fern is still retrying.
- A book that is on the server only has a download badge on its cover. **Tap it** to download. Hold it for its sheet, with **Download book** and **Book details**.
- Two books can download at a time. Start the next one when one finishes.
- Progress shows on the cover. Tap a downloading cover to cancel; Fern asks first, and canceling discards the partial file.
- A download that was interrupted by sleep, a dropped connection or closing Fern resumes where it stopped. If the book changed on the server in the meantime, it starts over.
- Each file is checked against the size and checksum the server reports before it joins your library, so a partial file is never opened.
- A downloaded book keeps its Storyteller cover and stays linked to the server copy for position sync.
- Deleting a downloaded book from the Kobo leaves it on the server; it returns to the cloud list.

Read-along EPUBs are large because they contain the audio. Check free space before downloading a long series.

## 🔖 Reading position

In a book, **More → Storyteller → Reading position** has the sync settings.

- **Sync on open and close** (on by default). Opening a book compares the Kobo's place with the server's; closing it sends yours.
- If the two differ when you open a book, the position sheet above the page number says which one is ahead and by how much. Tap where to read from (**Stay at …**, **Jump ahead to …** or **Go back to …**), or **Decide later**. Nothing moves until you choose.
  - When both are at about the same percentage, or Fern can't tell which way the Storyteller place lies, the sheet shows both places and the buttons read **Keep Kobo** and **Use Storyteller**.
  - If a place has no usable percentage, the older **Choose a reading position** box appears instead, with the same three choices.
- **Automatically sync** (on once you sign in, until you switch it off; Fern keeps your choice). Together with **Sync on open and close**, the opening check comes first; once you have chosen, or the places matched, Fern also saves your place every few page turns and checks again when the Kobo wakes and when Wi-Fi connects. If the server's place moved meanwhile, you get the same choice; your place is never sent over it. Nothing automatic runs while the choice is open. If the opening check couldn't reach the server, or you chose **Decide later**, nothing is sent until the two places have been compared. With **Sync on open and close** off, it syncs when a book opens, on wake and when Wi-Fi connects, and sends your place every few page turns. Either way it keeps Wi-Fi busier.
- **Sync now**, **Push progress now** and **Pull progress now** do it by hand.

Sync needs Wi-Fi. If the Kobo is offline when a book opens, Fern compares the two places once Wi-Fi is back. A place that could not be sent stays on the Kobo and is offered the next time the book opens.

## 💾 Where settings live

| Path on the Kobo | What it holds |
|---|---|
| `.adds/koreader/settings.reader.lua` | The setting `storyteller_sync`: `server_url`, `auth_token` and the sync options. Also `storyteller_home_show_remote` and `storyteller_home_sort` for Home |
| `.adds/koreader/cache/storyteller-home/` | The book list and covers. No credentials |
| `<book>.sdr/` next to each book | The link between that file and its Storyteller book (`storyteller_book_uuid`, `storyteller_book_title`), with your position, highlights and notes |
| `.adds/koreader/settings/opds.lua` | Only if you add an OPDS catalog: its address, username and API token |

> [!WARNING]
> **The login token is stored in plain text.** `auth_token` in `settings.reader.lua` is not encrypted, and neither is an OPDS token in `opds.lua`. Anyone who can read the Kobo's drive, over USB or from a backup, can use it to act as you on your Storyteller server. Keep backups of `.adds/` private, log out before lending or selling the Kobo, and never attach these files to an issue.

The token is a device login created by the approval step. It is not your password, and it can be revoked from Storyteller without changing your password.

## ✅ Verify

| Check | Expected |
|---|---|
| **More → Storyteller → Account** in a book | Shows your server address and a **Logout** entry |
| Home, after tapping **Sync** | Server books appear with covers and a download mark |
| Tap a cloud book | It downloads, then opens like any other book |
| Open a read-along book and double-tap a sentence | Narration starts there, and the sentence stays in focus |
| Close the book, open it on another device | The other device offers your new place |

## 📡 Optional: OPDS catalog

Storyteller also serves an OPDS catalog, which KOReader can browse from **More → Libraries & services → OPDS catalog**. Fern's Home library does not need it. It is useful for searching the whole server by other fields.

- **Address:** your server address followed by `/opds/v1`
- **Username:** your Storyteller username or email
- **Password:** a Storyteller **API token**, created in Storyteller's preferences. Do not use your account password.

KOReader stores these in plain text in `.adds/koreader/settings/opds.lua`.

## 📁 Without a server

Fern works without Storyteller. Copy read-along EPUBs made by Storyteller, or any EPUB with media overlays, to the Kobo over USB and open them from Home. Narration, narration highlight, Return to narration and the headphone controls all work. Only the Home library, downloads and position sync need the server.

## 🩺 Troubleshooting

| Problem | Try |
|---|---|
| There is no Storyteller entry in the panel | You are on Home. Open a book first: the entry is under **More** inside a book. If it is missing there too, `.adds/koreader/plugins/storytellersync.koplugin/` was not installed |
| **Please set the server URL first** | Enter the address under **Account → Server URL**, then tap **Login** again |
| **Login failed** right away | Wi-Fi is off, the address is wrong, or the certificate is not trusted. Open the address in a browser on the same network; it must load without a warning |
| The code page opens at a strange address | Some servers report an internal address. Fern rewrites it to the address you entered; use the QR code on the Kobo |
| The login times out | Approve within ten minutes of tapping **Login** |
| Home shows no Storyteller books | Tap **Sync**. Check that **Cloud** is on and that Home is in cover view. A server older than 2.11.4 is not supported |
| Covers are missing | They arrive after the list. Tap **Sync** again on a good connection |
| **Two Storyteller downloads are already running** | Wait for one to finish, or cancel one |
| A download fails or never finishes | Check Wi-Fi and free space, then tap the cover again. It resumes from where it stopped |
| A download restarts from zero | The book was re-aligned or replaced on the server since the download began |
| The position prompt appears every time | You are reading the same book on two devices without closing it on one. Choose the newer place; closing the book sends it |
| Narration and text drift apart | Turn on [whole-sentence pages](install.md#-first-run) and try **Return to narration**. If one book is off throughout, re-align it in Storyteller |
| After a server move | Enter the new address under **Server URL** and log in again. Linked books keep their link |

For an issue report, give the Storyteller version, the Fern version and what the screen said. **Never include the server address, username, token or the settings files.**
