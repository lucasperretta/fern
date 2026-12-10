# 📚 Storyteller library sync

The pre-reset setup used the KOReader OPDS plugin for catalog browsing and the separate Storyteller Sync plugin for saved reading position. The setup used manual position sync for the first test to protect the server bookmark. The [customization record](../KOBO-CUSTOMIZATIONS.md) lists the exact plugin revision.

## 📥 Catalog and book delivery

The installed catalog used the production OPDS feed (maintainer's private notes, `private/agent/private-details.md`). The server returned a Basic challenge and an OAuth description. The test book, called *Tides of Verdance* in these notes, was transferred over USB and matched its source by SHA-256. Inspection on 2026-12-08 found 132 timing files and 141 audio tracks in the processed EPUB. Authenticated on-device browsing and download remain unverified.

Production Storyteller web v3.0.0-beta.66 accepts the account username or email and a dedicated Storyteller API token over Basic authentication. Create the token in Storyteller Preferences and use it as the password in KOReader’s OPDS entry. Test the candidate aligned-books feed `/opds/v1/books?format=readaloud&sort=alignedAt&order=desc` with the signed-in catalog. Choose an EPUB destination and a small download limit before the first catalog sync. KOReader’s built-in catalog sync runs when the user triggers it. The plan tracks unattended delivery of curated, completed EPUBs as a separate requirement. [Storyteller server authentication](https://gitlab.com/storyteller-platform/storyteller/-/blob/web-v3.0.0-beta.66/applications/web/src/opds/auth.ts) · [KOReader catalog implementation](https://github.com/koreader/koreader/blob/v2026.07.1/plugins/opds.koplugin/opdsbrowser.lua)

## 📦 Post-reset read-along installation

On December 8 the saved v0.6.20 audiobook ZIP and Storyteller Sync revision ef852ec matched the recovery checksums. Reapplying the local patch reproduced all five saved overrides. The simulated playback clock passed startup, pause, repeated resume, speed and paused-seek checks. These checks ran on the Mac before installing the two plugins.

The Mac installed the two plugin directories under `.adds/koreader/plugins/` and verified all 977 audiobook files and 12 sync files on the Kobo against the pinned packages plus the five local overrides. The copy under `Books/` matched the source SHA-256. The new `.adds/koreader/settings/opds.lua` loads successfully and lists Storyteller first alongside all six stock catalogs. The entry contains only the catalog name and production v1 URL. Automatic position sync was verified off. Original narration and sentence following passed on the AirPods Max. Authenticated browsing, download and two-way handoff still require hardware checks. The battery user patch and exit script still matched their installed repair hashes. The Kobo was safely ejected.

The size and SHA-256 of the local USB source of *Tides of Verdance* are recorded in the maintainer's private notes (`private/agent/private-details.md`). Its package manifest lists 132 timing files and 141 audio tracks. All 13,656 audio cues resolve to tracks in the EPUB. Keep book data outside Git. Use a fresh per-user setup: the audiobook plugin defaults to page following and the sync plugin defaults to manual position sync.

## 📍 Reading position

Lucas confirmed login on the Kobo. Use the same Storyteller account on the other device. Before testing a push, verify the linked edition and compare the two bookmarks. The plugin builds the outgoing locator from the first Storyteller sentence marker on the visible Kobo page when available, so the other device may resume earlier than the spoken sentence. This is saved-position sync. The reader criteria (the local project plan, `STATE.md`) cover live narration separately. [Upstream position locator](https://github.com/Sirozha1337/storytellersync.koplugin/blob/ef852ec05e04b62569a83805ba7f54a7a9246d90/LocatorHelper.lua)

### 🔄 Sync on open and close

The [local Storyteller Sync patch](../patches/storyteller-book-sync.patch) applies to the archived plugin revision `ef852ec05e04b62569a83805ba7f54a7a9246d90`. **Sync on open and close** is enabled by default. The plugin checks the server when opening a linked EPUB online and offers **Keep Kobo**, **Use Storyteller**, or **Decide later** if the positions fall on different pages. **Keep Kobo** confirms a write to Storyteller. **Use Storyteller** moves the reader to the server position. The close check uploads changed local progress only if the server bookmark still matches the one accepted in that session. A conflict found during teardown preserves both positions and presents the choice at the next online open. Offline progress remains on the Kobo until positions can be compared online. This mode does not run the stock periodic sync. To use that mode, turn off **Sync on open and close** and reopen the book.

The change is limited to the sync plugin's `main.lua` and new `StorytellerBookSync.lua`. Reconstruct using `patch -p1` inside the pinned plugin archive directory. Run [the LuaJIT simulation](../tests/storyteller-book-sync.lua) with the patched `StorytellerBookSync.lua` path as its argument. It covers both conflict choices, a stale prompt, a racing write, account changes, deferral and offline close. LuaJIT passed and both installed file hashes matched on the Kobo. Real bookmark handoff remains to be tested after restarting KOReader. To roll back, restore `main.lua` from `private/storyteller-book-sync-20261208-222245/` and remove `StorytellerBookSync.lua`. Preserve the account settings and book metadata.

### 🌙 Sync on sleep

Status: **host-tested, not installed or checked on the Kobo.** With **Sync on open and close** on, locking the Kobo in a linked book makes the close-time write silently, behind the sleep screen: no dialog, notice or toast. It writes only when the position moved since the one accepted or written in this session, and only if the server bookmark still equals the accepted one. Otherwise nothing is written and the next open offers both positions. A successful write updates the session's position and bookmark, so close doesn't write again and the next open sees no conflict.

**Stock suspend order (KOReader v2026.07.1, `generic/device.lua` `onPowerEvent`):** the sleep screen is shown and painted, then Wi-Fi is turned off (`disableWifi`, which broadcasts `NetworkDisconnecting` first), then `powerd:beforeSuspend` broadcasts `Suspend`, then the kernel suspend is scheduled 15 s later (`Kobo:suspend`, which kills Wi-Fi again if it is on or connecting, then `_doSuspend` after 2 s). A plugin's `onSuspend` therefore always runs with Wi-Fi already off.

- **Wi-Fi connected at lock (any change).** The write runs in the `NetworkDisconnecting` handler, while the sleep screen is up and before the radio powers off (stock KOSync uses the same event). It runs in a child process with a hard 3 s bound; at the bound the child is killed and reaped within 0.5 s, so no socket outlives the call. Only then does the power-off start.
- **Wi-Fi off or not yet connected at lock (significant change only).** Significant means another chapter (EPUB spine item), or a whole-book progress change of at least 3 rendered pages (`3 / page count`; 1% if the count is unknown). On `Suspend`, after the broadcast finishes (its Wi-Fi handlers stop any connection they find), the plugin:
  1. holds the kernel suspend with the stock `Device:rescheduleSuspend`, at most 30 s from the lock;
  2. brings Wi-Fi up with `NetworkMgr.quietWifi:connectFor` (radio-fault patch): saved networks only, no prompt, no network list, no notice, bounded by the time left;
  3. writes in a worker once connected;
  4. turns Wi-Fi off through the stock non-interactive Off, only if it turned it on;
  5. returns the kernel suspend to the stock schedule (the end of the original 15 s, or 1 s).
- **Bounds.** Bring-up plus write: 15 s from the lock. If `connectFor` reports a timeout, the plugin calls the non-interactive `NetworkMgr:disableWifi()`, which cancels and reaps the attempt, waits for `wpa_supplicant` and then does the checked power-off ([Wi-Fi radio](wifi-radio.md)). A write still running is killed. After a failed connection, the quiet path's own power-off is never cut short.
- **Skipped entirely** when `quietWifi:radioFault()` reports a fault, the battery is at 5% or less, the quiet Wi-Fi path is absent, the book is closing, a choice dialog or **Keep Kobo** is pending, or a sleep write was already tried for this position.
- **Saved Wi-Fi choice.** `connectFor` and the non-interactive Off change neither `wifi_was_on` nor `fern_wifi_user_off`, and `connectFor` shows no notice. The plugin calls the Off only when it brought Wi-Fi up.
- **Out of range.** A bring-up that times out or fails pauses lock-time bring-ups for 30 minutes (wall clock, so sleep time counts), so locking repeatedly away from the network doesn't cycle the radio each time. A later successful connection ends the pause.
- **Sleep flag.** The quiet-wake patch marks the quiet path suspended in `Device:onPowerEvent`, before the sleep-time Wi-Fi Off and the `Suspend` event, so no plugin hook runs before it, and `connectFor` refuses while it is set. The plugin lifts the flag only for the one call that starts the connection (the check happens at the start) and sets it back in the same call, also on error. The kernel suspend is held meanwhile, and wake clears the flag as before.
- **Wake during the work.** No suspend follows and nothing more is written. A running write is killed; a running connection is left to finish (no power-off mid-connection). Wi-Fi then stays on if the saved choice is on with **Automatically restore Wi-Fi**, else it goes off. If another caller takes over the connection, the plugin leaves Wi-Fi alone.

**Why the deferred path (b) for Wi-Fi off, and a synchronous write for Wi-Fi on.** A write in `onSuspend` (a) is impossible as asked, because Wi-Fi is already off by then; the synchronous variant runs earlier, in `NetworkDisconnecting`, where the sleep screen is already painted and the radio is still up. It delays the power-off, the frontlight turning off and the kernel suspend by the write's duration, at most 3.5 s (usually well under 1 s on the home network); the screen already shows the sleep screen. A Wi-Fi bring-up takes seconds, so it cannot block the UI thread; it uses the 15 s window the stock suspend already leaves, plus a bounded hold.

The change is a third patch, [storyteller-suspend-sync.patch](../patches/storyteller-suspend-sync.patch), applied with `patch -F0 -p1` after the book-sync and Keep Kobo v2 patches inside the pinned plugin archive (`release/build-release.py` applies all three). It changes `main.lua`, `StorytellerBookSync.lua` and `StorytellerBookmarkJob.lua` (a bounded synchronous `Job.run`), and adds `StorytellerSuspendSync.lua`. Every Wi-Fi call sits in that file's `Radio` table: `connectFor`, `radioFault`, the non-interactive `disableWifi`, and read-only checks of the quiet connection, its power-off and its generation. No KOReader core file changes. [The host test](../tests/storyteller-suspend-sync.lua) runs real child processes against a file-backed server: write before Wi-Fi off, server changed, offline, unchanged, hung server (bounded, worker killed), close and reopen after a write, quiet bring-up, saved choice on and off, the chapter and 3-page rule, connection timeout, hung write after bring-up, failed connection, radio fault, low battery, wake while connecting or writing, takeover, close, and the sleep flag restored when `connectFor` raises.

Device files: `.adds/koreader/plugins/storytellersync.koplugin/main.lua`, `StorytellerBookSync.lua`, `StorytellerBookmarkJob.lua` and the new `StorytellerSuspendSync.lua`. To roll back, restore the first three from the install backup and remove `StorytellerSuspendSync.lua`.

**Device check**, with a disposable linked bookmark: (1) Wi-Fi on, turn a page, lock; the sleep screen appears at once; after wake, Storyteller shows the new position and closing the book writes nothing more. (2) Wi-Fi off, move a chapter, lock; within about 15 s the crash log shows `turning Wi-Fi on to save the position before sleep` and `position saved before sleep`, then the device sleeps; after wake, Wi-Fi is off as before. (3) Wi-Fi off, turn one page, lock: no Wi-Fi. (4) Change the bookmark from another device, then repeat (1): no write; the next open offers both. (5) Repeat (2) and wake within 5 s. Report the log lines above, `Kobo suspend:` lines, any `wmt-wifi-power.sh` or `Input/output error` lines, and whether anything flashed on the sleep screen.

## 📲 First account check

The installed Storyteller Sync plugin has the production HTTPS server URL and starts with **Automatically sync** off. Open *Tides of Verdance* in Fern. The installed Storyteller Sync 1.2.0 plugin loads in an open EPUB and is absent from the Home library menu. With Wi-Fi on, use the book’s **Tools → Storyteller sync → Login** and approve the device prompt in the signed-in Storyteller account. In the same book, confirm the linked edition or use **Link this book**, then use **Pull progress now**. Compare the visible position to Storyteller before choosing a manual push. OPDS authentication is separate. Use the account username or email and a dedicated API token in the existing catalog entry, then verify its aligned-book download path.

The Mac copied 10 more editions by the same author that were missing from Kobo Home's USB export. It retained the existing *Tides of Verdance* and its reading data. The 11 titles matched the production catalog's aligned edition sizes, each EPUB declared audio and contained timing files, and all device copies matched the Mac by SHA-256. This transfer validates sideloading and leaves OPDS downloading and authenticated position sync to be tested on the device.

## 📚 Storyteller on Fern Home

The approved Home integration is a local Fern user patch for KOReader v2026.07.1. It reuses the Storyteller Sync login established inside an EPUB. The OPDS entry remains available separately. Downloaded books are always first and server entries follow. A linked UUID or an unambiguous title and exact asset size identifies an existing copy. Author metadata narrows the match when available. Aligned read-aloud EPUBs take precedence, followed by ebook and playable single-file audio editions. Multi-track audiobook ZIPs are omitted. Covers encoded as AVIF show a title placeholder on this Kobo.

- **Sync**, second from the left, refreshes the cached catalog. Home also requests a background refresh when entered with Wi-Fi connected. The last successful list and cover art remain visible during refresh or offline. A changed cover is cached by Storyteller's content hash. Visible tiles repaint as their artwork arrives.
- **Search**, third from the right, replaces the clock while it is open. Title, author, and series filter as you type. The search field leaves the grid and shelf positions fixed. The native keyboard can temporarily cover lower rows while typing.
- **Sort, Cloud, More** are at the lower right. Sort starts at **Last read** and includes **Title A–Z**, **Title Z–A**, **Author A–Z**, **Series order**, and **Recently added**. Sort and Cloud choices are saved in Fern settings. Hiding cloud titles leaves local search available.
- A small circle inside the cover identifies a downloadable title. Tap it to start the download. The badge shows progress until the verified file is ready to open. The reader downloads one book at a time. Files are staged under a hidden temporary name and moved into Home after validation. Existing books and bookmarks are preserved, and new EPUBs record their matching Storyteller UUID.

### 🔧 Maintenance and verification

[Home controller](../patches/storyteller-home/StorytellerHome.lua) and [transport](../patches/storyteller-home/StorytellerHomeTransport.lua) load through the [cover-grid patch](../patches/2-clean-library-grid.lua). The [controls patch](../patches/2-material-library-icons.lua) uses matching [Lucide Fine assets](../icons/lucide-fine/). Install the five modules as a single directory under `patches/storyteller-home` beside the two top-level patches. Cache files live under `.adds/koreader/cache/storyteller-home` and are scoped to the current login. They exclude credentials and server bookmarks. The transport verifies HTTPS against KOReader's CA bundle and verifies the server name before sending the bearer token. The main reader checks network interface state without doing DNS on the UI thread. On application exit or USB sharing, the patch stops its workers. Interrupted book downloads keep their resumable data. On Linux, workers also receive a termination signal if KOReader crashes.

The [catalog and controls test](../tests/storyteller-home.lua), [header test](../tests/material-library-icons.lua), and [transport test](../tests/storyteller-home-transport.lua) ran on the Mac. The existing grid suite passed all 84 configurations. The stock ARM ImageWidget test verified the progress badge is inside the artwork after scaling. A live authenticated Kobo check retrieved 372 catalog rows, a WebP cover and a temporary 122,207-byte EPUB through the reviewed transport. See the plan for the physical UI and download follow-up. [Storyteller catalog API](https://gitlab.com/storyteller-platform/storyteller/-/blob/web-v3.0.0-beta.66/applications/web/src/app/api/v2/books/route.ts)

All 11 visible downloaded EPUBs matched a catalog entry in the live deduplication check. The SSH transfer of 14 files, including the optional white wood panel, passed hash readback. Reopen Fern to load the update. For rollback, restore the two original Home patches from `private/storyteller-home-20261208-224051/` and remove the new files listed in its `deployed.sha256`. Keep the existing library, account settings and bookmarks.

### 🔧 Download and display follow-up

The Kobo log showed the original Home callback crashed while another download was running. A loop variable shadowed the translation function used for the busy message. The repaired callback cancels an active download when its own tile is tapped and removes that download's partial and resume checkpoint. Home allows up to two concurrent downloads. Each tile keeps its own progress, partial file and resume checkpoint. A third tap reports the limit. The two workers share available space, and tapping a running tile cancels only that transfer.

Interrupted transfers retain a hidden partial when Storyteller provides a strong ETag, file length, and SHA-256. A retry verifies the returned byte range and those validators before appending data. A changed server file restarts the download. Fern verifies the full checksum and opens the EPUB archive before publishing it to the library. The previous unsupported-file message did not record a cause. The Kobo downloaded a complete aligned edition of about 450 MB and verified its checksum and EPUB container with the revised transport. The temporary test file was removed. A real interrupted-transfer test resumed a smaller book from 524,288 bytes, produced a verified EPUB of about 15 MB, and removed the temporary test file.

The library requests a full display refresh when Home appears or the visible cover grid rebuilds. The badge-only updates during an ongoing transfer refresh their small region. Rotation Lock uses KOReader's native accelerometer setting. **Grid layout → Portrait / Landscape → Cover crop tolerance** starts at 12% and accepts 0–30%. At 0%, covers fit without cropping.

Lucas confirmed that the smaller book from the interrupted-transfer test downloaded and opened from Home. The titles and exact sizes of both test downloads are in the maintainer's private notes, `private/agent/private-details.md`. The only setting corrected in its active sidecar was its saved rotation, from landscape to portrait. New Home downloads use the screen rotation on first open when the EPUB has no saved orientation. The concurrent-download and first-open orientation checks passed in LuaJIT. [Latest deployment and rollback](display.md#-home-and-page-controls-follow-up).

The six files in the preceding download repair matched on Kobo readback. To roll back this follow-up, restore the four original Lua files from `private/storyteller-home-recovery-20261208-225931/` and remove the two lock SVGs listed in its deployment manifest. Existing books, credentials, bookmarks, and completed downloads stay on the device.

### ⏳ Download badge

While a download starts, the Home badge shows the same Lucide hourglass as the book-opening notice. Once progress arrives, the percentage sits inside a thicker green ring. Two Lua files matched SSH readback on v2026.07.1. The badge drawing check passed for starting, percentage, and unknown-size downloads. Check the color on the Kobo after reopening Fern. To roll back, close Fern and restore both files from `private/kobo-download-badge-20261208-232304/previous.tar` under `.adds/koreader/`.

## 🖼 Storyteller covers after download

One downloaded book (maintainer's private notes, `private/agent/private-details.md`) had its Storyteller WebP cached on the Kobo and a separate cover embedded in the downloaded EPUB. The Home grid selected the EPUB artwork as soon as the book became a local file. Linked EPUBs and recorded downloads now keep the cached Storyteller artwork on Home. If it is missing or unreadable, Home uses the native book cover until the cached artwork is available. The original file, local open and hold actions, download badges, and deduplication are preserved.

LuaJIT checks covered the cloud-to-local transition, missing and corrupt cover fallbacks, and suppression of download badges on local books. The grid regression checks also passed. All three runtime files matched after SSH transfer on KOReader v2026.07.1. Reopen Fern and verify that book's cover. For rollback, restore the three patches from `private/storyteller-cover-a2rog0/previous.tar` inside `.adds/koreader`.

## 🖼 Home badge and cover lookup

The reviewed, host-tested commit `353df92` preserves transparency in the circular download badge and reduces cover file checks from 22 to 11 on an 11-cover page. Physical rendering and latency still need verification. An empty cached WebP can produce a checkerboard in the stock renderer.

On December 9, USB mounted this Libra Colour 390 at `/Volumes/eReader`. It reported firmware `6.0.279225` and KOReader `v2026.07.1`. Both installed files matched parent commit `c8e6200`. The USB copy replaced `StorytellerHome.lua` and `StorytellerHomeTile.lua` from `353df92` under `.adds/koreader/patches/storyteller-home/`. The files both matched Git after the write. To roll back, restore the two verified originals from `private/home-usb-2026-12-09/` to that directory.

## 🔎 Keep Kobo failure on December 9

At 08:19:38 the Fern crash log recorded a temporary DNS resolution failure, no HTTP response and a failed server bookmark check. Wi-Fi had reported enable success at 08:18:52. An earlier bookmark check at 07:21:25 failed with `No route to host`. The installed **Keep Kobo** callback rechecks the server synchronously and returns before writing on a failed read. The recent error matches that path. The log does not identify the tap or its duration.

The same capture recorded a separate crash around 08:00. A scheduled rerender callback in `readerrolling.lua:1758` indexed a nil document and Fern restarted. At 08:18:20 the kernel refused suspend, and at 08:18:41 Fern reported that audio disconnect was unavailable. The log does not establish the headset link state or why Bluetooth failed in native Kobo Home.

## 📶 Book-sync LAN gate

Prepared for KOReader v2026.07.1 kobov5 and Storyteller Sync revision `ef852ec05e04b62569a83805ba7f54a7a9246d90`. The [canonical patch](../patches/storyteller-book-sync.patch) reconstructs the installed bookmark workflow with two calls changed to the stock Kobo connection check. Storyteller API requests still determine server reachability. **Keep Kobo**, **Use Storyteller**, **Decide later**, close-time writes, conflict protection, and the saved settings retain their existing behavior.

Host validation reconstructed the old and new files from the pinned archive and matched the reviewed outputs byte for byte. The LuaJIT simulation passed. The authenticated loopback fixture used the real Storyteller API module with the public-DNS gate unavailable and verified each conflict choice, retry and reconnect, the exact close-time write, and preservation of the server bookmark after a conflicting update.

On December 9, the Mac's system resolver returned a public IPv4 address for the configured Storyteller hostname. The route used the home gateway over `en0`. Both addresses are recorded in the maintainer's private notes (`private/agent/private-details.md`). An unauthenticated HTTPS HEAD returned 307 from that address. This confirms reachability from the Mac with WAN available. Whether the gateway routes that address locally and whether the Kobo can resolve and reach it without WAN remain unverified.

### ↩️ Transfer and rollback

This LAN-gate version is staged separately. The December 9 combined transfer used the previously installed `1e7c211` gate. Verify the firmware and KOReader version on the device. Close Fern before transfer. Back up this exact device file to private storage with its path, SHA-256 and mode. Confirm the before hash before copying. Verify the after hash and original mode on readback.

| Device target | Before SHA-256 | After SHA-256 |
|---|---|---|
| `.adds/koreader/plugins/storytellersync.koplugin/StorytellerBookSync.lua` | `dd53237ce3bbc833174e45bf10ee914d75046b28044ba030c030f0624b398e01` | `8d9ac3c1f09b66709e67a630c105e68acadb8f368041a99da57c1ad3356b3eef` |

If rollback is needed, close Fern, restore the backed-up file and mode, and verify readback before reopening. The pinned archive and the patch at `1e7c211` also reconstruct the expected original. Only the one Lua file is part of this transfer.

### 🧪 Hardware check pending

On the Kobo's home Wi-Fi, verify resolution and HTTPS to the saved HTTPS hostname from the Kobo itself. Use an unauthenticated read-only request first and keep its TLS hostname validation. Then verify one authenticated read-only bookmark lookup for the correct linked edition. Avoid opening and closing a linked book for this probe because the installed workflow can write during those actions. Keep the production bookmarks untouched. To demonstrate independence from WAN, obtain a separately approved client-only test that blocks WAN from the Kobo, preserves LAN and resolver access, and repeats the same lookup. Use a disposable bookmark with separate approval if checking the interactive choices or close-time writes on hardware.

## 📖 Keep Kobo responsiveness

✅ Installed in the [December 9 combined transfer](usb.md#-december-9-combined-transfer). The [v2 patch](../patches/storyteller-keep-kobo-responsive-v2.patch) changes five files. Reconstruct the installed bookmark workflow from the archived Storyteller Sync revision `ef852ec05e04b62569a83805ba7f54a7a9246d90` using `patches/storyteller-book-sync.patch` from `1e7c211`, then apply v2 with `patch -F0 -p1` inside the plugin directory. The archive SHA-256 is `18cf4767e32aeffb30845274c8b61858d3d28c0039d0c4d252abe1ace6e643d2`. The v2 patch SHA-256 is `21f58c9eecf010dd480c6e8b13e050ef2d29f79dc6f01b04b412d5986892951d`.

**Keep Kobo** closes the choice and checks the remote position in a worker. It asks again if the remote bookmark changed and uses the checked timestamp for the conditional write. Closing the book, logging out, changing accounts or server URLs, and relinking cancel pending work. A write already sent can still commit. The installed on-open and ordinary on-close gate, **Use Storyteller** and **Decide later** retain their prior behavior. A temporary-file allocation failure leaves the local page intact and shows a dismissible notice.

The fresh macOS review reconstructed both `1e7c211` and `03f62b8` from the pinned archive and verified the exact preimages and outputs. The 21-case host suite passed on each base, including simulated slow and hung DNS with UI ticks. The loopback listener counted one POST on success and none after pre-send close, logout, relink, URL change, or a temporary-file allocation error. The cancelled worker PIDs were gone. Hardware responsiveness and Linux process cleanup are pending.

For the device check, use a disposable linked bookmark. Try Keep Kobo online, with a changed server bookmark, and with Wi-Fi off. Confirm the local page remains usable, the online save occurs once, and reopening shows the expected position. To roll back the five files alone, use the `keep-kobo` component of the [combined backup](usb.md#-december-9-combined-transfer).

## Home catalog popup after a successful refresh

A refresh started or joined from the open Storyteller Sync popup displays success for 700 ms, then closes. Failure keeps the popup open for Retry. A catalog refresh from another source cannot dismiss a later popup. The timer is canceled on close and rechecks the originating request before it dismisses the view. The change affects the catalog popup only. ARM fixtures and an independent LuaJIT check covered success, failure, offline transitions, manual close and stale callbacks. The December 9 USB readback verified both runtime files, permissions and existing AppleDouble metadata. Physical e-ink timing remains pending.

For transfer, back up the installed `patches/kobo-bottom-panel.lua` and `patches/storyteller-home/StorytellerHome.lua` and their metadata, then verify readback against this revision. Rollback restores that pair from the pre-transfer backup.
