# 🔌 USB access from the Mac

These are the maintainer's notes for the reference Kobo on macOS. The generic procedure (finding the volume, the Connect question, one session, remount and verify before eject) is in the `fern-device` skill; this page adds the Mac specifics, the batch tool's manifest and commands, and a known issue.

Connect a data cable and tap **Connect** at Kobo Home. The reader mounts at `/Volumes/eReader`. Verify it is a mounted volume, then read the third comma-separated field in `.kobo/version` to identify the firmware. This volume exposes books and user storage. Root filesystem inspection uses [local SSH](local-ssh.md).

On the Mac, an exported disk can be present without a mounted volume: check both. If the human answers that they are back at Kobo Home, recheck the cable and mount state and bring up the Connect prompt once more (over SSH if needed, using the cable-state checks below). The cable can stay attached after eject. Menu files are under `.adds/nm/` and the SSH payload is under `.adds/local-ssh/`; their sources are in `nickelmenu/` and `ssh/`.

For transfers, use **Connect** at Kobo Home. Exporting storage drops an active SSH session. See [local SSH](local-ssh.md) for reconnecting.

## 🔌 Start USB storage

Fern's **Start USB storage** uses KoboUSBMS, a separate program that KOReader unpacks into memory. This method failed on v2026.07.1 with firmware 6. [The Fern name patch for `koreader.sh`](../patches/koreader-v2026.07.1-fern-brand.patch) copies Fern's frond (`patches/kobo-menu-icons/fern-usb-session.png`) over the unpacked picture for this session only. If the copy fails, sharing starts with the unpacked one. The program keeps its own text and the large USB sign. The versioned software is cataloged in [recovery and upgrades](recovery-upgrade.md).

On the Kobo Libra Colour, firmware 6 can expose `battery` in place of `bd71827_bat` under `/sys/class/power_supply/`. Fern's Lua battery patch cannot help [KoboUSBMS](https://github.com/koreader/KoboUSBMS/tree/d1d916655b1406780f12ba0c2442b6a901e75929). It starts after the reader closes. If it cannot open the old status file, it can wait 60 seconds for a cable already attached. A USB controller in use is a separate reason to refuse sharing.

