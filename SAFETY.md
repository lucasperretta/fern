# ⚠️ Safety and your device

Fern changes software on your Kobo. Read this page before you install.

## What an install touches

- **User storage (`.adds/`).** Most of Fern lives here: KOReader patches, plugin files, icons and the launcher. These are ordinary files on the USB volume. You can copy them back.
- **KOReader itself.** Fern replaces fifteen files in KOReader v2026.07.1 and adds two. Reinstalling stock restores the fifteen but leaves the additions.
- **The Kobo's system partition.** `.kobo/Kobo.tgz` is a firmware-style update package. On the next restart the Kobo unpacks it into its system partition. Fern uses it for one library, the NickelMenu build that adds the Fern tab. This is the same mechanism NickelMenu and other Kobo mods use, and it is the part of the install you cannot undo by deleting a file over USB.
- **Nothing else.** Fern does not replace the Kobo firmware, the bootloader or the Kobo reading app. Your Kobo account, purchases and library stay as they are.

## Before you install

1. **Check your device.** Fern is compatible with the Kobo Libra Colour on firmware 6.0.x. On any other model or firmware, expect fewer features and things that break; see [compatibility](docs/compatibility.md).
2. **Back up.** Copy `.adds/` if present and `.kobo/Kobo/Kobo eReader.conf` into a new folder only you can access on your computer. Check the file count and SHA-256 hashes. Keep the backup and the packages you installed from.
3. **Charge the battery** above 50%, and never unplug during a copy. Eject before you pull the cable.

## If something goes wrong

- **Fern misbehaves.** Follow [Rollback](docs/install.md#-rollback) to undo only what the install changed.
- **The Fern tab does not open the menu.** Remove the `tap_item` line from `.adds/nm/options-ui`. The next tap opens the NickelMenu list.
- **NickelMenu stops working, or the Kobo will not finish starting.** Power the Kobo off right as it starts to boot; NickelMenu's failsafe then removes itself. You can also create an empty file named `uninstall` in `.adds/nm/`.
- **Before a factory reset**, make a separate backup of your books, their `.sdr` folders and your settings in a new folder only you can access. Verify the file count and each SHA-256 hash. Stop if you cannot back them up and verify them. A reset erases books and settings. You can download Storyteller books again.
- The NickelMenu library can survive a reset. If the Fern tab or NickelMenu list remains, use the empty `uninstall` file described above.

## No warranty

Fern is a personal project, shared as it is. It is provided without warranty of any kind, as the [license](LICENSE) says in full. Modifying your e-reader may affect its warranty. You install and use Fern at your own risk.

Fern is not affiliated with KOReader, Kobo or Rakuten. Please do not ask them for support with a Fern install.
