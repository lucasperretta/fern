# 🏠 NickelMenu fork: Fern Home tab

Status: 🔄 built on the maintainer's Docker host and prepared in the repo. Nothing is installed on the Kobo.

The Kobo Home bottom bar keeps NickelMenu's tab, labelled **Fern** with its own icon. A tap opens Fern through the existing launcher entry, with its Wi-Fi and Bluetooth chain. A long press opens the usual NickelMenu list (SSH, USB recovery and the other entries).

## 🧬 Base and change

- **Base.** Nico Verbruggen's Qt6 NickelMenu fork, tag `fork-v1.5` (commit `3463076`), the version installed on the Kobo. Upstream: <https://github.com/nicoverbruggen/NickelMenu> (remote `upstream`; nothing pushed).
- **Checkout.** `forks/NickelMenu`, branch `fern/home-tap-launch`, four commits on top of the tag: `52a942b` adds the feature, `d8e413f` applies the review fixes, `75e39e1` applies the recheck fixes and `57839c8` makes the long-press hit test accept an ancestor of the tab. NickelHook submodule unchanged at `03abed0`.
- **Code.** `src/nickelmenu.cc` and the option list in `res/doc`. Stock fork-v1.5 only connects the tab's `tapped()` signal, which always opens the popup. The patch adds one opt-in setting:

  `experimental:menu_main_15505_tap_item:<label>`

  - **Tap.** Reloads the config, then runs the main menu item whose label matches exactly. It calls the same `nm_menu_item_do` that a tap in the popup uses, so `chain_success`, `chain_failure` and `chain_always` behave identically. Because the reload comes first, a `tap_item` line added or removed over USB or SSH applies to the next tap without a restart.
  - **Repeated taps.** For 10 seconds after the item runs, further taps are logged and ignored, so a second tap while Bluetooth and Wi-Fi come up does not run the chain again. A long press still opens the popup during those 10 seconds. The guard is kept for the whole Nickel process, so it also holds if Nickel rebuilds the Home bar.
  - **Long press.** A filter on the application watches press, move and release events. It observes them without consuming any. A press counts when its screen position falls inside the visible tab and the tab is the widget drawn there, whether Qt delivers it to the tab, to an ancestor or to the tab's top-level window. A press on something covering the tab, such as the on-screen keyboard or an overlay, does not count. Presses are skipped while any popup is open and when they go to another window, such as a dialog. Holding for 600 ms opens the normal popup and marks the gesture. The `tapped()` that may follow when the finger lifts is ignored, so lifting after a long press does not launch Fern. The next press on the tab clears the mark.
  - **Closing the list on the tab.** When a press outside the open list closes it, Qt may replay that press to the widget underneath, which may be the tab. That press does not start the timer, and the `tapped()` it causes is ignored, so tapping **Fern** to close the list does not launch Fern. The next press clears this, so a later normal tap works.
  - **What stops the timer.** Lifting the finger, the finger that started the hold sliding off the tab, and the tap handler acting. Other fingers and mouse moves without a pressed button (synthetic enter and leave) are ignored. The tap handler acting covers Nickel emitting `tapped()` on finger-down: later deliveries of the same press do not restart the timer. If the tab is gone or hidden when the timer fires, nothing opens.
  - **Defaults.** Without the option, the timer never starts and a tap opens the popup. It behaves the same, with one extra config reload, which scans the config files and also reruns the menu generators. If no main item has the configured label, a tap logs it and opens the popup.

## 🛟 Keeping the menu reachable

If long press does not work on the device (for example, Nickel consumes the raw press before the application filter sees it), every tap launches Fern and the popup is hidden. Recover in any of these ways, from least to most invasive:

1. Delete or comment out the `tap_item` line in `.adds/nm/options-ui`, over USB from Kobo Home or SSH from Fern. The next tap opens the menu. No restart is needed because the tap reloads the config.
2. Change `tap_item` to a label that no main item uses. A tap then falls back to the menu.
3. Reinstall the archived stock package (see rollback). It ignores `tap_item`.

