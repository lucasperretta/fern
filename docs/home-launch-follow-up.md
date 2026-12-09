# 📖 Home repair, rounded presses and launch trace

## ✅ December 9 short-filename Home repair

On the first remount after the nine-file transfer, 186 of 187 recorded paths matched. The long runtime name `storyteller-home/StorytellerHomeSearch.lua` was missing again. `FSCK0000.003` had the same SHA-256 as the canonical Search module, and Fern reported that Storyteller Home could not load. This explains why the footer and popup redraw were still missing. The cause of the filename loss remains open.

The four-file follow-up at `f0f22d5` installed `STHOME/SEARCH.LUA`, `STHOME/BOOKACT.LUA` and the two loaders. Each loader tries its existing module path first and uses the short copy on file absence. The long Search path was absent before transfer and remains absent as expected. The long Book Actions path matched the canonical bytes. Neither loader uses an FSCK entry.

The installer checked the original Kobo identity, model 390, firmware 6.0.279225 and KOReader v2026.07.1. All four outputs matched the pinned transfer manifest (a local record, `private/records/home-stability-transfer.tsv`) and mode `0700`. The full readback matched 191 present files and four expected absences. A separate comparison verified all 47 patch AppleDouble and FSCK entries by hash and mode, including all four recovered files. The three transfer-created AppleDouble names under and alongside `STHOME` were absent on readback. macOS ejected the disk.

The independent ARM review covered the legacy preference, either or both missing filenames, existing invalid modules, the footer controls and popup redraw. The installer and rollback also passed on a disposable macOS FAT16 volume, including detach and remount, recovery of missing and changed loader sidecars, and rejection of an existing `._STHOME`. On the physical Kobo, only the USB installation is verified. Post-launch persistence, touch and e-ink results are pending.

### 🔧 Regenerate the deployed copies when updating Home

Keep the editable modules under `patches/storyteller-home/`. From the same pinned revision as the loaders, generate byte copies of `StorytellerHomeSearch.lua` as `STHOME/SEARCH.LUA` and `StorytellerBookActions.lua` as `STHOME/BOOKACT.LUA` in the deployment payload. Refresh the transfer pins when updating either module. Verify both short copies against the manifest and verify any installed long copy against the same canonical source. The current SHA-256 pins are:

| Fallback | SHA-256 |
|---|---|
| `STHOME/SEARCH.LUA` | `a36873c1c542fe354325b0f1434aae2dc3027eadf590d1cb832d2bef1236143b` |
| `STHOME/BOOKACT.LUA` | `2d054a212130833daece2de44073b9e0c0c806f266f1f2408f5fc1e27c065e82` |

### 📶 Latest saved Wi-Fi trace

The private `after-app-6spk8te5` snapshot shows `wlan0` and the supplicant socket absent from the first sample after the native action chain, throughout the eight-second probe, and before and after Nickel shutdown. Fern recorded `cleanup=false`. In the separate manual attempt, both writes to `/dev/wmtWifi` returned EIO before an interface appeared. The trace does not contain the individual native action or kernel driver result. The four-file Home transfer adds no radio fix. The saved trace matched the mounted copy before eject.

### 🧪 One physical session

1. In **native Kobo Home**, with the headphones idle, turn on Wi-Fi using the stock control. Note whether the network list populates and the saved network connects. If it joins, leave Wi-Fi on and open **Apps → KOReader** once. If native Wi-Fi fails, open Fern once offline to check Home.
2. Check that **Sort, Cloud and Sync** appear in the footer. Open **Screen settings**, briefly press and release a rounded control, then close the popup and check that the covers redraw without an afterimage. Opening the Sync menu is sufficient. Leave the sync action untouched.
3. Exit to Kobo Home, reconnect USB and tap **Connect** before launching Fern again. Capture the trace first using the command below. Check all four runtime hashes, the long Search and three new sidecar absences, the four recovered file hashes and the new crash-log segment for the Home integration warning.

### ↩️ Roll back the four-file follow-up

