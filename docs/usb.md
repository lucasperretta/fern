# 🔌 USB access from the Mac

Connect a data cable and tap **Connect** on the Kobo. On this Mac the reader mounted at `/Volumes/eReader`. Verify it is a mounted volume, then read the third comma-separated field in `.kobo/version` to identify the firmware. This volume exposes books and user storage. Root filesystem inspection uses [local SSH](local-ssh.md).

The Mac successfully read the firmware and menu files during the post-reset USB test. After any authorized writes, verify the files on the volume. Keep USB mounted between pending installs. Once all requested installs and readback are complete, eject and verify success. Lucas can leave the cable attached. For the next transfer, check for an existing mount or exported disk first. If neither exists, try to bring up the native Connect prompt over available Wi-Fi SSH at Kobo Home using the documented cable-state checks below. After requesting the native prompt, show Lucas a question card with two choices: **I tapped Connect** or **I’m back at Kobo Home — retry**. On the first answer, verify the Mac has mounted the Kobo before transferring. On the second, recheck the cable and mount state, then retry the prompt once if needed. If the volume is already mounted, proceed directly. The prepared NickelMenu fallback is a separate, uninstalled option. For this Kobo, the menu files are under `.adds/nm/` and the SSH payload is under `.adds/local-ssh/`. Menu entries and controls are versioned in the project's `ssh/` directory.

An active SSH session disconnected during the USB trial. Check the current [SSH verification record](local-ssh.md) for reconnection behavior. The versioned software and historical settings are cataloged in [recovery and upgrades](recovery-upgrade.md).

## 🔌 Stock KOReader USB trial

On v2026.07.1 and firmware 6.0.279225, Lucas reported that KOReader waited for the cable, detected a replug and then failed. The Mac showed no Kobo volume or external physical disk when checked afterward. Kobo Home’s **Connect** prompt subsequently mounted the same unit at /Volumes/eReader. Its persistent `.adds/koreader/crash.log` recorded the USB mode request at 16:04:39, followed by USB session setup failure and a KOReader relaunch. It gave no lower-level reason. Use Kobo Home for transfers during this trial.

## 🔌 Kobo Home USB after a patched normal exit

In the timed sleep retest on December 8, KOReader exited with code 0 and its patched launcher requested Home startup. Lucas reported that plugging in did not produce the USB Connect prompt until he restarted the Kobo. The Mac then mounted /Volumes/eReader and read the retest log. This occurred in Kobo Home after Exit, separately from the earlier KOReader USB storage failure. The failing session’s Home USB events were not captured.

The Home prompt failed again during read-along use. After the reboot the Mac mounted the device and the reader log showed a normal KOReader exit at 16:48:14. The log contains no cause for the missing prompt. If it recurs, leave Home running and use the existing local SSH controls before rebooting. Compare cable events, the saved plug state, the hardware-event FIFO and its lock holder.

## 🔎 Live failure evidence and entry trial

Before rebooting, the Mac inspected the failed session over local SSH. The kernel reported USB=1 and SDP=1 while the firmware plug state still read remove. Nickel held the current FIFO (inode 10999). A udev-bat helper held FD 9 on the hardware-event lock and slept in pipe_wait. The firmware logged repeated lock failures and a FIFO write failure. These observations localize the failure to event delivery rather than cable detection. The specific old FIFO involved in the blocked open is inferred. Unplugging also interrupted SSH; Lucas then restarted once and exported storage from Home.

The [entry-script trial](../patches/koreader-v2026.07.1-monza-entry.patch) hands off a real hardware-event FIFO while Nickel can still consume writes. It waits up to 15 seconds for an active firmware backlog replay, then atomically replaces the FIFO pathname with a relative symlink to the firmware backlog. Writers already committed to the name and subsequent events can append there. Home recreates its FIFO on startup; the installed return script starts the normal replay. Unexpected backlog paths or a timeout abort the handoff before Home is stopped. The temporary state lives under /run. Compare a normal exit followed by plug-in; USB Connect returning is a separate success from returning to Home.

## 🔌 Second live failure

With USB connected after a later normal Exit, the kernel again reported USB=1 and SDP=1 while the saved firmware plug state said remove. This time the event lock was free and Nickel held the expected FIFO. Running the stock plug handler once with the actual filtered extcon flags changed the saved state to add. Lucas saw the Connect prompt and tapped it. macOS enumerated the Kobo USB and SCSI interfaces but exposed no external disk or mounted volume. Restoring the prompt alone did not restore file transfer. Use the pinned Wi-Fi SSH alias with USB unplugged for a transfer when this recurs. Distinguish the cable, Home prompt, macOS block device and mounted filesystem when recording results.


## 🎧 Paused audio surviving Exit

