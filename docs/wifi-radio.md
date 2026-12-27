# 📶 Wi-Fi radio power and recovery

The Libra Colour's Wi-Fi is a MediaTek connsys function (`wlan_drv_gen4m`) that shares the chip with Bluetooth. Its power is switched with writes to `/dev/wmtWifi`. Status: **host-tested with [tests/radio](../tests/radio) and installed on the Kobo in a December 9 batch; the [device test plan](#-device-test-plan) below is pending. The [Wi-Fi restart](#-automatic-restart-at-opening), the [Bluetooth hand-off at sleep and exit](#-bluetooth-off-before-sleep-and-at-exit) and the [radio log saved by itself](#-radio-log-saved-by-itself) are host-tested only; their device checks are pending.**

## 🔎 What failed (December 9, private logs)

- **Wedged radio.** The user exited Fern 8 s after a wake, while DHCP was still running. The exit's `echo 0 >/dev/wmtWifi` failed with EIO. From then on, every `echo 1` failed with EIO, in Nickel and in Fern, across app sessions and for about 10 minutes without a restart. A morning episode with the same signature cleared only after a restart.
- **Slow interface.** After about 20 refused suspends, `echo 1` succeeded but `wlan0` was still missing after the 1 s wait. The radio worked normally on the next wake.
- **What starts a wedge.** The December 9 and 10 onsets each followed a Wi-Fi power-off a few seconds after a power-on. The first radio log (December 10, private) showed that this was a symptom: the off ran during a radio firmware crash. [Below](#-what-the-december-10-radio-log-showed).

## 🧾 What the December 10 radio log showed

The kernel log of a whole day, saved before a restart (private). Proven from kernel lines unless marked *likely*.

- **Bluetooth fell out of step at sleep.** Fern slept with a headset linked. The driver's own suspend hook switched the Bluetooth function off (`wmt_core_suspend: Turning off BT`), even though that first suspend attempt then aborted, while `hci0` and BlueZ stayed up. Nothing turned it back on at wake.
- **Bluetooth traffic into it crashed the firmware** (*likely*: the crash is inside closed firmware). Three firmware exceptions followed, each 0.15 to 0.3 s after the first Bluetooth traffic: narration resuming over A2DP, an HCI Disconnect, and Kobo Home's start-up Bluetooth commands after Fern exited and handed over the stale `hci0`.
- **The wedge needs Wi-Fi on during a crash.** The first two crashes hit with Wi-Fi off and Wi-Fi worked afterwards. The third hit 2 s after Kobo Home turned Wi-Fi on: the Wi-Fi driver could not take the chip back, asked for a chip reset, and never recovered. Every Wi-Fi power-on failed from then on, at once and at the same step, across eight full chip power cycles, until a restart (*likely*: a flag in the Wi-Fi driver module that only a module reload or a restart clears).
- **Not involved:** Fern's Wi-Fi scripts (the exit power-off was clean), USB (the cable came 11 s after the crash) and charging.

## 📶 December 13 wake with empty scans

The Kobo connected before sleeping for about four minutes on battery. After wake, the driver finished 13 scans across the restore and manual attempts. All reported zero beacons and probe responses. The interface appeared and the firmware reported no crash. Two more scans during a USB diagnostic also came back empty. This differs from the unfinished scan below. A completed empty scan can also mean no networks are nearby, so it must never trigger a restart on its own.

**Device observation.** With no headphones connected and Wi-Fi down, turning off idle Bluetooth through the sleep path, waiting two seconds and starting Wi-Fi alone restored reception and a lease. Bluetooth came back afterward and Wi-Fi stayed connected. This shows a recovery sequence on this device. It does not establish which part of the shared radio failed.

**A second failure.** The manual attempt cleared `wifi_was_on` while automatic restore was enabled and the user had never tapped Off. The next wake skipped Wi-Fi. The [source patch](../patches/koreader-v2026.07.1-wifi-fixes.patch) now keeps that choice across failed scans.

**Bluetooth first.** In a separate cable test, both radios started from off. Starting Bluetooth first and requesting Wi-Fi six seconds later brought back the connection and lease. The cable prevents deep sleep. This test verifies the order on the device, while the next sleep on battery remains a field check.

**Current wake recovery.** When both radios need to start after sleep, Bluetooth gets the first six seconds. Only a wake scan that finishes with no networks can trigger the following retry. A scan that never finishes has a [separate fault check](#-what-fern-does).

1. Fern powers Wi-Fi down and checks that Bluetooth is on and idle. If the link probe is busy or uncertain, Fern checks again for up to three seconds to let a wake reconnect finish releasing a link. Fern leaves Bluetooth alone if a device is connected, **Choose a device** is open or headphone work is in progress. Pending, playing or paused audio and uncertain results also prevent Bluetooth shutdown. Fern can still retry Wi-Fi normally.
2. Fern allows up to two seconds for the first foreground check and half a second for the final check before shutdown. If the checks pass again immediately before shutdown, Fern turns Bluetooth off through the sleep path, waits two seconds and keeps it off during one Wi-Fi retry. This retry cannot restart the Kobo.
3. After the Wi-Fi worker ends, Fern restores Bluetooth power whether Wi-Fi connected or failed. This does not request a headphone connection. Another sleep defers restoration to wake. Exit and an explicit Bluetooth Off cancel it.

If the initial adapter check blocks the Bluetooth-assisted retry and the ordinary retry reports no association, Fern checks the adapter once more after Wi-Fi shuts down. The same idle player and radio must still be eligible, and the link must be clear before that last attempt starts. If Bluetooth becomes busy during the final check, Fern continues the Wi-Fi attempt without powering Bluetooth down.

An explicit Wi-Fi Off or another sleep stops the Wi-Fi attempt. A wake during sleep sync can carry one restore through cleanup, including actions waiting to run. A slow scan leaves a short window for association. The worker retries an unavailable scan once and can try a different saved network after authentication fails.

The manual results below do not verify automatic recovery after sleep on battery.

### 📋 Follow-up on the installed December 13 build

The next failure after a battery sleep left automatic restore and the saved On choice intact. The driver completed seven empty scans across the wake attempts and manual On. The crossed-out symbol opened the Wi-Fi popup because the user had never chosen Off. All ten installed files matched their recorded hashes.

The kernel clock showed about 25½ minutes asleep. Bluetooth started first. The first Wi-Fi retry began one second after shutdown, without the log entry or six-second delay for cycling idle Bluetooth. That build did not log why it skipped that step. A separate host simulation of that build showed that opening **Choose a device** without a pending Play request did not prevent a cycle. The incident logs do not show that the dialog was open.

With Fern still open over USB, a normal connection and then the installed recovery (cycle idle Bluetooth, power it back on before retrying Wi-Fi) each produced two more empty scans. The adapter was idle with no headphone link or pending audio work. A temporary test used the same sleep power operation, waited two seconds and kept Bluetooth off until Wi-Fi obtained an address. This time the scan heard networks. Bluetooth came back on, the lease matched, the router responded and a subsequent manual Storyteller catalog refresh succeeded. The first two automatic catalog requests had failed with “No route to host”. The test restored the connection without restarting Fern or the Kobo. It does not establish a firmware cause or prove automatic recovery after the next battery sleep.

## 🔌 December 14 sleep after unplugging USB

Fern showed the sleep screen with USB connected, so the Libra Colour kept Bluetooth on and skipped kernel sleep. After the cable came out, the first battery suspend reached the kernel with Bluetooth still registered. The kernel tried to turn it off and refused suspend when the Bluetooth interface failed. A later suspend completed. On wake, Bluetooth commands timed out and the shared MediaTek firmware asserted before Wi-Fi power-on returned an input/output error. The Wi-Fi restore and the manual attempt both failed before scanning, and no Wi-Fi interface appeared.

KOReader can retry suspend through its unexpected-wake guard without broadcasting another Suspend or charging event. On the Libra Colour, Fern now checks Bluetooth after the native charging and Wi-Fi checks, before arming kernel sleep. Audiobook Read-Along reuses its existing sleep shutdown and wake restoration. If the adapter is still registered, Fern defers that attempt through the existing suspend guard. The logs establish this failure sequence. They do not establish why the unplug notification did not power Bluetooth off, or prove that every MediaTek fault has the same cause.

**Installed check.** After a full Kobo restart, both installed files matched their reviewed versions. Wi-Fi connected, reached the router and had no radio fault marker. Fern reported the catalog ready. The device test for unplugging USB on the sleep screen and then waking on battery remains open.

## 📶 December 14 wake with Bluetooth restored and empty scans

In two battery sleep cycles, the kernel unregistered Bluetooth before suspend and registered it again after wake. Wi-Fi powered on, but scans reported no networks. In the later cycle, the headphone reconnect timed out and the first Wi-Fi retry skipped the Bluetooth cycle because the link probe was active or uncertain. A later USB probe found no Bluetooth links. The logs do not show whether the first probe saw an actual link or could not read the state.

With the adapter idle, the existing USB recovery still fell back to a normal Wi-Fi retry. Its foreground approval arrived after about 930 ms, past the 500 ms worker deadline. A temporary two-second window let the same recovery complete on the Kobo. The first approval arrived after 885 ms and the second came about 250 ms later. Wi-Fi obtained a lease and reached the router, and Fern restored Bluetooth. The test isolates the approval timeout while awake. Automatic recovery through another battery sleep remains a device check.

The [source patch](../patches/koreader-v2026.07.1-wifi-fixes.patch) for KOReader v2026.07.1 now gives the first foreground check two seconds and keeps the final check at half a second and lets the initial idle probe settle for up to three seconds. The worker still requires a successful no-link result before power-off and checks the active player's state again immediately before the write.

**Installed check.** The KOReader module passed independent review and the host suite before the guarded USB install. Its readback and exact rollback copy matched. Fern connected, reached the router, and reported no radio fault with Bluetooth registered. The earlier suspend safeguard and Audiobook Read-Along files matched their pre-install hashes. A later wake from the sleep screen restored Wi-Fi and reached the router. The kernel logged no new suspend, and Fern reported external power at each attempt. The owner reported unplugging the Kobo, so the reason for the external power readings remains open. Automatic recovery from deep sleep still needs verification.

## 📶 Long battery sleep follow-up

A later kernel suspend lasted about four and a half hours. Bluetooth shut down before suspend and started first at wake. Wi-Fi registered and completed empty scans. The Bluetooth link probe stayed active or uncertain through the initial retry window, and the ordinary retry failed. Several minutes later, the kernel and BlueZ both reported no Bluetooth connections. Fern's existing idle-only recovery then restored the Wi-Fi lease, reached the router and brought Bluetooth back over USB.

The [source patch](../patches/koreader-v2026.07.1-wifi-fixes.patch) gives that wake sequence one more chance to use idle-only recovery after the ordinary retry. The same player action, link probes and late foreground approval still gate the Bluetooth power change. An active link, uncertain result or new user action can stop the extra attempt. A recovery already attempted with idle Bluetooth gets no extra retry. The logs establish the failure sequence and safe recovery once the adapter was idle. They do not show the moment the link became idle.

**Installed check.** The reviewed incoming module and exact backup matched after the guarded USB install. Fern reached the router with Bluetooth registered and no radio fault. The earlier Bluetooth suspend safeguard and Audiobook Read-Along matched their original hashes. The next long battery sleep remains the physical test for the added automatic retry.

## 📡 Home and network scans

**The first tap on the Wi-Fi icon** in the status bar turns Wi-Fi on and connects whenever it is off, on Home and in a book: after the reader's Off, a failed connection or a wake that didn't bring it back (maintainer decision, December 24, 2026). It runs the foreground scan below without its notice, so the page stays free. If no saved network joins, the network list opens; closed without a choice, Wi-Fi goes off again. The next tap opens the popup, also after a first tap that didn't connect. While Fern connects, while Wi-Fi is on and with a radio fault, every tap opens the popup. A second tap during the attempt opens the Wi-Fi popup with Cancel. Tap a saved name to reconnect or Scan to see nearby networks. A scan continues when the popup closes. Reopen the popup to see its result. Forget asks before deleting the saved password, including in the editor. A typed password is saved only after the selected network gets an address. Sleep, exit and Off end the attempt, and a tap never counts as the reader's Off ([host test](../tests/home/radio-taps.lua)).

**Bluetooth** is different: only on Home, and only after an explicit Off, the first tap powers the radio on and a second one opens its popup. It reads the reason for the existing hold in Audiobook Read-Along.

[Foreground scans](../patches/FernWifiScan.lua) use a worker and a 65-second deadline. A wait on behalf of Start SSH has 45 seconds to fit its own timeout. The worker shares public network fields, a temporary profile number and address progress. Passwords stay out of shared memory. The network list reads saved settings locally. Cancel closes the notice immediately and discards late results. The next scan waits for cleanup. Sleep, exit and Off still stop workers before powering down. The Wi-Fi popup uses the Palette for actions and the checked network.

**Show password** reveals the password when joining a new network or editing a saved one. Each time the editor opens, the switch starts off, even after a failed attempt or a canceled Forget question. Changing visibility leaves the draft and saved password alone.

**The network list in a place without a saved network.** When no saved network is in a scan, `wpa_supplicant` reports it as not found, and KOReader's scan then waits up to 20 s for a rescan. On the Kobo none came in the 14 s after a finished scan (December 24). Fern then waited another 15 s for the saved network, so the list took about 35 s. When the reader waits for the list, the worker now asks for a second scan itself and shows the list once both report no saved network, about 5 s after the radio starts. It still gives the network up to 15 s when a scan lists it, when something is joining, or when the scans leave it open. Start SSH, a wake and an opening keep their own waits ([host test](../tests/radio/wifi-scan-worker.lua)).

**Installed check.** On the Kobo over USB, invoking the scan notice’s Cancel callback closed the notice and preserved the current connection and lease. No late list appeared. A new scan returned a nonempty network list. Both status popups and the scan notice drew their radio symbols inside boxes of the same size. After Off, the first Home Wi-Fi action started a connection and the next opened the Wi-Fi popup. A power button sleep and wake with USB attached restored Wi-Fi and a matching lease while Bluetooth stayed on. Physical touch, perceived color and deep sleep on battery remain separate checks.

## 🌙 What the December 11 real sleep showed

Fern's log of sleep on battery, and the kernel log after the restart (private).

- **A radio that doesn't hear.** At the wake, the power-on succeeded, `wlan0` registered and `wpa_supplicant` started, but no scan ever finished. The wake's restore waited its 15 s for Kobo Home's network and ended with only "background connection did not complete". A Wi-Fi On 5 minutes later went through a full Wi-Fi off and on; both of its scans ran their full 20 s and found nothing ("Initial Wi-Fi scan yielded no results"), then "Connection failed". After a restart a scan took about 1 s and the Kobo joined at once.
- **Why Fern missed it.** The radio fault counted only a failed power-on or a `wlan0` that never appeared, and `wlan0` being there cleared it. This radio passed both checks, so Fern took it for "no known network in range": no notice, and no Wi-Fi restart, which also never ran on a wake.
- **No reset without a restart.** The Wi-Fi off and on (with Bluetooth on, so the chip stayed powered) didn't clear it, and the fault began right after the sleep itself, which had both radios off. Only the restart cleared it. One case only: whether every sleep does this isn't known.

So Fern now [keeps Bluetooth off across sleep and hands it to Kobo Home switched off](#-bluetooth-off-before-sleep-and-at-exit), and [saves the radio log by itself](#-radio-log-saved-by-itself) so the next onset is captured.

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
    - The power-on that repeats the failed off moves that evidence to `/tmp/fern-wifi-off-recovered` ([fixes patch](../patches/koreader-v2026.07.1-wifi-fixes.patch)), because it removes the off-failure marker before the interface wait. Only that same bring-up can count it: every power-on starts by removing it, `enable-wifi.sh` removes it once `wlan0` is up, and every power-off removes it. A leftover from a bring-up that was stopped midway can't turn a later ordinary failure into a fault.
  - **Markers:** `/tmp` is tmpfs, so a restart clears them. They are removed when `wlan0` is present again.
- **Serialized shutdown.** Exit, suspend and Off already cancel and reap the background connection before powering off (quiet-wake patch). The exit to Home now also stops a stray power helper before its own power-off.
- **Actions during the power-off.** After a background connection fails, the quiet path powers the radio off in a worker (at most 15 s). An action that asks for the network in that window, for example a lookup or a sync, waits for the power-off and then gets one new attempt ([fixes patch](../patches/koreader-v2026.07.1-wifi-fixes.patch)). Background work and restores don't queue, so a failed restore never retries by itself. Off, sleep, exit and the Wi-Fi restart drop the queued actions. If the new attempt is refused (the power-off recorded a radio fault, or a network picker is open), the actions that wait to be online run at once and fail with their own error; the others are dropped, as in any refused attempt. Stock KOReader drops such actions during its own background restore; Fern used to drop them in this window too, and told the actions that wait to be online that they would rerun.
- **The address after a launch from Kobo Home** ([address renewal patch](../patches/koreader-v2026.07.1-wifi-address-renewal.patch)). `koreader.sh` ends Kobo Home's `dhcpcd`, and Fern takes the connection over with the address it has. Nobody renewed that address any more, so it ran out while the Kobo stayed awake. Now Fern starts a `dhcpcd` of its own, in a worker, 5 s after it opens (`./obtain-ip.sh --adopt`, called by `keepAddress`).
  - **Which openings:** every one that finds Wi-Fi connected, also with only a link-local address. The script leaves at once when the interface has a `dhcpcd` of its own, as after Restart Fern. Otherwise it waits up to 5 s for Kobo Home's to go.
  - **By pid file, not by name:** the file tells whose `dhcpcd` is running. A file left behind can hold a number that another program has now, so the script also asks that the process is a `dhcpcd` (`/proc/<pid>/comm`). `dhcpcd -P wlan0` names the interface's file, `dhcpcd -P` the one of a `dhcpcd` for every interface, as Kobo Home's is. On the Kobo these are two files. With `manager` in `dhcpcd.conf`, which the Kobo's doesn't have, both would be one. The script then waits up to 5 s too, and a `dhcpcd` that is still there counts as the one that renews.
  - **The address stays:** nothing is released first. `-b` goes to the background at once, `-E` keeps the last address when the server is silent at the start, and `-L` makes no 169.254 address up. The Kobo's `dhcpcd` (9.4.1) lists all three. Its `dhcpcd.conf` has `persistent`: a `dhcpcd` that is told to end, as `koreader.sh` does with Kobo Home's, leaves its address in place. `dhcpcd -k`, which Sleep, Off, Exit and Disconnect use, still gives the address back and removes it; only in the first 2 s after the start can it end that `dhcpcd` and leave the address, which is no worse than before.
  - **Busy Wi-Fi puts it off,** and so does Wi-Fi that is on without a connection, because the connection can come back by itself with the same address. Fern looks every 5 s in the first minute, then once a minute. Sleep, Off, Exit, and every address asked for or given back (`obtainIP`, `releaseIP`: another network, Disconnect) end the timer and the worker. Once Wi-Fi is off it gives up, with one line in the log, because the next connection starts its own `dhcpcd`.
  - **A failure is only logged** (`Kobo Wi-Fi: renewal of the address did not start`). It never counts as a radio fault.
  - **Exit** now ends that `dhcpcd` and gives the address back every time, as it did before only after a wake. Kobo Home then asks for a new one. The first Sleep, Off or Exit after a takeover waits for `dhcpcd` to end, as after a wake.
- **Disconnect, then Connect.** The status-bar popup's Disconnect, like the stock picker's, removes the network from the running `wpa_supplicant`, and `enable-wifi.sh` keeps a running one, so a network saved only in Kobo's `wpa_supplicant.conf` was gone until Wi-Fi went off and on. When the radio is already on and nothing is associated or joining, every Connect (the popup's, the menu toggle's, the "Turn on Wi-Fi?" prompt's, the wait for a connection) and a quiet connection now first have `wpa_supplicant` reread its config file (`RECONFIGURE`), without a power cycle ([fixes patch](../patches/koreader-v2026.07.1-wifi-fixes.patch): Kobo's `turnOnWifi` and `WpaSupplicant:reloadNetworks`). A long press on the Wi-Fi toggle doesn't reread, so its network list doesn't rejoin by itself.
- **Why nothing joined.** When a quiet connection's scan sees none of the saved networks and nothing joins, the log says so with a count only, never a name or address: `Kobo Wi-Fi: none of the saved networks was among the N networks seen` ([fixes patch](../patches/koreader-v2026.07.1-wifi-fixes.patch)). A network saved in Kobo's `wpa_supplicant.conf` counts as saved; its name is decoded as the scan's are. Fern scans only when KOReader has a saved network of its own, so without one there is no line.
- **A radio that doesn't hear** ([fixes patch](../patches/koreader-v2026.07.1-wifi-fixes.patch), [above](#-what-the-december-11-real-sleep-showed)). When the restore of the user's Wi-Fi (at opening, or after a wake) has a saved network to look for and isn't associated or joining, it first runs KOReader's own scan (`scanThenGetResults`, unchanged) and watches what it reads (`WpaSupplicant:scanHears`). The outcome of that scan decides, not a time limit of Fern's: a scan that finishes while KOReader's scan still waits, however late, is never a fault. A working radio finishes one in about 1 s, even with nothing in range. Only positive evidence counts: `wpa_supplicant` took the request (`OK`, or `FAIL-BUSY` while its own scan runs); KOReader's scan ran to its own end (80 waits of 250 ms, plus a status request on each quiet one, so about 20 s) with no scan finished, no network reported missing, nothing connected and `wpa_supplicant` never inactive; and its results list no network at all. That is what KOReader's scan found on December 11 ("Initial Wi-Fi scan yielded no results", about 20 s each time). When KOReader has saved networks, the same scan then serves its join, so there is one scan, not two: a KOReader network out of range with Kobo Home's saved too takes about 20 s, as before the check. For Kobo Home's networks alone the scan ends at the first finished scan, and the 15 s wait goes on as before. A deaf radio after a wake is recorded about 25 s after the wake (about 5 s of bring-up, then about 20 s), and the restart's 30 s are checked again after the power-off, at about 26 to 30 s by the estimate from the December 11 log (not yet measured on the Kobo); past 30 s the restart message shows instead. Then `wmt-wifi-power.sh deaf` records `/tmp/fern-wifi-radio-deaf` (and saves a radio log, as for a power fault), and the attempt ends. A refused request (`FAIL`), no reply, a failed scan or scan results that can't be listed prove nothing: the attempt goes on as before. Nothing else runs this check: not background work (`connectFor`, such as a sync when the Kobo locks), an action that needs the network, or a plugin's own request (such as a sync at a wake with Wi-Fi off). A Wi-Fi tap goes through KOReader's own connection and doesn't either. The fault counts as the radio fault below, but `wlan0` being there doesn't clear it: only a connection (or a restart) does, and a power-on keeps its radio log state with it. A finished scan with no networks can trigger the [single wake retry](#-december-13-wake-with-empty-scans).
- **No silent retries.** With the marker present:
  - Background restores at launch and on wake make no attempt. They show one line per session: "Wi-Fi isn’t responding. Restart the Kobo to fix it." The one exception, a fault found when Fern opens from Kobo Home, restarts the Kobo by itself ([below](#-automatic-restart-at-opening)).
  - An explicit Wi-Fi tap still retries once and shows the same line. The Fern Wi-Fi popup shows it as its failure text.
  - Actions that wait to be online (`runWhenOnline`, `willRerunWhenOnline`) run at once and fail as offline, with the same line, instead of being dropped.
  - A radio fault doesn't clear the saved Wi-Fi choice (`wifi_was_on`), so Wi-Fi comes back after the restart.
  - If `wlan0` exists again, the marker is removed.
- **The user's Wi-Fi choice.** Stock KOReader clears `wifi_was_on` after a failed attempt. Fern preserves it on failure and sets it on an explicit On so the next wake can try again. The launcher still follows `fern_wifi_user_off` for compatibility with older settings.
  - An Off from the Wi-Fi menu, the toggle or the Fern popup sets it. An explicit On clears it, even when the connection then fails.
  - Background work changes neither `fern_wifi_user_off` nor `wifi_was_on`. That covers wake restores and `connectFor`.
- **Launch.** The Fern entry ([NickelMenu entry](../nickelmenu/koreader)) first runs `wifi.py --keep-off`.
  - It leaves Nickel's Wi-Fi alone only when the user turned Wi-Fi off in Fern (`["fern_wifi_user_off"] = true`). A failed connection away from home doesn't count as Off. With the radio fault recorded, Nickel still tries (a success clears the marker); only the wait before launch is skipped.
  - Otherwise it enables Nickel's Wi-Fi and waits as before: 8 s, plus up to 4 s for an address.
  - [`wifi.py`](../nickelmenu/wifi.py) returns at once in both skip cases. It clears the marker when Nickel's connection is ready.
  - If Nickel doesn't connect, Fern's own background restore takes over when **Automatically restore Wi-Fi** is on.

## 🔁 Automatic restart at opening

The [restart patch](../patches/koreader-v2026.07.1-wifi-auto-restart.patch), applied after the radio patch, restarts the Kobo by itself, with no confirm, when Fern opens from Kobo Home and finds the radio wedged.

- **When.** At the background restore that runs when Fern opens, and at the one after a wake: the fault was already recorded, or that restore's own bring-up finds it (the power-on fails, or the radio [doesn't hear](#-what-fern-does)). At opening, `koreader.sh` marks the first session after it stopped Kobo Home (`FERN_HOME_LAUNCH`), so KOReader restarting itself in place never counts. A wake counts in any session, but only after the Kobo was asleep ([fixes patch](../patches/koreader-v2026.07.1-wifi-fixes.patch)): the time the kernel slept (the boot-time clock less the monotonic one) grew by at least 1 s since the Kobo went to sleep. Fern reads both clocks itself and checks each read; if one fails, the wake doesn't count (the stock clock reads share one buffer and ignore a failure, so an earlier sleep could count again). On the cable Fern skips the suspend, and a suspend the kernel refuses sleeps nothing, so those wakes never count. (`Device.total_suspend_time` also grows by however long a refused suspend took.) The December 11 fault came at a wake, and only a restart cleared it.
- **Never** on a Wi-Fi tap or background work (`connectFor`, actions waiting to be online). Those keep the restart message.
- **A Wi-Fi On while it is pending** (in the 3 s before it starts, or while it saves the radio log) doesn't stop it while the radio still doesn't answer: the restart goes ahead, and the Fern popup shows the restart message as its failure text. That On used to cancel the restart with nothing shown ([fixes patch](../patches/koreader-v2026.07.1-wifi-fixes.patch)). Toggle Wi-Fi and the menu's Wi-Fi switch count as an On here, also while the failed bring-up powers the radio off. If the radio answers again before the restart, the On cancels the restart and connects. Off, sleep and exit still drop it.
- **Skipped, with the restart message instead,** when narration is playing or about to resume after a wake (the audiobook waiting for the headset to reconnect), or when more than about 30 s have passed since Fern opened (for a wake: since the wake). After a wake, also once the reader has used the Kobo since the wake (any input: a page turn, a tap, a button), checked again before the reboot; the fault stays recorded for the next opening from Kobo Home. At opening, the 30 s are checked again before the reboot, since no input check stands for them there; a fault found late at opening (a radio that doesn't hear, with its radio log still saving) may therefore end in the restart message, and the next opening from Kobo Home restarts at once. There is no battery condition.
- **Sequence.**
  1. Stop the Wi-Fi attempt. A failed bring-up's own power-off finishes first (at most 15 s).
  2. Save the settings and the reading position (KOReader's `FlushSettings`).
  3. Show "Wi-Fi isn’t responding. Restarting the Kobo…".
  4. Save a radio log with the Fern tools (`tools.sh radio-log`, at most about 6 s), because the restart erases what it records. A missing or failing tool is logged and doesn't stop the restart, and after 9 s the restart goes on even if the log hasn't ended.
  5. A second later, counted from after the notice is painted, and only once KOReader has then read and handled input again (a message queue of its own, `UIManager:insertZMQ`, runs just before each input poll), so that input that came while the notice painted or showed, or while another task ran late, is handled first, also when the log was already saved: check narration again, after a wake whether the Kobo was used, and at opening whether 30 s have passed since Fern opened. If so, there is no restart and the restart message shows. Then write the loop guard, then the one-shot flag, and read each back. If either fails, both are removed, there is no restart, and the restart message shows.
  6. `sync`, then KOReader's standard reboot: it saves and closes the book, runs `reboot` and exits without starting Kobo Home first.
- **Loop guard.** `.adds/koreader/fern-wifi-restart.guard` lives on onboard storage, so it survives the restart. It holds the restart time.
  - At the next start with the guard present, if the fault is still there: the restart message, no second restart. The guard is removed and `/tmp/fern-wifi-restart-spent` is written, so later launches in the same boot don't restart either.
  - When Wi-Fi connects, the guard (and that marker) are removed.
  - So each new fault gets one Wi-Fi restart. There is no timer.
  - **No result yet.** If Wi-Fi stays off after the restart (turned off by the user, or **Automatically restore Wi-Fi** off), the guard stays until Wi-Fi connects or the fault is seen again, on a wake or a tap too. If the radio wedges again before that, it shows the message instead of restarting: the guard errs toward not restarting.
- **Open once after the restart.** The one-shot flag `.adds/kobo-launch/open-fern-once` asks Fern's NickelMenu build to open Fern once after that boot ([NickelMenu fork](nickelmenu-fork.md)). Fern deletes the flag at every start, so a leftover can never fire later. Without that build, the Kobo restarts to Kobo Home and you tap **Fern**.
- **Removable.** Drop the patch and its line in `CORE_PATCHES` (`release/build-release.py`); the build then gives today's files back.

## 🎧 Bluetooth off before sleep and at exit

The radio firmware crashed when Bluetooth traffic reached a Bluetooth function the driver had switched off while `hci0` stayed registered ([above](#-what-the-december-10-radio-log-showed)). Fern now makes sure that state can't arise at the two moments it did.

- **Sleep.** When Fern goes to sleep with the radio up (`hci0` present), the [Audiobook Read-Along](plugin-maintenance.md#-automatic-bluetooth-on-entry-and-wake) releases the audio and the headset's button node, then powers Bluetooth off through `/dev/wmtBluetooth`: one driver write that switches the function off and unregisters `hci0` together, before the kernel's suspend hook runs. This holds whatever the read-along settings, with or without a saved headset. It's skipped while charging (stock KOReader doesn't sleep the kernel then), and an unplug while asleep turns the radio off then. If the system PulseAudio has stopped, `btmanager.lua` would stop `bluetoothd` to power off, so the plugin does that driver write itself: the same steps as the installed `btmanager.lua`'s Libra Colour path (one write of `0`, then at most 1.5 s for `hci0` to go), with `bluetoothd` kept. The wake then writes `1`, which registers the adapter again; without PulseAudio, read-along can't use the headphones anyway.
- **Don't enable auto-standby.** KOReader's **Autostandby timeout** (`auto_standby_timeout_seconds`, off on this Kobo) sleeps the kernel between page turns without a sleep event, so Fern can't turn Bluetooth off first and the kernel's suspend hook can leave `hci0` behind a switched-off function again.
- **Wake.** With **Automatically enable Bluetooth for read-along** on, the wake reconnect powers the radio on and reconnects the saved headset, as before. With it off, the radio is powered back on without connecting anything, and read-along ends if no headset route is there. After a headset **Disconnect** in Fern, the radio comes back on, still without connecting. Bluetooth turned off by hand stays off. If sleep couldn't turn the radio off, the wake turns it off once more before any Bluetooth traffic, then goes on as after a clean sleep. If that fails too, the wake skips the reconnect and the resume, and logs `Bluetooth could not be turned off after a failed sleep power-off`.
- **Exit to Kobo Home.** The [hand-off patch](../patches/koreader-v2026.07.1-monza-bt-handoff.patch) makes `nickel.sh` power Bluetooth off when `hci0` exists, after the Wi-Fi power-off and before Kobo Home starts: a firmware crash with Wi-Fi off was harmless to Wi-Fi. The write runs in the background and the wait is at most 3 s, so exit never hangs on it. Kobo Home then finds no adapter, and its start-up Bluetooth enable does a real power-on, as after a restart. If Kobo Home's own Bluetooth switch is off, Bluetooth stays off there.
- **Bounded.** The sleep power-off waits at most 1.5 s, and so does its retry at wake. At wake, the screen pauses about 0.7 s while the driver powers Bluetooth on, because the driver registers `hci0` inside that write (665 to 684 ms in the kernel logs of eight wakes; two power-ons outside a wake took 1.9 s). The plain power-on starts half a second after the wake, so the wake screen draws first, and a sleep within that half second leaves it to the next wake; with automatic reconnect on, the pause comes a tenth of a second after the wake. Either way the page or Home is drawn first, also when the wake is slow ([the page comes before Bluetooth](plugin-maintenance.md#-automatic-bluetooth-on-entry-and-wake)). With the [Background Bluetooth wake trial](plugin-maintenance.md#-automatic-bluetooth-on-entry-and-wake) on, that driver write runs in a child process and the screen doesn't pause. The rest of the Bluetooth power-on runs in the background (about 6 s at most), with or without the trial. A failure is logged and changes nothing else. Wi-Fi still waits its 6 s after the wake, and with the trial longer if the write hasn't ended. Wi-Fi's own return needs no such trial: its wait, power-on, scan, join and address all run in workers already.
- **Removable.** Drop the hand-off patch and its line in `CORE_PATCHES`; the sleep and wake changes are in the plugin's `main.lua` and `btui.lua`. `btmanager.lua` is changed only for the Background Bluetooth wake trial and for [a turn-on right after an off](plugin-maintenance.md#-automatic-bluetooth-on-entry-and-wake).

## 📝 Radio log saved by itself

When `wmt-wifi-power.sh` records the radio fault for the first time (`/tmp/fern-wifi-radio-fault` didn't exist yet), it saves a radio log with the [Fern tools](../nickelmenu/fern-tools/README.md#-save-radio-log-before-a-restart) at once ([auto-save patch](../patches/koreader-v2026.07.1-radio-log-autosave.patch)). That covers every path that can record it: the launch, a wake, a Wi-Fi tap and background work.

- **Once per fault.** Later failures of the same fault save nothing more. A new fault, after the radio worked again, saves a new log.
- **Never in the way.** It runs `tools.sh radio-log` in the background with no output kept: the Wi-Fi attempt, the screen and the Wi-Fi restart don't wait for it. When the firmware has `setsid`, it runs in its own session, so a sleep or exit doesn't stop it either. Without `setsid`, a sleep or exit that cancels the Wi-Fi attempt within its run can stop it, and its state stays `running`: after 25 s the restart treats that as a failed save and saves its own. It's stopped after 20 s; a normal run takes about 6 s.
- **No second copy at a restart.** Its state is in `/tmp/fern-wifi-radio-log` (`running`, then `saved` or `failed`). The Wi-Fi restart reuses a saved log, waits for a running one within its usual 9 s, and saves its own only when there is none or it failed.
- **With debug logging on** the restart runs the same way. KOReader's debug checks refuse to remove a task that was never set. The save did that in every case but one, so the restart stopped with an error before the reboot: when a log was saved already, when the restart saved its own, and when the Fern tools were missing. It went through only when it had waited for an earlier save that was still running. Host-tested only (`tests/radio/wifi-restart-input.lua`).
- **Needs the Fern tools** (`.adds/fern-tools/tools.sh`). Without them, one line in the crash log says so.

## 📡 When the restart notice appears

The cause of a wedge is still unknown, and the records that could date it (the kernel log, the system log and the fault markers) live in RAM, so a restart erases them.

- **First fault when Fern opens:** Fern [restarts the Kobo by itself](#-automatic-restart-at-opening). The radio log was saved when the fault was recorded, when the Fern tools are installed. Copy it over USB later, as in step 3 below.
- **The restart message** ("Restart the Kobo to fix it") means the fault came back after the Wi-Fi restart, or showed up where Fern doesn't restart (a Wi-Fi tap, more than 30 s after opening or a wake, narration playing). Fern saved a radio log [by itself](#-radio-log-saved-by-itself) when it first recorded the fault. Saving one by hand too, before restarting, adds what happened since:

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
    - `"cancelled"`: the caller used the function returned by a pending `connectFor` to end its wait and remove the deadline. Other callers can still use the worker.
    - `"unavailable"`: the connection couldn't start. This includes while suspended, so call it before the suspend sequence starts.
  - The bring-up runs in a background worker that the exit, suspend and Off paths cancel and reap.
- **`NetworkMgr:disableWifi()`** (no arguments, non-interactive) cancels and reaps any worker, then powers off through the checked helper. Call it only if the feature started the connection and nobody took it over. A radio already on or connecting belongs to the earlier caller.
- **`NetworkMgr.quietWifi:radioFault()`** returns true while the fault marker exists and `wlan0` is absent, or while the radio is recorded as not hearing.

### 📖 Wi-Fi when a linked book opens

With both Storyteller switches on, [the open check](library-sync.md#-sync-on-open-and-close) uses `connectFor` for up to 45 seconds. The normal worker waits for Bluetooth. A failed attempt finishes its own cleanup. Failure or timeout delays only the next automatic attempt on open by ten minutes. **Sync now** and an available connection still work. The [sleep save](library-sync.md#-sync-on-sleep) has its own limits.

The connection belongs to the opening book only if Wi-Fi was off and idle. The two-minute timer survives a trip to Home. Each check or save resets it. At expiry during narration, Fern waits for Audiobook Read-Along to report a pause or stop. A change in the quiet worker’s generation, a reader action that joins it, a download or a requested sync cancels the automatic Off. If **Sync now** takes over before the connection finishes, **Cancel** stops the worker unless another caller joined it. Closing a book ends its wait immediately. Sleep and Exit keep their own shutdown paths.

[Host tests with a simulated radio](../tests/radio/wifi-quiet.lua) cover Bluetooth going first and the saved choice. The radio and headphones still need a device test.

## 🧭 Scenarios

| Scenario | Expected |
|---|---|
| Cold launch, Wi-Fi on | Nickel connects within the bounded wait; Fern adopts the lease and, 5 s later, starts its own `dhcpcd` to renew it. |
| Launch after a previous exit | Same; the exit powered the radio off through the checked path. |
| Wake from sleep | Background restore; after sleep, Fern restarts the Kobo once for a wedged radio or one that registers without hearing (narration playing, the Kobo used since the wake, or after 30 s: the notice). |
| Toggle Wi-Fi in Fern | On: checked bring-up, restart notice on a radio fault. Off: checked power-off. |
| Exit or suspend during connect | Worker cancelled and reaped, then supplicant wait and checked power-off (≤ ~4 s extra in the worst case). |
| No known network in range | Unchanged: background attempt ends, the radio is powered off, no notice. Later launches still enable Wi-Fi. |
| Wi-Fi turned off in Fern | The launcher doesn't enable Nickel's Wi-Fi and doesn't wait. A Wi-Fi that Nickel already has on is still adopted. Background work doesn't undo the Off. |
| Power-off failed at exit | Recorded; the next power-on repeats the off first. If that still fails, or `wlan0` never registers, it's the radio fault. |
| Radio wedged | Fern's first bring-up records it; later launches skip the Nickel wait; one notice per session; waiting actions fail at once; a restart clears it. |
| Radio wedged when Fern opens from Home | Wi-Fi restart: radio log, guard and flag, reboot; Fern opens once by itself. |
| Still wedged after that restart | Restart message, no second restart, in this boot. |
| Radio wedged on a tap or background work | Restart message as before (none for background work); no Wi-Fi restart. |

## 🧪 Device test plan

Run with the headphones connected, so that Bluetooth stays protected.

1. **Reboot.** Check it first, because the Wi-Fi restart uses the same reboot. In Fern, tap **More › Power options › Reboot** and confirm if asked. Expect a clean restart to Kobo Home, not a screen stuck on "Rebooting…". If it hangs, hold the power button to restart, and report it before the Wi-Fi restart steps.
2. **Cold launch.** Restart the Kobo and open Fern from the Home tab with Wi-Fi on. Expect Wi-Fi to connect before or right after the library appears.
3. **Toggles.** Turn Wi-Fi off and on in Fern three times. Then exit to Home and relaunch.
4. **Exit during connect.** Sleep, wake, then exit within 5 s while Wi-Fi is still connecting. Relaunch and expect Wi-Fi to connect.
5. **Suspend during connect.** Wake and, within 5 s, put the Kobo back to sleep. Wake again and expect Wi-Fi to connect.
6. **Off stays off.** Turn Wi-Fi off in Fern and exit. Turn Wi-Fi off in Home too, then relaunch. Expect no Wi-Fi.
7. **Out of range.** Turn the router off or move out of range, then launch. Expect launch within about 12 s and no restart notice. Tap Wi-Fi On in the Fern popup and let it fail. Back in range, exit and relaunch: expect Wi-Fi to connect at launch.
8. **Bluetooth.** After each step, check that narration still plays on the headphones.

9. **Wi-Fi restart.** The fault counts only while `wlan0` is absent when you tap **Fern**. In an SSH session in Fern, run `touch /tmp/fern-wifi-radio-fault`. Turn the router off, so Nickel can't connect if its Wi-Fi comes on. Exit to Home, turn Wi-Fi off in Kobo Home so `wlan0` is gone, then tap **Fern**. Expected, not yet seen on the Kobo: "Restarting the Kobo…", a new `.adds/fern-tools/radio-log-*.txt`, a clean reboot, Fern opening once by itself with the book where it was, and `.adds/koreader/fern-wifi-restart.guard` present. Router on again: once Wi-Fi connects, the guard is gone. If `wlan0` was there at the tap (Kobo Home's Wi-Fi on), Fern removes the marker and nothing restarts. That isn't a failure: repeat with Wi-Fi off in Kobo Home.
10. **No second restart.** With the guard present, repeat the `touch` and the launch as in step 9: the restart message only, the guard gone, and a second launch in the same boot shows the message again.
11. **Wake.** The Kobo needs to sleep, so unplug the cable. Create the marker in Fern, sleep at least a minute, wake and leave narration off without touching the Kobo: "Restarting the Kobo…" within about 30 s, then as in step 9. With narration playing at the wake, or a page turned right after it: the message only. The not-hearing case can't be made on purpose; if it happens, expect the same restart and a `scan never finished` line in the crash log.

12. **Bluetooth off for sleep.** Connect the headphones in Fern and start narration. Sleep for at least a minute, then wake. Expect narration to resume on the headphones within about 15 s. In the crash log: `Audiobook: Suspend — Bluetooth off for sleep: ok` and `Audiobook: wake Bluetooth route ok`. Repeat once while paused (it stays paused) and once with the headphones in their case (read-along ends with "Headphones are not connected").
13. **Exit to Home.** With the headphones connected in Fern, exit to Kobo Home. Expect Kobo Home to come up normally. In the crash log: `Libra Colour: Bluetooth off for Home`. Report it if the line says `Bluetooth still registered after 3 s` instead: the driver didn't unregister `hci0` in time, and Kobo Home started with it. In Kobo Home, check that Bluetooth follows its own switch (on: it comes on and the headphones can connect there).
14. **Back and forth.** Exit to Home, wait 10 s, open Fern again. Expect Wi-Fi to connect and narration to play on the headphones.
15. **Radio log by itself** (SSH, doesn't touch the radio). In Fern, first run `command -v setsid` and note whether it prints a path (without one, a sleep or exit can cut the save short). Then paste this as one line, so the two runs follow each other and the test markers go at once: `touch /tmp/fern-wifi-off-failed; cd /mnt/onboard/.adds/koreader && ./wmt-wifi-power.sh unregistered; echo $?; ./wmt-wifi-power.sh unregistered; echo $?; rm -f /tmp/fern-wifi-off-failed /tmp/fern-wifi-radio-fault`. Expect `3` twice, at once. Within about 10 s, expect exactly one new `.adds/fern-tools/radio-log-*.txt` and `cat /tmp/fern-wifi-radio-log` showing `saved`; then `rm /tmp/fern-wifi-radio-log`. Keep the markers short-lived: while `/tmp/fern-wifi-off-failed` exists, any Fern Wi-Fi power-on writes `0` to the radio first, and a Wi-Fi that works in between clears the fault marker, so a second run would save a second log.

After a sleep and wake with the headphones (step 12), save a radio log and check the kernel lines: `wmt_core_suspend:Turning off BT` should be absent at that sleep, and `EXCEPTION`, `trg_assert` and `Trigger chip reset` absent throughout. Note also any `btif failed to suspend`.

From the crash log, report these lines: `wmt-wifi-power.sh` messages, `Input/output error`, `did not come up`, and `radio is not responding`. Also report whether `/tmp/fern-wifi-off-failed` or `/tmp/fern-wifi-radio-fault` exists, and the `automatic restart` lines. If a wedge happens, confirm the notice, save the radio log ([above](#-when-the-restart-notice-appears)), restart, and check that Wi-Fi returns on its own. Also check that `/tmp` is tmpfs (`mount | grep ' /tmp '`).

## 📦 Install and rollback

`release/build-release.py` builds these files: the radio, restart, radio log, fixes, address renewal and Bluetooth hand-off patches come near the end of `CORE_PATCHES`, in that order. `disable-wifi.sh` and `obtain-ip.sh` are pinned core files. Install them with the [batch transfer tool](usb.md#-manifest-batch-transfer-tool):

- `.adds/koreader/koreader.sh` (the restart patch marks a launch from Home)
- `.adds/koreader/enable-wifi.sh`
- `.adds/koreader/disable-wifi.sh`
- `.adds/koreader/nickel.sh` (the hand-off patch adds Bluetooth off at exit)
- `.adds/koreader/obtain-ip.sh` (the address renewal patch adds `--adopt`)
- `.adds/koreader/wmt-wifi-power.sh` (new; the auto-save patch adds the radio log)
- `.adds/koreader/frontend/device/kobo/device.lua` (the address renewal patch: `obtainIP` and `releaseIP` end the renewal first)
- `.adds/koreader/frontend/ui/network/koboquietwifi.lua`
- `.adds/koreader/plugins/audiobook.koplugin/main.lua` (from the fork; Bluetooth off before sleep and back on at wake)
- `.adds/koreader/plugins/audiobook.koplugin/btui.lua` (from the fork; tells a headset Disconnect from Bluetooth turned off by hand). Never the fork's `btmanager.lua`.
- `.adds/koreader/frontend/ui/network/manager.lua`
- `.adds/koreader/frontend/ui/network/networklistener.lua`
- `.adds/koreader/patches/FernWifiScan.lua`
- `.adds/koreader/patches/2-fern-dialogs-shared.lua`
- `.adds/koreader/patches/FernFields.lua` and `.adds/koreader/patches/FernWindow.lua` (the shared dialogs load both)
- `.adds/koreader/patches/KoboPopup.lua`
- `.adds/koreader/patches/kobo-status-popups.lua`
- `.adds/koreader/patches/KoboStatusPopups.lua`
- `.adds/kobo-launch/wifi.py`
- `.adds/nm/koreader`

The address renewal needs four of these together, at an install and at a rollback: `obtain-ip.sh`, `device.lua`, `manager.lua` and `koboquietwifi.lua`. No mix of older and newer ones keeps Fern from opening, going off or sleeping:

| The older one | What happens |
|---|---|
| `koboquietwifi.lua` or `manager.lua` | No renewal, as before the patch |
| `device.lua` | The renewal works. Another network or Disconnect in the first seconds doesn't end it, so a `dhcpcd` can start after a Disconnect |
| `obtain-ip.sh` | It ignores `--adopt`: it gives the address back and asks for a new one, so Wi-Fi is without an address for a moment |

The December 9 install (`private/fern-quick4-v1-20261209`) shipped these files inside a larger batch of 23 that also carried status bar, menu, audiobook and Storyteller changes. Its `rollback` restores all 23, not only the radio files. To undo only the radio change, copy the files above back from that record's `preimage/files/` and delete `.adds/koreader/wmt-wifi-power.sh`, which had no earlier version. Then restart the Kobo so NickelMenu reloads its entry.
