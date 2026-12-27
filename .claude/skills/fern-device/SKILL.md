---
name: fern-device
description: Reach a Kobo Libra Colour for Fern development, over USB or on-demand SSH, and copy reviewed development files to it. Use when a task needs to read from or write to a real device. Not for a released package (fern-install).
---

# 🔌 Device access for development

Take addresses, keys and names from the device you were given or its owner's access notes. Keep them out of Git, logs and reports.

- **A released package:** `../fern-install/SKILL.md`, without remote login.
- **A first setup, or files by cable alone:** [USB](#-usb), with Fern closed, without remote login.
- **A development install, or any exit, restart or crash test of Fern:** [remote login](#-remote-login-steps).

## ✋ Before anything

- **Consent:** `AGENTS.md` (Device installs). Reading needs only that the owner connected the device for you.
- **Identify the device.** Read `.kobo/version`: field 3 is the firmware (expect `6.0.`), field 6 the model (ends in `390` for the Libra Colour). Field 1 is the serial number: never print or record it.
- **Build and copy committed files only.**
- **One session per Kobo** for every ready change the permission covers, unless one would spoil another's result.
- **Review before every install,** also when the code was reviewed: that review saw the code, this one sees what is staged and installed. Read the installed files once and save them under `private/` with hashes, model, firmware and time. A fresh reviewer compares every staged file with that copy and the reviewed version, never opening the Kobo. Missing or stale evidence stops the install. If no fresh reviewer can compare them, the install waits, also under a standing permission, unless the owner waives this check.
- **Mounted volumes.** In the public repo, never bypass Claude Code's prompt before a command touches one. The working repo has no such guard: check each command yourself.

## 🔗 USB

1. Look for a mounted volume that contains `.kobo/version` (macOS `/Volumes/<name>`, Linux `/media/<user>/<name>` or `/run/media/<user>/<name>`, a drive letter on Windows).
2. Only if none is mounted, ask the human to plug in the cable and tap **Connect** on the Kobo, with two answers: "I tapped Connect" or "I'm back at Kobo Home, retry".
3. Write only with `recovery/kobo-batch-transfer.py`: it backs up under `private/<batch>/`, reads back, verifies and rolls back. Write its [manifest](../../../docs/usb.md#-manifest) file by file and pin the expected current hash of each file you replace. Its actions: [Commands](../../../docs/usb.md#-commands).
4. Per batch: `dry-run`, then `install`, unmount and remount the volume, then `verify`. When the human needs the Kobo or no further install is expected, eject and confirm that it succeeded.

## 📡 Remote login steps

Use the development tools' own commands (in the owner's access notes), never a bare `kill` or a shell command. Without them, install by USB.

1. Check remote login afresh. Hold off sleep in Fern and Kobo Home.
2. Have a backup of the installed build. For an install, back up every file you replace, and compare it with the reviewed copy.
3. Set up the relaunch that brings Fern back on its own within a set time, and check it. Copy only while Fern is closed or restarting.
4. Read back and verify every copy. If Fern doesn't come back or a check fails, restore the backup at once.
5. Put sleep back and check remote login again.

## 🔑 SSH on demand

- [Set it up](../../../docs/development.md#-ssh-on-demand) once. The human starts it on the device (**SSH access → Start SSH** under Settings → Connections, or the NickelMenu entry on Kobo Home), with Wi-Fi on.
- Use a dedicated key and a pinned host key. Check the host key the first time, and the device itself if the address changed.
- Stop the server when you are done.

## ✅ After a write

- Call it installed only after `verify` (or the readback) passes. Tell the human which Kobo has it, what changed, what was checked and what wasn't.
- Test exit, sleep and battery separately from audio, and touch only when reported or affected.
- A temporary test comes off as its instructions say; a failed install is rolled back.
- `.adds/koreader/crash.log` and `.adds/kobo-launch/wifi-launch.trace` help diagnose a problem. They hold network state: never share or commit them.

## ⛔ Never

- Format, repartition or repair the drive, write a `KoboRoot.tgz`, or start a firmware update or factory reset.
- Touch `KoboReader.sqlite`, the user's books or their `.sdr` folders.