The last hunk of the [start script patch](../patches/koreader-v2026.07.1-fern-brand.patch) follows [upstream's path order](https://github.com/koreader/KoboUSBMS/pull/15). It requires a readable pair of `status` and `capacity` files, old name first. It checks `charger_type` separately under the old name, the new name and `ac/device`. Without a charger file it keeps the stock program so the new battery path alone cannot enable sharing with a wall charger. This applies to **Start USB storage**, **Share** and automatic sharing.

The script checks the unpacked program's SHA-256 and changes up to three path strings in a temporary copy. It checks the whole result against the expected SHA-256 for those paths. An unknown version, a failed copy or a copy that cannot start leaves the original in charge. If KoboUSBMS refuses to share or times out before it unmounts storage, Fern opens again without a second attempt. If storage may already have been unmounted, KOReader's shutdown safeguard applies. Never start a second export or interrupt a possible write.

The release package carries only the script change. For KOReader v2026.07.1 kobov5, `data/KoboUSBMS.tar.gz` has SHA-256 `1447fd7a5bfe41930bb23a57e411db08a6d132b0e346f1d4e88f29b9f670967b`. Run `tests/run-host.sh --only radio/kobo-home panel/logo-scan` to check the selected bytes and frond. Host tests cannot establish a mount or safe eject. Keep using **Connect** at Kobo Home until a device test confirms both and the return to Fern.

A stock KOReader update can replace the start script. Check for the upstream fix before carrying this hunk forward. To undo only this change, remove the last hunk and rebuild with the same inputs, or restore the previous Fern start script from the matching backup. The installed archive never changes.

## 🧰 Manifest batch transfer tool

[`recovery/kobo-batch-transfer.py`](../recovery/kobo-batch-transfer.py) generalizes the earlier single-file transfers to any reviewed batch. It reads a JSON manifest of sources and device-relative destinations, saves exact preimages, transfers once, reads back and keeps an exact rollback. It never mounts, ejects or prompts. Connect and eject stay with the procedure above. It uses only the Python 3 standard library. Host tests: `python3 -B tests/tools/usb-batch-transfer.py`.

### 📄 Manifest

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

### 💻 Commands

Run from the project root with Fern closed and USB exported from Kobo Home. Replace the manifest path and batch name with the reviewed ones. A batch manifest is a per-session record: Git ignores `recovery/*-batch.json`, and the earlier sessions' manifests and one-off transfer scripts are kept locally under `private/records/`.

```sh
# 1. Preflight only. Writes nothing. Use --json to get live hashes for pinning.
python3 -B recovery/kobo-batch-transfer.py dry-run recovery/menu-redesign-batch.json --volume /Volumes/eReader

# 2. Full install, readback, rollback and readback on a temporary clone of the touched directories.
#    Reads the volume only. Add --inject-failure-after N to rehearse an interrupted transfer.
python3 -B recovery/kobo-batch-transfer.py rehearse recovery/menu-redesign-batch.json --from-volume /Volumes/eReader

# 3. Install. Saves preimages to private/<batch>/, transfers once and reads back.
python3 -B recovery/kobo-batch-transfer.py install recovery/menu-redesign-batch.json --volume /Volumes/eReader

# 4. After install, unmount and remount, then recheck against the plan; again after any later reconnect.
#    Read-only. Writes nothing.
python3 -B recovery/kobo-batch-transfer.py verify private/menu-redesign-20261210 --volume /Volumes/eReader

# 5. Exact rollback with readback.
python3 -B recovery/kobo-batch-transfer.py rollback private/menu-redesign-20261210 --volume /Volumes/eReader

# 6. After a rollback (unmount and remount first), or after any later reconnect: read-only check
#    that the device matches the state saved before install. Writes nothing.
python3 -B recovery/kobo-batch-transfer.py verify-restored private/menu-redesign-20261210 --volume /Volumes/eReader
```

**Why remount before `verify`.** Install readback can come from the Mac's cache, and a new file can lose its name to a duplicate 8.3 short name (see [What install and rollback record and verify](#-what-install-and-rollback-record-and-verify) below; this happened on December 9 to a theme menu file). The tool overwrites replaced files in place, but new files still need new entries.

Each action accepts only its own options and rejects any others. `verify` and `verify-restored` exit with 0 when everything matches. They exit with 1 on a payload mismatch: a shipped or verify-only file with the wrong hash or mode, a missing created directory or a leftover temporary file. They also exit with 1 when the volume is lost or another error stops the check, so read the message before acting on the code. They exit with 3 when the payload matches and only AppleDouble metadata differs. macOS can rewrite those `._*` entries after a reconnect, and KOReader ignores them, so drift alone is no reason to undo the change. When `verify` fails because the device matches the pre-install state, it says the batch was rolled back and points to `verify-restored`. If the volume disappears during either check, the tool says so and asks for a rerun instead of listing missing files.

`rollback`, `verify` and `verify-restored` compare the device only with what install recorded: the `.kobo/version` hash and the `.adds/koreader/git-rev` hash. The manifest's `device` pins apply only to install preflight. If a batch ships `git-rev` itself, `git-rev` is checked like the batch's other files, not as identity: other bytes there, such as a torn write, make rollback refuse that file until `--force` is given. A later firmware or KOReader update makes these actions refuse until `--accept-identity-change` is passed. A changed `.kobo/version` is accepted only if its serial and model fields still match the recorded device. `verify` and `verify-restored` print the accepted change and write nothing. The rollback receipt records it.

For a real volume the tool requires a mounted, external USB disk according to `diskutil`, a record under `private/`, a `device` block and source pins. `rehearse` runs without the `device` block or source pins and prints what a real volume would refuse. `--fake-volume` is for test directories. It refuses any path that falls under `/Volumes` in any letter case, before or after resolving symlinks, a mount point, and any directory on an external USB disk.

### 🧾 What install and rollback record and verify

Before the first device write, install creates `private/<batch>/` (mode 0700). It contains:

- `preimage.json`: bytes, SHA-256, mode and timestamps of every destination, absent paths, the directories that will be created, and each AppleDouble entry
- `preimage/files/` and `preimage/appledouble/`: the exact original bytes
- `plan.json`: the intended hash and mode for each path, the verify-only hashes, the manifest hash, and for each Git repository that supplies a source (the main project and each checkout under `forks/`) its HEAD, branch, whether it has uncommitted changes, and the status of each shipped source
- `manifest.json`: a copy of the manifest

A record is never reused. If an earlier install of the same batch failed and its auto-rollback was verified, stopped before writing to the device, or was rolled back with a verified readback, install moves the old record aside to `private/<batch>.attempt-<time>/` and starts a new one. The manifest stays unchanged. Any other existing record blocks the install, and the message prints the `rollback` command for it. This includes a retry whose preflight fails because an interrupted install left files on the device; the message lists those files and names the record. A verified rollback receipt unblocks a record even when its `install-receipt.json` is missing. When the device already matches the pre-install state, that rollback is a verified no-op whose receipt lets install run again. `verify-restored` writes no receipt, so it does not unblock.

An existing file is overwritten in place and a new file is created under its final name, with no temporary file or rename. Every new FAT directory entry gets an 8.3 short name, and macOS's msdos driver can reuse one that another entry in the same directory already holds; macOS does not notice. The Kobo's fsck does: it renames one of the pair to `FSCK0000.NNN` and drops its long name, so the file disappears under its real name. Overwriting in place keeps a replaced file's entry and short name. A new file still needs a new entry. If `verify` finds a file missing and an `FSCK*` entry beside it holds the same bytes, it says so. Files and directories are flushed with `F_FULLFSYNC`, falling back to `fsync`. After a flush the tool removes any new `._*` entries and restores the original ones. It repeats this until the state is stable. Readback checks every SHA-256 and mode, the verify-only files, the AppleDouble set, the created directories and the absence of temporary files. The result goes to `install-receipt.json`. An `installed` status means the Mac read back the expected bytes, which may come from its cache. Only a remount (or a later reconnect) followed by `verify` proves the data reached the medium.

If any step fails, install rolls back automatically. The error message states whether that rollback was verified or failed, gives the record path, and prints the next command. After a verified auto-rollback nothing else is needed, and the same install command can be run again. If the volume disappears, for example after the cable is pulled, the tool says so instead of reporting a missing file. It skips the auto-rollback and tells the operator to reconnect, run `verify`, and run `rollback` if `verify` fails. A passing `verify` means the install is complete and can stay. After a cable pull or a torn write, a file can hold bytes that match neither its original nor the installed version. Rollback then refuses and names the file with its live, original and installed hashes until `--force` is given. When the auto-rollback was refused for this reason, the printed next step is the `rollback --force` command. `--force` saves those live bytes and their mode to `displaced-*` before restoring the original. A destination left absent by a torn rename is restored without `--force`, because nothing live can be lost.

Rollback checks the saved preimages against their hashes and confirms the device identity. It accepts each live file in its original state, its installed state, or absent. Anything else is refused unless `--force` is passed. Before rollback or install overwrites or deletes anything on the volume, the live bytes and mode go to `private/<batch>/displaced-<action>-<time>/`, indexed by `displaced.json`. This covers files, temporary files and AppleDouble entries. On FAT, macOS itself drops or replaces `._<name>` when `<name>` is replaced or removed, so a `._<name>` that differs from the recorded one is saved before that step. Rollback restores originals with their mode and timestamps, deletes added files and removes the directories the batch created, deepest first. A `.DS_Store` or `._*` entry in a created directory counts as metadata and is removed with it. A created directory that still holds other files from outside the batch stays in place along with its `._*` entries. Rollback still finishes restoring every other path and the AppleDouble state, then reports the directory and records `incomplete`. Move the foreign files away and run rollback again. It also restores the bytes, mode and modification time of every recorded AppleDouble entry; FAT stores modification times in 2-second steps and access times by date only, so only the recorded values round-trip.

Each run writes a `rollback-receipt-<time>.json` that lists every change. If the volume disappears or the run is interrupted, the receipt records `interrupted` and the changes made so far. Reconnect and run rollback again. When the device already matches the pre-install state, rollback changes nothing and says so. `verify-restored` checks the same state without writing.

The host rehearsal clones the touched directories and the root `._.adds` entries, and simulates macOS adding `._*` entries for each written file and its directory. It requires every cloned path to match its bytes, mode and file mtime after rollback. The host tests use plain directories. With `KOBO_BATCH_FAT_TEST=1` they also create, mount and detach a FAT32 disk image with `hdiutil` and run install, remount, verify, rollback, a forced detach in the middle of an install, of dry-run and install preflight, of `verify` and of `verify-restored`, the saving of drifted `._*` companions, and a retry after a verified auto-rollback on it. Two of those tests use the image's mount point as the volume, so the root `._.adds` handling and the unmount check run on a real mount.

## 🚧 Known issue: Connect prompt missing after Exit

On December 8, plugging in after a normal Exit to Kobo Home twice gave no Connect prompt until a restart. Live inspection showed the kernel reporting the cable (USB=1, SDP=1) while the firmware's saved plug state still read `remove`, so the fault is in hardware-event delivery, not cable detection. Running the stock plug handler once brought the prompt back, but macOS then saw the USB device with no disk. Paused audio processes that outlived Exit were also found holding files on onboard storage. After Fern began cleaning those up on Exit, USB worked normally in the next session; whether they caused the failure is unconfirmed. The [entry-script patch](../patches/koreader-v2026.07.1-monza-entry.patch) hands the hardware-event FIFO over to the firmware backlog while Fern runs, so Home can replay queued events after Exit.

If it recurs:

1. Leave Kobo Home running; don't restart yet.
2. Over local SSH, compare the cable state (`/sys/class/extcon/extcon0/state`), the saved plug state (`/run/kobo/udev/plug`), the hardware-event FIFO and the holder of its lock.
3. Record the cable, the Home prompt, a macOS block device and a mounted volume as separate results.
4. To transfer anyway, unplug USB and use the pinned Wi-Fi SSH alias.
5. As a fallback, install the prepared [USB connect entry](../nickelmenu/usb-recovery/README.md). It passed simulated tests only and is probably not installed (see its notes). A visible Connect prompt and a disk on the Mac are separate outcomes, and the entry declines to interrupt a USB session that is already active.