## 🔨 Build

Built on the maintainer's Docker host (maintainer's private notes, `private/agent/private-details.md`) in the pinned kobuild Qt6 image from `tools/build.sh`: `ghcr.io/nicoverbruggen/kobuild:qt6-v0.5.3@sha256:b939301323e1bed0bf6b0bee43b8791db2efdf01231d4245c1f972d57433644a`. Following the server-access rules, Docker was driven through the host's local Portainer API rather than the Docker CLI. Sources went over SSH.

1. Copy `Makefile src res NickelHook test/package.py` into a temporary directory on the build host (`mktemp -d ~/nm-fern-build.XXXXXX`, subfolders `src-tree/` and `out/`). Take them from the commit with `git archive`, and NickelHook from its pinned commit, so uncommitted files stay out of the build.
2. Pull the image by digest: `POST /api/endpoints/<local>/docker/images/create?fromImage=<image@digest>`.
3. Create and start one container that mirrors the Qt6 branch of `tools/build.sh`. Use user `1000:1000`, `HOME=/tmp`, network `none`, working directory `/work`, and binds `src-tree:/src:ro` and `out:/work:rw`. The entry point is `sh -ec` with the script's body and arguments `6 fork-v1.5-fern.4-g0503555 2`, which runs:

   ```sh
   make NH_QT_MAJOR=6 NM_UNINSTALL_CONFIGDIR=1 VERSION=fork-v1.5-fern.4-g0503555 clean
   make NH_QT_MAJOR=6 NM_UNINSTALL_CONFIGDIR=1 VERSION=fork-v1.5-fern.4-g0503555 -j2 all
   make NH_QT_MAJOR=6 NM_UNINSTALL_CONFIGDIR=1 VERSION=fork-v1.5-fern.4-g0503555 strip
   make NH_QT_MAJOR=6 NM_UNINSTALL_CONFIGDIR=1 VERSION=fork-v1.5-fern.4-g0503555 kobo
   python3 /src/test/package.py Kobo.tgz --qt 6 --readelf arm-linux-gnueabihf-readelf
   ```

4. Read the logs, delete the container, copy `Kobo.tgz` and `libnm.so` back over SSH, then delete the build directory and the image.

On a machine where the Docker CLI is permitted, the equivalent command is `sh tools/build.sh --qt 6 --version fork-v1.5-fern.4-g0503555`.

**Toolchain check.** Each Fern build is paired with a control: the same container on unmodified `fork-v1.5` with version `fork-v1.5`. Each time the control reproduced the installed `libnm.so` byte for byte (SHA-256 `8ae1b75f1e7f5e3b56659c9dd338318078d797e4591aa5e64065501019ac601a`, the library inside the archived stock package). The only difference in the Fern build is the patch.

**Reproducibility.** Only `libnm.so` is reproducible. `Kobo.tgz` embeds the build time as the modification time of its tar member, so its hash changes on every build; compare the library inside it instead.

**Artifacts** (git-ignored, `private/nickelmenu-fern-build/`, with `SHA256SUMS`, `build.log` and `baseline-build.log`):

| File | SHA-256 |
|---|---|
| `Kobo.tgz` (only member `imageformats/libnm.so`, root-owned, 0755) | `f0ade32a0172c5fd08883da451975745e887912d74baf080983999acf2e9f23b` |
| `libnm.so` | `6448ffbaa3771fd085ce29358c34ad5b28629e1e4803e109c1474c47e38f4ac1` |
| `baseline-libnm.so` (the control build, not for install) | `8ae1b75f1e7f5e3b56659c9dd338318078d797e4591aa5e64065501019ac601a` |

The build compiled with `-Werror` and the package checker passed paths, permissions, ARM hard-float and Qt6 dependencies. The Qt5 target was not built.

