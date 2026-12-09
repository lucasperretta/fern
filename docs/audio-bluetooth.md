# 🎧 Audio and Bluetooth

The pre-reset setup used Audiobook Read-Along v0.6.20 with a local patch. Lucas confirmed audible Bluetooth playback with the original *Tides of Verdance* narration. The clock patch passed simulated pause, resume, speed and paused-seek checks. Tight timing across repeated AirPods Max resumes still needs a device result. See the [installed versions](../KOBO-CUSTOMIZATIONS.md) and reader acceptance criteria (the local project plan, `STATE.md`).

## ⏸ Post-reset playback and pause

Lucas confirmed original narration on AirPods Max and matching sentence highlights in *Tides of Verdance*. He heard a short continuation after Pause. The plugin stops the player and decoder processes, while PulseAudio and the headset can still have buffered audio. The firmware’s paplay points to pacat, whose binary supports --latency-msec. The [installed pause trial](../patches/audiobook-pulse-latency-trial.patch) requests 100 ms on the native PulseAudio branch. Apply it inside the audiobook plugin after the saved v0.6.20 Bluetooth/clock patch. The existing clock regression test passes with that change. Remove only the latency argument, or reverse this second diff, to restore the prior buffer behavior if playback stutters. Lucas reported an instant audible pause after the change. He later reported an intermittent first-launch connection problem: Bluetooth was enabled in Home and sometimes already connected, but restarting Fern was needed. The reader log confirmed two first-session failures after the launcher stopped bluetoothd: the adapter did not come up in 12 seconds and BlueZ reported no default controller. A later reader launch brought the adapter up, then connected the saved headset. This points to controller startup before audio output selection.

## 🎧 Enabling Bluetooth inside the reader

