# 🧭 Firmware and launcher

Fern is KOReader v2026.07.1 on firmware 6.0.279225, opened from the **Fern** tab at Kobo Home, which runs the `▤ Fern` entry of the Qt6 NickelMenu fork (see [the NickelMenu fork notes](nickelmenu-fork.md)). The KOReader installer set the Kobo library scanner to exclude hidden app folders. Current components and pins are in the [customization inventory](../KOBO-CUSTOMIZATIONS.md); NickelHome is pinned below, under Minimal Kobo Home. The Fern tab's config is `.adds/nm/options-ui`, a name kept from when the tab was called Options, then Apps; to undo the tab, follow the NickelMenu fork rollback rather than deleting that file. The December 8 trial that led to the two fixes below, and the tab's earlier history, are in the maintainer's private records.

## 📥 Base install

The base is the official `koreader-kobov5-v2026.07.1.zip`, SHA-256 `b20ec657a4abe745994590b7b1233c692909b8f4b4160643a4bd453622aba1e6`, from the [release assets](https://github.com/koreader/koreader/releases/expanded_assets/v2026.07.1). Only its `koreader/` directory is installed, under `.adds/koreader/`; the first install matched all 1,044 files byte for byte. The USB configuration gained the upstream `[FeatureSettings]` / `ExcludeSyncFolders` rule before the reader was added. [Manual install guide](https://github.com/koreader/koreader/wiki/Installation-on-Kobo-devices#alternative-manual-installation-method-based-on-nickelmenu)

## 🧪 Exit and sleep fixes

Stock KOReader on this firmware has two faults, both confirmed on this unit before any plugin was added:

- **Exit to Home hangs.** A normal Exit left an endless loading screen until a power-button restart. Others report the same on this firmware ([KOReader issue](https://github.com/koreader/koreader/issues/16484), [Nickelite hardware test](https://github.com/open-source-arena/Nickelite/blob/main/docs/feature-matrix.md)); the root cause is unconfirmed. The [launcher diff](../patches/koreader-v2026.07.1-monza-exit.patch) applies to stock `.adds/koreader/nickel.sh`. On the branded product `monzaKobo`, firmware 6.0.279225, with the modern hardware-event helper, it stops its own animation process, uses the firmware's Nickel environment, reuses surviving services and starts Home with queued hardware events replayed. It leaves the OS startup files alone. With it, **Exit → Exit** returns directly to Home (exit code 0, then the patched Home startup marker in the log). Stock script SHA-256 `08afdc4674714739a56a4ef9f36d92dd56ba7abdd32cf136f8b5bb791edd91df`; patched `d69ac39a203d44086a36860db7587d1ae0ab5db40538f3ebd23522bc22907681`.
- **Sleep never happens.** Unplugged, KOReader read 0% and charging while Home read 99%, so its MTK suspend logic skipped every request. The cause is the battery interface rename documented upstream for this model and firmware ([battery issue](https://github.com/koreader/koreader/issues/16422), [upstream fix and user-patch tests](https://github.com/koreader/koreader/pull/16423)). The [late user patch](../patches/2-kobo-fw6-battery.lua) in `.adds/koreader/patches/` switches the percentage and charging-status files on Kobo_monza only if both old files are absent and the replacement gives a valid reading. It invalidates cached capacity and refreshes the charging LED through KOReader's existing setting. The stock charging guard stays on. With it, a timed test reached suspend-to-RAM and returned normally.

**Rollback and updates.** The battery patch can be removed on its own. To undo the exit change, restore `koreader/nickel.sh` from the pinned release package or reverse the diff. On a new KOReader release, compare upstream behavior first and test normal exit and sleep separately. Both are local patches (one to a shipped script, one user patch); no upstream fork exists.

## 🔑 Root access

SSH access is covered in [local SSH](local-ssh.md).

## 🔧 Entry-script revision for Bluetooth and USB

The local `.adds/koreader/koreader.sh` patch is separate from the earlier `nickel.sh` return fix. Apply [the entry diff](../patches/koreader-v2026.07.1-monza-entry.patch) to the pinned v2026.07.1 release with `patch -p1` and retain execute permissions. Original SHA-256 `bb33c29c88ed982f2b7a8620ad0d3dbb42973693319be2b1961c70decde7c3b8`; deployed SHA-256 `ab512f4d0609e8376944933682a368d5c7b61a66fd9cd26c4ffefb450b15dedc`. Reverse the diff or restore this single file from the archive for rollback. Eleven modeled firmware, radio and USB event cases passed, and the USB Connect prompt after Exit passed its device retest on December 9 (see the known issue in [USB](usb.md)). See [Bluetooth](audio-bluetooth.md).

## 🏠 Minimal Kobo Home

Kobo Home uses NickelHome v0.7 with the default minimal layout. It hides the two rotating Home slots (store promotions including *Coming soon*, plus personal suggestions in the same slots) and the bottom notices. The current read and My Books stay available when the library contains a book. The mod affects stock Kobo Home. It is an upstream add-on separate from NickelMenu and the Fern user patches. The author marks firmware 6 support experimental. [Upstream settings and compatibility](https://github.com/nicoverbruggen/NickelHome/blob/v0.7/README.md)

Use the Qt6 `Kobo.tgz` from the [v0.7 release](https://github.com/nicoverbruggen/NickelHome/releases/tag/v0.7). Its SHA-256 is `77bfd0d933f6c3312bb394ccd0a7d6207be88a02748504e2ab42165ed42fddff`. The only archive member is `imageformats/libnickelhome.so`, SHA-256 `d6d8b4b1b38e18779be040dbd51067f1538fc8cfa17f6aadf855389d0f722991`. On this firmware the native boot updater reads `.kobo/Kobo.tgz`. Copy it there, read it back and restart normally. After the restart, check that the updater consumed the package, the installed library matches the release hash, and the running Nickel process loaded it (the boot log reports `enabled=1`).

To adjust the layout, edit `.adds/nickel-home/config` and reboot. Set `nhm_enabled:0` to disable it. To uninstall, create `.adds/nickel-home/uninstall-now` and reboot. Check that the mod library is gone. The existing NickelMenu launcher and its SSH entries are independent.

## 📶 Wi-Fi before launch

The `▤ Fern` entry enables Bluetooth and, unless Wi-Fi was turned off in Fern, Nickel's Wi-Fi, then waits briefly for a connection before starting Fern. The current behavior (`wifi.py --keep-off`), its timings and its tests are in [Wi-Fi radio power and recovery](wifi-radio.md#-what-fern-does).

## ⏳ Opening message

The entry's last line, `chain_success:dbg_toast:Opening Fern…`, asks Kobo Home for its own short message (about 1.5 seconds) once the launch step has started. It runs after that step, so it adds no wait and changes no order, and Kobo Home removes it by itself. If the launch step fails, the message is not shown and NickelMenu's error dialog appears as before. [tests/radio/launcher.py](../tests/radio/launcher.py) checks this against a model of NickelMenu's chain runner.

A sign drawn straight on the screen with KOReader's `fbink`, kept until Fern's first screen, was not used. Kobo Home does not know about such a drawing, so it would stay on Home whenever the launch stops before Home closes, for example when the entry script stays in Home while Home is still replaying hardware events.

## 🗃️ Files Kobo Home passes on

Each start of Kobo Home opens 17 files that it doesn't mark to close when it starts another program: 7 of its web browser part, 7 sockets, 2 pipes and a watcher. Two of the sockets lead to the speech service (`speech-dispatcher`); none was seen to lead to Bluetooth, sound or the system bus. The launcher, Fern and the **Exit** script passed them on, so each trip between Kobo Home and Fern added a set: on December 25, 2026, Kobo Home passed on 343 after 20 starts. The limit is 4,096 files, but KOReader's touch and button code has room for file numbers up to 1,023 and doesn't check them. What happens past that was not tried.

- **What the launcher does.** The last step of the `▤ Fern` entry before Fern starts closes every inherited file except input, output and errors (0, 1 and 2). It comes after the Bluetooth and Wi-Fi helpers. Kobo Home's own files stay open, and the **Exit** script is unchanged.
- **The guard before it.** The step first tries, in a shell of its own, whether the shell can close a file numbered 10 or more. The Kobo's shell can. One that can't, such as `dash`, would end there, so the step is skipped and Fern opens with the files, as before.
- **What remains.** Kobo Home leaves one `wmt_launcher` process behind at each start, with copies of the files open at that moment. With the step, each should hold one set instead of all earlier ones; they still end only at a restart of the Kobo.
- **Tested.** [tests/radio/launcher.py](../tests/radio/launcher.py) runs the whole command with real inherited files, pipes and sockets. It also ran once in BusyBox 1.38 on an emulated 32-bit ARM Linux, with up to 341 files. Not yet tried on a Kobo.
- **Rollback.** If Fern doesn't open, Kobo Home stays. Put the earlier `.adds/nm/koreader` back over USB or SSH and tap **Fern** again: NickelMenu reads the file anew at the tap. If Fern opened and something else is wrong, use **Exit** first, and restart the Kobo after the file is back.

## 🔄 Startup rotation

The Fern entry uses Kobo Home's on-screen rotation for its first screen, including inverted portrait and both landscapes. The matching NickelMenu build captures the rotation before the launch chain runs. The [KOReader patch](../patches/koreader-v2026.07.1-home-rotation.patch) applies it before layout and consumes it on the first Home or reader view. A restart within Fern uses Fern's normal rotation settings. If Kobo Home reports no rotation (seen once after an unplanned restart), the entry opens Fern anyway, in Fern's own rotation; builds before `fern.12`, including Fern 0.2's, refused to launch with "Could not read the Kobo Home screen orientation".