## 📦 Install (proposed, not applied)

Apply in one USB session after review, following [the USB procedure](usb.md):

1. Compare the device's current `.adds/nm/options-ui` and `.adds/nm/koreader` with the expected installed versions by SHA-256. Stop if either differs; something changed on the device since the last recorded install.
   - `options-ui`: [nickelmenu/appearance/options-ui](../nickelmenu/appearance/options-ui), the **Apps** tab (`b2af769c54666f8d0142fbd1108ce8a97197ddd5feed703e29172de1c58d4538`).
   - `koreader`: the version from commit `e91df40` (`git show e91df40:nickelmenu/koreader`, `335968b4d9db0ac64f727f7bc8138c3b9b1b8d146fd6cd31ea3de05469d1ace9`). It is the last recorded install of this file (Wi-Fi trace transfer manifest, a local record at `private/records/home-trace-transfer.tsv`). The later `0dc267e` version (`7cbd5c9b79a7d84e765138f3c0544727470edad0fc65f5366f6679df0ad2f575`), which adds uptime stamps to the launch trace, has no install record. If the device has it, stop and reconcile the record first.

   Then back up both files to the Mac. Never leave a backup as a non-dot file inside `.adds/nm`: NickelMenu reads every such file as config, so the copy would duplicate the menu entries and its old options could win over the new ones.
2. Copy `private/nickelmenu-fern-build/Kobo.tgz` to `.kobo/Kobo.tgz`.
3. Replace `.adds/nm/options-ui` with [nickelmenu/fern-tab/options-ui](../nickelmenu/fern-tab/options-ui). It sets the label to **Fern**, the icons to `.adds/nm/.fern.png` and `.adds/nm/.fern-active.png`, and `tap_item` to `▤ Fern`.
4. Install [nickelmenu/koreader](../nickelmenu/koreader). Against the `0dc267e` version only its label changed, from `▤ KOReader` to `▤ Fern`, to match `tap_item`. Against the installed `e91df40` version it also carries the `0dc267e` uptime stamps in its trace command; its Wi-Fi and Bluetooth actions are unchanged. Ship the matching `0dc267e` launch-trace changes in the same session, or decide before install that this entry goes alone. Copy the icons [.fern.png](../nickelmenu/fern-tab/.fern.png) and [.fern-active.png](../nickelmenu/fern-tab/.fern-active.png) to `.adds/nm/`.
5. Read back hashes, eject, and let the boot updater consume the package. NickelMenu rewrites `.adds/nm/doc` once for the new version.

## ↩️ Rollback

Copy the archived stock package `recovery/Kobo-readalong-recovery/packages/NickelMenu-fork-v1.5/Kobo.tgz` (SHA-256 `a0fb20abadcda1bed4b29d1bd351f5f08e64b249d1ad30393f955923079900b8`) to `.kobo/Kobo.tgz` and restart. Restore the backed-up `options-ui`, or [nickelmenu/appearance/options-ui](../nickelmenu/appearance/options-ui) for the previous **Apps** tab, and restore the backed-up `koreader` entry so its label is `▤ KOReader` again. The icons can stay; nothing references them once `options-ui` is restored. The stock build ignores a leftover `tap_item` line.

## 🧪 Device test

After restarting with the package and config installed:

