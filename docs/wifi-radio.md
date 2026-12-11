# 📶 Wi-Fi radio power and recovery

The Libra Colour's Wi-Fi is a MediaTek connsys function (`wlan_drv_gen4m`) that shares the chip with Bluetooth. Its power is switched with writes to `/dev/wmtWifi`. Status: **host-tested with [tests/wifi-radio.py](../tests/wifi-radio.py) and installed on the Kobo in a December 9 batch; the [device test plan](#-device-test-plan) below is pending.**

## 🔎 What failed (December 9, private logs)

- **Wedged radio.** The user exited Fern 8 s after a wake, while DHCP was still running. The exit's `echo 0 >/dev/wmtWifi` failed with EIO. From then on, every `echo 1` failed with EIO, in Nickel and in Fern, across app sessions and for about 10 minutes without a restart. A morning episode with the same signature cleared only after a restart.
- **Slow interface.** After about 20 refused suspends, `echo 1` succeeded but `wlan0` was still missing after the 1 s wait. The radio worked normally on the next wake.

## 📚 What the driver source says

Kobo's published GPL kernel for this device contains the driver: [kobolabs/Kobo-Reader](https://github.com/kobolabs/Kobo-Reader) at `f5d86fdab03d7206773933fe985a6b1d63616b52`, `hw/mt8113-libraC_vision7/kernel.tar.zst`, under `modules/connectivity/`. Shipped firmware 6.0 may be built from a newer tree.

- **`/dev/wmtWifi` writes.** `wlan_driver/adapter_mt66xx/wmt_cdev_wifi.c` handles them in `WIFI_write`.
  - `retval` starts at `-EIO`. A `1` returns EIO only when `mtk_wcn_wmt_func_on(WIFI)` fails ("WMT turn on WIFI fail"). A `0` returns EIO only when `func_off` fails.
  - A `0` while already off, and a `1` while already on, return success and do nothing.
  - Writers are serialized by a semaphore, so a second write waits for the first. There is no retry inside the driver.
- **`/proc/driver/wmt_dbg`.** `wmt_mt66xx/common_main/linux/wmt_dbg.c` defines it.
  - Command 7 is `wmt_dbg_func_ctrl`. Type 9 is LPBK, so KOReader's `7 9 0` and `7 9 1` switch the loopback function. The chip powers down only when every function, Bluetooth included, is off. With Bluetooth on, this does little.
  - Command 6 is the chip reset. `6 0` runs `wmt_lib_cmb_rst`, the whole-chip reset the driver also uses after a firmware assert. It sends RESET_START to the Bluetooth driver. The Bluetooth char device then returns EIO until userspace reopens it.
  - Every `wmt_dbg` write returns success, so its result can't be checked.
- **No safe recovery.** None of these steps can be shown to clear the wedge without risking Bluetooth or a hang:
  - `0` then `1` does nothing new.
  - `7 3 x` makes the same `func_on` call that already fails.
  - `7 9 x` doesn't power-cycle while Bluetooth holds the chip.
  - `6 0` drops Bluetooth, with no source-backed recovery on Kobo.
  - Fern therefore uses **no software reset**: it detects the wedge, stops retrying and asks for a restart.
