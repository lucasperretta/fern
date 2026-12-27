# 🧰 Fern tools for the long-press list

Status: installed on the Kobo in the December 9 batches (`.adds/nm/tools` and `.adds/fern-tools/tools.sh`): the five core rows plus Fern safe mode, Clear Fern page cache and Save menu log. Save radio log replaced Save menu log in the December 10 batch (`.adds/nm/tools` and `.adds/fern-tools/tools.sh`). **Restart Kobo** and **Power off** on one tap are newer: tested on the Mac only, not installed yet. The [device checks](#-device-checks-before-relying-on-it) below are pending.

Extra entries for the NickelMenu list that opens when you hold the **Fern** tab on Kobo Home. Target: Libra Colour, firmware 6.0.279225, NickelMenu fork-v1.5 (Qt6, Fern build).

| File | Purpose | Install path |
|---|---|---|
| [tools](tools) | The menu entries, in NickelMenu syntax | `.adds/nm/tools` |
| [tools.sh](tools.sh) | Helper for Device info and three optional tools | `.adds/fern-tools/tools.sh` |
| [test-tools.py](test-tools.py) | Host checks for the menu entries and the helper on a throwaway fake device tree | not installed |

The `tools` and [local-ssh](../../ssh/local-ssh) files work with the installed Fern NickelMenu. **Restart Kobo** and **Power off** act on the first tap (the maintainer's decision, 2026-12-25). SSH actions show a short result toast on success and a dialog on failure.

**Prepared SSH rows.** [.local-ssh-native-actions](../../ssh/.local-ssh-native-actions) is an opt-in replacement for `.adds/nm/local-ssh`: after a tap the list opens again and shows the new state. It needs a Qt6 library that supports `fern_ssh`: after the restart with that library, check the installed version in `.adds/.nm.initialized`, then replace the file, keeping its active name. Keep backup copies outside `.adds/nm`. Before a rollback of the library, restore the default file. The reopened list still needs a device trial.

## ✅ Entries

Five core rows. With the three optional rows that are switched on and the three other entries (▤ Fern, ▶ Start SSH, ■ Stop SSH), the list has 11 rows.

| Label | Symbol | What it does | Action | Symbol check | Risk |
|---|---|---|---|---|---|
| Device info | ≡ U+2261 | One dialog: Wi-Fi address, SSH state, battery, free storage, Fern base, firmware, menu build. Read-only. | `cmd_output` 5000 ms → `tools.sh info` | ✅ in firmware fonts | None |
| Rescan library | ▥ U+25A5 | Kobo Home looks for books added over SSH or downloaded in Fern. No USB screen. | `nickel_misc:rescan_books`, then `dbg_toast` | ✅ | Low |
| Wi-Fi and Bluetooth off | ⊘ U+2298 | Switches both radios off with Kobo's own controls, to save battery after reading. | `nickel_wifi:disable`, `chain_success:nickel_bluetooth:disable`, `dbg_toast` | ✅ | Low. Ends a running SSH session. |
| Restart Kobo | ↻ U+21BB | Clean restart, at once on one tap. | `power:reboot` | ✅ | Low |
| Power off | ◯ U+25EF | Clean power off, at once on one tap. | `power:shutdown` | ✅ | Low |

## 🧩 Optional entries

Fern safe mode, Clear Fern page cache and Save radio log are switched on. The rest stay in [tools](tools) behind a leading `#`. The list holds at most 12 rows, so one more fits; turn one off before adding a second.

| Label | Symbol | What it does | Action | Symbol check | State and risk |
|---|---|---|---|---|---|
| Fern safe mode | □ U+25A1 | Recovery. Turns all Fern patches off or on for the next launch by creating or removing KOReader's `patches/.patches_disabled` marker. The launcher is untouched. | `cmd_output` 3000 ms → `tools.sh safe-mode` | ✅ | On. Medium. With patches off, battery level, sleep, the in-Fern SSH entry and read-along page layout can be wrong on firmware 6. Device info shows when it is on. |
| Wi-Fi on or off | ⇅ U+21C5 | Kobo's own Wi-Fi switch. | `nickel_wifi:toggle`, `dbg_toast` | ✅ | Off. Low. The toast cannot say which way it went. |
| Bluetooth on or off | ♫ U+266B | Same switch as Kobo Settings. | `nickel_bluetooth:toggle` | ✅ | Off. Low. Fixed reply: "Bluetooth change requested." |
| Clear Fern page cache | ⊗ U+2297 | Deletes `.adds/koreader/cache/cr3cache` and recreates it empty. Books, settings and progress stay. | `cmd_output` 9000 ms → `tools.sh clear-cache` | ✅ | On. Low. The folder path comes from upstream KOReader and is not confirmed on this Kobo. |
| Save radio log | ≈ U+2248 | Saves what a restart would erase, to date a Wi-Fi or Bluetooth radio fault: the whole kernel log, the radio lines of the system log, and Fern's radio state (the two Wi-Fi fault markers and their times, `wlan0`, the Wi-Fi driver module, `hci0`, uptime). Writes `.adds/fern-tools/radio-log-<date>-<time>.txt` for USB and keeps the five newest. See [What to save first](#-save-radio-log-before-a-restart). | `cmd_output` 9000 ms → `tools.sh radio-log` | ✅ | On. Low. Read-only toward the radio. Each reader stops after 2 s. Reports what was missing. |
| Full library rescan | ▦ U+25A6 | Runs Kobo's whole USB connect and disconnect import without a cable. | `nickel_misc:rescan_books_full` | ✅ | Off; last choice. Medium. Untested here, and USB handling on this Kobo has misbehaved before. |
| Kobo dark mode | ◐ U+25D0 | Dark mode for Kobo's own reader. Does not change Fern. | `nickel_setting:toggle:dark_mode`, `dbg_toast` | ✅ | Off; little value with Fern. No risk. |
| Screenshots on or off | ▣ U+25A3 | The power button takes screenshots of Kobo screens. | `nickel_setting:toggle:screenshots` | ✅ | Off; not advised. Medium. While on, a short press of the power button takes a screenshot instead of sleeping. Fixed reply: "enabled screenshots". |

The prepared [USB connect entry](../usb-recovery/README.md) has no symbol; if it is ever installed, use **⇄ USB connect** (U+21C4, ✅). It is probably not installed (see its notes). It would take the twelfth row.

## 📡 Save radio log before a restart

When Fern says Wi-Fi isn't responding and the Kobo needs a restart, hold **Fern** and tap **≈ Save radio log** first, then restart. The MediaTek Wi-Fi and Bluetooth chip can wedge until a restart ([Wi-Fi radio notes](../../docs/wifi-radio.md)), and the only records that could date the cause live in RAM. A restart erases them.

Fern saves this log by itself, in the background, the first time it records the radio fault: as it opens, at a wake or at a Wi-Fi tap ([radio log saved by itself](../../docs/wifi-radio.md#-radio-log-saved-by-itself)). The [Wi-Fi restart](../../docs/wifi-radio.md#-automatic-restart-at-opening) reuses that log. A second one saved by hand when you see the restart message adds what happened since.

- **What it saves.** One text file, `.adds/fern-tools/radio-log-<date>-<time>.txt`, with three parts:
  - **Radio state:** the time saved, the uptime, Fern's two Wi-Fi fault markers in `/tmp` (present or absent, with the time each was written), whether `wlan0`, the `wlan_drv_gen4m` module and `hci0` are present.
  - **System log, radio lines:** Wi-Fi, Bluetooth, supplicant, DHCP, WMT, network, USB, suspend and resume, menu and launcher lines, newest 2,000. Stock firmware 6 has syslogd write `/var/log/messages` (on tmpfs, rotated once to `messages.0`; read from the firmware's `/etc/syslog-startup.conf`), so the tool reads those files and falls back to `logread` when they are absent.
  - **Kernel log:** the whole `dmesg` ring buffer, newest 8,000 lines. It isn't filtered, because the trigger is unknown and the lines that date it (USB, sleep and charging) don't name the radio. The kernel already bounds the buffer.
- **Dating.** Kernel lines carry seconds since boot. With the saved time and uptime at the top of the file, a line at T seconds happened (uptime − T) seconds before the save.
- **Bounds.** Each reader stops after 2 s, so a run ends well inside the 9 s `cmd_output` limit. Lines are cut at 512 characters, so one file stays under about 5 MB. Only the five newest radio logs are kept, and hidden work files left by an interrupted run are removed; the tool deletes nothing else.
- **Safety.** Read-only toward the radio: no write to `/dev/wmt*`, no Wi-Fi, Bluetooth, Kobo or Fern setting changed. Nothing is sent anywhere; the file stays on the Kobo until you copy it.
- **Privacy.** The logs can contain network names and device addresses. Check the file before you share it.
- **Missing parts.** Without a kernel log or a system log it still saves the rest and says which part was missing. If the storage is full it says so and keeps the older files.

Save radio log replaces the earlier **Save menu log** row, which saved only the menu and launcher lines and read only `logread`. Given the firmware's syslog setup above, that probably found no system log on this Kobo. The radio log keeps those same lines. A `menu-log.txt` it saved earlier stays in `.adds/fern-tools` until you delete it.

## 🚫 Evaluated and left out

- **Separators and groups.** Not available. The list draws the same thin line under every row, and there are no submenus. Grouping is by order only.
- **Orientation lock.** `nickel_orientation` can force one orientation, but it has no way to return to automatic rotation. Kobo's own rotation control or a restart undoes it. Fern handles its own rotation.
- **Keep Wi-Fi awake** (`nickel_setting:toggle:force_wifi`). It would help long SSH sessions from Kobo Home, but it changes Wi-Fi behavior next to Fern's launch chain, drains the battery if forgotten, and its fixed reply is "enabled force_wifi".
- **Storyteller quick actions.** Storyteller sync and downloads run inside Fern. Nothing works from Kobo Home without starting Fern.
- **One-tap "Open Fern without patches".** Safe mode above covers it with the normal Fern tap. A dedicated launch entry would need a second copy of the launch chain.
- **One-shot screenshot** (`nickel_screenshot:capture`). It would capture Kobo Home at the moment the list closes. Little use.
- **Fern version in Device info.** Device info shows the KOReader version from `.adds/koreader/git-rev`.

## 📐 Order and row limit

NickelMenu reads the files in `.adds/nm` in name order, then each file top to bottom. Checked with its own parser on the repo's files:

1. ▤ Fern (`koreader`)
2. ▶ Start SSH, ■ Stop SSH (`local-ssh`)
3. The entries in `tools`
4. USB connect (`usb-connect`), only if that entry is installed

To put USB connect above the tools, install its file under a name that sorts before `tools`, such as `t-usb-connect`. The `tap_item` setting needs the label `▤ Fern` to stay exactly as it is; no new label collides with it.

Rows are 80 px tall with an 11 px line gap on this screen class, so 12 rows need about 1,100 of the 1,680 px. The Home bar height was not measured, and whether the list scrolls when it is too tall is unknown.

**Keep Restart Kobo and Power off out of the last two rows.** They act on one tap, and the list opens while the finger is still down on **Fern**, right below its last row. Today three rows lie under **Power off**, about 270 px, so the finger that opens the list, or a touch it delivers twice, is not on either row (worked out from the fork's code, not measured on a Kobo).

## 🔎 Evidence

All checks ran on the Mac. None is a device result.

- **Firmware.** The pinned firmware ZIP matched its recorded SHA-256 (`48b77717…58f2ac`). Fonts, stylesheets and libraries below come from its root filesystem. Its Nickel library matches SHA-256 `82c87726…9a7a44`.
- **Menu font.** The firmware stylesheet sets menu rows to `DefaultSerif`, italic, 34 px. NickelMenu creates its rows with the italic flag. `DefaultSerif` is replaced at run time; the shipped **Rakuten Serif** is the likely target (inferred, not proven).
- **Symbols.** Rakuten Serif has 523 glyphs and none of the symbols, including the three in use today. Kobo's display plugin uses fontconfig (`QFontconfigDatabase`), which falls back to other system fonts. ▤ exists only in DejaVu Sans, DejaVu Serif and DejaVu Sans Mono, so today's list already depends on that fallback. Every symbol proposed here is present in all three DejaVu families, upright and slanted, read from the font files' character maps with a small Python reader. fontTools is not installed and nothing was installed.
- **Radio log symbol.** ≈ U+2248 reads as radio waves. The same reader found it in all six firmware faces it checks (DejaVu Sans, Serif and Sans Mono, upright and slanted) and not in Rakuten Serif, so it falls back to DejaVu like the other symbols. Passed over: ∿ and ⌇ (DejaVu Sans only), ≋ and ⌁ (not in DejaVu Serif), ⏦ (no firmware font).
- **Symbols rejected.** No firmware font has ⏻ ⏼ ⏾ (power), ⎙, ⌛ or ᛒ. ⓘ exists only in the Japanese fonts. ⚙ ☾ ✈ ⚠ ⌫ ✕ ℹ are in DejaVu Sans but not DejaVu Serif, so they were passed over for symbols with the same coverage as ▤.
- **Actions.** Every action used is enabled for Qt6 in `src/action.h`. Each symbol its code looks up is defined in the firmware's Nickel library: rescan (both kinds), power, Wi-Fi, the Qt6 Bluetooth path, settings, toast and dialog. The six Settings tables NickelMenu checks at run time have the layout it expects. The source has no firmware-version gate; it resolves symbols at run time.
- **Parser.** NickelMenu's own `config.c`, `action.c` and `util.c` were compiled for the Mac with `-DNM_QT_MAJOR=6`. They parsed `tools` as shipped at the time (5 items), with every optional entry switched on (13 items), and together with the entries present at the time (9 rows; the installed list now has 11, see above), with no error. A later independent review parsed the installed files plus the USB connect entry as 12 rows in the order above, with `▤ Fern` matching exactly one row. With Save radio log, the same parser (built from the fork's `config.c`, `action.c`, `util.c` and `generator.c` with stub actions) read `koreader`, `local-ssh` and `tools` as 12 rows, with `≈ Save radio log` last and `▤ Fern` matching one row, before Save menu log was removed (11 rows now). On 2026-12-25 it read today's files as 11 rows, with one action each for **Restart Kobo** (`power:reboot`) and **Power off** (`power:shutdown`).
- **Helper.** `python3 -B test-tools.py` passes. It reads the rows in `tools` as text, without running them: **Restart Kobo** and **Power off** each have one action and nothing else, and neither is in the last two rows. It runs the helper under dash and bash in POSIX mode: Device info content and length, no serial number shown, safe mode on and off, cache clearing limited to its folder, the removed `save-log` tool answering as unknown. For the radio log, with stand-ins for `dmesg`, `logread` and `date`: file name and contents, marker and interface reporting, logread lines filtered to radio lines, `/var/log/messages` read before logread (rotated copy first), the 8,000- and 2,000-line limits and 512-character lines, missing or failing `dmesg`, missing system log, readers that hang (stopped after 2 s, partial output kept, the run under 7 s), five newest files kept and nothing else deleted, unwritable storage, and nothing written outside `.adds/fern-tools`. `tests/run-host.sh` runs it as `nickelmenu/fern-tools/test-tools`.
- **Safe mode.** KOReader v2026.07.1 `frontend/userpatch.lua` skips all user patches while `patches/.patches_disabled` exists.

## 🧪 Device checks before relying on it

1. Hold **Fern**. Every new row shows its symbol and text, the list fits above the Home bar, and Save menu log is gone.
2. **Device info** shows seven lines (eight in safe mode) with a plausible battery level and address.
3. **One tap.** Hold **Fern**, keep the finger down a few seconds after the list opens, then lift: the list stays open and nothing runs. Hold again, slide the finger up over the rows without lifting it, then lift over **Device info**: nothing runs. Then one tap on **Restart Kobo** restarts the Kobo, and one tap on **Power off** powers it off, without a question or a reminder. After each, Kobo Home comes back, Fern opens with its settings and the last book's place, and SSH is off.
4. **Start SSH** and **Stop SSH** each report the result. With the prepared SSH rows, each also reopens the hold list once and shows the resulting On or Off state. With Wi-Fi off, check the failure reason.
5. **Wi-Fi and Bluetooth off**, then tap **Fern**: Wi-Fi connects and the headphones still work.
6. **Rescan library** after adding a book over SSH: the book appears in My Books.
7. **Fern safe mode**: tap it, open Fern (plain KOReader, no Fern menus), return to Home, tap it again, open Fern (Fern menus are back).
8. **Clear Fern page cache** with Fern closed: it reports the size cleared, and a book opens normally, a little slower the first time.
9. **Save radio log**: the row shows ≈. One tap reports kernel and system log line counts within a few seconds and names a `radio-log-…txt` file readable over USB. Check that the file has kernel lines with times since boot and system log lines with clock times, and report any "not available" note. Wi-Fi and the headphones work as before.

## ↩️ Removal

Delete `.adds/nm/tools` and the folder `.adds/fern-tools`. If safe mode was used, check that `.adds/koreader/patches/.patches_disabled` is gone.