1. **Version.** Before anything else, open a second USB or SSH session after the restart and confirm `.adds/.nm.initialized` reads `NickelMenu fork-v1.5-fern.4-g0503555`. Any other string means the package was not consumed, or NickelMenu could not rewrite `.adds/nm/doc` and its marker, which looks the same. Either way, stop: the rest of the test would exercise the old build.
2. **Label and icon.** The Home bar shows **Fern**.
3. **Long press.** From Home, hold **Fern** for about one second. The NickelMenu list appears while you hold. Note whether the tab looks stuck in its pressed state after the list opens.
4. **Lift after long press.** Lift your finger. The list stays open and Fern does not start.
5. **Close on the tab.** With the list still open, tap **Fern**. The list closes and Fern does not start.
6. **Other tabs.** Tap another Home tab, then return to Home. The tabs still respond after the long press.
7. **Menu entries.** Long-press again and open one entry, such as SSH, to confirm the list still works.
8. **Tap after an entry.** After picking the entry in step 7, tap **Fern** once. Fern launches on that one tap. If it takes a second tap, report it. Then return to Kobo Home and wait 10 seconds.
9. **Slide off.** Press **Fern**, slide your finger off the tab while holding, wait two seconds, then lift. The list does not open.
10. **Covered tab.** Open the Home search so the keyboard covers the bottom bar, and hold its bottom-right key for about one second. Then open a book and long-press a word at the bottom right of a page. Neither opens the NickelMenu list.
    - Only the keyboard half exercises the hit test. With a book open, the Home bar is expected to be hidden, so the visibility check rejects that press before the hit test runs.
11. **Tap after the menu.** Long-press, lift, and close the list by tapping outside. With Wi-Fi and Bluetooth off, tap **Fern** once. Fern opens on that first tap, Bluetooth is on and Wi-Fi is connected. `.adds/kobo-launch/wifi-launch.trace` has a fresh `tap` line. If that first tap does nothing and a second tap is needed, report it.
12. **Quick tap.** Return to Kobo Home and wait 10 seconds. Tap **Fern** quickly and watch the screen. The list does not appear 600 ms later, before Fern takes over.
13. **Second tap during launch.** Return to Kobo Home and wait 10 seconds. Tap **Fern** twice in quick succession. Fern starts once and the second tap does nothing; the log has an `ignoring tap on the NickelMenu tab` line.
14. **Hold during launch.** Return to Kobo Home and wait 10 seconds. Tap **Fern** once, then at once press and hold **Fern** again before Fern takes over the screen. The list opens while you hold, lifting does not start a second launch, and the log has one `running item` line for this launch. If Fern takes over before the hold reaches 600 ms, report the step as not reached.

Steps 3 to 7 come first, so a long-press failure is found before Fern takes over the screen in step 8. Report the result of each step. If step 3 fails, apply recovery 1 and send `logread | grep -i nickelmenu`. The patch logs `held for 600 ms`, `ignoring the tap that ended a long press`, `ignoring the tap that closed the NickelMenu popup`, `slid off` and `ignoring tap on the NickelMenu tab`.

## ⚠️ Risks

- Long-press detection relies on the application filter seeing a raw mouse or touch press, at the tab's window or at any widget in it, before a gesture recognizer consumes it. The code does not prove this. Only the device test can.
- A press counts only when the widget Qt finds at that point is the tab, a child of it or an ancestor of it. The ancestor case covers Nickel marking the tab transparent to mouse events: Qt then skips the tab and finds the widget it sits in. A widget drawn over the tab is none of the three, so it is still rejected. If Nickel keeps an invisible widget over the bottom bar, or if Qt finds no widget there at all, no press counts and long press never opens the list; step 3 would show this, with no `held for 600 ms` line in the log.
- If Nickel emits `tapped()` on press instead of release, the tap launches Fern at once and the timer stops, so a long press never opens the list. Step 3 would show this.
- The popup opens while the finger is still down. Qt's menu ignores a release that did not start inside it, so the list should stay open. This is the behavior step 4 checks.
- If the item fails to start Fern, taps stay ignored for the rest of the 10 seconds. Wait, or long-press and pick the entry from the list.
- The press reads `tap_item` without reloading the config. After adding the line without a restart, the first press counts as a tap even when held; that tap reloads the config and long press works from then on.
- Experimental options take the first value found across `.adds/nm` files. Keep `label`, `icon`, `icon_active` and `tap_item` in `options-ui` only.
