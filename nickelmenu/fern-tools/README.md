# 🧰 Fern tools for the long-press list

Status: installed on the Kobo in the December 9 batches (`.adds/nm/tools` and `.adds/fern-tools/tools.sh`): the five core rows plus Fern safe mode, Clear Fern page cache and Save menu log. The [device checks](#-device-checks-before-relying-on-it) below are pending.

Extra entries for the NickelMenu list that opens when you hold the **Fern** tab on Kobo Home. Target: Libra Colour, firmware 6.0.279225, NickelMenu fork-v1.5 (Qt6, Fern build).

| File | Purpose | Install path |
|---|---|---|
| [tools](tools) | The menu entries, in NickelMenu syntax | `.adds/nm/tools` |
| [tools.sh](tools.sh) | Helper for Device info, the two-tap confirmation and three optional tools | `.adds/fern-tools/tools.sh` |
| [test-tools.py](test-tools.py) | Mac checks for the helper on a throwaway fake device tree | not installed |

## ✅ Entries

Five core rows. With the three optional rows that are switched on and the three other entries (▤ Fern, ▶ Start SSH, ■ Stop SSH), the list has 11 rows.

| Label | Symbol | What it does | Action | Symbol check | Risk |
|---|---|---|---|---|---|
| Device info | ≡ U+2261 | One dialog: Wi-Fi address, SSH state, battery, free storage, Fern base, firmware, menu build. Read-only. | `cmd_output` 5000 ms → `tools.sh info` | ✅ in firmware fonts | None |
| Rescan library | ▥ U+25A5 | Kobo Home looks for books added over SSH or downloaded in Fern. No USB screen. | `nickel_misc:rescan_books`, then `dbg_toast` | ✅ | Low |
| Wi-Fi and Bluetooth off | ⊘ U+2298 | Switches both radios off with Kobo's own controls, to save battery after reading. | `nickel_wifi:disable`, `chain_success:nickel_bluetooth:disable`, `dbg_toast` | ✅ | Low. Ends a running SSH session. |
| Restart Kobo | ↻ U+21BB | Clean restart. Needs a second tap 1 to 10 seconds after the first. | `cmd_output` quiet → `tools.sh confirm restart`, `skip` chain, `power:reboot` | ✅ | Low |
| Power off | ◯ U+25EF | Clean power off. Same two taps. | `cmd_output` quiet → `tools.sh confirm poweroff`, `skip` chain, `power:shutdown` | ✅ | Low |

## 🧩 Optional entries

Fern safe mode, Clear Fern page cache and Save menu log are switched on. The rest stay in [tools](tools) behind a leading `#`. The list holds at most 12 rows, so one more fits; turn one off before adding a second.

| Label | Symbol | What it does | Action | Symbol check | State and risk |
|---|---|---|---|---|---|
| Fern safe mode | □ U+25A1 | Recovery. Turns all Fern patches off or on for the next launch by creating or removing KOReader's `patches/.patches_disabled` marker. The launcher is untouched. | `cmd_output` 3000 ms → `tools.sh safe-mode` | ✅ | On. Medium. With patches off, battery level, sleep, the in-Fern SSH entry and read-along page layout can be wrong on firmware 6. Device info shows when it is on. |
| Wi-Fi on or off | ⇅ U+21C5 | Kobo's own Wi-Fi switch. | `nickel_wifi:toggle`, `dbg_toast` | ✅ | Off. Low. The toast cannot say which way it went. |
| Bluetooth on or off | ♫ U+266B | Same switch as Kobo Settings. | `nickel_bluetooth:toggle` | ✅ | Off. Low. Fixed reply: "Bluetooth change requested." |
| Clear Fern page cache | ⊗ U+2297 | Deletes `.adds/koreader/cache/cr3cache` and recreates it empty. Books, settings and progress stay. | `cmd_output` 9000 ms → `tools.sh clear-cache` | ✅ | On. Low. The folder path comes from upstream KOReader and is not confirmed on this Kobo. |
| Save menu log | ⬇ U+2B07 | Writes the menu and launcher lines of the system log to `.adds/fern-tools/menu-log.txt` for USB. | `cmd_output` 9000 ms → `tools.sh save-log` | ✅ | On. Low. Reports when the system log is missing or has no matching lines. |
| Full library rescan | ▦ U+25A6 | Runs Kobo's whole USB connect and disconnect import without a cable. | `nickel_misc:rescan_books_full` | ✅ | Off; last choice. Medium. Untested here, and USB handling on this Kobo has misbehaved before. |
| Kobo dark mode | ◐ U+25D0 | Dark mode for Kobo's own reader. Does not change Fern. | `nickel_setting:toggle:dark_mode`, `dbg_toast` | ✅ | Off; little value with Fern. No risk. |
| Screenshots on or off | ▣ U+25A3 | The power button takes screenshots of Kobo screens. | `nickel_setting:toggle:screenshots` | ✅ | Off; not advised. Medium. While on, a short press of the power button takes a screenshot instead of sleeping. Fixed reply: "enabled screenshots". |

The prepared [USB connect entry](../usb-recovery/README.md) has no symbol; if it is ever installed, use **⇄ USB connect** (U+21C4, ✅). It is probably not installed (see its notes). It would take the twelfth row.

## 🚫 Evaluated and left out

- **Yes/no confirmation dialog.** NickelMenu has none. It can show an OK-only dialog or a toast. The two-tap pattern above is the supported substitute; it copies the `skip` chain from NickelMenu's own Telnet example.
- **Separators and groups.** Not available. The list draws the same thin line under every row, and there are no submenus. Grouping is by order only.
- **Orientation lock.** `nickel_orientation` can force one orientation, but it has no way to return to automatic rotation. Kobo's own rotation control or a restart undoes it. Fern handles its own rotation.
- **Keep Wi-Fi awake** (`nickel_setting:toggle:force_wifi`). It would help long SSH sessions from Kobo Home, but it changes Wi-Fi behavior next to Fern's launch chain, drains the battery if forgotten, and its fixed reply is "enabled force_wifi".
- **Storyteller quick actions.** Storyteller sync and downloads run inside Fern. Nothing works from Kobo Home without starting Fern.
- **One-tap "Open Fern without patches".** Safe mode above covers it with the normal Fern tap. A dedicated launch entry would need a second copy of the launch chain.
- **One-shot screenshot** (`nickel_screenshot:capture`). It would capture Kobo Home at the moment the list closes. Little use.
- **Fern version in Device info.** No Fern version file exists on the Kobo. Device info shows the KOReader base from `.adds/koreader/git-rev`.

## 📐 Order and row limit

NickelMenu reads the files in `.adds/nm` in name order, then each file top to bottom. Checked with its own parser on the repo's files:

1. ▤ Fern (`koreader`)
2. ▶ Start SSH, ■ Stop SSH (`local-ssh`)
3. The entries in `tools`
4. USB connect (`usb-connect`), only if that entry is installed

To put USB connect above the tools, install its file under a name that sorts before `tools`, such as `t-usb-connect`. The `tap_item` setting needs the label `▤ Fern` to stay exactly as it is; no new label collides with it.

Rows are 80 px tall with an 11 px line gap on this screen class, so 12 rows need about 1,100 of the 1,680 px. The Home bar height was not measured, and whether the list scrolls when it is too tall is unknown.

## 🔎 Evidence

All checks ran on the Mac. None is a device result.

- **Firmware.** The pinned firmware ZIP matched its recorded SHA-256 (`48b77717…58f2ac`). Fonts, stylesheets and libraries below come from its root filesystem. Its Nickel library matches SHA-256 `82c87726…9a7a44`.
- **Menu font.** The firmware stylesheet sets menu rows to `DefaultSerif`, italic, 34 px. NickelMenu creates its rows with the italic flag. `DefaultSerif` is replaced at run time; the shipped **Rakuten Serif** is the likely target (inferred, not proven).
- **Symbols.** Rakuten Serif has 523 glyphs and none of the symbols, including the three in use today. Kobo's display plugin uses fontconfig (`QFontconfigDatabase`), which falls back to other system fonts. ▤ exists only in DejaVu Sans, DejaVu Serif and DejaVu Sans Mono, so today's list already depends on that fallback. Every symbol proposed here is present in all three DejaVu families, upright and slanted, read from the font files' character maps with a small Python reader. fontTools is not installed and nothing was installed.
- **Symbols rejected.** No firmware font has ⏻ ⏼ ⏾ (power), ⎙, ⌛ or ᛒ. ⓘ exists only in the Japanese fonts. ⚙ ☾ ✈ ⚠ ⌫ ✕ ℹ are in DejaVu Sans but not DejaVu Serif, so they were passed over for symbols with the same coverage as ▤.
- **Actions.** Every action used is enabled for Qt6 in `src/action.h`. Each symbol its code looks up is defined in the firmware's Nickel library: rescan (both kinds), power, Wi-Fi, the Qt6 Bluetooth path, settings, toast and dialog. The six Settings tables NickelMenu checks at run time have the layout it expects. The source has no firmware-version gate; it resolves symbols at run time.
- **Parser.** NickelMenu's own `config.c`, `action.c` and `util.c` were compiled for the Mac with `-DNM_QT_MAJOR=6`. They parsed `tools` as shipped at the time (5 items), with every optional entry switched on (13 items), and together with the entries present at the time (9 rows; the installed list now has 11, see above), with no error. A later independent review parsed the installed files plus the USB connect entry as 12 rows in the order above, with `▤ Fern` matching exactly one row. A port of the chain loop confirmed both paths of the two-tap chain: first tap shows the reminder only, second tap runs the power action.
- **Helper.** `python3 -B test-tools.py` passes under dash and bash in POSIX mode: Device info content and length, no serial number shown, fifteen confirmation cases (including two taps 20 ms apart across a second boundary, which never confirm), safe mode on and off, cache clearing limited to its folder, log saving.
- **Safe mode.** KOReader v2026.07.1 `frontend/userpatch.lua` skips all user patches while `patches/.patches_disabled` exists.

## 🧪 Device checks before relying on it

1. Hold **Fern**. Every new row shows its symbol and text, and the list fits above the Home bar.
2. **Device info** shows seven lines (eight in safe mode) with a plausible battery level and address.
3. **Restart Kobo**: one tap shows the reminder and does nothing else. Two quick taps under a second apart only show the reminder again. Tap, wait more than 10 seconds, tap: only the reminder. Tap, wait about 3 seconds, tap: it restarts. Repeat for **Power off**.
4. **Wi-Fi and Bluetooth off**, then tap **Fern**: Wi-Fi connects and the headphones still work.
5. **Rescan library** after adding a book over SSH: the book appears in My Books.
6. **Fern safe mode**: tap it, open Fern (plain KOReader, no Fern menus), return to Home, tap it again, open Fern (Fern menus are back).
7. **Clear Fern page cache** with Fern closed: it reports the size cleared, and a book opens normally, a little slower the first time.
8. **Save menu log**: it reports a line count, and `.adds/fern-tools/menu-log.txt` is readable over USB.

## ↩️ Removal

Delete `.adds/nm/tools` and the folder `.adds/fern-tools`. If safe mode was used, check that `.adds/koreader/patches/.patches_disabled` is gone.