- **Related KOReader history.**
  - [PR #10719](https://github.com/koreader/koreader/pull/10719) added the `wmt` power path.
  - Issues [#13990](https://github.com/koreader/koreader/issues/13990), [#16046](https://github.com/koreader/koreader/issues/16046) and [#16222](https://github.com/koreader/koreader/issues/16222) report wedged or missing WMT state. Each was fixed by a restart or by restoring Nickel's loader order.

## 🛠 What Fern does

- **Checked power changes.** The [radio patch](../patches/koreader-v2026.07.1-wifi-radio-fault.patch) adds `wmt-wifi-power.sh`. `disable-wifi.sh`, `nickel.sh` (the exit to Home) and `enable-wifi.sh --monza-manual` now power the radio through it.
  - **Off:** waits up to 3 s for `wpa_supplicant` to exit, so the function isn't removed during its nl80211 teardown. This is a mitigation, not a source-proven cause. It then writes `0` and retries once after 1 s. Worst case is about 4 s.
  - **Failed off:** an EIO on `0` means `func_off` failed and the driver still counts Wi-Fi as on. A later `1` would then succeed without doing anything. After two failures the helper records `/tmp/fern-wifi-off-failed` and exits 2.
  - **On:** with the off-failure marker present, it first repeats the `0`, which runs `func_off` again. If that fails too, the radio is faulted. Then it writes `1`. After a failure it waits 1 s and checks for `wlan0`, then retries once. After two failures it records `/tmp/fern-wifi-radio-fault` and exits 3 before starting the supplicant.
  - **Interface wait:** after a successful power-on, `enable-wifi.sh` waits up to 5 s for `wlan0` (it was 1 s). If `wlan0` still doesn't appear after an earlier failed off, that's treated as the same fault (exit 3). Without the off-failure marker it stays an ordinary failure, as before.
  - **Markers:** `/tmp` is tmpfs, so a restart clears both. Both are removed when `wlan0` is present again.
- **Serialized shutdown.** Exit, suspend and Off already cancel and reap the background connection before powering off (quiet-wake patch). The exit to Home now also stops a stray power helper before its own power-off.
- **No silent retries.** With the marker present:
  - Background restores at launch and on wake make no attempt. They show one line per session: "Wi-Fi isn’t responding. Restart the Kobo to fix it."
  - An explicit Wi-Fi tap still retries once and shows the same line. The Fern Wi-Fi popup shows it as its failure text.
  - Actions that wait to be online (`runWhenOnline`, `willRerunWhenOnline`) run at once and fail as offline, with the same line, instead of being dropped.
  - A radio fault doesn't clear the saved Wi-Fi choice (`wifi_was_on`), so Wi-Fi comes back after the restart.
  - If `wlan0` exists again, the marker is removed.
- **The user's Wi-Fi choice.** KOReader writes `wifi_was_on = false` after any failed connection as well as after an Off, so the launcher can't use it. Fern records explicit choices in its own setting, `fern_wifi_user_off`.
  - An Off from the Wi-Fi menu, the toggle or the Fern popup sets it. An explicit On clears it, even when the connection then fails.
  - Background work changes neither `fern_wifi_user_off` nor `wifi_was_on`. That covers wake restores and `connectFor`.
- **Launch.** The Fern entry ([NickelMenu entry](../nickelmenu/koreader)) first runs `wifi.py --keep-off`.
  - It leaves Nickel's Wi-Fi alone only when the user turned Wi-Fi off in Fern (`["fern_wifi_user_off"] = true`). A failed connection away from home doesn't count as Off. With the radio fault recorded, Nickel still tries (a success clears the marker); only the wait before launch is skipped.
  - Otherwise it enables Nickel's Wi-Fi and waits as before: 8 s, plus up to 4 s for an address.
  - [`wifi.py`](../nickelmenu/wifi.py) returns at once in both skip cases. It clears the marker when Nickel's connection is ready.
  - If Nickel doesn't connect, Fern's own background restore takes over when **Automatically restore Wi-Fi** is on.

## 📡 When the restart notice appears

The cause of a wedge is still unknown, and the records that could date it (the kernel log, the system log and the fault markers) live in RAM, so the restart erases them. Before restarting:

1. Exit Fern to Kobo Home, hold **Fern** and tap **≈ Save radio log**. It saves them to `.adds/fern-tools/radio-log-<date>-<time>.txt` and doesn't touch the radio ([Fern tools](../nickelmenu/fern-tools/README.md#-save-radio-log-before-a-restart)).
2. Restart the Kobo. Wi-Fi comes back on its own.
3. Copy the radio log over USB with the crash log (`.adds/koreader/crash.log`) and the launch trace (`.adds/kobo-launch/wifi-launch.trace`).

## 🔌 Background Wi-Fi for other features

Features that need the network without the user, such as a sync when the Kobo locks, use these calls. Nothing here touches the user's saved choice.

- **`NetworkMgr.quietWifi:connectFor(seconds, on_done)`** brings Wi-Fi up quietly, with no notice and no change to `wifi_was_on` or `fern_wifi_user_off`.
  - It calls `on_done(true)` once connected. That's at once when Wi-Fi is already connected, and it joins a connection already in progress.
  - Otherwise it calls `on_done(false, reason)` exactly once. `reason` is one of these:
    - `"radio_fault"`: the radio is wedged. The call returns at once, with no attempt.
    - `"failed"`: the bring-up ended without a connection, for example with no known network.
    - `"timeout"`: no connection after `seconds`.
    - `"unavailable"`: the connection couldn't start. This includes while suspended, so call it before the suspend sequence starts.
  - The bring-up runs in a background worker that the exit, suspend and Off paths cancel and reap.
- **`NetworkMgr:disableWifi()`** (no arguments, non-interactive) cancels and reaps any worker, then powers off through the checked helper. Call it only if the feature turned Wi-Fi on itself, that is when `connectFor` wasn't already connected at the start.
- **`NetworkMgr.quietWifi:radioFault()`** returns true while the fault marker exists and `wlan0` is absent.

## 🧭 Scenarios

| Scenario | Expected |
|---|---|
| Cold launch, Wi-Fi on | Nickel connects within the bounded wait; Fern adopts the lease. |
| Launch after a previous exit | Same; the exit powered the radio off through the checked path. |
| Wake from sleep | Background restore; one notice if the radio is wedged. |
| Toggle Wi-Fi in Fern | On: checked bring-up, restart notice on a radio fault. Off: checked power-off. |
| Exit or suspend during connect | Worker cancelled and reaped, then supplicant wait and checked power-off (≤ ~4 s extra in the worst case). |
| No known network in range | Unchanged: background attempt ends, the radio is powered off, no notice. Later launches still enable Wi-Fi. |
| Wi-Fi turned off in Fern | The launcher doesn't enable Nickel's Wi-Fi and doesn't wait. A Wi-Fi that Nickel already has on is still adopted. Background work doesn't undo the Off. |
| Power-off failed at exit | Recorded; the next power-on repeats the off first. If that still fails, or `wlan0` never registers, it's the radio fault. |
| Radio wedged | Fern's first bring-up records it; later launches skip the Nickel wait; one notice per session; waiting actions fail at once; a restart clears it. |

## 🧪 Device test plan

Run with the headphones connected, so that Bluetooth stays protected.

1. **Cold launch.** Restart the Kobo and open Fern from the Home tab with Wi-Fi on. Expect Wi-Fi to connect before or right after the library appears.
2. **Toggles.** Turn Wi-Fi off and on in Fern three times. Then exit to Home and relaunch.
3. **Exit during connect.** Sleep, wake, then exit within 5 s while Wi-Fi is still connecting. Relaunch and expect Wi-Fi to connect.
4. **Suspend during connect.** Wake and, within 5 s, put the Kobo back to sleep. Wake again and expect Wi-Fi to connect.
5. **Off stays off.** Turn Wi-Fi off in Fern and exit. Turn Wi-Fi off in Home too, then relaunch. Expect no Wi-Fi.
6. **Out of range.** Turn the router off or move out of range, then launch. Expect launch within about 12 s and no restart notice. Tap Wi-Fi On in the Fern popup and let it fail. Back in range, exit and relaunch: expect Wi-Fi to connect at launch.
7. **Bluetooth.** After each step, check that narration still plays on the headphones.

From the crash log, report these lines: `wmt-wifi-power.sh` messages, `Input/output error`, `did not come up`, and `radio is not responding`. Also report whether `/tmp/fern-wifi-off-failed` or `/tmp/fern-wifi-radio-fault` exists. If a wedge happens, confirm the notice, save the radio log ([above](#-when-the-restart-notice-appears)), restart, and check that Wi-Fi returns on its own. Also check that `/tmp` is tmpfs (`mount | grep ' /tmp '`).

## 📦 Install and rollback

`release/build-release.py` builds these files: the radio patch is last in `CORE_PATCHES`, and `disable-wifi.sh` is a pinned core file. Install them with the [batch transfer tool](usb.md#-manifest-batch-transfer-tool):

- `.adds/koreader/enable-wifi.sh`
- `.adds/koreader/disable-wifi.sh`
- `.adds/koreader/nickel.sh`
- `.adds/koreader/wmt-wifi-power.sh` (new)
- `.adds/koreader/frontend/ui/network/koboquietwifi.lua`
- `.adds/koreader/frontend/ui/network/manager.lua`
- `.adds/koreader/patches/KoboStatusPopups.lua`
- `.adds/kobo-launch/wifi.py`
- `.adds/nm/koreader`

The December 9 install (`private/fern-quick4-v1-20261209`) shipped these files inside a larger batch of 23 that also carried status bar, menu, audiobook and Storyteller changes. Its `rollback` restores all 23, not only the radio files. To roll back only the radio change, copy the files above back from that record's `preimage/files/` and delete `.adds/koreader/wmt-wifi-power.sh`, which had no earlier version. Then restart the Kobo so NickelMenu reloads its entry.
