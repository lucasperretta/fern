# 🏠 NickelMenu fork: Fern tab

The current package uses `fork-v1.5-fern.12-g8f5387e-dirty`. The build includes one change to the dispatcher on top of the previous build. The library is pinned in `release/build-release.py`.

## 🔔 Bluetooth at launch

Fern still requests Bluetooth power first. The dispatcher hides “Bluetooth is already enabled.” only for the first Bluetooth enable action in the Fern entry on Kobo Home. It keeps the action result, the remaining launch steps, feedback requested by a caller, errors and every other notice. The Fern tab, the NickelMenu entry and the one-shot open share this path. Run `tests/nickelmenu-launch-notice.py` to check the dispatcher.

The library in this package has SHA-256 `24dda9f28219c5921c5407a84cde637f7a0b28fe575376cb1febcc7d0ddcc5ce`. The previous package below remains the rollback for this change.

The Kobo Home bottom bar keeps NickelMenu's tab, labelled **Fern** with its own icon, as the second tab, right after the first stock tab (Home). A tap opens Fern through the existing launcher entry, with its Wi-Fi and Bluetooth chain. A long press opens the usual NickelMenu list (SSH, the [Fern tools](../nickelmenu/fern-tools/README.md) and the other entries).

## 🧬 Base and change

- **Base.** Nico Verbruggen's Qt6 NickelMenu fork, tag `fork-v1.5` (commit `3463076`), the base of the installed Fern build. Upstream: <https://github.com/nicoverbruggen/NickelMenu> (remote `upstream`; nothing pushed).
- **Checkout.** `forks/NickelMenu`, branch `fern/home-tap-launch`, eight changes on top of the tag: the feature, two rounds of review fixes, a long-press hit test that accepts an ancestor of the tab, the tab-position option, restoring the tab's colors after a long press, `second` and numbered positions (`29a3b0f`), the one-shot open after a Fern restart (`810e704`), passing Kobo Home's rotation to Fern (`2edbecb`), and opening Fern even when that rotation can't be read (`8f5387e`). The `fern.12` build was made from `8f5387e`, exported with `git archive`. NickelHook submodule unchanged at `03abed0`.
- **Code.** `src/nickelmenu.cc` and the option list in `res/doc`. Stock fork-v1.5 only connects the tab's `tapped()` signal, which always opens the popup, and always adds the tab last. The patch adds three opt-in settings:

  `experimental:menu_main_15505_tap_item:<label>`

  - **Tap.** Reloads the config, then runs the main menu item whose label matches exactly. It calls the same `nm_menu_item_do` that a tap in the popup uses, so `chain_success`, `chain_failure` and `chain_always` behave identically. Because the reload comes first, a `tap_item` line added or removed over USB or SSH applies to the next tap without a restart.
  - **Repeated taps.** For 10 seconds after the item runs, further taps are logged and ignored, so a second tap while Bluetooth and Wi-Fi come up does not run the chain again. A long press still opens the popup during those 10 seconds. The guard is kept for the whole Nickel process, so it also holds if Nickel rebuilds the Home bar.
  - **Long press.** A filter on the application watches press, move and release events. It observes them without consuming any. A press counts when its screen position falls inside the visible tab and the tab is the widget drawn there, whether Qt delivers it to the tab, to an ancestor or to the tab's top-level window. A press on something covering the tab, such as the on-screen keyboard or an overlay, does not count. Presses are skipped while any popup is open and when they go to another window, such as a dialog. Holding for 600 ms opens the normal popup and marks the gesture. The `tapped()` that may follow when the finger lifts is ignored, so lifting after a long press does not launch Fern. The next press on the tab clears the mark.
  - **Closing the list on the tab.** When a press outside the open list closes it, Qt may replay that press to the widget underneath, which may be the tab. That press does not start the timer, and the `tapped()` it causes is ignored, so tapping **Fern** to close the list does not launch Fern. The next press clears this, so a later normal tap works.
  - **What stops the timer.** Lifting the finger, the finger that started the hold sliding off the tab, and the tap handler acting. Other fingers and mouse moves without a pressed button (synthetic enter and leave) are ignored. The tap handler acting covers Nickel emitting `tapped()` on finger-down: later deliveries of the same press do not restart the timer. If the tab is gone or hidden when the timer fires, nothing opens.
  - **Tab colors after a long press.** Nickel draws a pressed tab reversed: dark background, light icon and label. In firmware 6.0.279225, `MainNavButton::tapGesture` reverses the colors when the tab's tap gesture starts, and calls `MainNavButton::defaultColors` (then emits `tapped()`) only when that gesture finishes or is canceled. The popup that a long press opens while the finger is down takes the rest of the touch, so the tab's gesture never ends. Builds up to `fork-v1.5-fern.5` therefore left **Fern** dark after a long press, whether an entry was picked or the list dismissed, and even after another tab was selected, until **Fern** was pressed again. The fix resolves `MainNavButton::defaultColors` as an optional symbol and calls it on the tab when the hold opens the list, again when that finger lifts, and whenever the list closes. Nickel's own method restores the colors and schedules a repaint only if they are reversed, so the extra calls are no-ops. Each call logs `restoring the NickelMenu tab colors (<why>)`. If the symbol is missing, that is logged once and the tab behaves as before. A plain tap is unchanged: Nickel restores the colors itself before `tapped()`.
  - **Defaults.** Without the option, the timer never starts and a tap opens the popup. It behaves the same, with one extra config reload, which scans the config files and also reruns the menu generators. If no main item has the configured label, a tap logs it and opens the popup.

  `experimental:menu_main_15505_position:<p>`, set to `second` in the Fern config

  - **Placement.** `<p>` is `first`, `second` or a 1-based number (`1` is `first`, `2` is `second`). The tab goes in front of the `<p>`th stock `MainNavButton` in the bar's layout, hidden or visible, with the same stretch the stock code uses, so `second` puts it right after the first stock tab. Hidden buttons count, so with a hidden first button `second` would land after it. The index is looked up rather than assumed, because the layout may contain spacers or stretch items. `last`, no line or an unknown value keeps the stock placement after the last item. If the layout has fewer than `<p>` stock buttons, that is logged with the count found and the tab goes last. The log says `Added button first, at layout index <n>.`, `Added button at position <p>, at layout index <n>.` or `Added button last, ...`. The option is read once, when Nickel builds the bar, so a change needs a restart.
  - **Per-index options.** `menu_main_15505_<n>_label`, `_icon`, `_icon_active` and `_enabled` are applied to the stock buttons before the tab is inserted, so `<n>` still counts the stock layout items (0 Home, 1 My Books, and so on, as in `res/doc`), never the Fern tab.
  - **Popup position.** Stock anchors the list at the tab's right edge, which only works for the last tab (Qt pushes it back on screen, so it ends at the right edge above the tab). In any other position, the list is anchored at the tab's own left edge, at the same height; Qt still pushes a list that would overflow the right edge back on screen. Tap, long press and the hit test measure against the tab's own rectangle and do not depend on its position.
  - **Older builds.** Stock fork-v1.5 and the earlier `fork-v1.5-fern.4-g0503555` build ignore the option (unknown experimental options are ignored) and keep the tab last. The `fern.5` and `fern.6` builds accept only `first`; they log `second` as unknown and keep the tab last.

  `experimental:menu_main_15505_open_once:<path>`, set in the Fern config to `/mnt/onboard/.adds/kobo-launch/open-fern-once`

  - **Why.** When Fern finds the Wi-Fi radio stuck as it opens, it restarts the Kobo once by itself ([Wi-Fi radio](wifi-radio.md#-automatic-restart-at-opening)). Just before the restart it writes this flag, so Fern opens again by itself after the boot instead of leaving the user on Kobo Home.
  - **Consume first.** The first time Nickel builds the tab in a process, NickelMenu takes the flag away before doing anything else: it renames it to a hidden name in the same folder, reads its modification time there, and deletes it. The flag is therefore gone even if the launch fails, and it can never fire twice. The check runs once per Nickel process; a later rebuild of the Home bar does not check again. A missing flag costs one failed `rename`.
  - **Fresh only.** The flag counts only if it was modified in the last 15 minutes (or at most a minute in the future, for clock adjustments). An older flag, a directory or a symlink is deleted without a launch. If the flag can't be moved, NickelMenu tries to delete it and does not launch.
  - **Launch.** For a fresh flag, 8 seconds after the tab is built NickelMenu reloads the config and runs the `tap_item` item through the same `nm_menu_item_do` a tap uses, so the full Bluetooth and Wi-Fi launch chain runs unchanged and the 10-second repeat-tap guard starts as after a tap.
  - **When it does not launch.** At that moment, if the tab is gone, hidden or covered, a popup, a modal dialog or another window is up (the USB connection prompt, the low-battery dialog, first-boot setup), the screen was touched since the tab was built, the tap item already ran, or no `tap_item` matches a main item, nothing runs. The flag is already gone, so the user taps **Fern** as usual.
  - **Logs.** Every decision is logged with an `open_once:` prefix: `no flag at`, `flag ... deleted, <n> s old, running the tap item in 8000 ms`, `... not opening` with the reason, `running item`, and any failed `rename`, `stat` or `unlink`.
  - **Defaults.** Without the option, nothing is read and nothing changes. Builds before `fern.8` ignore the option. The flag logic is plain C in `src/openonce.c`, with a host unit test in `test/open_once_test.c`, run by `tests/nickelmenu-open-once.py`.

## 🛟 Keeping the menu reachable

If long press does not work on the device (for example, Nickel consumes the raw press before the application filter sees it), every tap launches Fern and the popup is hidden. Recover in any of these ways, from least to most invasive:

1. Delete or comment out the `tap_item` line in `.adds/nm/options-ui`, over USB from Kobo Home or SSH from Fern. The next tap opens the menu. No restart is needed because the tap reloads the config.
2. Change `tap_item` to a label that no main item uses. A tap then falls back to the menu.
3. Reinstall the archived stock package (see rollback). It ignores `tap_item`.

## 🔨 Build

Build in the pinned kobuild Qt6 image from `tools/build.sh`, `ghcr.io/nicoverbruggen/kobuild:qt6-v0.5.3@sha256:b939301323e1bed0bf6b0bee43b8791db2efdf01231d4245c1f972d57433644a`:

```sh
sh tools/build.sh --qt 6 --version fork-v1.5-fern.<n>-g<commit>
```

`tools/build.sh` copies `Makefile src res NickelHook` from the checkout it is run in, so uncommitted files would be built too. Run it from a clean checkout, or first extract the commit with `git archive` (with NickelHook at its pinned commit) and build from that; otherwise mark the version `-dirty`. The script runs, with `NH_QT_MAJOR=6 NM_UNINSTALL_CONFIGDIR=1 VERSION=<version>`, `make clean`, `make all`, `make strip` and `make kobo`, then `test/package.py Kobo.tgz --qt 6` to check the package. The maintainer's build host runs the same steps through its container API; that procedure is in the maintainer's private records. If the build host can't reach the registry, fetch the image's manifest and layers by digest on another machine, check each blob's SHA-256, and load them on the build host (`docker load`); the loaded image ID must equal the manifest's config digest.

The version is `fork-v1.5-fern.<n>-g<commit>`: `<n>` counts the Fern changes on top of the tag and `<commit>` is the commit built. `-dirty` marks a build that includes uncommitted changes.

**Toolchain check.** Each Fern build is paired with a control: the same container on unmodified `fork-v1.5` with version `fork-v1.5`. Each time the control reproduced the installed stock `libnm.so` byte for byte (SHA-256 `8ae1b75f1e7f5e3b56659c9dd338318078d797e4591aa5e64065501019ac601a`, the library inside the archived stock package). The only difference in the Fern build is the patch.

**Reproducibility.** Only `libnm.so` is reproducible. `Kobo.tgz` embeds the build time as the modification time of its tar member, so its hash changes on every build; compare the library inside it instead.

**Artifacts** (git-ignored, `private/nickelmenu-fern-build-rotation-fallback/`, with `SHA256SUMS`, `build.log` and `baseline-build.log`), build `fork-v1.5-fern.12-g8f5387e`:

| File | SHA-256 |
|---|---|
| `Kobo.tgz` (only member `imageformats/libnm.so`, root-owned, 0755) | `3f7fde5e4b8b9f7fccdb10f48b2e54ae70aedb9fd2079e16d15fef6813f97729` |
| `libnm.so` (pinned in `release/build-release.py`) | `ff6a58c713c417bff4a2afe36c14cbbea2037e0ee93faf6e1ebd63ecdafe15f7` |
| `baseline-libnm.so` (the control build, not for install) | `8ae1b75f1e7f5e3b56659c9dd338318078d797e4591aa5e64065501019ac601a` |

The previous build, the one in Fern 0.2 (it refused to open Fern when Kobo Home's rotation couldn't be read), is kept for rollback in the same folder as `rollback-fern-0.2-Kobo.tgz`: `Kobo.tgz` `8377510c9cdd10175afa5bd04e015a5b753c844f614bb0eb76d6370296014669`, `libnm.so` `39b8e1bfa5f638658ddcfd372bbef8716dc6ce121db0d83d8385db0ebc12433e`. Earlier builds (`fern.4` to `fern.8`) and their hashes are in the maintainer's private records. To package one of them with `release/build-release.py`, pass `--nickelmenu-lib-sha256` with its library hash. Each build compiled with `-Werror` and the package checker passed paths, permissions, ARM hard-float and Qt6 dependencies. The Qt5 target was not built.

Then clean up as [Builds and cleanup](../AGENTS.md#-builds-and-cleanup) in AGENTS.md says.

## 📦 Install

`release/build-release.py` packages the Fern tab files with the rest of Fern: `.adds/nm/koreader` (the `▤ Fern` entry), `.adds/nm/options-ui` from [nickelmenu/fern-tab/options-ui](../nickelmenu/fern-tab/options-ui) (label **Fern**, icons `.adds/nm/.fern.png` and `.adds/nm/.fern-active.png`, `tap_item` `▤ Fern`, `position` `second`, `open_once` `/mnt/onboard/.adds/kobo-launch/open-fern-once`), the two icons, and `.kobo/Kobo.tgz`. Install the `.adds/` files with the [batch transfer tool](usb.md#-manifest-batch-transfer-tool) and copy `Kobo.tgz` to `.kobo/` in the same USB session. Read back, eject and let the boot updater consume the package; NickelMenu rewrites `.adds/nm/doc` once for the new version.

Never leave a backup as a non-dot file inside `.adds/nm`: NickelMenu reads every such file as config, so the copy would duplicate the menu entries and its old options could win over the new ones.

## ↩️ Rollback

Copy the archived stock package `recovery/Kobo-readalong-recovery/packages/NickelMenu-fork-v1.5/Kobo.tgz` (SHA-256 `a0fb20abadcda1bed4b29d1bd351f5f08e64b249d1ad30393f955923079900b8`) to `.kobo/Kobo.tgz` and restart. Roll back the `.adds/` files with the batch tool's `rollback` (it undoes the whole batch, including any unrelated files it carried), or restore `options-ui` and the `koreader` entry by hand from the batch's preimage under `private/<batch>/preimage/files/`. The icons can stay; nothing references them once `options-ui` is restored. The stock build ignores a leftover `tap_item` line, and every build before `fern.8` ignores `open_once`; to undo only the one-shot open, reinstall the `fern.7` package or delete the `open_once` line.

## 🧪 Device test

After restarting with the package and config installed:

1. **Version.** Open a second USB or SSH session after the restart. Confirm that `.adds/.nm.initialized` contains `NickelMenu ` followed by the version of the package installed. If the marker differs, check whether the updater consumed the package and whether NickelMenu could rewrite `.adds/nm/doc` and its marker before continuing.
2. **Label, icon and order.** The Home bar shows **Fern** as its second tab, right after Home, and the stock tabs keep their order and labels around it. The log has `Added button at position 2, at layout index <n>.`
3. **Long press.** From Home, hold **Fern** for about one second. The NickelMenu list appears while you hold, above **Fern**, starting at its left edge, and fully on screen. **Fern** may darken while you press, but once the list is open it is drawn normally again (light background, dark icon and label). The log has `restoring the NickelMenu tab colors (long press)`.
4. **Lift after long press.** Lift your finger. The list stays open, Fern does not start, and **Fern** is not dark.
5. **Close on the tab.** With the list still open, tap **Fern**. The list closes, Fern does not start, and **Fern** is not dark.
6. **Other tabs.** Tap each stock tab in turn, then return to Home. Each opens its own screen (not its neighbor's), its tab is the one highlighted, and Fern's tab is never highlighted or dark. The tabs still respond after the long press.
7. **Stuck dark tab (the reported bug).** Long-press **Fern**, lift, then close the list by tapping an empty area above it. **Fern** is drawn normally. Tap **More**: More is highlighted with its underline and **Fern** stays light. If **Fern** is ever left dark, take a photo and send the log.
8. **Menu entries.** Long-press again and open one entry, such as SSH, to confirm the list still works. After the entry runs, **Fern** is not dark.
9. **Tap after an entry.** After picking the entry in step 8, tap **Fern** once. Fern launches on that one tap. If it takes a second tap, report it. Then return to Kobo Home and wait 10 seconds.
10. **Slide off.** Press **Fern**, slide your finger off the tab while holding, wait two seconds, then lift. The list does not open.
11. **Covered tab.** Open the Home search so the keyboard covers the bottom bar, and hold its bottom-left key, over the Fern tab, for about one second. Then open a book and long-press a word at the bottom left of a page. Neither opens the NickelMenu list.
    - Only the keyboard half exercises the hit test. With a book open, the Home bar is expected to be hidden, so the visibility check rejects that press before the hit test runs.
12. **Tap after the menu.** Long-press, lift, and close the list by tapping outside. With Wi-Fi and Bluetooth off, tap **Fern** once. Fern opens on that first tap, Bluetooth is on and Wi-Fi is connected. `.adds/kobo-launch/wifi-launch.trace` has a fresh `tap` line. If that first tap does nothing and a second tap is needed, report it.
13. **Quick tap.** Return to Kobo Home and wait 10 seconds. Tap **Fern** quickly and watch the screen. The list does not appear 600 ms later, before Fern takes over.
14. **Second tap during launch.** Return to Kobo Home and wait 10 seconds. Tap **Fern** twice in quick succession. Fern starts once and the second tap does nothing; the log has an `ignoring tap on the NickelMenu tab` line.
15. **Hold during launch.** Return to Kobo Home and wait 10 seconds. Tap **Fern** once, then at once press and hold **Fern** again before Fern takes over the screen. The list opens while you hold, lifting does not start a second launch, and the log has one `running item` line for this launch. If Fern takes over before the hold reaches 600 ms, report the step as not reached.

16. **No flag.** Restart the Kobo without the flag. Home stays on Home, nothing opens by itself, and the log has `open_once: no flag at`.
17. **Fresh flag.** Over SSH, `touch /mnt/onboard/.adds/kobo-launch/open-fern-once`, then restart the Kobo (power menu or `reboot`) and don't touch the screen. About 8 seconds after Home appears, Fern opens by itself once, through the usual launch (Bluetooth on, Wi-Fi connected, a fresh `tap` line in `wifi-launch.trace`). The flag is gone, and the log has `open_once: flag ... deleted` and `open_once: running item`.
18. **Exit to Home.** Exit Fern to Kobo Home. Fern does not open again; the log has `open_once: no flag at`.
19. **Stale flag.** Create the flag as in step 17, wait more than 15 minutes, then restart. Nothing opens, the flag is gone, and the log says `... s old (limit 900 s ...), not opening`.
20. **Touch or USB.** With a fresh flag, restart and tap **My Books** as soon as Home appears: Fern does not open (`the screen was touched`). Repeat with a USB cable connected so the connection prompt shows: Fern does not open (`a modal dialog is open` or `another window is active`), and the flag is gone either way.
21. **Fern's own restart.** Run the automatic restart step of the [Wi-Fi radio device test plan](wifi-radio.md#-device-test-plan): after Fern restarts the Kobo, Fern opens by itself once.

Steps 3 to 8 come first, so a long-press failure is found before Fern takes over the screen in step 9. Report the result of each step. If step 3 fails, apply recovery 1 and send `logread | grep -i nickelmenu`; send the same log if any step leaves **Fern** dark. Send `logread | grep -i open_once` for steps 16 to 21. The patch logs `held for 600 ms`, `restoring the NickelMenu tab colors`, `MainNavButton::defaultColors not found`, `ignoring the tap that ended a long press`, `ignoring the tap that closed the NickelMenu popup`, `slid off` and `ignoring tap on the NickelMenu tab`.

## ⚠️ Risks

- Long-press detection relies on the application filter seeing a raw mouse or touch press, at the tab's window or at any widget in it, before a gesture recognizer consumes it. The code does not prove this. Only the device test can.
- A press counts only when the widget Qt finds at that point is the tab, a child of it or an ancestor of it. The ancestor case covers Nickel marking the tab transparent to mouse events: Qt then skips the tab and finds the widget it sits in. A widget drawn over the tab is none of the three, so it is still rejected. If Nickel keeps an invisible widget over the bottom bar, or if Qt finds no widget there at all, no press counts and long press never opens the list; step 3 would show this, with no `held for 600 ms` line in the log.
- If Nickel emits `tapped()` on press instead of release, the tap launches Fern at once and the timer stops, so a long press never opens the list. In firmware 6.0.279225, `MainNavButton::tapGesture` emits it when the gesture finishes, which should be the release; step 3 confirms it.
- The tab colors are restored with Nickel's `MainNavButton::defaultColors`, read from the firmware 6.0.279225 library of the Kobo Clara Colour, the same `kobo12` firmware the Libra Colour uses. It repaints with `QWidget::update`, which leaves the e-ink refresh to Nickel. If the symbol is missing on another firmware, the tab can stay dark after a long press until it is pressed again; the log says so once.
- The popup opens while the finger is still down. Qt's menu ignores a release that did not start inside it, so the list should stay open. This is the behavior step 4 checks.
- If the item fails to start Fern, taps stay ignored for the rest of the 10 seconds. Wait, or long-press and pick the entry from the list.
- The press reads `tap_item` without reloading the config. After adding the line without a restart, the first press counts as a tap even when held; that tap reloads the config and long press works from then on.
- With `position:second`, every stock tab after Home moves one layout slot to the right. If Nickel finds its own tabs by layout position rather than by pointer (for the highlighted tab, say), a tab could open or highlight its neighbor. The code cannot rule this out; step 6 checks it. Recover by deleting the `position` line and restarting.
- **One-shot open.** Whether Nickel shows the USB prompt, low-battery dialog or setup as a modal widget or another active window is not proven from code; if it shows one as a plain widget inside the main window that does not cover the tab, Fern could open on top of it. Step 20 checks this. Recover by deleting the `open_once` line.
- **One-shot open timing.** If Nickel is still busy 8 seconds after it builds the bar (importing books after a restart, for example) and hides the tab, nothing opens and the user taps **Fern**. If `/mnt/onboard` were not yet mounted when the bar is built, the flag would look absent and stay until Fern deletes it at its next start.
- Experimental options take the first value found across `.adds/nm` files. Keep `label`, `icon`, `icon_active` and `tap_item` in `options-ui` only.
