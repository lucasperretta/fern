---
name: fern-device
description: Reach a Kobo Libra Colour for Fern development, over USB or on-demand SSH, and copy a reviewed set of development files to it with exact rollback. Use when a task needs to read from or write to a real device. Not for installing a released package (that is fern-install).
---

# 🔌 Device access for development

This is the generic version. It has no addresses, keys or names: use the values of the device you were given, and keep them out of Git, logs and reports. If the human you're working for has their own access notes, follow those.

## ✋ Before anything

- **Who and consent.** `AGENTS.md` (Device installs) says who may reach a Kobo and when a write has consent. Reading needs no consent beyond the owner connecting the device for you.
- **Review first.** Before each install, a fresh reviewer compares every file you will ship with the bytes now installed on the device.
- **Identify the device.** Read `.kobo/version`: field 3 is the firmware (expect `6.0.`), field 6 the model (ends in `390` for the Libra Colour). Field 1 is the serial number: never print or record it.
- **One session.** Before writing any manifest, gather every ready, approved change: they all go into this one USB session instead of one install at a time.
- **Fern closed.** Copy only with the reader closed and the Kobo in USB mode, or from Kobo Home over SSH.

## 🔗 USB

1. Look for a mounted volume that contains `.kobo/version` (macOS `/Volumes/<name>`, Linux `/media/<user>/<name>` or `/run/media/<user>/<name>`, a drive letter on Windows). If one is mounted, use it.
2. Only if none is mounted, ask the human to plug in the cable and tap **Connect** on the Kobo, with one question and two answers: "I tapped Connect" or "I'm back at Kobo Home, retry". Don't proceed on silence. Then confirm the volume is mounted before you rely on it.
3. Write only with `recovery/kobo-batch-transfer.py`: it saves exact backups under `private/<batch>/` (ignored by Git), reads back, verifies and rolls back. It never mounts, ejects or prompts. Write its manifest as [Manifest](../../../docs/usb.md#-manifest) in `docs/usb.md` describes: list files one by one and pin the expected current hash of each file you replace. Its actions (`dry-run`, `rehearse`, `install`, `verify`, `rollback`, `verify-restored`) are under [Commands](../../../docs/usb.md#-commands) there; `--help` lists them too.
4. For each batch in the session: `dry-run`, then `install` (which reads back), unmount and remount the volume, then `verify`. When every batch verifies, eject and confirm the eject succeeded. The human unplugs.

## 🔑 SSH on demand

`ssh/` and `patches/2-local-ssh.lua` add a menu entry that starts a key-only SSH server on port 2222 and stops it again. Setup is in [docs/development.md](../../../docs/development.md#-ssh-on-demand).

- The human starts it on the device (**SSH access → Start SSH** in Fern, under Settings → Connections or the Tools menu, or the NickelMenu entry on Kobo Home), with Wi-Fi on.
- Connect only with a dedicated key and a pinned host key. Check the host key the first time. If the address changed, confirm it is the same device before you trust it.
- Closing the last client lets the Kobo sleep again. Stop the server when you are done.
- SSH reaches the system partition. Change nothing there except in an install step the owner consented to (`AGENTS.md`, Device installs).

## ✅ After a write

- Call it installed only after `verify` passes on the remounted volume; what it still needs is a device test, as `AGENTS.md` (Tests and visual parity) describes.
- `.adds/koreader/crash.log` and `.adds/kobo-launch/wifi-launch.trace` help diagnose a problem. They contain network state: read them, don't share them, and never copy serials, network names or addresses into the repo.

## ⛔ Never

- Format, repartition or repair the drive, write a `KoboRoot.tgz`, or start a firmware update or factory reset.
- Touch `KoboReader.sqlite`, the user's books or their `.sdr` folders.

## 🔄 Keeping this skill current

When the access procedure or the project path changes, update this skill. The maintainer's own copy, with their device's details, is private and is updated with it.
