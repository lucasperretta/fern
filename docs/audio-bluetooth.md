# 🎧 Audio and Bluetooth

Fern plays Storyteller narration through the [Audiobook Read-Along fork](plugin-maintenance.md) over the Kobo's native PulseAudio and Bluetooth stack. Original narration with matching sentence highlights plays on AirPods on the first launch from Kobo Home. See the [installed versions](../KOBO-CUSTOMIZATIONS.md) and the reader acceptance criteria in the local project plan (`STATE.md`). Install receipts, rollback directories and incident notes are kept in the maintainer's private records.

## 🎧 Bluetooth controls

Kobo Home provides **More → Settings → Bluetooth Connection → Turn On Bluetooth**. Firmware 6 allows Wi-Fi and Bluetooth to be switched off separately. No documented Kobo setting keeps the radio on across launching KOReader, sleep/wake and restart, and the stock v2026.07.1 launch script stops `bluetoothd` on entry. [Kobo Bluetooth guide](https://help.kobo.com/hc/en-us/articles/4406284800023-Troubleshoot-Bluetooth-pairing-on-your-Kobo-eReader) · [Firmware 6 changes](https://help.kobo.com/hc/en-us/articles/44033559633175-Learn-more-about-the-Kobo-eReader-beta-software-6-0) · [KOReader launcher](https://github.com/koreader/koreader/blob/v2026.07.1/platform/kobo/koreader.sh)

Inside Fern, Bluetooth is its own plugin entry: in the reader panel use **Audio → Headphones**, and on Home **Settings → Audio**. Its first row turns the radio on or off (**Bluetooth (off)** / **Bluetooth (on)**). The plugin also reconnects the saved headset at startup and on wake; see [automatic Bluetooth on entry and wake](plugin-maintenance.md#-automatic-bluetooth-on-entry-and-wake). [Audiobook Read-Along release](https://github.com/stradichenko/audiobook.koplugin/releases/tag/v0.6.20)

## 🏷️ Device nicknames

The **Bluetooth popup** opened from the status bar lists each paired or connected device with a ⋯ button. Its menu holds **Disconnect** (when connected), **Rename…** and **Forget device…** (when paired), in that order. **Rename…** opens a text field prefilled with the name in use, with the device's own name as its hint. **Save** keeps the new name; an empty name, or the device's own name, goes back to the original. **Reset to original name** appears only while a nickname exists.

A nickname is Fern's alone. It is saved in Fern's settings (`settings.reader.lua`, key `bluetooth_nicknames`, by Bluetooth address) and never as a BlueZ alias or in the Kobo's own Bluetooth store, so Kobo Home and other devices keep the device's own name. When the last nickname is removed, the key goes too. Forgetting a device keeps its nickname, so pairing the same device again brings it back.

[`btnames.lua`](../forks/audiobook.koplugin/btnames.lua) is the one lookup for the name shown. The popup's rows, the Forget confirmation and the discovered list use it through `btui.lua`, as do the connect, ready, disconnect and reconnect messages, the plugin's Bluetooth menu and the **Choose a device** dialog. The status bar shows only state marks, so it names no device. The saved `bt_device_name` keeps the device's own name, because the media-button lookup (`btmediacontrol.lua`) matches it. Nothing in the pinned `btmanager.lua` reads or shows names. `tests/bluetooth-rename.lua` and the fork's `kobo-headphone-dialog.lua` cover it.

## 🧩 Playback path

| Fork file | Local change |
|---|---|
| [`btmanager.lua`](../forks/audiobook.koplugin/btmanager.lua) | Detects the native PulseAudio service and bypasses the bundled BlueALSA helper on that path. Starts the Bluetooth daemon outside onboard storage with detached file descriptors. On the Libra Colour, powers the MediaTek radio and shares reconnect requests (below). |
| [`mediaengine.lua`](../forks/audiobook.koplugin/mediaengine.lua) | Selects a Bluetooth output through PulseAudio and prefers the saved headset. Decodes with FFmpeg and plays through `paplay`, calling FFmpeg directly because the firmware lacks `nice`. Requests 100 ms of PulseAudio latency (`--latency-msec=100`) so Pause is heard at once. Reports failed outputs or decoders before advancing through a silent chapter. Reads the PulseAudio stream clock for highlighting after play, pause and seek. |

The bundled BlueALSA helper could not register on the system bus on this firmware, so the native PulseAudio path replaced it. The plugin still offers the original overlay-offset control; zero is the verified starting point. The [pause latency patch](../patches/audiobook-pulse-latency-trial.patch) records the latency change against v0.6.20; remove the latency argument if playback ever stutters. `tests/pulse-clock.lua` covers the stream clock. See [reading display](display.md) for the highlight changes and [recovery](recovery-upgrade.md) for the complete patch.

## 📻 Radio power on the Libra Colour

The firmware's MediaTek radio uses `/dev/wmtBluetooth` (character 156:0). The stock Nickel functions write a single ASCII `1` for on and `0` for off. Keeping the daemon alone is not enough: with the radio off, the adapter stays absent and BlueZ reports no default controller. On model 390 with native PulseAudio and that device, the plugin writes to the driver, waits for the BlueZ adapter to confirm power, and turns Bluetooth off through the same driver while preserving the shared system daemon.

The [entry-script patch](../patches/koreader-v2026.07.1-monza-entry.patch) keeps the native Bluetooth daemon and radio state as Fern starts, so a headset connected in Home can stay connected.

Sleep and exit switch the radio off through the same driver. Before every sleep with the radio up, the plugin powers Bluetooth off (not while charging), whatever the read-along settings, and powers it back on at wake, also after a headset Disconnect. Bluetooth turned off by hand stays off. At exit, the [hand-off patch](../patches/koreader-v2026.07.1-monza-bt-handoff.patch) powers it off before Kobo Home starts, so Home powers it on afresh if its own switch is on, and a headset connected in Fern reconnects in Home rather than carrying over. Both steps are bounded and logged. They prevent the driver's suspend hook from switching Bluetooth off behind BlueZ, a state in which the next Bluetooth traffic crashed the radio firmware. See [Wi-Fi radio](wifi-radio.md#-bluetooth-off-before-sleep-and-at-exit).

## 🚀 Bluetooth before reader launch

The [NickelMenu entry](../nickelmenu/koreader) runs `nickel_bluetooth:enable` from the Qt6 NickelMenu fork, then a one-shot [power check](../nickelmenu/bluetooth.py) at `.adds/kobo-launch/bluetooth.py`. The enable action checks Nickel's saved `BluetoothSettings/EnabledByUser` switch, so a success reply alone does not prove the hardware is powered. On this model and firmware the check looks for the controller, wakes the MediaTek radio if needed and verifies BlueZ Powered. It allows eight seconds, logs failure to the system logger, then opens Fern regardless. Headset reconnection remains the plugin's job, and the radio is off during sleep unless the Kobo is charging. [NickelMenu implementation](https://github.com/nicoverbruggen/NickelMenu/blob/fork-v1.5/src/action_cc.cc#L1029-L1094)

Test with `python3 -B tests/launcher-bluetooth.py nickelmenu`.

## 🔁 Shared headphone reconnect

Startup, resume and manual reconnect share one request per headset. The plugin sends one BlueZ Connect request, allows up to 14 seconds for the connection and the matching PulseAudio sink, and leaves Bluetooth enabled on failure. With automatic reconnect on, sleep turns the radio off and the wake reconnects from a clean state, because a link kept through a kernel sleep is dead on wake while BlueZ and PulseAudio still list it ([sleep turns the radio off](plugin-maintenance.md#-automatic-bluetooth-on-entry-and-wake)). An unplug while asleep turns it off too, before the kernel sleep that follows. Only the saved headset reconnects on wake. Manual Bluetooth off and reader lifecycle changes cancel pending work. An explicit connect asks the known headset for its stereo A2DP profile; automatic reconnect uses the stock Connect request and retry limit. On the Libra Colour the picker checks for a two-channel route and can verify an already-linked headset; if a manual request starts with a link but no stereo route, it asks for A2DP once. Apart from the AirPods check below, the plugin does not see or control the headphones' connection to another host; if a headset is held elsewhere and an explicit connect fails, release it there first.

When headphones were connected before Fern opened, KOReader may still list their old input device after sleep. The plugin takes over the new input device on wake so the headphone buttons keep working.

### 🎧 AirPods in use on another device

An automatic reconnect (Fern opening, the Kobo waking, Bluetooth turned on in Fern, or the automatic option switched on) leaves the saved AirPods alone while another device plays through them or holds a call. An explicit Connect in the headphones picker, and Play with no headphones connected, still take them. [`airpodsstate.lua`](../forks/audiobook.koplugin/airpodsstate.lua) holds the logic; `btmanager.lua` calls it once, before the first automatic Connect of a request.

- **Which headsets.** Only a saved headset whose BlueZ `Modalias` names Apple as vendor (`bluetooth:v004C…`). Any other headset skips the check, with no change in behavior.
- **How it knows.** AirPods broadcast Apple's Proximity Pairing message (company 0x004C, type 0x07) in LE advertisements. As `btmon` prints it, without the type and length bytes, byte 0 is 0x01, bytes 1–2 the model (little-endian), byte 8 the connection state. The advertisement uses a rotating random address, so the saved headset is recognized by model: the advertised model must equal the `Modalias` product ID.
- **Decision.** State 0x00 (free) and 0x04 (connected elsewhere but idle) are takeable: Fern connects as before. Any other state is in use (0x05 music, 0x06 call, 0x07 ringing, 0x09 seen on AirPods Max while playing from a phone). With several advertisements of the same model, such as a neighbor's pair, Fern connects if any of them is takeable and leaves the headset alone only if every one heard is in use. Nothing heard, no scanner, or any error: Fern reconnects as before.
- **Listen.** At most 3 seconds: `btmon` and `bluetoothctl --timeout 3 scan le` run as one background shell job writing to `/tmp`, polled every half second so the screen stays responsive. A takeable advertisement stops the scan early (shown only in host tests: on the Kobo, `btmon` may hold back its output, so the listen can take the full 3 seconds). After the listen, the Connect waits one second so BlueZ finishes stopping the scan. The scan has ended before Connect is sent, and the 14-second connection allowance starts after the listen. A hard limit of 6 seconds kills the job. Every process the job starts and every file it writes are removed when it ends or is canceled. The firmware has no `timeout` command, so the job relies on `bluetoothctl --timeout`.
- **Interruptions.** An explicit Connect or Play during the listen stops it and connects at once. Sleep, Bluetooth turned off by hand, closing the reader or a newer request cancel it.
- **In use.** No Connect is sent, the radio stays on, nothing is shown (except at wake, below), and the log has one line (`AirPodsState: saved AirPods in use on another device; automatic reconnect skipped`). On wake, a read-along session ends as it does when the headphones can't be reached: the position is saved, the player closes and a short notice says so. Fern does not listen again in the background. Press Play or Connect to take the headphones.

Tests: `tests/kobo-airpods-in-use.lua` (parser on the advertisement lines heard on the Kobo, the gate, and the real shell job with stand-in tools) and the wake case in `tests/kobo-sleep-bluetooth.lua`. Verified on the Kobo so far: LE scanning and the advertisement layout (read-only listen). The gate itself still needs a device test.

## 🔊 Stereo route query

The base 6.0.279225 firmware does not ship the external `timeout` command, so a PulseAudio query wrapped in it fails. The [one-file query patch](../patches/audiobook-v0.6.20-monza-pulse-query.patch) uses the firmware's Python interpreter to set an alarm and run `pactl`, so a stalled server is interrupted and its process reaped. It applies after the [manual route diagnostic](../patches/audiobook-v0.6.20-manual-route-diagnostic.patch). The [AirPods-in-use patch](../patches/audiobook-v0.6.20-airpods-in-use.patch) applies last and carries the [automatic reconnect check](#-airpods-in-use-on-another-device). The Kobo's installed `btmanager.lua` is the fork's file at an earlier commit plus these three patches; [installed-btmanager.sh](../tests/installed-btmanager.sh) rebuilds it, and `tests/run-host.sh --fork` runs the fork tests against it as well.

To check on the reader, double-tap a sentence, select the headphones if prompted and confirm that exact sentence plays once.
