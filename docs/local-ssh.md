# 🔑 Root SSH from the Mac

Verified on the Libra Colour, firmware 6.0.279225, on 2026-12-08. The Mac can open a key-only root shell when Lucas starts SSH from NickelMenu. SSH stayed off after a normal reboot.

## 🔎 Firmware evidence

The [Kobo 6.0.279225 firmware ZIP](https://ereaderfiles.kobo.com/firmwares/kobo12/Oct2026/qt6-update-6.0.279225.zip) has SHA-256 `48b777179a79f68a5d1216e2a8ae20936f1bfacb6c5595351c9a6104b058f2ac`. Its root filesystem contains neither sshd nor Dropbear. Its root account uses /home/root. The published .kobo/ssh-enabled advice does not match this image. The mounted post-reset device also lacked either marker. The image describes stock firmware. USB inspection cannot rule out separate system modifications on this unit.

The selected SSH executable is Dropbear **2026.94** from the [official kobov5 nightly build 225adba](https://build.koreader.rocks/download/nightly/2026.07.2-393-g225adba/). The nightly is only a source for this executable. Download the kobov5 tar.xz dated December 7 and compare its SHA-256 to the published digest, `ffcc5cf784464a30d0b9ce2f6cee0321b451db814c1fc38a080649bae7994c87`. Extract only `koreader/dropbear`. The binary has SHA-256 `dd3144c3fa47194bfb8e761ac7ec030b12bf5b04e520e2acff38fa3672d154c8`. The local copy in recovery/prepared-ssh/ has been checked against this digest. The ARM loader and three required libraries (libc, libcrypt.so.2 and libz.so.1) exist in the inspected image. The image also configures devpts for interactive shells. Launch and key authentication were subsequently verified on this reader.

The historical KOReader stable bundle contains Dropbear 2026.92. Independent review found that this build includes X11 forwarding, for which the next Dropbear release shipped a [security fix](https://github.com/mkj/dropbear/releases/tag/DROPBEAR_2026.93). Keep the historical bundle intact for read-along recovery. Use the separately pinned executable for the SSH trial.

## 🔑 Start and stop

On the Kobo, enable home Wi-Fi and tap NickelMenu → Start SSH. On the Mac, run `ssh kobo`. Its root login uses port 2222, a dedicated identity and a host key pinned over USB in a dedicated known-hosts file. The Kobo's DHCP address changed twice after the first session, on December 8 and later. Each time the Mac verified the same pinned identity at the new address and updated only HostName in the alias. Update only HostName in the alias if DHCP changes. Verify the new IP belongs to the reader first. The key file names, the host key fingerprint and the address history are in the maintainer's private notes (`private/agent/private-details.md`).

The [menu entries](../ssh/local-ssh) call [control.sh](../ssh/control.sh). The USB paths are `.adds/nm/local-ssh` and `.adds/local-ssh/`. First Start imports the staged Dropbear-format Ed25519 host identity into `/home/root/.local-ssh/settings/SSH` and removes the temporary import from USB. Its public key was verified with upstream dropbearkey before pinning. Runtime data lives under `/home/root/.local-ssh`. Stop SSH targets this installation's listener and connections. Startup is manual. Kobo documents Wi-Fi disconnection after five minutes of inactivity. Lucas observed Wi-Fi disabled when Start SSH returned NickelMenu's generic status 1. Enabling Wi-Fi restored the pinned session. That explains this occurrence. Other Wi-Fi drops have no confirmed cause. [Kobo Wi-Fi behavior](https://help.kobo.com/hc/en-us/articles/360017478214-Turn-Wi-Fi-off-on-your-Kobo-eReader) The trial covers shell access. SFTP is unverified.

## 📖 Start SSH from Fern

In Fern, **SSH access** is the first item in **Tools** in the library and inside books. The row is inserted before the service status check, so a failed check cannot keep it out of the menu. **Start SSH** requests native Wi-Fi activation when Wi-Fi is off and starts the listener after connecting. If another Wi-Fi connection attempt is already running and Start times out, retry after Wi-Fi connects. Offline startup and timer restoration passed the LuaJIT check and still need a device check. The cause of the intermittent missing row remains unconfirmed. This uses the existing Wi-Fi-only, key-only listener and the same pinned `ssh kobo` alias. The custom user patch replaces KOReader's stock SSH controls with the existing service controls. It does not start a second listener. The stock server autostart setting was verified off before transfer.

The Kobo stays awake while a client is connected. Start gives up to 90 seconds to connect. Once the client disconnects, the next five-second status check releases the standby hold and re-arms the configured automatic sleep and Wi-Fi idle timers. **Stop SSH** releases the hold immediately, and manual sleep or Wi-Fi off still ends access. The patch leaves the configured timer values alone. A normal UI check can read the release marker from the KOReader log after reconnecting.

Commit `55c73ef` passed LuaJIT checks for opening a connection, closing the last client, pressing Stop, timeouts, and switching between library and book. All four runtime files matched on USB readback. The later direct menu repair below was verified on the device. To roll back, remove `patches/2-local-ssh.lua` and restore the two menu orders and `.adds/local-ssh/control.sh` from `private/koreader-ssh-20261208-213438/`.

Lucas could not see the original menu row. The Kobo startup log showed that the patch loaded, and both menu order files promoted the SSH row. Commit `a90afe2` registers the row directly in both Tools menus and attaches shutdown handling to KOReader's NetworkListener. It keeps the row visible if the helper cannot run, so Start can report the error. The LuaJIT checks cover both menu entry points and timer release. The single patch matched on USB readback. Its previous version is in `private/koreader-ssh-menu-20261208-214254/`. Lucas confirmed the menu appeared and Start succeeded. The Mac initially got a connection refusal. After Lucas restarted, `ssh kobo` authenticated with the pinned key as UID 0. A seven-second logged-in session was closed and a new keep-awake release entry appeared before the Mac reconnected eight seconds later. The device settings still held a 900-second automatic sleep timeout. The cause of the earlier refusal is unknown.

When the SSH row later appeared missing, the installed patch and both menu order files matched Git and the simulated menu and sleep regression check passed on the Kobo. After opening Fern from Apps again, Lucas confirmed the row was visible, tapped Stop then Start, and the Mac authenticated to the new listener on port 2222. The cause of the temporary disappearance remains unknown.

After a later Storyteller Home download interaction crashed Fern, Lucas reported SSH missing again. The Mac saw a connection refusal. Lucas reopened Fern, the log recorded that its SSH Tools menu was registered, and the Mac connected again. The download callback error was fixed in the Home patch. The SSH files were not part of that update.

## 🧪 Acceptance and rollback

| Hardware check | Observed result |
|---|---|
| Native marker | After reboot the reachable Kobo refused port 22. Removed the test marker. |
| Login and identity | The pinned Mac alias ran commands as UID 0 on Linux 4.9.77 armv7l. An interactive shell reported /dev/pts/0. Without the client key the server offered only publickey and refused login. The temporary USB host-key import was gone. |
| Listener | The executable and working directory were under /home/root/.local-ssh. No visible listener descriptor referenced onboard storage. Some inherited Nickel sockets and Qt resources remained open; consider these if testing reader exit with SSH active. |
| USB and reconnect | The Mac mounted eReader with SSH running, read the firmware and menu files, and ejected it. The SSH session reset. After unplugging, Start showed the correct address but the reachable Kobo refused port 2222. **Stop SSH → Start SSH** restored a pinned root login. The cause of the stale status is unconfirmed. |
| Stop | Lucas tapped Stop and saw the off message. The live connection closed from the remote end. Both ping and new SSH attempts timed out immediately afterward, so that probe could not independently establish the state of the port. |
| Normal reboot | Lucas restarted the Kobo and rejoined home Wi-Fi without tapping Start. The Mac matched the known hardware address, received two ping replies from its earlier address and got an explicit refusal on port 2222. |

To retire the trial, stop the service, remove its dedicated runtime files on the Kobo via a reviewed local cleanup action, then remove the two dedicated USB paths. Remove the Kobo host block and its dedicated identity, public key and known-hosts file from the Mac if desired. Keep unrelated SSH and NickelMenu entries. On reinstall, generate a fresh dedicated host identity with upstream dropbearkey, pin its public key over USB, and put the private import at `.adds/local-ssh/hostkey.import` for the initial launch. Project backups and Git exclude key material.

## 🖥 Screen and input

Verified on this Libra Colour, firmware 6.0.279225, at Kobo Home in portrait. Over the pinned local SSH connection the Mac captured an upright 1264 × 1680 RGBA PNG with `fbgrab -a /dev/stdout`. The framebuffer reported 32 bits per pixel, stride 5,056 and rotation value 1. If SSH drops during capture, keep the Kobo awake and confirm connectivity before sending input. A failed or zero-byte capture cannot establish the screen state.

Nickel used its Elan type-B multitouch device, `/dev/input/tablet` resolving to `/dev/input/event1`, with a 270-degree touch rotation. In this orientation raw X equaled 1680 minus screen Y; raw Y equaled screen X. A small temporary program using the bundled LuaJIT sent a press and release through that device. The Mac verified Home → My Books → Home by recapturing each screen. The selected tab moved and the final screen matched the original below the top status area. Personal screenshots were removed. Recheck orientation and capture the active interface before sending input on another screen. This test establishes remote control of those two Home actions; KOReader's own screen/input mapping remains a separate check.

### 🔧 Tools placement follow-up

Lucas reported the row was still missing after reopening Fern. Native Home could start SSH. The reader log confirmed its patch loaded and the patch and menu order files matched Git. The previous log did not record actual placement, so the cause of the disappearance remains unconfirmed.

The reviewed patch adds the row to Tools after KOReader sorts the menu and logs the insertion separately for the library and reader. This keeps the row out of the sorter's relocation and disable rules. The service and sleep handling are unchanged. LuaJIT tests passed, including the pinned stock sorter with SSH disabled in its menu order. Lucas later started SSH from Fern. The Mac installed the patch and verified its SHA-256. Reopen Fern and check Tools with Wi-Fi off. To roll back, close Fern and restore `private/kobo-ssh-tools-20261208-233321/2-local-ssh.lua` to `.adds/koreader/patches/`.

## 🛠 Listener cleanup after address loss

The reviewed standalone change tracks the dedicated Dropbear process even if the Kobo loses its Wi-Fi address. Address loss releases the standby hold. Fern stops the owned process on suspend, network disconnect, or normal exit. A temporary interruption of the UI loop keeps the current process. Start still uses the stock Wi-Fi flow. The existing **SSH status** action explains when an owned listener has lost its address.

The LuaJIT checks passed for queued Wi-Fi starts, the 90-second grace period, client disconnect and timer release, suspend, disconnect, normal exit, and a temporary UI loop interruption. The control script passed shell syntax validation. Both runtime files matched the independently reviewed outputs byte for byte. On-device process and timer checks are pending.

### ↩️ Transfer and rollback

✅ Both lifecycle files at `65aaf90` matched their before and after hashes in the [December 9 combined transfer](usb.md#-december-9-combined-transfer). The Fern log recorded a normal exit before USB export. NickelMenu invokes the helper for each command. Dropbear runs from `/home/root/.local-ssh/dropbear` after the helper returns, so the two-file transfer can proceed from Kobo Home. The transfer cannot establish whether a prior listener survived. **Stop SSH** in Kobo Home can clear and confirm that state before a fresh hardware test.

| Device target | Before SHA-256 | After SHA-256 |
|---|---|---|
| `.adds/koreader/patches/2-local-ssh.lua` | `65151799b14ac00f9c3bd5eb28484cbdec0ddfe301a8c60aedb8a8d81b766940` | `42204e86143a39dc9392f749ccd684cdc7731b34aaf0c07530932d5d44885d24` |
| `.adds/local-ssh/control.sh` | `b0a60fd8b9e260f7a94e9045ab9748eb9c7790ece7713e528222e148d7fd8041` | `f3706e8ff62b69a3b0eaf6dea8df392e190cbb850de742e2cd84ea257b49740f` |

To restore both originals and verify their saved modes, close Fern and roll back the `ssh` component using the [combined backup](usb.md#-december-9-combined-transfer).

### 🧪 Hardware check pending

1. Open Fern and start SSH from Tools. Check the pinned Mac login. Close the last client and check that the standby hold releases on the next status poll. Repeat Start without a client and check that the 90-second grace ends.
2. With the test session connected, exercise Wi-Fi off, manual suspend and normal exit in separate runs. On Wi-Fi return or wake, verify the previous listener is gone before tapping Start. A connection drop alone cannot establish process cleanup. Check the helper's `ownership` result locally if available, or confirm port 2222 refuses a new connection once the Kobo is reachable and that Start succeeds without a preliminary Stop. If the Kobo loses its address before the disconnect notification, verify the hold releases and that suspend or exit still cleans up.
3. Return to Kobo Home and check that its Start and Stop SSH controls still work. Use USB as the recovery path if the SSH pair needs rollback.