A live inspection at Kobo Home found the former player's private group stopped under PID 1: three shell processes, the plugin FFmpeg decoder and firmware paplay/pacat. The decoder and player shared a pipe; their working directories and open descriptors still referenced onboard storage. Fern's UI process had exited. A five-PID identity check (group, executable, start time and state) preceded TERM and CONT; all five exited and released their descriptors. The reader preference transfer then passed its process guard. No reboot was required for that transfer. A real USB export after paused playback is the test for a causal link between those retained descriptors and missing mass storage.


## 🔘 Conditional NickelMenu button

A [prepared USB connect action](../nickelmenu/usb-recovery/README.md) is available if the automatic prompt fails again after a paused Exit. It is not installed. The firmware's native dialog still controls export. A visible Connect prompt and an actual external disk on the Mac are separate outcomes. If macOS already enumerated the device with no disk while the USB gadget is active, the fallback declines to interrupt that session. The simulated tests passed; the combined button has not been tried on the Kobo.


After installing paused-audio cleanup, Lucas reported that USB worked normally in his next reading session. The Mac mounted `/Volumes/eReader` and read Fern's settings and logs. This is a passing retest. Leave the fallback uninstalled unless the issue returns.

## 📦 December 9 combined transfer

✅ macOS mounted the external USB disk as `/Volumes/eReader`. Readback identified Libra Colour model 390, firmware 6.0.279225 and KOReader v2026.07.1. The last recorded Fern teardown before the transfer reported exit code 0. All 58 target files matched SHA-256 readback and macOS ejected the volume. Physical acceptance is pending.

| Component | Files | Initial state |
|---|---:|---|
| Layout at `ec96564` | 45 | Six expected originals and 39 absent paths |
| Audiobook at `69181a7` | 6 | All six already matched and were reinstalled |
| SSH lifecycle at `65aaf90` | 2 | Both expected originals |
| Keep Kobo v2 | 5 | Four originals at the `1e7c211` baseline and one absent path |

Dry runs performed the full copy, hash readback and independent rollback of each component against the recorded baseline, the alternate Storyteller LAN-gate baseline and the earlier audiobook baseline. The live install selected the recorded baseline. The owner-only `private/combined-20261209/` directory holds the payload and merge manifest under `transfer/`, and the 18 actual originals, their modes, and the list of 40 absent paths under `initial/`. The pre-transfer Fern log is under `initial/` with mode 0600 for separate review.

To undo one component, close Fern, export USB storage from Kobo Home, and run `python3 transfer/transfer.py restore /Volumes/eReader --backup initial --component NAME` from `private/combined-20261209/`. Use `layout`, `audiobook`, `ssh` or `keep-kobo`. Omit the component option to undo the entire transfer. The restore checks current and backup hashes, restores original files and modes, removes the listed additions and verifies readback. Eject after verification.

## 📦 December 9 idle reading follow-up

✅ From Kobo Home, the coordinator verified model 390, firmware 6.0.279225, KOReader v2026.07.1 and all 58 hashes of the combined baseline. The coordinator backed up the four live originals, synced the four replacements, verified all 58 final hashes and ejected the USB volume. The overlay contains one Home grid patch and three audiobook files from `88cdd0d`.

The transfer manifest (a local record, `private/records/idle-reading-transfer.tsv`) pins both states and mode `0700` for all four files. Reconstruct the payload and base from `patches/2-clean-library-grid.lua` at this revision and at `63e70fe`, and from the three audiobook source files at `88cdd0d` and `69181a7`. Match the resulting bytes to the manifest. The staged package is in `private/idle-reading-overlay-20261209/`. The actual USB originals and review manifest are in `private/idle-final-cw3994hx/`.

To roll back these four files, close Fern and export USB storage from Kobo Home. From the project root run:

```sh
python3 private/idle-reading-overlay-20261209/transfer.py restore /Volumes/eReader   --backup "$PWD/private/idle-final-cw3994hx"
```

The command checks the Kobo identity, both package states, the saved originals and the live hashes and modes before restoring. Eject after it verifies the restored files. The host fixture exercised rejection of an unexpected preimage, install and rollback, including rollback with the actual saved USB originals. To roll back the earlier combined layout batch too, restore this follow-up first.

### 🧪 Focused device checks

⏳ Hardware acceptance is pending.

1. Launch Fern. Check that the Home grid refreshes once. Open a book promptly during a grid update and watch for a delayed full-screen flash on the reading page.
2. Play original narration through the paired AirPods, pause and resume, then suspend and wake. Check that paused audio stays paused and explicit resume starts at the same sentence. Let a chapter finish and verify narration follows the next chapter.
3. Arm and rearm the audiobook sleep timer. Check that the countdown remains correct in the timer dialog, the minimized player does not repaint at each tick, and playback stops once at expiration.