The owner-only `private/home-stability-20261209/` holds the two actual loader preimages, their two AppleDouble files, the absence list, manifest, device identity, readbacks and eject confirmation. With Fern closed and USB exported from Kobo Home, run from the canonical project root:

```sh
python3 -B private/records/home-stability-transfer.py restore /Volumes/eReader private/home-stability-20261209 --previous private/home-trace-20261209
```

This returns the device to the observed baseline with the long Search path missing. The script verifies the restored loaders, sidecars, recovery files and expected absences. Eject after verified readback. To check the current installation on a later USB mount, replace `restore` with `verify`.


## ✅ December 9 USB transfer

The Kobo Libra Colour identified itself as model 390 with firmware 6.0.279225 and KOReader v2026.07.1. One USB transfer installed the nine reviewed files. An independent readback verified the 181 known paths, plus three diagnostic paths beyond that audit. All nine targets had the expected mode `0700`. The three `FSCK` entries kept their original bytes and modes. macOS confirmed safe eject.

| Component | Installed source |
|---|---|
| Home restore | `ba184a2` · `StorytellerBookActions.lua` and `StorytellerHomeSearch.lua` |
| Rounded popup presses | `bd5a7954ad333854be00b7b83b3f735348e432fd` · [rounded feedback patch](../patches/rounded-button-feedback.patch) |
| Startup diagnostics | `e91df40bc1b26b0b82fbc687737dac018f9267de` · [KOReader trace patch](../patches/koreader-v2026.07.1-wifi-launch-trace.patch), [native helper](../nickelmenu/wifi.py) and [Apps entry](../nickelmenu/koreader) |

Both Home modules were absent under their runtime names. Their counterparts under `FSCK0000.000` and `FSCK0000.001` matched the canonical files. The Home initializer had stopped before registering Sort, Cloud, Sync and the popup-close refresh. With the two names restored, the ARM fixture drew and tapped all three controls. The Screen settings comparison sent one dithered full-panel refresh after closing the popup. The rounded press fixture used the installed FrameContainer geometry and passed Light, Dark, inversion, clipping, release and scroll checks with the existing 24% shading. Physical results are pending.

The Wi-Fi trace is diagnostic. It samples native startup, both sides of the Nickel shutdown wait, and the reader's startup and existing Wi-Fi path. An IPv4 value of `1` records an address on the interface. Association, a default route and internet reachability require separate evidence. The trace adds no retry or radio change. The transfer made no device settings changes.

## 🔎 Capture on the next USB mount

From the Kobo project root, run:

```sh
python3 -B private/records/capture.py after-app
```

The capture script, a local untracked file, copies the first 4 KiB of `.adds/kobo-launch/wifi-launch.trace` before reading the crash log or settings. It writes an owner-only snapshot in `private/wifi-launch-captures/`. The original crash log can contain personal data. The settings summary contains only `wifi_was_on` and `auto_restore_wifi`. Read the native, pre- and post-Nickel, and reader startup rows in sequence.

## ↩️ Original nine-file transfer rollback

The manifest, baseline audit and transfer tool are local, untracked session records under `private/records/`. The manifest (`home-trace-transfer.tsv`) pins the nine target names, preimage and final SHA-256 hashes, and modes. The baseline audit (`home-trace-audit.tsv`) covers 181 paths. The owner-only `private/home-trace-20261209/` directory holds the seven original byte streams with their original modes, the two absent names, the preflight and final readbacks, and a digest of the device identity.

With Fern closed and USB mounted, run this from the Kobo project root:

```sh
python3 -B private/records/home-trace-transfer.py restore /Volumes/eReader private/home-trace-20261209
```

The transfer tool verifies device identity and each of the nine live hashes and modes. It restores the seven originals, removes the two additions, verifies readback, and preserves the FSCK entries. A host rehearsal verified install, rollback, and recovery from an injected post-write failure. Capture the diagnostic trace privately before removing it separately if desired. Eject after verification.
