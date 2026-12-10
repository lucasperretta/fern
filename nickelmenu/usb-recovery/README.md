# 🔌 Conditional USB connect button

Prepared for the Libra Colour 390, firmware 6.0.279225 and Qt6 NickelMenu fork-v1.5. Not installed: the device install records do not include `.adds/nm/usb-connect` (confirm on the device). Install it only if the Connect prompt goes missing again after leaving Fern for Kobo Home; see the [USB known issue](../../docs/usb.md#-known-issue-connect-prompt-missing-after-exit). It has passed simulated tests only, no hardware test.

| File | Installation path if the failure recurs |
| --- | --- |
| usb-connect | /mnt/onboard/.adds/nm/usb-connect |
| control.sh | /mnt/onboard/.adds/usb-connect/control.sh |

Both paths are new. Check they are unused before copying and read back their hashes after installation. To remove the button, remove those two files. NickelMenu runs the script with /bin/sh.

## 🔎 What happens when tapped

At Kobo Home, with the data cable still attached and the ordinary prompt absent, tap **USB connect** once. The helper reads /sys/class/extcon/extcon0/state and /run/kobo/udev/plug. Its guards require a physical SDP or CDP data connection, writable onboard storage, an idle USB gadget and a clear firmware event queue and lock.

- If the firmware saved **remove**, the helper verifies Nickel holds its current event FIFO for reading. It passes the observed, filtered extcon flags to the firmware's own /usr/libexec/nickel/udev-plug.sh. This is the operation that previously restored the prompt on hardware. The stock handler updates its saved state and emits one notification.
- If the firmware already saved **add**, replaying the same state has no effect. The button invokes NickelMenu's Qt6 force_usb_connection action. The pinned source calls PlugWorkflowManager::plugged(). The actual firmware exports both required functions and calls usbPlugAllowed() before continuing. Whether an already detected cable then produces another prompt still needs a recurrence on the device. [Qt6 action implementation](https://github.com/nicoverbruggen/NickelMenu/blob/fork-v1.5/src/action_cc.cc#L658-L670)

The candidate preserves ordinary confirmation and declines when AutoUsbGadget is enabled. Confirm the dialog, USB enumeration, appearance of a Mac block device, and /Volumes/eReader mounting as separate results. A previously accepted connection with an active controller or LUN is outside this button's scope. The previous prompt recovery produced USB/SCSI enumeration without a disk.

## 🧪 Local checks

Set `KOBO_STOCK_NICKEL_HELPERS` to the extracted firmware's `usr/libexec/nickel` directory and run `python3 -B test-control.py` here. The tests use the extracted, pinned stock firmware shell scripts, a local FIFO and an isolated filesystem. They simulate the native menu call. All seven tests passed. No device connection or live event was used.

The firmware helper uses an asynchronous FIFO notification. A cable can still move or a genuine firmware event can arrive between checks. The candidate leaves deduplication, native permission checks, storage unmounting and export to the firmware.
