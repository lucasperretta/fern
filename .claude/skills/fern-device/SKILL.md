---
name: fern-device
description: Reach a Kobo Libra Colour for Fern development, over USB or on-demand SSH, and copy a reviewed set of development files to it with exact rollback. Use when a task needs to read from or write to a real device. Not for installing a released package (that is fern-install).
---

# Device access for development

This is the generic version. It has no addresses, keys or names: use the values of the device you were given, and keep them out of Git, logs and reports. If the human you're working for has their own access notes, follow those.

## Before anything

- **Consent.** Never write to a mounted Kobo without the explicit consent of the person who owns it, given for this transfer. Reading is fine once they connected it for you.
- **Identify the device.** Read `.kobo/version`: field 3 is the firmware (expect `6.0.`), field 6 the model (ends in `390` for the Libra Colour). Field 1 is the serial number: never print or record it.
- **Fern closed.** Copy only with the reader closed and the Kobo in USB mode, or from Kobo Home over SSH.

## USB

1. Ask the human to plug in the cable and tap **Connect** on the Kobo. Then ask one question with two answers: "I tapped Connect" or "I'm back at Kobo Home, retry". Don't proceed on silence.
2. Find the volume that contains `.kobo/version` (macOS `/Volumes/<name>`, Linux `/media/<user>/<name>` or `/run/media/<user>/<name>`, a drive letter on Windows). Confirm it is mounted before you rely on it.
3. Use the batch tool for every write:

   ```sh
   python3 -B recovery/kobo-batch-transfer.py --help
   python3 -B recovery/kobo-batch-transfer.py rehearse MANIFEST --from-volume VOLUME   # full cycle on a temporary clone
   python3 -B recovery/kobo-batch-transfer.py dry-run  MANIFEST --volume VOLUME        # preflight, writes nothing
   python3 -B recovery/kobo-batch-transfer.py install  MANIFEST --volume VOLUME        # save preimages, copy once, read back
   python3 -B recovery/kobo-batch-transfer.py verify   BATCH_DIR --volume VOLUME       # after eject and reconnect
   python3 -B recovery/kobo-batch-transfer.py rollback BATCH_DIR --volume VOLUME       # restore exactly
   ```

   It saves the exact files it replaces under `private/<batch>/`, which Git ignores. The tool never mounts, ejects or prompts.
4. List files one by one in the manifest. Pin the expected current hash of each file you replace.
5. Combine everything that is ready into one session. Keep the volume mounted until every pending install is read back, then eject and confirm the eject succeeded. The human unplugs.

## SSH on demand

`ssh/` and `patches/2-local-ssh.lua` add a menu entry that starts a key-only SSH server on port 2222 and stops it again. Setup is in [docs/development.md](../../../docs/development.md#-ssh-on-demand).

- The human starts it on the device (**Tools → SSH access → Start SSH** in Fern, or the NickelMenu entry on Kobo Home), with Wi-Fi on.
- Connect only with a dedicated key and a pinned host key. Check the host key the first time. If the address changed, confirm it is the same device before you trust it.
- Closing the last client lets the Kobo sleep again. Stop the server when you are done.
- SSH reaches the system partition. Change nothing there unless the task and the owner's consent say so.

## After a write

- Read back and compare hashes before you call it installed.
- "Installed and read back" is not "works". Give the human the shortest test to run on the device and the evidence to report, then record what they saw.
- `.adds/koreader/crash.log` and `.adds/kobo-launch/wifi-launch.trace` help diagnose a problem. They contain network state: read them, don't share them, and never copy serials, network names or addresses into the repo.

## Never

- Format, repartition or repair the drive, write a `KoboRoot.tgz`, or start a firmware update or factory reset.
- Touch `KoboReader.sqlite`, the user's books or their `.sdr` folders.
- Report a simulation, a render or a readback as a device test.
