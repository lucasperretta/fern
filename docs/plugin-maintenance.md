# 🧩 Audiobook plugin maintenance

Lucas maintains a local derivative of [Audiobook Read-Along](https://github.com/stradichenko/audiobook.koplugin) under `forks/audiobook.koplugin` in this project. The branch is `kobo/libra-colour`; its remote `upstream` points to the original author. The branch starts at upstream tag `v0.6.20`, commit `d18dc5a9b974e5b0c877577f8a4ffb10ae2b6711`. No GitHub fork has been published.

## 📍 Current build

The most recent verified install advances the local branch to `88cdd0d9dbfa0da3f6b73f256c9bae103aa5da9f`. See the [idle reading follow-up](#-idle-reading-follow-up). The previous collapsed controls build was `a34d5952775e9b0ba87498ca89c1db142add6451`. See [Collapsed Back and Skip controls](#-collapsed-back-and-skip-controls) for this update. The earlier Bluetooth reconnect changes are described in [Shared headphone reconnect](audio-bluetooth.md#-shared-headphone-reconnect). The previous Lucide Fine commit `029bc8a` changes the mini-player icon source and assets. The installed `miniicon.lua` SHA-256 is `139dbb8d29fad7645674c65c9fc832eb15ec516775458d7094d051a472190856`. All 11 glyphs loaded and painted in the pinned ARM emulator. The prior playback changes started at `c2b8606d4ebc401d99332f513a422381bfcd5fc3`. Commit `a0568fd` narrows collapsed Play/Pause updates to the changing glyph and suppresses hidden loading updates. Commit `c2b8606` also suppresses repaints for hidden return hints. The button keeps its configured opacity and hold-to-expand behavior. Host checks with the pinned UI manager and blitter preserved 40% opacity across tap, background changes and overlapping refreshes. Lucas still sees the symbol flash when it changes. He chose to keep separate Play and Pause icons and accepts the brief flash. The compact control requests one small grayscale update on a state change. A prior Git bundle restored that exact tip, and the previous player file is in `private/library-layout-20261208-190259/`.

The preceding reader-polish deployment was `aa9a50fc6573d1a766e8d40052a330e66ab6902d` on `kobo/libra-colour`. The nine-file transfer included five plugin sources, two menu orders, one grid user patch and one reader setting. The originals and before/after hashes are in `private/reader-polish-20261208-183852/`. To roll back, restore those specific files, remove the newly added grid patch, and revert only the parent-folder setting if other settings have since changed.

| Commit | Change |
|---|---|
| `8a0955e` | Route physical page-key presses, repeats and releases to the covered window under the minimized player. Respect intervening dialogs and native key mappings. |
| `34122d4` | Compact button defaults to 40% opacity, with a 30-unit button, 21-unit glyph and six scaled units of inset. **Tools → Audiobook (Read Aloud) → General settings → Corner player opacity** accepts 10–100%. The expanded player retains its existing appearance. |
| `467203c` | When browsing, keep other pages clear. Restore the focus when the current cue enters that page or when the reader returns to it, including while paused. Use the active fragment's visible boxes to distinguish identical text on different pages. |
| `aa9a50f` | Use the original narrated element boundaries, including nested emphasis and closing punctuation. Handle grouped cues and trim trailing whitespace. Preserve the fallback for documents without usable fragment boundaries. |

The Mac's native CREngine check used the original EPUB and the timing cache from the Kobo. All 13,656 entries matched the expected narrated text and highlight rectangle sets. The combined navigation test verified catch-up, rapid return and pause with repeated words on different pages. The stock key dispatcher and graphics blitter tests cover compact control routing and compositing. These checks do not measure physical keys, screen contrast or the visible update on a real reading page. For the grid and Exit controls see [Reading display](display.md#-cover-grid-and-exit-order).

## 🗂 Installed starting point

The Kobo before the new gesture and focus features matched local commit `8e8e999`. Its three commits correspond to the saved Bluetooth/clock/color changes, the lower-latency pause change, and the compact chapter-title fix. Top-level Lua source matched the pinned release ZIP before patching. The device runtime also requires the binaries and resources from the release ZIP. Copying the upstream source tree alone does not install those dependencies.

Fern has local entry/return scripts and removable user patches for battery detection, the EPUB rendering indicator and the version-pinned [CREngine sidecar](sentence-pagination.md). Stock reader settings handle the sleep cover and footer. Storyteller Sync is upstream code. See [recovery](recovery-upgrade.md) and [display](display.md) for these components.

## 📦 Deployed branch and recovery

The USB deployment on December 8 used `43844b8482176a7f20bf1dd1d4fb2a8e7418f945`. The Kobo now has the changed runtime files from `8e8e999..43844b8`; 20 files including settings and the separate entry launcher were verified on-device. The immediate pre-deployment backup is `private/readalong-features-20261208-171831/`.

| Commit | Change and control |
|---|---|
| `993b01e` | Dim surrounding text for aligned narration; under Audiobook Read-Along → General settings change **Dim text outside narrated sentence**. Installed value 55%; zero restores the previous highlight style. |
| `32dc37f` | Double-tap a word to play its sentence, scoped to aligned books. **Double tap a word to play its narration** is enabled; reopen the book after changing this setting. Ambiguous text leaves playback in place. |
| `1fe15fa` | Google Material Icons Round and collapsible player. Chevron collapses while following the narrator. Away from the current passage the same position offers refocus. Tap the small bottom-right control to play/pause, hold to restore. Its last state is remembered. Keeping the page margin stable avoids a repagination on collapse. Asset source and license are in `icons/material-round/` in the plugin. |
| `088b441` | Latest tapped sentence takes precedence during an initial background load. Corrects the dimming percentage label. |
| `43844b8` | Preserve the frozen sentence when pause coincides with an automatic page turn; reject stale repaint callbacks after browsing, seeking or closing. |

The local Git bundle, an untracked file at `private/bundles/audiobook-local.bundle`, contains the local commits and tests with their original IDs. It was fetched into a separate checkout of the pinned upstream tag and restored the deployed tip exactly. If the local branch exists, inspect it before creating or moving any refs. To recover it in a fresh checkout:

```sh
# From the Kobo project root; use this only when restoring a missing checkout.
git clone --origin upstream --branch v0.6.20 https://github.com/stradichenko/audiobook.koplugin.git forks/audiobook.koplugin
git -C forks/audiobook.koplugin fetch ../../private/bundles/audiobook-local.bundle refs/heads/kobo/libra-colour:refs/heads/kobo/libra-colour
git -C forks/audiobook.koplugin switch kobo/libra-colour
```

From the plugin checkout run each of `tests/kobo-aligned-focus.lua`, `tests/kobo-paused-page.lua`, `tests/kobo-double-tap.lua` and `tests/kobo-mini-player.lua` under LuaJIT with the plugin directory as its argument. The parent project’s `tests/pulse-clock.lua` uses a new temporary log path followed by `mediaengine.lua`. All passed in local tests. Hardware checks remain open until Lucas reports them. After changing the branch, update the recorded deployed SHA and regenerate the bundle in a new file with `git bundle create <new-bundle> refs/heads/kobo/libra-colour ^v0.6.20` (adjust base on upgrade). Verify it and restore it in a clean checkout before replacing the previous project copy.

To roll back this batch, restore only the affected plugin and launcher files using the private backup. Files first added in this revision are listed by `git diff --name-status 8e8e999 43844b8`; remove only its added runtime assets if reverting. Restore the two affected audiobook settings individually to preserve subsequent settings and reading progress.

## 🔄 Updating and testing

1. Read the plan and the hardware results. In the plugin checkout, verify the branch, clean working tree, upstream remote, and tag. Review `git log --oneline v0.6.20..HEAD` and `git diff v0.6.20...HEAD`. Publish only with explicit authorization.
2. Fetch upstream tags and branches. Begin the update on a separate local branch at the known working tip and retain that tip for rollback. Compare each local change with the selected release, rebase or cherry-pick only changes still needed, and inspect conflict resolutions against the recorded behavioral purpose.
3. Build the matching upstream release or start from its verified release ZIP. Overlay the reviewed runtime delta, preserving required launchers, resources and executable bits. Do not copy Git metadata, tests, private settings or credentials onto the Kobo. Back up replaced device files and compare transferred bytes.
4. Run applicable host checks with LuaJIT. Verify the hardware-only behaviors in the active plan. Report the exact deployed revision and any result that still needs physical testing. Keep ordinary device settings in the parent project, outside the plugin branch.

## 🧰 Reader preferences and radio trial

The SSH deployment installed branch tip `a0078cd176b3fe9c3a20ead9bdd0324d18ec7a4a`. All 15 files matched the transfer manifest. Its private rollback is `private/reader-prefs-20261208-1753/`. Lucas confirmed double-tap narration, paused sentence focus and the compact player on the preceding build `43844b8`.

| Commit | Purpose |
|---|---|
| `da188b5` | Change the corner icon from 36 to 34 scaled units and inset its control by two physical pixels. |
| `9e5c58a` | Register Bluetooth as a Tools entry in the reader and the file browser. Rename the narration entry **Audiobook (Read Aloud)**. The two [menu order files](../settings/) go in `.adds/koreader/settings/`. They place Bluetooth, Audiobook (Read Aloud) and Storyteller sync first and preserve the upstream order for other tools. |
| `a0078cd` | On Libra Colour with native PulseAudio and the MediaTek character device, request power from the firmware driver. Wait for the BlueZ adapter to confirm power. Turning Bluetooth off uses the same driver, preserves the shared system daemon and respects a canceled reconnect. |

The included Git bundle restored the prepared tip in an independent checkout of v0.6.20. All five plugin LuaJIT tests, the playback-clock test and the Tools sorter test passed on the Mac. Run `tests/kobo-monza-radio.lua` with the plugin directory as its first argument for the 27 radio and menu checks. Reconnection with AirPods on the first launch remains a hardware test.

## ⏸ Paused playback cleanup

Installed from branch commit `623ed02f0bc048a331b81c6994e35cfbd9f32814`. The Kobo's `mediaengine.lua` SHA-256 is `aa0a8827e318d1f460c0ff7d7a09e8ab05647ed9d7fa6331e2d1122fc877ec5d`. The previous copy is in `private/paused-audio-20261208/`. The local bundle includes this commit.

Before the fix, Pause stopped a process group. Closing the reader delivered SIGTERM to that stopped group and deferred SIGKILL to a timer. Exiting Fern cleared the timer. The native PulseAudio path now directly owns the child group and releases it during close. Its wait status distinguishes normal completion from a failed worker. The host test recreates the stopped pipeline and verifies its file locks disappear with the UI queue cleared. An unrelated process keeps running. Run `luajit "$PWD/tests/kobo-pulse-stop.lua" "$(mktemp -d)"` in the plugin checkout. Whether USB export now resumes after a real paused Exit remains a hardware test.


## 🎧 Automatic Bluetooth on entry and wake

Automatic Bluetooth was deployed at `3095a077d9b3757d30574bece3db5af22b723a7a`. The four runtime files and the settings change matched their device checksums. The recovery bundle has been restored to that tip in a separate pinned checkout. The private previous files and both manifests are at `private/auto-bluetooth-3095a077/`.

**Tools → Bluetooth → Automatically enable Bluetooth for read-along** is enabled globally (`audiobook_settings.bt_auto_enable_readalong=true`). On reader entry or wake the plugin asks the native controller to power up and tries the saved headphones. An unpaired reader can power up without selecting or pairing a device. A manual disconnect or power-off preserves the choice of headset and suppresses automatic requests for that reader session. To disable automatic power on future launches, switch off the option itself. On wake, previously playing audio waits for a real headphone output. Manually paused audio stays paused. The feature schedules checks for one connection attempt; it installs no boot service. Kobo Home and sleep retain their own power policies.

The new `tests/kobo-auto-bluetooth.lua` covers startup, explicit off, connection, failed/unavailable headphones, a late audio output, suspension and competing playback gestures using LuaJIT. The physical Kobo passed the native controller-off to controller-on test. Audible first-entry narration and wake behavior with Lucas's AirPods still require a real listening result. Optional TTS uses its own engine and was not tested with this preference.

## ▶ Reader startup and progress

On Libra Colour, explicit aligned Play and double-tap now show a Lucide hourglass before the EPUB or prepared track starts. The startup gate checks for a usable PulseAudio Bluetooth output. Without one, it attempts to enable Bluetooth if needed and opens the headphone picker. For a double-tap, selecting headphones in the picker now resumes the exact queued sentence as soon as a usable audio route is ready. Existing background loads show progress in the mini-player, or a steady hourglass in its corner mode. Blocking parses update progress at ten-percent steps. The full player has a centered, inset scrubber and sizes the cover to leave room for controls. The pause and resume path keeps its existing clock behavior.

Commits `8e5e839`, `82e34db` and `53bf457` are in the restored and verified local Git bundle. LuaJIT passed startup ordering, Bluetooth recovery, cancel and duplicate requests, plus Bluetooth wake, mini-player, paused page and double-tap checks. USB readback matched all four runtime files and the new hourglass asset. Lucas confirmed the hourglass, expanded scrubber and Bluetooth picker on the Kobo. The connecting notice lingered after the headphones connected. Roll back to `dfd2a8b` by restoring the four files from `private/audiobook-start-20261208-212319/` and removing the new hourglass from the plugin's own `icons/lucide-fine/` directory.

Follow-up commit `c035d12` closes the connecting notice before showing its result, and forces the e-ink repaint before the audio backend refresh. Verified close-before-result, failure, and cancellation behavior with LuaJIT. The recovery bundle includes this commit. Commit `711f6c1` keeps the selected sentence while the reader opens the headphone picker. Connecting from that picker starts the exact queued sentence once the chosen headset has a usable audio route. Stopping, closing the player or book, suspending, or making a newer request invalidates the queued start. LuaJIT verified the handoff and stale-request handling.

Before this batch, SSH confirmed the Kobo still ran `53bf457`. The log recorded two route timeouts before the AirPods Pro exposed a usable sink. Once the sink appeared it had two channels and equal left/right volume. Commit `4b37498` checks for stereo on Libra Colour and lets the picker verify an already-linked headset. If a manual request starts with an existing link and no stereo route, it asks for the A2DP media profile once. It does not send a second profile request while its own ordinary connect is pending. The Kobo sees one stereo headset, so one silent earbud should be compared with the same pair on a phone before attributing it to KOReader.

The three audiobook runtime files matched on SSH readback along with five display files. The verified recovery bundle restores the installed branch. The pre-transfer files are in `private/shelf-audio-polish-20261208-215238/`. To undo the entire batch, restore the saved files and remove the new `assets/home-backgrounds/shelf-mono-grain.jpg` and `shelf-wood-grain.jpg`. Live first-tap playback and stereo confirmation remain pending.

Lucas confirmed playback on the Kobo worked after releasing the AirPods from the other host. The Mac showed a connected AirPods Max during investigation, but that alone does not identify which host held the headset during the failure. The follow-up at `e724af7` makes an explicit connect request ask for the known headset's stereo A2DP profile directly. Automatic reconnect continues to use the stock BlueZ Connect request and the existing retry limit. There is no cross-host disconnect or change to Mac settings. LuaJIT checks cover manual A2DP, a headphone with unknown profile support, and unchanged automatic reconnect. The recovery bundle includes the follow-up. Reconnected to the Kobo over SSH using its pinned host key and verified the new `btmanager.lua` by SSH readback. Its previous version is in `private/manual-airpods-20261208-220039/`. Lucas confirmed that manual AirPods connection worked on the Kobo after the update. He did not specify whether the AirPods were already connected to another host during that test.

## ⏱ Collapsed Back and Skip controls

Local plugin commit `a34d595` adds Back and Skip in one shared outline to the left of the existing Play/Pause button. All three use the current corner opacity. Play/Pause keeps its size, position, tap and hold behavior, and glyph-only updates. The expanded player's skip controls keep their existing 30-second interval. In **Tools → Audiobook (Read Aloud) → General settings**, **Corner player: Back** and **Corner player: Skip** independently select 15 seconds (default) or 30 seconds.

The new controls use the existing audiobook seek path, which clamps aligned playback jumps to the current chapter. The inherited behavior when a paused jump crosses audio files needs physical testing. Independent review, LuaJIT syntax and gesture checks, and an RGB32 compositing check passed. The updated bundle restored the exact local tip. Installed over SSH on KOReader v2026.07.1. All seven runtime files matched SHA-256 readback. Reopen Fern to load the updated plugin. Physical checks are pending. Roll back by restoring the three Lua files from `private/compact-seek-a34d595/` and removing the four `seek-*.svg` files listed in its `after.sha256`.

## 🎧 Bluetooth and playback lifecycle trial

✅ Prepared December 9 for Kobo Libra Colour model 390, firmware 6.0.279225 and KOReader v2026.07.1, the last verified device versions. Audiobook Read-Along remains based on upstream v0.6.20 at `d18dc5a9b974e5b0c877577f8a4ffb10ae2b6711`. The trial branches from the last verified install at `a34d5952775e9b0ba87498ca89c1db142add6451` and contains three reviewed changes.

| Local commit | Change |
|---|---|
| `966580ec58a2a1511ea56621ea9165b3655b9136` | Five runtime files from the reviewed audio-v6-hold candidate. Reader entry, wake and manual controls share a bounded reconnect. Explicit Off cancels queued work. Suspend releases the paused PulseAudio process and keeps its narration position for a later resume. |
| `46765abddb5720447221b28e92838227e6847e0d` | The player cancels a delayed Chapters request when it closes. |
| `69181a79c6b17418c5e173ba50c627a69898e9dc` | Playback keeps one highlight tick and one position poll by canceling callbacks by function identity. |

The updated Git bundle restored the exact trial tip in a separate v0.6.20 checkout. Its SHA-256 is `3891f4297accb361b841856922097c4a783fad45354d04c060e18938d4f450d7`. The [six-file runtime patch](../patches/audiobook-v0.6.20-bluetooth-lifecycle-trial.patch) applies with `patch -p1` inside the plugin directory at `a34d595`. Its SHA-256 is `b644a3ea5438c0b45371e9db8c08067d86c1ea4ae1c6360444c1148474a7f493`. Applying it reproduced all six runtime files byte for byte. Reversing it restored the exact baseline. The pre-reset archive retains its original patch and checksums.

✅ LuaJIT loaded all six files and passed the Bluetooth entry, interruption, explicit selection, Off, suspend and wake checks. It also passed the existing focus, page-following, controls, page-key, PulseAudio process and clock fixtures. The lifecycle fixtures used the pinned KOReader scheduler. After teardown, Chapters painted zero times versus once on the baseline. Rapid pause and resume left one position poll and one highlight tick versus two of each on the baseline. The retained fixtures also cover repeated Chapters, close before modal paint, failed clock reads and Stop.

✅ Installed over USB from native Kobo Home on December 9. The mounted device reported model 390, firmware 6.0.279225 and KOReader v2026.07.1. The Fern log recorded a normal exit. All six originals matched `a34d595`, and the replacements at `69181a7` matched SHA-256 readback and kept their USB-visible modes. All 13 Storyteller plugin files matched their pre-transfer hashes. macOS ejected the USB volume successfully. Physical acceptance remains pending.

✅ The [combined transfer](usb.md#-december-9-combined-transfer) reinstalled the same six `69181a7` files at Lucas's request. All six already matched before copying. The combined backup restores those exact bytes. The original rollback below restores the earlier `a34d595` build.

For rollback, close Fern, export USB storage from Kobo Home and restore `audiobookplayer.lua`, `btmanager.lua`, `btui.lua`, `main.lua`, `mediaengine.lua` and `mediasync.lua` under `.adds/koreader/plugins/audiobook.koplugin/` from `private/usb-audiobook-69181a7-20261209/`. That mode-0700 directory contains the six verified originals, the before and after SHA-256 manifests, and the original USB-visible modes. Match readback to `before.sha256` and eject before reopening KOReader.

### 🧪 Physical trial

1. Reopen Fern and start a Storyteller-aligned book with the AirPods Max. Confirm the original narrator and matching text through a page turn and chapter transition.
2. Repeat Pause and Play and check each resume starts at the same sentence. Open Chapters and immediately close the book. Check that no menu appears after closing and that Chapters opens normally when the player stays open.
3. With SSH disconnected, sleep and wake once during playback and once after a manual pause. Check active playback resumes when audio returns, while manually paused playback stays paused until Play.
4. Turn Bluetooth Off during a reconnect attempt. Check queued audio stays silent after another wake. Then use the reader to choose the AirPods and start narration explicitly.

## ⏱ Idle reading follow-up

✅ Installed three reviewed runtime files from `88cdd0d9dbfa0da3f6b73f256c9bae103aa5da9f` over the `69181a7` baseline in the [December 9 USB follow-up](usb.md#-december-9-idle-reading-follow-up). The sleep timer updates its remaining time while repainting the visible full player only when the timer glyph changes. Rearming invalidates stale callbacks. The native PulseAudio worker keeps its completion watcher and drops the redundant position poll. The existing pause and wake paths were exercised in the review.

The recovery bundle has SHA-256 `99b8d6dd4c7f787f48074b68bc31bdef1dc5495a0caf4ec26298e54bf80a26fa`. It restored the exact branch tip and tree into an independent checkout containing only the pinned `v0.6.20` upstream tag before the fetch. All three changed runtime files matched the USB payload. Physical acceptance is pending.

## ⏩ Playback speed

🔄 Built December 9 from the [approved design](menu-redesign/speed.html), described in the [audio dialogs spec](menu-redesign/audio-dialogs.md). Not committed or installed. `speedprefs.lua` keeps the quick speeds and the corner switch, `speeddial.lua` draws the dial, and `audiobookplayer.lua` adds the bar and corner buttons and the delayed apply. Every control applies a speed through the existing path, `MediaSync:setSpeed` then `MediaEngine:setSpeed`, which restarts the decode pipeline at the audible position.

Three host tests check read-along sync through speed changes. Each takes the plugin directory and an empty temporary directory; `tests/run-host.sh --fork` runs them. They drive the real engine and sync loop on a virtual clock with a simulated audio output (`tests/support/speed-world.lua`). Every 10 ms they compare what the listener hears with the engine clock, the highlighted sentence and the page. They also log each stretch of audio, so a replayed or skipped passage fails the case.

| Test | Covers |
|---|---|
| `tests/kobo-speed-sync.lua` | The PulseAudio clock of the reference Kobo: a change while playing mid-sentence, while paused then Play, at a sentence boundary, at and just before a chapter boundary, just before the next audio part, several quick changes, and a change followed at once by pause, exit or a book change. |
| `tests/kobo-speed-request.lua` | The bar's delayed apply (`requestSpeed`, `flushSpeed`): quick taps make one restart, tapping back to the playing speed makes none, and a waiting speed survives pause from the bar or the headphones, Play, ✕, closing the book, a book change and the next audio part. |
| `tests/kobo-speed-elapsed.lua` | The BlueALSA fallback, whose clock is estimated from elapsed time and speed. |

⚠️ On the current engine these tests fail. A speed change while playing does not restart the PulseAudio pipeline, and a change while paused is not used on Play, so the label changes but the narrator keeps the old speed. A pause during a restart lets the restart play while the player shows paused. The fallback clock also drifts after a speed change. With the engine restarting at the audible position, the PulseAudio and delayed-apply cases pass.

Physical check, once installed: with the AirPods Max, tap the speed button several times while a sentence plays, then hold it and pick a speed on the dial. Each change should be heard within about a second, with the highlight on the sentence being read and no repeated or missing words. Repeat while paused, then press Play. Change the speed just before a chapter ends and confirm the next chapter's page follows at the new speed.