## 📦 December 9 controls and radio update

✅ Installed over USB on Libra Colour model 390, firmware 6.0.279225, KOReader v2026.07.1. The eight runtime files matched the transfer manifest (a local record, `private/records/controls-radio-transfer.tsv`) and kept mode `0700`. Independent readback confirmed the native **Keep current rotation across views** setting added exactly one line, `["lock_rotation"] = true,` with the remaining settings bytes preserved. Books, sidecars and bookmark and sync policy were outside the transfer. macOS ejected the volume after verification.

- **Wi-Fi.** The [pinned KOReader patch](../patches/koreader-v2026.07.1-monza-manual-wifi.patch) applies to the installed v2026.07.1 baseline. It allows one repeat power write if the manual Monza startup write fails and the interface has not appeared. It requires interface and control socket readiness before scanning. Shell and LuaJIT fixtures covered transient and persistent write failure, late interface and PONG, failed readiness, popup Retry, cancel and same-session recovery. Foreground scan and DHCP still use the stock path.
- **Bluetooth.** The status bar and popup recognize a confirmed stereo route with stale disconnected metadata. Timeout messages distinguish a disconnected headset, unavailable BlueZ state and a link without stereo. The local audiobook fork is at `8a334d7`, based on upstream v0.6.20 at `d18dc5a9b974e5b0c877577f8a4ffb10ae2b6711`. The recovery bundle (local, `private/bundles/audiobook-local.bundle`) restored the same tip and runtime source in a separate checkout. SHA-256 `45b54a91666a57ec983438ca62b2478fbc3a2c9cb3d816cc2e24d66f4c379012`. The timeout, route state, manual selection, reconnect and playback lifecycle fixtures passed.
- **Controls and catalog.** ARM renders measured 42 px between grouped header controls, 43 px between Up and More, and 42 px between Sort, Cloud and Sync. The time stays centered. Home starts with Battery, and the reader starts with Back then Battery. The popup checks covered Light/Dark. Opening Sync with unknown status sent zero catalog requests, including after reconnect. Offline showed no warning badge. Catalog HTTP 401 prompted login and HTTP 403 showed a permissions error. Both responses retained the previous messages for covers and book downloads.
- **Rotation.** The native setting retains the active orientation when moving between Home and a book. The orientation fixture passed 576 cases using the installed KOReader frontend. Rotate manually for the device check.

For rollback, close Fern, export USB storage from Kobo Home and run this from the project root:

```sh
python3 private/records/controls-radio-transfer.py restore /Volumes/eReader private/controls-radio-20261209 --manifest private/records/controls-radio-transfer.tsv
```

The mode-0700 backup holds the actual eight originals and the pre-transfer settings. The restore checks the device identity, current runtime hashes and modes, and backup hashes before replacing the eight files. It removes only the installed rotation line so later preferences survive. The host fixture exercised install and rollback with an unrelated setting changed after install. Eject after verified readback.

### 🧪 One-session device check

⏳ Reopen Fern and test these in order.

1. **Wi-Fi.** Turn Wi-Fi off and re-enable it inside Fern. If it fails, try **Retry** once and note whether it joins in the same session.
2. **Bluetooth.** Pick the saved AirPods inside Fern. Check that the popup reports a stereo connection and that narration is audible. If routing stalls, note the popup message and try **Retry** once.
3. **Controls and rotation.** Check Home Battery, reader Back then Battery, centered time, Up/More and Light/Dark. Set a manual orientation, open a book and return Home to check that it holds. With Wi-Fi off, open Sync and check that no warning badge appears. Leave the explicit Sync action untouched for this session.

## 📦 December 9 quiet Wi-Fi and AirPods diagnostic

✅ The Mac installed ten runtime files in one USB transfer on Libra Colour model 390, firmware 6.0.279225, KOReader v2026.07.1. It verified all runtime hashes and mode `0700`, the three-line settings change, all eleven target AppleDouble states, and the native Apps action, Bluetooth helper and reader shell. It then ejected the Kobo. The runtime manifest (a local record, `private/records/quiet-wake-transfer.tsv`) pins the preimages and installed bytes. The private readback also records the settings and AppleDouble hashes and absences.

