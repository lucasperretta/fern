# 🧩 Audiobook plugin maintenance

Fern carries a local derivative of [Audiobook Read-Along](https://github.com/stradichenko/audiobook.koplugin) in `forks/audiobook.koplugin`, a separate Git checkout inside this project. Its remote `upstream` points to the original author, and its history starts at upstream tag `v0.6.20` (commit `d18dc5a9b974e5b0c877577f8a4ffb10ae2b6711`). The public repository ships the fork's files under `forks/audiobook.koplugin`, and the release packaging lists the runtime files that differ from v0.6.20.

Install receipts, deployed commit pins, rollback directories and the per-batch history are kept in the maintainer's private records.

## 📍 Recovery

The fork's working tree in this project, or its copy in the public repository, is the source for a rebuild. The maintainer's private records also hold a Git bundle of the local branch, a snapshot as of its last regeneration: check its tip against the fork's current branch before relying on it. If the checkout is missing, copy the files from the public repository, or clone upstream at `v0.6.20` and fetch the branch from the bundle:

```sh
git clone --origin upstream --branch v0.6.20 https://github.com/stradichenko/audiobook.koplugin.git forks/audiobook.koplugin
git -C forks/audiobook.koplugin fetch <bundle> refs/heads/<branch>:refs/heads/<branch>
git -C forks/audiobook.koplugin switch <branch>
```

The bundle path and branch name are in the maintainer's private records. If the local branch exists, inspect it before creating or moving any refs.

The device runtime also needs the binaries and resources from the release ZIP; copying the source tree alone does not install them. Fern's own entry and return scripts, battery and rendering-indicator user patches and the version-pinned [CREngine sidecar](sentence-pagination.md) live in the parent project. Stock reader settings handle the sleep cover and footer, and Storyteller Sync is upstream code with local patches. See [recovery](recovery-upgrade.md) and [display](display.md).

## 🔄 Updating and testing

These steps add to [Updating upstream code](agents/upstream-update.md): keep its rules and record what its [What to record](agents/upstream-update.md#-what-to-record) lists.

1. Read your local state file (`STATE.md`) for the open device checks, and the maintainer's private records for earlier hardware results. In the plugin checkout, verify the branch, clean working tree, upstream remote, and tag. Review `git log --oneline v0.6.20..HEAD` and `git diff v0.6.20...HEAD`.
2. Fetch upstream tags and branches. Begin the update on a separate local branch at the known working tip and retain that tip for rollback. Compare each local change with the selected release, rebase or cherry-pick only changes still needed, and inspect every resolution, clean or conflicting, against the recorded behavioral purpose.
3. Build the matching upstream release or start from its verified release ZIP. Overlay the reviewed runtime delta, preserving required launchers, resources and executable bits. Do not copy Git metadata, tests, private settings or credentials onto the Kobo.
4. Run `tests/run-host.sh --fork` from the parent project; it runs the plugin's `tests/kobo-*.lua` against the fork and against the Kobo's installed `btmanager.lua`, plus the parent's `tests/pulse-clock.lua`. Then get a fresh review of the integrated result.
5. Install with the `fern-device` skill, with the owner's consent, and give the human [the audio device checks](agents/upstream-update.md#-device-checks-for-audio-changes).
6. Record in this document what [What to record](agents/upstream-update.md#-what-to-record) lists, and the deployed revision in the maintainer's private records. Tell the human in plain words what is installed and what still needs a physical test. Keep ordinary device settings in the parent project, outside the plugin branch.

Publishing follows [Releases and publishing](agents/releases.md).

Maintainer only: after changing the branch, regenerate the private bundle in a new file with `git bundle create <new-bundle> <branch> ^v0.6.20` (adjust the base on upgrade), verify it and restore it in a clean checkout before replacing the previous copy.

## 🎛 Reader controls

The plugin's reader entry is **Audiobook (Read Aloud)**, and Bluetooth is its own entry. In the Fern reader panel they appear as **Audio** (Speed, Sleep timer, Chapters, Headphones, Narration settings, Surrounding text, Page buttons control audio, Button press, Button hold) and **Audio → Headphones**; on Home they are under **Settings → Audio**. The [menu order files](../settings/) keep Bluetooth, Audiobook (Read Aloud) and Storyteller sync first in the native Tools menu. General settings below means **Audio → Narration settings → General settings**.

| Feature | Behavior and control |
|---|---|
| Narration highlight | **Audio → Surrounding text** sets how visible the text around the narrated sentence stays. Outside the current page, other pages stay clear; focus returns when the current cue enters the page or the reader returns to it, including while paused. The active fragment's visible boxes distinguish identical text on different pages. Highlights use the original narrated element boundaries, including nested emphasis and closing punctuation, with a fallback for documents without usable fragment boundaries. |
| Double-tap | **Double tap a word to play its narration** (General settings) plays that sentence in aligned books; reopen the book after changing it. Ambiguous text leaves playback in place. The latest tapped sentence wins during an initial background load. |
| Bottom player | The title opens Chapters. Use the progress pill to seek. The down chevron returns to the minified player or to No player. The listening lock screen always shows the bottom player. |
| Minified player | Tap the up-chevron button or hold Play/Pause to open the bottom player. **Corner player opacity** sets the opacity of all three parts (10–100%, default 40%). **Corner player: Back** and **Corner player: Skip** each choose 15 or 30 seconds. See the [minified player and volume indicator](menu-redesign/corner-player.md). |
| Player opens as | Choose **Bottom player**, **Minified player**, **No player** or **Last used**. **Keep player space** reserves the minified player’s strip before playback unless **No player** is selected. |
| Page buttons | Page button presses, repeats and releases go to the covered window under the minified player, respecting dialogs and native key mappings. With narration active, the page buttons control audio first ([Page buttons while listening](menu-redesign/audio-dialogs.md)). |
| Pause and teardown | The native PulseAudio path owns its child process group and releases it on close, so a paused Exit leaves no stopped processes. Suspend releases a paused PulseAudio process and keeps the narration position. Rotation keeps the audio playing and moves the highlight to the new layout. A delayed Chapters request is canceled when the player closes. Playback keeps one highlight tick and one position poll. The bottom player shows the active Sleep timer. |
| Startup | Explicit Play and double-tap show a Lucide hourglass before the EPUB or track starts. Without a usable PulseAudio Bluetooth output, the plugin enables Bluetooth if needed and opens **Choose headphones**; choosing headphones there starts the exact queued sentence once the route is ready. Stopping, closing, suspending or a newer request cancels the queued start. The loading bar shows progress. Drag the progress pill on the bottom player to seek. |
| Bluetooth | See [Audio and Bluetooth](audio-bluetooth.md). |

## 🎧 Automatic Bluetooth on entry and wake

**Automatically enable Bluetooth for read-along** in the Bluetooth menu is a global setting (`audiobook_settings.bt_auto_enable_readalong`). Until it is set, it defaults to on once headphones have been saved, and off before. On reader entry or wake the plugin asks the native controller to power up and tries the saved headphones. An unpaired reader can power up without selecting or pairing a device. A manual disconnect or power-off preserves the choice of headset and suppresses automatic requests for that reader session. To disable automatic power on future launches, switch off the option itself. On wake, previously playing audio waits for a real headphone output; manually paused audio stays paused. The feature schedules checks for one connection attempt and installs no boot service. Sleep powers the radio off whatever this setting, and wake powers it back on; with the setting off, wake doesn't reconnect the headphones, so a read-along session ends. After a headset Disconnect it comes back on without connecting; Bluetooth turned off by hand stays off. See [Wi-Fi radio](wifi-radio.md#-bluetooth-off-before-sleep-and-at-exit). Exit hands Bluetooth to Kobo Home switched off. Optional TTS uses its own engine and was not tested with this preference. Tests: `tests/kobo-auto-bluetooth.lua`; `tests/kobo-sleep-bluetooth.lua` covers sleep and wake; `tests/kobo-monza-radio.lua` covers the radio and menu checks.

**Sleep turns the radio off.** After a real (kernel) sleep with headphones linked, the link is dead on wake while BlueZ still reports the headset connected and PulseAudio still lists its stereo sink. The wake reconnect and Play then accepted that route and sent audio nowhere, and only a restart cleared it. So Suspend releases the audio first, closes the headset's button node, then turns the radio off; the wake powers it on and reconnects the saved headset with one ordinary Connect, as at startup. The radio stays on while charging (the MediaTek Kobo skips the kernel sleep then, and the link survives) and after Bluetooth was turned off by hand. With automatic reconnect off, sleep still turns the radio off; the wake turns it back on without reconnecting the headphones. An unplug while asleep sends stock back to sleep without a new Suspend event, and that sleep is a kernel sleep, so the plugin's `NotCharging` handler turns the radio off first. Only the saved headphones reconnect on wake; any other Bluetooth device, such as a page-turn remote, has to reconnect from its side. Each wake logs `Audiobook: wake Bluetooth route ok` or `failed`; with no saved headset and nothing to resume, it skips the check and logs `not checked: no saved headset`. Every wake with headphones now waits for that reconnect before audio.

**Wake without the headphones.** If a read-along session (playing or paused) was open at sleep and the wake reconnect gives up, read-along turns off: the position is saved, the player closes and a short notice says so. This happens about 16 to 20 seconds after the wake, not at once, because the radio is off at wake and the reconnect has to be tried first. Only audiobook read-along ends; text-to-speech read-along (a book without narration audio) stays on. A Play, a stop, a book change or a newer sleep in that window leaves the session alone. With the option off there is no wake reconnect, so a read-along session ends. The sleep timer's **Put device to sleep** takes the same sleep path as the power button, so it gets this too. Tests: `tests/kobo-sleep-bluetooth.lua`.

## 🔊 Device volume

On Kobo the player's volume is the PulseAudio volume of the output device, set and read through `pactl` (`devicevolume.lua`, used by `mediaengine.lua`). Each `pactl` call runs behind the one-second alarm wrapper of the PulseAudio sink query; `pactl subscribe` follows headset and other outside changes, and is closed with the player and killed at startup if a crash left it running. If the device volume fails, the plugin sets the stream volume, then falls back to the ffmpeg gain. Headphones gone during a change, or no stream during a restart, are not a failure: the level is kept and applied at the next start or Play. A press before the device level is read moves it from the level read, not from the saved level. While narration is paused, the watcher does not wake the reader. Tests: `tests/kobo-device-volume.lua` (a fake `pactl`), `tests/kobo-volume-sync.lua` and `tests/kobo-volume-indicator.lua`.

## ⏩ Playback speed

Built into the fork from the [approved design](menu-redesign/speed.html), described in the [audio dialogs spec](menu-redesign/audio-dialogs.md). `speedprefs.lua` stores Quick speeds and the minified player’s Speed button preference. `speeddial.lua` draws the Playback speed sheet. `audiobookplayer.lua` handles the Speed button and groups quick taps before applying the change through `MediaSync:setSpeed` and `MediaEngine:setSpeed`. Standard playback restarts decoding at the audible position.

Three host tests check read-along sync through speed changes. Each takes the plugin directory and an empty temporary directory; `tests/run-host.sh --fork` runs them with the other speed tests (`kobo-speed-button`, `kobo-speed-dial`, `kobo-speed-prefs`). They drive the real engine and sync loop on a virtual clock with a simulated audio output (`tests/support/speed-world.lua`). Every 10 ms they compare what the listener hears with the engine clock, the highlighted sentence and the page. They also log each stretch of audio, so a replayed or skipped passage fails the case.

| Test | Covers |
|---|---|
| `tests/kobo-speed-sync.lua` | The PulseAudio clock of the reference Kobo: a change while playing mid-sentence, while paused then Play, at a sentence boundary, at and just before a chapter boundary, just before the next audio part, several quick changes, and a change followed at once by pause, exit or a book change. |
| `tests/kobo-speed-request.lua` | The bar's delayed apply (`requestSpeed`, `flushSpeed`): quick taps make one restart, tapping back to the playing speed makes none, and a waiting speed survives pause from the bar or the headphones, Play, ✕, closing the book, a book change and the next audio part. |
| `tests/kobo-speed-elapsed.lua` | The BlueALSA fallback, whose clock is estimated from elapsed time and speed. |

Physical check: with the AirPods Max, tap the Speed button several times while a sentence plays, then hold it and choose a value in Playback speed. Each change should be heard within about a second (about 2 s with Change speed without a pause), with the highlight on the sentence being read and no repeated or missing words. Repeat while paused, then press Play. Change the speed just before a chapter ends and confirm the next chapter's page follows at the new speed.

### ⏩ Change speed without a pause

**General settings › Change speed without a pause** (`live_speed_player`) changes speed within a running stream on the Kobo PulseAudio path. The setting defaults to off and takes effect when playback starts.

- One ffmpeg per stream reads commands from a FIFO on its stdin (`/tmp/koreader-ffctl-<n>`, log `/tmp/koreader-ffmpeg-<n>`). A change while playing writes `Catempo -1 tempo <speed>`: the single `atempo` filter switches where ffmpeg's decoder is when it takes the command. An `ashowinfo` probe just before `atempo` logs each frame's media time, so the first frame logged after the command's reply is where the new speed starts; the highlight clock switches there and keeps the old speed until ffmpeg reports it. Changes sent as timed commands a fixed 1.5 s ahead (the first version) sometimes landed seconds late on the Kobo with a Bluetooth speaker, and the text then ran ahead of the voice until the next stream (hearing test, 2026-12-12). A change is heard about a second after ffmpeg takes it; with the bar's 0.7 s wait for more taps, about 2 s after the last tap.
- The clock is piecewise: each change adds a segment computed from the one before (`clockAt` in `mediaengine.lua`). The clock file is appended to and emptied past 64 KiB.
- Paused changes, seeks, part changes and sleep use standard playback. Any failure (no FIFO, a failed write, ffmpeg reading or taking no command within 1 s, or not reporting where a change landed: no probe frame within 2 s of its reply, or no landing within 10 s of playing) restarts at the heard position. ffmpeg reading or refusing no command turns live speed off until the book closes; a missing FIFO or a failed write affects only that stream. ffmpeg's own messages from the log reach the KOReader log when the stream ends.
- Without the device volume, the fallback gain also changes live (`cvolume`), with no wait for more presses. It is heard after the audio ffmpeg has already decoded, about 1 to 1.4 s. While a session is recorded, the gain restarts the stream instead.
- The hidden setting `live_speed_lead_ms` (default 1500) is the decoder lead assumed when deciding whether a change would land after the part's end; that change waits for the next part, which starts at the new speed.

Both players record the worker's process group in `/tmp/koreader-pulse-worker.pid`; the next start kills a group a crash left behind and removes the FIFOs and logs. Tests: `tests/kobo-live-speed.lua`, `tests/kobo-live-speed-ffmpeg.lua` (the real command with the host's ffmpeg; passes without checking when there is none), and the speed tests above, which run every case with both players. `FERN_LIVE_SPEED=1` runs any test built on the speed world with the live player; restart-player timing cases then fail by design (`kobo-speed-request` D1, D10; `kobo-volume-sync` 1).
