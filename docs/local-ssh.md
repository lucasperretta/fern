# 🔑 Root SSH from the Mac

Verified on the Libra Colour, firmware 6.0.279225, on 2026-12-08. The Mac can open a key-only root shell after SSH is started from NickelMenu. SSH stayed off after a normal reboot.

## 🔎 Firmware evidence

The [Kobo 6.0.279225 firmware ZIP](https://ereaderfiles.kobo.com/firmwares/kobo12/Oct2026/qt6-update-6.0.279225.zip) has SHA-256 `48b777179a79f68a5d1216e2a8ae20936f1bfacb6c5595351c9a6104b058f2ac`. Its root filesystem contains neither sshd nor Dropbear. Its root account uses /home/root. The published .kobo/ssh-enabled advice does not match this image. The mounted post-reset device also lacked either marker. The image describes stock firmware. USB inspection cannot rule out separate system modifications on this unit.

The selected SSH executable is Dropbear **2026.94** from the [official kobov5 nightly build 225adba](https://build.koreader.rocks/download/nightly/2026.07.2-393-g225adba/). The nightly is only a source for this executable. Download the kobov5 tar.xz dated December 7 and compare its SHA-256 to the published digest, `ffcc5cf784464a30d0b9ce2f6cee0321b451db814c1fc38a080649bae7994c87`. Extract only `koreader/dropbear`. The binary has SHA-256 `dd3144c3fa47194bfb8e761ac7ec030b12bf5b04e520e2acff38fa3672d154c8`. The local copy in recovery/prepared-ssh/ has been checked against this digest. The ARM loader and three required libraries (libc, libcrypt.so.2 and libz.so.1) exist in the inspected image. The image also configures devpts for interactive shells. Launch and key authentication were subsequently verified on this reader.

The historical KOReader stable bundle contains Dropbear 2026.92. Independent review found that this build includes X11 forwarding, for which the next Dropbear release shipped a [security fix](https://github.com/mkj/dropbear/releases/tag/DROPBEAR_2026.93). Keep the historical bundle intact for read-along recovery. Use the separately pinned executable for the SSH trial.

## 🔑 Start and stop

On the Kobo, enable home Wi-Fi and hold the **Fern** tab → ▶ Start SSH. On the Mac, run `ssh kobo`. Its root login uses port 2222, a dedicated identity and a host key pinned over USB in a dedicated known-hosts file. If DHCP gives the Kobo a new address, verify the new IP belongs to the reader (the pinned host key must match), then update only HostName in the alias. The key file names, the host key fingerprint and the address history are in the maintainer's private notes (`private/agent/private-details.md`).

The [menu entries](../ssh/local-ssh) call [control.sh](../ssh/control.sh). The USB paths are `.adds/nm/local-ssh` and `.adds/local-ssh/`. First Start imports the staged Dropbear-format Ed25519 host identity into `/home/root/.local-ssh/settings/SSH` and removes the temporary import from USB. Its public key was verified with upstream dropbearkey before pinning. Runtime data lives under `/home/root/.local-ssh`. Stop SSH targets this installation's listener and connections. Startup is manual. Kobo documents Wi-Fi disconnection after five minutes of inactivity. Once, Start SSH returned NickelMenu's generic status 1 because Wi-Fi was off; enabling Wi-Fi restored the pinned session. Other Wi-Fi drops have no confirmed cause. [Kobo Wi-Fi behavior](https://help.kobo.com/hc/en-us/articles/360017478214-Turn-Wi-Fi-off-on-your-Kobo-eReader) The trial covers shell access. SFTP is unverified.

## 📖 Start SSH from Fern

In Fern, the menu plan puts **SSH access** under **Settings → Connections**, at Home and in a book. The [patch](../patches/2-local-ssh.lua) also adds it as the first item in KOReader's stock **Tools** menu in the library and inside books; which of the two the Fern panel shows still needs a device check. The patch wraps KOReader's menu sorter and inserts the row after sorting, so menu order files and the sorter's disable rules cannot move or hide it, and a failed status check cannot keep it out. Each insertion is logged as `Local SSH: added SSH access to Tools` for the library and the reader. **Start SSH** requests native Wi-Fi activation when Wi-Fi is off and starts the listener after connecting. If another Wi-Fi connection attempt is already running and Start times out, retry after Wi-Fi connects. Offline startup and timer restoration passed the LuaJIT check and still need a device check. This uses the existing Wi-Fi-only, key-only listener and the same pinned `ssh kobo` alias. The patch replaces KOReader's stock SSH controls with the existing service controls. It does not start a second listener. The stock server autostart setting was verified off before transfer.

The Kobo stays awake while a client is connected. Start gives up to 90 seconds to connect. Once the client disconnects, the next five-second status check releases the standby hold and re-arms the configured automatic sleep and Wi-Fi idle timers. **Stop SSH** releases the hold immediately, and manual sleep or Wi-Fi off still ends access. The patch leaves the configured timer values alone. A normal UI check can read the release marker from the KOReader log after reconnecting.

**The check runs in the background.** Fern asks `control.sh status` every five seconds while the access is on, and once when a menu is built, with the access on or off. Fern goes on meanwhile and reads the answer from a file in `/tmp` when it is there, looking every tenth of a second. The hold that keeps the Kobo awake for a client depends on that answer, so these rules go with it:

- Fern awaits one check at a time. A Start, a Stop, a restart, an exit and a tap on **SSH status** drop it, with its file, and so does a sleep or a lost connection while Fern knows of an access or a control runs. What the check found before them doesn't count after them.
- If a sleep or a lost connection comes while a menu's check runs and Fern knows of no access, Fern doesn't wait for the check and doesn't drop it. If the answer then names a listener, Fern stops it. If Wi-Fi came back before that answer, Fern then starts it again at once, because no later connection would. This is only about an SSH started from outside Fern while Fern is open, over the cable or from a computer: Fern reads the state when it opens, and Kobo Home can't start SSH while Fern is open. Another sleep or lost connection before the answer cancels that restart, and the next connection brings the access back.
- The five seconds count from the start of a check. One that comes due while another runs is left out. When Fern waited for the script, they counted from its end. The answers therefore come at least as often as then, and more often when the script is slow.
- Fern looks for an answer for up to 30 seconds and goes on meanwhile. Without one by then the hold ends, as after any failed check, and the next check can take it again.
- KOReader's automatic sleep timer and Wi-Fi idle timer decide by the hold. When one comes due while a check runs, it decides right after that answer, as when Fern waited for it. It waits for one check only.
- If the check can't start in the background or its file holds no result, Fern asks directly and waits, as before. The first time, it writes one line to the KOReader log: `Local SSH: the status check didn't start in the background`, with the reason. Shell result 3 means that `setsid` is missing.

**Its 30-second limit.** The firmware has no `timeout` command. The check sets the same `PATH` as `control.sh` and runs in a session of its own (`setsid`), next to a `sleep 30`. A check that ends stops that sleep, so nothing is left. If the sleep runs out, something hangs: `/usr/bin/python3` then ends the whole session with one signal, the script, the programs it runs and the shell around them. Python starts only in that case. The limit covers both questions of a check, the status and who owns the listener, and holds also when Fern is gone.

This is host-tested only. Still on Fern's thread (a start or stop that comes while another one runs goes to the background):

- the check when Fern starts
- the check before and after a restart
- a tap on **SSH status**
- Start and Stop, with the check that follows them
- the stop for a sleep or a lost connection, with the check that follows it
- the stop at an exit, with the check that follows it, and one more check before it if a menu's check runs and Fern knows of no access

**Known issue.** Under earlier placement code the row went missing a few times, once after a crash. Reopening Fern brought it back each time, and the cause is unconfirmed. Reopening Fern and checking Tools with Wi-Fi off is still a pending device check for the current patch. If the row is missing, check the log for the insertion line above. To undo the patch, close Fern and remove `.adds/koreader/patches/2-local-ssh.lua`; earlier versions are in the maintainer's private records.

## 🧪 Acceptance and rollback

| Device test | Observed result |
|---|---|
| Native marker | After reboot the reachable Kobo refused port 22. Removed the test marker. |
| Login and identity | The pinned Mac alias ran commands as UID 0 on Linux 4.9.77 armv7l. An interactive shell reported /dev/pts/0. Without the client key the server offered only publickey and refused login. The temporary USB host-key import was gone. |
| Listener | The executable and working directory were under /home/root/.local-ssh. No visible listener descriptor referenced onboard storage. Some inherited Nickel sockets and Qt resources remained open; consider these if testing reader exit with SSH active. |
| USB and reconnect | The Mac mounted eReader with SSH running, read the firmware and menu files, and ejected it. The SSH session reset. After unplugging, Start showed the correct address but the reachable Kobo refused port 2222. **Stop SSH → Start SSH** restored a pinned root login. The cause of the stale status is unconfirmed. |
| Stop | Tapping Stop showed the off message. The live connection closed from the remote end. Both ping and new SSH attempts timed out immediately afterward, so that probe could not independently establish the state of the port. |
| Normal reboot | After a restart the Kobo rejoined home Wi-Fi without Start being tapped. The Mac matched the known hardware address, received two ping replies from its earlier address and got an explicit refusal on port 2222. |

To retire the trial, stop the service, remove its dedicated runtime files on the Kobo via a reviewed local cleanup action, then remove the two dedicated USB paths. Remove the Kobo host block and its dedicated identity, public key and known-hosts file from the Mac if desired. Keep unrelated SSH and NickelMenu entries. On reinstall, generate a fresh dedicated host identity with upstream dropbearkey, pin its public key over USB, and put the private import at `.adds/local-ssh/hostkey.import` for the initial launch. Project backups and Git exclude key material.

## ⏱️ Cost of the status check

Before the check ran in the background (see [Start SSH from Fern](#-start-ssh-from-fern)), Fern asked `control.sh status` every five seconds on its own thread while SSH access was on, so the screen waited for the answer. Measured on a Kobo Libra Colour on December 22, 2026, with a silent observer inside Fern (the lines are in the maintainer's private records):

- **The fault.** The script ran one `readlink` for each open file of the SSH server. The server had 414 open files, inherited from a Fern that was opened from Kobo Home, whose own process held 480 after 24 trips between Fern and Kobo Home without a restart of the Kobo. Each check took 2.3 to 3.1 s, and up to 5.6 s under load: Fern stood still for about a third of the time, most noticeably right after a book opened.
- **The fix.** One listing for all open files. On the same Kobo, with the same 414 files, the check took 0.15 to 0.21 s and gave the same answer three times out of three. The host test adds 300 open files and fails if a command runs once for each.
- **Why the number grows.** At each start, Kobo Home opens 17 files that it doesn't mark to close when it starts another program. The launcher, Fern and the **Exit** script passed them on, and the next Kobo Home added 17 more, until a restart of the Kobo ended them all. The launcher now closes them before Fern opens, which has yet to be tried on a Kobo ([Files Kobo Home passes on](firmware-launcher.md#-files-kobo-home-passes-on)).

## 🖥 Screen and input

Verified on this Libra Colour, firmware 6.0.279225, at Kobo Home in portrait. Over the pinned local SSH connection the Mac captured an upright 1264 × 1680 RGBA PNG with `fbgrab -a /dev/stdout`. The framebuffer reported 32 bits per pixel, stride 5,056 and rotation value 1. If SSH drops during capture, keep the Kobo awake and confirm connectivity before sending input. A failed or zero-byte capture cannot establish the screen state.

Nickel used its Elan type-B multitouch device, `/dev/input/tablet` resolving to `/dev/input/event1`, with a 270-degree touch rotation. In this orientation raw X equaled 1680 minus screen Y; raw Y equaled screen X. A small temporary program using the bundled LuaJIT sent a press and release through that device. The Mac verified Home → My Books → Home by recapturing each screen. The selected tab moved and the final screen matched the original below the top status area. Personal screenshots were removed. Recheck orientation and capture the active interface before sending input on another screen. This test establishes remote control of those two Home actions; KOReader's own screen/input mapping remains a separate check.

## 🛠 Listener cleanup after address loss

Fern tracks the dedicated Dropbear process even if the Kobo loses its Wi-Fi address. Address loss releases the standby hold. Fern stops the owned process on suspend, network disconnect, or normal exit. The one exception is a restart that sets the shared flag `local_ssh_keep_on_restart` first. Nothing in Fern sets it, only development tooling that is not shipped. The listener then stays up for the next Fern to take over, so the Mac keeps its way in. A temporary interruption of the UI loop keeps the current process. Start still uses the stock Wi-Fi flow. The existing **SSH status** action explains when an owned listener has lost its address.

The LuaJIT checks passed for queued Wi-Fi starts, the 90-second grace period, client disconnect and timer release, suspend, disconnect, normal exit, and a temporary UI loop interruption. The control script passed shell syntax validation. Both runtime files matched the independently reviewed outputs byte for byte. On-device process and timer checks are pending.

### ↩️ Transfer and rollback

Both lifecycle files (`2-local-ssh.lua` and `control.sh`) were installed in the December 9 combined transfer. Its per-component rollback (the `ssh` component), to run after rolling back any later transfers that touched these files, and the before and after hashes are in the maintainer's private records. The transfer cannot show whether an earlier listener survived; **Stop SSH** at Kobo Home clears that before a fresh hardware test.

### 🧪 Device test pending

1. Open Fern and start SSH from SSH access (Settings → Connections, or Tools). Check the pinned Mac login. Close the last client and check that the standby hold releases on the next status poll. Repeat Start without a client and check that the 90-second grace ends.
2. With the test session connected, exercise Wi-Fi off, manual suspend and normal exit in separate runs. On Wi-Fi return or wake, verify the previous listener is gone before tapping Start. A connection drop alone cannot establish process cleanup. Check the helper's `ownership` result locally if available, or confirm port 2222 refuses a new connection once the Kobo is reachable and that Start succeeds without a preliminary Stop. If the Kobo loses its address before the disconnect notification, verify the hold releases and that suspend or exit still cleans up.
3. Return to Kobo Home and check that its Start and Stop SSH controls still work. Use USB as the recovery path if the SSH pair needs rollback.
4. With SSH access on, turn pages for a minute. They turn without a stop every five seconds, and the KOReader log has no line that starts with `Local SSH: the status check didn't start in the background`.