- **Quiet Wi-Fi.** The [KOReader patch](../patches/koreader-v2026.07.1-quiet-wake.patch) and [status popup](../patches/KoboStatusPopups.lua) share one background attempt for saved networks on wake and on demand. It uses a verified launcher lease when available. LAN actions proceed on the local connection. Internet actions wait for the background DNS check. The stock network picker remains available from the explicit Wi-Fi controls. Requests made while a manual connection is pending now receive its result in the same session. Dismissing the picker or turning Wi-Fi off releases its queued callbacks. Cancelling or finishing a worker cleans up its WPA client socket.
- **Settings.** The delta (local, `private/records/quiet-wake-settings.py`) enables **Automatically restore Wi-Fi**, sets **Before Wi-Fi action** to **Turn on**, and sets **After Wi-Fi action** to **Leave on**. The transfer preserved the other settings bytes, including `wifi_was_on`. No book, bookmark, sync plugin or server was written.
- **Startup.** The [native Wi-Fi helper](../nickelmenu/wifi.py) skips status subprocesses until the control socket exists. It reserves a final socket check 100 ms before its original eight-second discovery deadline. Both 7.8-second regressions passed, with immediate IPv4 and with DHCP during the existing grace period. The Apps chain still requests native Wi-Fi, runs the Bluetooth helper, checks Wi-Fi and then runs the KOReader shell. Cold radio bring-up and tap-to-Home timing require hardware evidence.
- **AirPods.** The [diagnostic patch](../patches/audiobook-v0.6.20-manual-route-diagnostic.patch) applies to the installed `btmanager.lua` from local audiobook commit `ff3d9fe`. A terminal explicit failure records the profile request outcome and one bounded PulseAudio snapshot summarized as route, channel and stream categories. The fixture checked success, cancellation, automatic timeout and redaction. Automatic reconnection and the stereo gate retain their existing behavior. The new diagnostic has yet to capture an AirPods failure on the device.

ARM LuaJIT exercised the changed KOReader paths with simulated radio, DHCP and DNS. The tests covered silent saved-network connection, shared wake and on-demand callbacks, LAN access without DNS, the stock connection callback and picker dismissal, Off, idle, suspend and exit, cancellation of a child process, removal of the WPA socket, callback garbage collection and a bounded failure without another attempt. A host rehearsal verified a byte-exact rollback, preservation of a subsequent unrelated setting, restoration of a changed sidecar and recovery from an injected post-write failure.

### ↩️ Restore the USB batch

Close Fern and export USB storage from Kobo Home. From the project root run:

```sh
python3 -B private/records/quiet-wake-transfer.py restore /Volumes/eReader private/quiet-wake-usb-20261209
```

The owner-only backup contains the exact live originals, the installed settings preimage, AppleDouble files and recorded absences. Restore validates the device, current runtime, backup hashes and setting values. It restores the ten runtime paths and original AppleDouble states and removes the three policy settings while preserving later unrelated preferences. Verify readback, then eject. Recreate the payload by applying the KOReader patch to the pinned before state, using the tracked popup and Wi-Fi helper, and applying the audiobook patch to the pinned plugin baseline. Compare against the runtime manifest before use.

### 🧪 One device session

⏳ Start with Wi-Fi off in Kobo Home and the AirPods idle. Tap **Apps → KOReader** once and note whether it joins the saved network by the time Home is usable. If joined, put the reader to sleep and wake it. Check that Wi-Fi returns without a prompt or progress popup. Open a network-backed catalog view to check on-demand access. In the Bluetooth popup, try one saved pair and tap **Retry** once if the stereo error appears. Note the result and time. Exit to Kobo Home and export USB again before another Fern launch so the current launch trace and terminal diagnostic can be read.

**Reading the timing.** Each launch trace row starts with the Kobo's uptime in seconds, the first `/proc/uptime` field, or `unknown` if it was unreadable. The Apps entry, both helpers' rows and the reader share that clock, so the difference between two rows is the time between those steps. `tap` is the start of the Apps shell, right after NickelMenu dispatches the native Bluetooth and Wi-Fi requests. `after_native_actions` to `bluetooth_helper` covers the Bluetooth helper. From there to the last `native_*` row covers the Wi-Fi helper. `before_nickel_stop` and `after_nickel_wait` bracket the Nickel shutdown, and `reader_startup` and `reader_before_cleanup` mark early reader startup. No row marks Home becoming usable, and wake writes no rows. The rest of each row is unchanged.

Lucas reported that the Wi-Fi-Off launch from Kobo Home connected successfully in the first reported physical trial. Bluetooth failed again. Reading the terminal diagnostic from that session and checking silent wake remain pending.

## December 9 catalog success dismissal and radio capture

Before transfer the Mac saved the current Wi-Fi trace and Fern log privately. The trace showed the interface and control socket absent immediately after native dispatch, then a completed association and IPv4 before Nickel shut down. Both survived Fern startup. Lucas confirmed the automatic connection worked. Silent wake still needs a physical check.

Two explicitly selected headphone connections timed out after BlueZ accepted the profile request. The headset was linked in both cases. Both PulseAudio queries failed, so sink presence, channel count and stream destination remained unknown. The pinned Kobo 6.0.279225 firmware image includes pactl and has no executable named timeout. The installed Monza stereo probe invokes timeout as a separate command. A stock-image command lookup failure can prevent that probe from reaching pactl. A scratch correction is under review. Physical headphones, the live shell search path and successful playback have yet to be checked.

