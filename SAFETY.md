# ⚠️ Safety and your device

Fern changes software on your Kobo. Read this page before you install.

## What an install touches

- **User storage (`.adds/`).** Most of Fern lives here: KOReader patches, plugin files, icons and the launcher. These are ordinary files on the USB volume. You can copy them back.
- **KOReader itself.** Eleven files of the KOReader v2026.07.1 install are replaced by patched copies and two files are added. Reinstalling the stock KOReader ZIP restores them.
- **The Kobo's system partition.** `.kobo/Kobo.tgz` is a firmware-style update package. On the next restart the Kobo unpacks it into its system partition. Fern uses it for one library, the NickelMenu build that adds the Fern tab. This is the same mechanism NickelMenu and other Kobo mods use, and it is the part of the install you cannot undo by deleting a file over USB.
- **Nothing else.** Fern does not replace the Kobo firmware, the bootloader or the Kobo reading app. Your Kobo account, purchases and library stay as they are.

## Before you install

1. **Check your device.** Fern is compatible with the Kobo Libra Colour on firmware 6.0.x. On any other model or firmware, expect fewer features and things that break; see [compatibility](docs/compatibility.md).
2. **Back up.** Copy the whole `.adds/` folder and `.kobo/Kobo/Kobo eReader.conf` from the Kobo to your computer. Keep the stock KOReader ZIP and the stock NickelMenu `Kobo.tgz` you installed from.
3. **Charge the battery** above 50%, and never unplug during a copy. Eject before you pull the cable.

## If something goes wrong

- **Fern misbehaves.** Restore your `.adds/` backup, or follow [Rollback](docs/install.md#-rollback).
- **The Fern tab does not open the menu.** Remove the `tap_item` line from `.adds/nm/options-ui`. The next tap opens the NickelMenu list.
- **NickelMenu stops working, or the Kobo will not finish starting.** Power the Kobo off right as it starts to boot; NickelMenu's failsafe then removes itself. You can also create an empty file named `uninstall` in `.adds/nm/`.
- **Nothing helps.** A Kobo factory reset, as Kobo's own instructions describe it, removes Fern's files from the Kobo's storage. The NickelMenu library on the system partition can survive it; if the Fern tab or the NickelMenu list still appears, create the empty `uninstall` file described above. A reset also removes your books and settings from the device, so sign in and sync again afterwards.

## No warranty

Fern is a personal project, shared as it is. It is provided without warranty of any kind, as the [license](LICENSE) says in full. Modifying your e-reader may affect its warranty. You install and use Fern at your own risk.

Fern is not affiliated with KOReader, Kobo or Rakuten. Please do not ask them for support with a Fern install.
