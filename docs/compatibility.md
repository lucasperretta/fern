# 📱 Compatibility

**Compatible with:** Kobo Libra Colour (firmware 6.0.x)

Fern is built for that device. Most of it is KOReader user patches and a plugin, so parts of it should run wherever KOReader v2026.07.1 runs. Every other row is a forecast from the code, not a confirmed result.

| Device or platform | Expected support | What is missing, and why |
|---|---|---|
| **Kobo Libra Colour** · firmware 6.0.279225 | **Full** | Nothing. |
| **Kobo Libra Colour** · other 6.0.x builds | **Most features, known issues** | The launch fix, the clean return to Kobo Home, and the Wi-Fi and Bluetooth launch helpers are pinned to 6.0.279225 and switch off. Without them, Exit can hang as in stock KOReader. |
| **Kobo Clara Colour, Clara BW** · firmware 6.0.x | **Most features, known issues** | The firmware 6 fixes (battery reading, clean exit, Bluetooth power-on) are pinned to the Libra Colour and switch off. Without them, stock KOReader can show 0% battery, fail to sleep and hang on Exit. The Fern tab, menus, Home and theme should work. The Clara BW shows palettes in gray. |
| **Kobo on firmware 5.x** · Libra Colour, Clara Colour, Clara BW, Elipsa 2E | **Most features** | The Fern tab and the interface should work. Headphone handling is written for firmware 6, so Bluetooth may fall back to the plugin's stock path or not connect. |
| **Kobo on firmware 4.x** · Libra 2, Sage, Elipsa, Clara 2E and older | **Core features** | No Fern tab: Fern's NickelMenu build needs firmware 5.18 or 6.0. Stock NickelMenu can still start the reader from its menu. No whole-sentence pages: that renderer is built for KOReader's firmware 5 package. Kobos older than these four have no Bluetooth, so no narration. |
| **Kindle** (jailbroken), **PocketBook** | **Core features** | Menus, sheets, Home, theme and the battery indicator are plain user patches and should work. No Fern tab, launch helpers or whole-sentence pages; those are Kobo only. Narration uses the read-along plugin's own audio path for the platform, not Fern's **Choose a device** dialog. |
| **Android**, **Linux desktop** | **Core features** | Same as above, with narration through the system's audio. KOReader from F-Droid does not load user patches. |
| **reMarkable** | **Core features** | Interface only. The read-along plugin does not list reMarkable, so expect no narration. |
| Anything else, or another KOReader version | **Untested** | Fern's patches hook into KOReader v2026.07.1 and need a touchscreen. |

Outside the Libra Colour, skip the install package's replaced KOReader files and `.kobo/`: copy only the `patches`, `icons`, `assets` and `plugins` folders into your KOReader folder.

Running Fern on another device? [Open an issue](https://github.com/lucasperretta/fern/issues) with the model, firmware and what worked or broke, so this table can be corrected.