The two catalog runtime files from `f4f4fd9` were installed with Fern closed. Both live baseline hashes matched. All replacement bytes, mode 0700 and both AppleDouble states matched USB readback before safe eject. The transfer contained only the Home controller and bottom panel. On the next Home catalog refresh, a confirmed success should close its originating popup after 700 ms. A failed refresh should keep Retry visible.

To restore this batch, export USB from Kobo Home. From the canonical project run:

```sh
python3 -B private/records/catalog-dismiss-transfer.py restore /Volumes/eReader private/catalog-dismiss-20261209
```

The helper checks the device and both installed hashes before restoring the saved originals and metadata. Verify readback and eject.

## 🧰 Manifest batch transfer tool

[`recovery/kobo-batch-transfer.py`](../recovery/kobo-batch-transfer.py) generalizes the single-file [AirPods transfer](audio-bluetooth.md#usb-trial-and-exact-rollback) to any reviewed batch. It reads a JSON manifest of sources and device-relative destinations, saves exact preimages, transfers once, reads back and keeps an exact rollback. It never mounts, ejects or prompts. Connect, the retry question card and eject timing stay with the procedure above. It uses only the Python 3 standard library. Host tests: `python3 -B tests/kobo-batch-transfer-test.py`.

### Manifest

Sources are relative to the project root unless `source_root` says otherwise. Destinations must be inside `.adds/` and have no trailing slash. Every name must be ASCII, valid on FAT and at most 255 characters. It cannot contain `? : * " < > |` or control characters, end in a dot or space, contain `~` followed by a digit (which looks like an 8.3 short-name alias), or be a reserved DOS name (`CON`, `PRN`, `AUX`, `NUL`, `COM1`–`COM9`, `LPT1`–`LPT9`), with or without an extension. On this Kobo Fern lives at `.adds/koreader/`.

```json
{
  "batch": "menu-redesign-20261210",
  "device": {"firmware": "6.0.279225", "model_suffix": "390", "koreader": "v2026.07.1",
             "kobo_version_sha256": "<optional sha256 of .kobo/version>"},
  "default_mode": "0700",
  "files": [
    {"source": "patches/KoboMenuPanel.lua", "dest": ".adds/koreader/patches/KoboMenuPanel.lua",
     "expect": "<live sha256>", "sha256": "<reviewed source sha256>"},
    {"source": "patches/kobo-menu-plan.lua", "dest": ".adds/koreader/patches/kobo-menu-plan.lua",
     "expect": "absent", "sha256": "<reviewed source sha256>"},
    {"source": "forks/audiobook.koplugin/main.lua",
     "dest": ".adds/koreader/plugins/audiobook.koplugin/main.lua", "expect": "<live sha256>",
     "sha256": "<reviewed source sha256>"},
    {"dest": ".adds/koreader/patches/STHOME/SEARCH.LUA", "verify_only": true, "expect": "<live sha256>"}
  ],
  "trees": [
    {"source": "patches/kobo-menu-icons", "dest": ".adds/koreader/patches/kobo-menu-icons", "expect": "absent",
     "sha256": {"green/grid.svg": "<sha256>", "ink/search.svg": "<sha256>"}}
  ]
}
```

- `device` pins the Kobo for install preflight: firmware, the end of the model field and the KOReader `git-rev`. `kobo_version_sha256` optionally pins the whole `.kobo/version` file. A real volume requires `firmware`, `model_suffix` and `koreader`.
- `expect` pins the live state: `"absent"` or the SHA-256 of the file now on the device. An existing file without a pin fails preflight unless `--accept-unpinned` is passed.
- `sha256` pins the reviewed source bytes. The tool reads every source once from the working tree and ships those bytes. A real volume requires it on every file, and on a tree as a map from each path inside the tree source to its hash. The map must cover exactly the files the tree ships. A mismatch names the source and both hashes.
- `verify_only` marks a file the batch must confirm but never writes. It takes only `dest` and an `expect` hash. Preflight and `verify` check it, install and rollback never touch it, and dry-run lists it as `verify` and counts it apart from the shipped files.
- `mode` is optional. A replaced file keeps its live mode. A new file gets `default_mode`. Earlier transfers read back every file on this Kobo as `0700`, and the FAT volume ignores `chmod`. Leave modes out unless readback is known to honor them. Dry-run warns when a requested mode differs from every file beside it. A mode that does not stick fails readback and triggers rollback.
- A tree ships every regular file under its source. It skips hidden names such as `.DS_Store`, `._*`, `.git/` and `.gitignore`, and dry-run lists what it skipped. To ship a hidden file, list it as a `files` entry. If the destination tree already exists, any file not in the source tree fails preflight.
- One path may not appear in two spellings that differ only by case, such as `newdir/a` and `NewDir/b`. FAT would merge them, so the manifest is rejected.

Preflight checks the device pins, every `expect` and verify-only hash, name collisions that differ only by case, Unicode normalization or a lookalike letter such as a dotless `ı`, symlinks or files in a destination path, leftover temporary files, and free space at 128 KiB per file plus a margin. It inventories the AppleDouble (`._*`) entries in every touched directory and in its parent. At the volume root the tool manages only `._.adds` and that entry's own companion `._._.adds`. macOS's other root entries, such as `._.Trashes`, are left alone. Dry-run also reports the Git HEAD of each source repository and any shipped source that is not committed. It queries Git with `--no-optional-locks`, so `.git/index` stays untouched. If the volume is unmounted during preflight, macOS can leave the empty mount-point folder, where every path looks absent. Dry-run and install then report the lost volume instead of a plan or a list of absent files, and install creates no record.

### Commands

Run from the project root with Fern closed and USB exported from Kobo Home. Replace the manifest path and batch name with the reviewed ones. A batch manifest is a per-session record: Git ignores `recovery/*-batch.json`, and the earlier sessions' manifests and one-off transfer scripts are kept locally under `private/records/`.

```sh
# 1. Preflight only. Writes nothing. Use --json to get live hashes for pinning.
python3 -B recovery/kobo-batch-transfer.py dry-run recovery/menu-redesign-batch.json --volume /Volumes/eReader

# 2. Full install, readback, rollback and readback on a temporary clone of the touched directories.
#    Reads the volume only. Add --inject-failure-after N to rehearse an interrupted transfer.
python3 -B recovery/kobo-batch-transfer.py rehearse recovery/menu-redesign-batch.json --from-volume /Volumes/eReader

# 3. Install. Saves preimages to private/<batch>/, transfers once and reads back.
python3 -B recovery/kobo-batch-transfer.py install recovery/menu-redesign-batch.json --volume /Volumes/eReader

# 4. After eject and reconnect: read-only recheck against the plan. Writes nothing.
python3 -B recovery/kobo-batch-transfer.py verify private/menu-redesign-20261210 --volume /Volumes/eReader

# 5. Exact rollback with readback.
python3 -B recovery/kobo-batch-transfer.py rollback private/menu-redesign-20261210 --volume /Volumes/eReader

# 6. After a rollback, or after eject and reconnect: read-only check that the device matches the
#    state saved before install. Writes nothing.
python3 -B recovery/kobo-batch-transfer.py verify-restored private/menu-redesign-20261210 --volume /Volumes/eReader
```

Each action accepts only its own options and rejects any others. `verify` and `verify-restored` exit with 0 when everything matches. They exit with 1 on a payload mismatch: a shipped or verify-only file with the wrong hash or mode, a missing created directory or a leftover temporary file. They also exit with 1 when the volume is lost or another error stops the check, so read the message before acting on the code. They exit with 3 when the payload matches and only AppleDouble metadata differs. macOS can rewrite those `._*` entries after a reconnect, and KOReader ignores them, so drift alone is no reason to roll back. When `verify` fails because the device matches the pre-install state, it says the batch was rolled back and points to `verify-restored`. If the volume disappears during either check, the tool says so and asks for a rerun instead of listing missing files.

`rollback`, `verify` and `verify-restored` compare the device only with what install recorded: the `.kobo/version` hash and the `.adds/koreader/git-rev` hash. The manifest's `device` pins apply only to install preflight. If a batch ships `git-rev` itself, its installed bytes also count as a match. A later firmware or KOReader update makes these actions refuse until `--accept-identity-change` is passed. A changed `.kobo/version` is accepted only if its serial and model fields still match the recorded device. `verify` and `verify-restored` print the accepted change and write nothing. The rollback receipt records it.

For a real volume the tool requires a mounted, external USB disk according to `diskutil`, a record under `private/`, a `device` block and source pins. `rehearse` runs without the `device` block or source pins and prints what a real volume would refuse. `--fake-volume` is for test directories. It refuses any path that falls under `/Volumes` in any letter case, before or after resolving symlinks, a mount point, and any directory on an external USB disk.

### What install and rollback record and verify

Before the first device write, install creates `private/<batch>/` (mode 0700). It contains:

- `preimage.json`: bytes, SHA-256, mode and timestamps of every destination, absent paths, the directories that will be created, and each AppleDouble entry
- `preimage/files/` and `preimage/appledouble/`: the exact original bytes
- `plan.json`: the intended hash and mode for each path, the verify-only hashes, the manifest hash, and for each Git repository that supplies a source (the main project and each checkout under `forks/`) its HEAD, branch, whether it has uncommitted changes, and the status of each shipped source
- `manifest.json`: a copy of the manifest

A record is never reused. If an earlier install of the same batch failed and its auto-rollback was verified, stopped before writing to the device, or was rolled back with a verified readback, install moves the old record aside to `private/<batch>.attempt-<time>/` and starts a new one. The manifest stays unchanged. Any other existing record blocks the install, and the message prints the `rollback` command for it. This includes a retry whose preflight fails because an interrupted install left files on the device; the message lists those files and names the record. A verified rollback receipt unblocks a record even when its `install-receipt.json` is missing. When the device already matches the pre-install state, that rollback is a verified no-op whose receipt lets install run again. `verify-restored` writes no receipt, so it does not unblock.

An existing file is overwritten in place and a new file is created under its final name, with no temporary file or rename. Every new FAT directory entry gets an 8.3 short name, and macOS's msdos driver can reuse one that another entry in the same directory already holds; macOS does not notice. The Kobo's fsck does: it renames one of the pair to `FSCK0000.NNN` and drops its long name, so the file disappears under its real name. Overwriting in place keeps a replaced file's entry and short name. A new file still needs a new entry. If `verify` finds a file missing and an `FSCK*` entry beside it holds the same bytes, it says so. Files and directories are flushed with `F_FULLFSYNC`, falling back to `fsync`. After a flush the tool removes any new `._*` entries and restores the original ones. It repeats this until the state is stable. Readback checks every SHA-256 and mode, the verify-only files, the AppleDouble set, the created directories and the absence of temporary files. The result goes to `install-receipt.json`. An `installed` status means the Mac read back the expected bytes, which may come from its cache. Only eject, reconnect and `verify` prove the data reached the medium.

If any step fails, install rolls back automatically. The error message states whether that rollback was verified or failed, gives the record path, and prints the next command. After a verified auto-rollback nothing else is needed, and the same install command can be run again. If the volume disappears, for example after the cable is pulled, the tool says so instead of reporting a missing file. It skips the auto-rollback and tells the operator to reconnect, run `verify`, and run `rollback` if `verify` fails. A passing `verify` means the install is complete and can stay. After a cable pull or a torn write, a file can hold bytes that match neither its original nor the installed version. Rollback then refuses and names the file with its live, original and installed hashes until `--force` is given. When the auto-rollback was refused for this reason, the printed next step is the `rollback --force` command. `--force` saves those live bytes and their mode to `displaced-*` before restoring the original. A destination left absent by a torn rename is restored without `--force`, because nothing live can be lost.

Rollback checks the saved preimages against their hashes and confirms the device identity. It accepts each live file in its original state, its installed state, or absent. Anything else is refused unless `--force` is passed. Before rollback or install overwrites or deletes anything on the volume, the live bytes and mode go to `private/<batch>/displaced-<action>-<time>/`, indexed by `displaced.json`. This covers files, temporary files and AppleDouble entries. On FAT, macOS itself drops or replaces `._<name>` when `<name>` is replaced or removed, so a `._<name>` that differs from the recorded one is saved before that step. Rollback restores originals with their mode and timestamps, deletes added files and removes the directories the batch created, deepest first. A `.DS_Store` or `._*` entry in a created directory counts as metadata and is removed with it. A created directory that still holds other files from outside the batch stays in place along with its `._*` entries. Rollback still finishes restoring every other path and the AppleDouble state, then reports the directory and records `incomplete`. Move the foreign files away and run rollback again. It also restores the bytes, mode and modification time of every recorded AppleDouble entry; FAT stores modification times in 2-second steps and access times by date only, so only the recorded values round-trip.

Each run writes a `rollback-receipt-<time>.json` that lists every change. If the volume disappears or the run is interrupted, the receipt records `interrupted` and the changes made so far. Reconnect and run rollback again. When the device already matches the pre-install state, rollback changes nothing and says so. `verify-restored` checks the same state without writing.

The host rehearsal clones the touched directories and the root `._.adds` entries, and simulates macOS adding `._*` entries for each written file and its directory. It requires every cloned path to match its bytes, mode and file mtime after rollback. The host tests use plain directories. With `KOBO_BATCH_FAT_TEST=1` they also create, mount and detach a FAT32 disk image with `hdiutil` and run install, remount, verify, rollback, a forced detach in the middle of an install, of dry-run and install preflight, of `verify` and of `verify-restored`, the saving of drifted `._*` companions, and a retry after a verified auto-rollback on it. Two of those tests use the image's mount point as the volume, so the root `._.adds` handling and the unmount check run on a real mount.

## 📦 December 9 pre-V1 batch

✅ Installed over USB on Libra Colour model 390, firmware 6.0.279225, KOReader v2026.07.1, from committed code only (no speed dial). A fresh review compared every shipped file with the device's bytes before the install; dry-run and a full rehearsal (install, readback, rollback, exact match) passed on the live volume. The batch tool wrote and read back 516 files and confirmed the installed `btmanager.lua` unchanged (verify-only guard). The NickelMenu Home tab package went to `.kobo/Kobo.tgz` separately (SHA-256 `f0ade32a…`, library `6448ffba…`) and installs on the next restart. macOS ejected the volume. Physical acceptance is pending.

- **Contents:** the top panel, reader and Home sheets, headphone picker, return to narration, AirPods skip keys, Theme & colors and the Fern name, the Fern icon, Home tab and hold-menu tools, startup timing stamps, and the battery redesign.
- **Rollback:** close Fern, export USB storage from Kobo Home, and run `python3 -B recovery/kobo-batch-transfer.py rollback private/fern-pre-v1-20261209 --volume /Volumes/eReader` (preimages and receipts are a local record). For the Home tab, copy the archived stock NickelMenu package (see [the NickelMenu fork notes](nickelmenu-fork.md#-rollback)) to `.kobo/Kobo.tgz` and restart.

## 📦 December 9 quick V1 test batch

✅ Installed over USB on the same device and versions, from committed code only (no speed dial). A fresh review of the delta against the pre-V1 batch found nothing that breaks the device; dry-run and a full rehearsal passed on the live volume. The batch tool replaced 10 files, read back 516 and confirmed `btmanager.lua` unchanged. The NickelMenu fork package with the tab-first option and the long-press color fix went to `.kobo/Kobo.tgz` separately (SHA-256 `179691df…`, library `f5819e7b…`) and installs on the next restart. macOS ejected the volume. Physical acceptance is pending.

- **Contents:** the panel in place of KOReader's top menu in a book, 95% bars, the 18-unit battery, the larger clock, Exit centered, Strong as the default theme intensity (Soft removed), colored bars at Home, the theme loader fixes, and the Fern tab first.
- **Rollback:** as above, with `private/fern-quick-v1-20261209`; the pre-V1 NickelMenu package is `private/nickelmenu-fern-build/Kobo.tgz` (`f0ade32a…`).
- **Missing file, fixed:** after eject, the Kobo started without `patches/kobo-theme-menu.lua`, so Theme & colors was absent (the log showed "cannot open"). Install readback had passed, but it can come from the Mac's cache. The file was copied back by hand. The same session also installed the Fern tab in second place (`options-ui` `position:second`; NickelMenu package `f725f186…`, library `4c6bedc7…`). An unmount, remount and fresh verify read every file back from the medium before eject. Until the cause is known, every install ends with an unmount, a remount and a fresh `verify` before eject.
- **Wi-Fi follow-up:** a second batch replaced `kobo-status-bar.lua` and the idle and joining Wi-Fi marks. Every icon keeps its place when Wi-Fi changes state, and the two marks sit on the icons' line. An unmount, remount and fresh `verify` confirmed all 516 files on the medium before eject.
- **Speed dial batch:** a third batch, with the fixed tool (files overwritten in place), replaced 7 files and created `speeddial.lua` and `speedprefs.lua`. It added the speed dial with its engine and focus fixes, 90% bars and the lighter battery. A fresh review found nothing blocking. Rehearsal, install, an unmount, a remount and a fresh `verify` all passed before eject. The lost theme menu was found as `patches/FSCK0000.000` (same bytes). It and four older `FSCK` files under `storyteller-home/` were later removed with the maintainer's consent (copies kept privately), along with 1,473 macOS AppleDouble files; the batch payload verified unchanged afterwards. Receipts: `private/fern-quick3-v1-20261209`.
- **Batch 4:** the Wi-Fi radio fault fix (new `wmt-wifi-power.sh`, patched `enable-wifi.sh`, `disable-wifi.sh`, `nickel.sh`, `koboquietwifi.lua`, `manager.lua`, launcher `wifi.py` and entry), Storyteller sync on lock (the three Storyteller Sync patches, including the LAN connection gate staged earlier), no flash on sentence changes, the speed dial's tap and rotation fixes, page buttons for audio, Surrounding text and the battery recheck: 21 files replaced or created plus `StorytellerSuspendSync.lua`, 22 in all. An integrated review found no blocker. Rehearsal, install, an unmount, a remount and a fresh `verify` passed before eject, with no `FSCK` or AppleDouble files. Receipts: `private/fern-quick4-v1-20261209`.
- **Batch 5:** `btmediacontrol.lua` alone, so a speaker's play/pause button pauses narration. Remount and a fresh `verify` passed before eject. Verified on the Kobo with the maintainer's speaker. Receipts: `private/fern-quick5-v1-20261209`.