Kobo Home provides **More → Settings → Bluetooth Connection → Turn On Bluetooth**. Firmware 6 allows Wi-Fi and Bluetooth to be switched off separately. No documented Kobo setting guarantees that the radio stays on across launching KOReader, sleep/wake and restart. The stock v2026.07.1 launch script explicitly stops `bluetoothd` on entry when it is running. [Kobo Bluetooth guide](https://help.kobo.com/hc/en-us/articles/4406284800023-Troubleshoot-Bluetooth-pairing-on-your-Kobo-eReader) · [Firmware 6 changes](https://help.kobo.com/hc/en-us/articles/44033559633175-Learn-more-about-the-Kobo-eReader-beta-software-6-0) · [KOReader launcher](https://github.com/koreader/koreader/blob/v2026.07.1/platform/kobo/koreader.sh)

The archived Audiobook Read-Along v0.6.20 provides **Tools → Audiobook Read-Along → Bluetooth settings → Bluetooth (off) → Turn Bluetooth on**. On its Kobo/BlueZ path it also tries to reconnect a previously saved headset at plugin startup. The reader-only baseline preceded the [approved plugin installation](library-sync.md#-post-reset-read-along-installation). For the first post-reset playback, test manual power-on from a cold start, automatic reconnect with saved AirPods Max, and a separate sleep/wake and reboot. Record which actually work. Compare sleep with the stock baseline before considering a persistent radio service or a second Bluetooth plugin. [Audiobook Read-Along release](https://github.com/stradichenko/audiobook.koplugin/releases/tag/v0.6.20)

## 🧩 Playback changes

| File | Local change and evidence |
|---|---|
| `btmanager.lua` | Detects the native PulseAudio service and bypasses the bundled BlueALSA helper on that path. Starts the Bluetooth daemon outside onboard storage with detached file descriptors. A device diagnostic found the PulseAudio service, socket and command-line clients. Local build: `private/Bluetooth repair/pulse-bt.lua` (kept outside Git) |
| `mediaengine.lua` | Selects a Bluetooth output through PulseAudio and prefers the saved headset. Decodes with FFmpeg and plays through `paplay`. Calls FFmpeg directly because the firmware lacked `nice`. Reports failed outputs or decoders before advancing through a silent chapter. Reads the PulseAudio stream clock for highlighting after play, pause and seek. Local build: `private/Bluetooth repair/pulse-media-clock.lua` (kept outside Git) |

The plugin still offers the original overlay-offset control. Zero was the verified starting point for the simulated playback-clock test. The previous audible build (`private/Bluetooth repair backup/mediaengine-before-clock.lua`, kept outside Git) predates the stream clock. See [reading display](display.md) for the other three patched files and [recovery](recovery-upgrade.md) for the complete patch and rollback.

## 🧪 Bluetooth repair on 2026-12-08

The bundled Bluetooth helper initially failed to load GLib functions. Two plugin-local compatibility experiments cleared those errors, but the helper still failed to register on the system bus. A one-time diagnostic confirmed native PulseAudio and plugin code running as UID 0. The experimental library and diagnostic hook were removed. The upstream helper logged installation of a D-Bus policy and an ALSA definition under `/etc`. Persistence across reboot remains unverified. Those files were part of the helper trial. The tracked patch changes files in the plugin directory.

Switching to PulseAudio and removing the unsupported decoder launcher prefix restored audible narration. The stream-clock change followed Lucas’s report of variable resume lag.

## 🔌 Native Bluetooth across reader entry

The [entry-script trial](../patches/koreader-v2026.07.1-monza-entry.patch) keeps the native Bluetooth daemon and radio state on firmware 6.0.279225/model 390. A connected Home headset can remain connected as Fern starts. The plugin’s saved-headset restore path still applies when needed. No additional Bluetooth plugin or PulseAudio retry was installed for this trial. Test first-entry AirPods audio and sleep/wake with the headset in normal use.

## 📻 First launch on the Libra Colour

Lucas still needed a second Fern launch with the daemon-preservation patch. In the failed first session, the Bluetooth daemon was already running, but the adapter stayed absent for 12 seconds and BlueZ reported no default controller. Kobo Home later showed a registered controller. The firmware's MediaTek radio uses `/dev/wmtBluetooth` (character 156:0). The stock Nickel functions write a single ASCII 1 for on and 0 for off. This explains why preserving the daemon can be insufficient. It does not establish the cause of every reconnect failure.

The [local plugin trial](plugin-maintenance.md#-reader-preferences-and-radio-trial) uses that interface on the matching Kobo. Hardware acceptance means audible original narration on the saved AirPods on the first reader launch, without reopening Fern. Pairing an entirely new headset and sleep with audio active are separate tests.


A later headless call exercised the installed plugin's real `powerOn()` backend while Home was running, with Bluetooth off. The system daemon was running and there was no registered controller. The function registered hci0 via the MediaTek driver and BlueZ confirmed it powered. No headset identifiers were printed. This verifies cold radio power on this unit; it does not by itself verify the reader launch event, headphone reconnection or narration.


The automatic power preference is now installed and enabled. See [automatic Bluetooth on entry and wake](plugin-maintenance.md#-automatic-bluetooth-on-entry-and-wake) for its control, scope and tests.


## 🎧 Bluetooth before reader launch

Lucas still sometimes has to leave Fern to enable Bluetooth in Home. The previous NickelMenu entry launched KOReader directly. The patched launcher preserves the firmware Bluetooth service on model 390 with firmware 6.0.279225, and the plugin attempts reconnection inside Fern.

The installed Qt6 NickelMenu fork-v1.5 includes `nickel_bluetooth:enable`. Its enable action checks Nickel's saved `BluetoothSettings/EnabledByUser` switch; a success reply alone cannot establish the hardware is powered. All five symbols needed by this action are exported by the matching firmware library. [NickelMenu implementation](https://github.com/nicoverbruggen/NickelMenu/blob/fork-v1.5/src/action_cc.cc#L1029-L1094)

The installed [NickelMenu entry](../nickelmenu/koreader) now runs native enable and chains to a one-shot [power check](../nickelmenu/bluetooth.py) at `.adds/kobo-launch/bluetooth.py`. On this model and firmware it checks for the controller, wakes the known MediaTek radio if necessary and verifies BlueZ Powered. It allows eight seconds, logs failure to the system logger, then opens Fern regardless. Headset reconnection remains the audiobook plugin’s job. This changes startup from the NickelMenu button. There is no service keeping the radio awake during sleep.

Seven host tests passed. The physical device files matched the reviewed sources. Lucas confirmed that narration played through his headphones on the first launch from Home with the Bluetooth switch off. Restore the previous `.adds/nm/koreader` from `private/home-launch-20261208-185054/` and remove the new helper to undo this change. Test updates with `python3 -B tests/launcher-bluetooth.py nickelmenu`.

## 🎧 Shared headphone reconnect

On firmware 6.0.279225, the December 8 Kobo log showed manual BlueZ connection requests hitting `br-connection-busy` during reconnect, followed by `UnknownObject` on later attempts. The old manual failure path powered off Bluetooth. Whether another host owned the AirPods during those failures is unknown.

On Libra Colour, plugin commit `dfd2a8b` shares same-headset requests across startup, resume, and manual reconnect. It sends one Connect request, allows up to 14 seconds for connection and the matching PulseAudio sink, and leaves Bluetooth enabled on failure. Manual Bluetooth off and reader lifecycle changes cancel pending work. It does not control the headphones' connection to another host. LuaJIT checks passed for delayed BlueZ objects, shared waiters, audio-route readiness, manual off, wake, and the mini-player, paused page and double-tap regressions. Lucas confirmed first-try AirPods playback in *Tides of Verdance* after a normal restart. Reconnecting while another host holds the headphones remains unverified.

USB readback matched `btmanager.lua`, `btui.lua`, and `main.lua`. To roll back, restore those three files from `private/hourglass-reconnect-20261208-203827/`, or retrieve their exact source from plugin commit `029bc8a`. The checked Git bundle (local, `private/bundles/audiobook-local.bundle`) restores the new branch from the pinned upstream base.

## Libra Colour stereo route check

Two explicit headset attempts reported an accepted A2DP request and a connected link. Both the short and detailed PulseAudio queries failed. KOReader invoked the external command `timeout`, which the pinned 6.0.279225 base firmware does not ship. In an isolated ARM run with the firmware binaries, the installed command returned 127. The replacement calls the existing firmware Python interpreter to set an alarm and execute pactl. A real PulseAudio server with a stereo test sink returned success, an unavailable service returned an error, and a stalled server was interrupted with its process reaped.

The reviewed [one-file patch](../patches/audiobook-v0.6.20-monza-pulse-query.patch) applies after the installed manual-route diagnostic. The installed btmanager.lua preimage is `67d0f4ad0c396b50a383ff55b491df0918b02eb4daa7714f363d356aa5360867` and the proposed file is `2f4ef9016bc569c84ea1bfc20f52810abb89fe7b3a28c3f7506be2bb268e2dd7`. Application and reversal reproduced those exact bytes. The USB installation is verified below. Physical playback remains pending. Preserve the live file, mode and AppleDouble state, verify readback, and leave USB mounted while further installations are pending. Restore the saved file and metadata for rollback. On the reader, double-tap a sentence, select the desired pair if prompted and confirm that exact sentence plays once.

### USB trial and exact rollback

With Fern closed, export USB storage from native Kobo Home and tap **Connect**. Run from the canonical project root. The transfer tool, a local untracked session record at `private/records/airpods-transfer.py`, checks the external USB mount, Kobo model and firmware, KOReader version, installed hash, mode and metadata. It patches a temporary copy, verifies the result, and saves both the original and the AppleDouble state in a new private backup before transfer. It leaves the reader mounted.

```sh
python3 -B private/records/airpods-transfer.py verify private/airpods-stereo-trial
python3 -B private/records/airpods-transfer.py install private/airpods-stereo-trial
```

For rollback, use the same private directory from that installation:

```sh
python3 -B private/records/airpods-transfer.py restore private/airpods-stereo-trial
```

A disposable rehearsal reconstructed the preimage offline from the canonical recovery bundles. Fetch `kobo/libra-colour` from `private/bundles/audiobook-local.bundle` first, then `kobo/daytime-narration-refresh` from `private/bundles/audiobook-daytime-refresh.bundle`. Extract `btmanager.lua` at `ff3d9fea5e030adbdb7678faa6b9d4ec444febde`, then apply `patches/audiobook-v0.6.20-manual-route-diagnostic.patch` before the stereo fix. Both metadata-present and metadata-absent cases passed install, verified readback, simulated metadata drift and rollback to the exact prior state. USB was unmounted during this rehearsal.

✅ Installed on December 9 using the transfer command above. An independent SHA-256 read of the mounted file matched the reviewed replacement. The installer verified mode `0700` and AppleDouble state. The original and both receipts are under `private/airpods-stereo-trial`. USB remained mounted. Audible playback on both pairs and physical query latency remain pending.
