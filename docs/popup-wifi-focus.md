# 📦 Popup, Wi-Fi and narration refresh batch

The source baseline is Kobo project `e12fd09c168bed81730eb741f48d54a9bbc66748` and audiobook v0.6.20 on the local fork at `8a334d75ad1cd95447cab7253880c150604fd112`. The device reported model 390, firmware 6.0.279225 and KOReader v2026.07.1. The installed UIManager matched the kobov5 v2026.07.1 release preimage. The release ZIP SHA-256 is `b20ec657a4abe745994590b7b1233c692909b8f4b4160643a4bd453622aba1e6`. [KOReader release](https://github.com/koreader/koreader/releases/tag/v2026.07.1)

- The original combined patch updates popup cleanup and the cover grid. The feedback patch adds button press feedback, including the footer and Storyteller Home search. The final status bar patch clears a moved press and keeps one regional repaint when the layout changes. Reverse the status bar, feedback and combined patches in that order to restore the original source.
- The Apps launcher keeps Nickel in charge for up to four more seconds if a saved AP is already associated at the end of the eight-second probe and the kernel has no IPv4 address. It waits for a matching supplicant and kernel IPv4 address, an up interface and an on-link route under the same observed association. AP changes, address disagreement and timeout follow the existing launch fallback. NickelMenu commands, reader-side Wi-Fi and the Bluetooth helper are unchanged.
- The narration trial substitutes the stock regional UI framebuffer method after UIManager processes the original partial request. The normal cadence, flash promotions, merges and dithering stay in place. It affects eligible grayscale cue changes in Light mode on the same painted text page. The two grayscale scans each cover at most one eighth of the screen and run only on candidate cues. No timer or global e-ink preference is added.

## 💾 Installed over USB

✅ On December 9, one USB transfer installed the twelve manifest entries. Independent readback matched all twelve hashes and mode `0700`. The private backup at `private/popup-wifi-focus-20261209` matched the eleven original hashes and recorded the previously absent press-feedback module. The narration trial setting was absent on readback, so the checkbox starts off. The transfer wrote runtime files only. macOS confirmed safe eject.

## 🧪 Verification

✅ The read-only device preflight matched all eleven original files and one absence. Both source rollback paths reproduced the original bytes. The host transaction rehearsal restored original bytes, modes and absence after a normal install/restore and an injected failure on the sixth replacement.

✅ ARM popup and status-bar fixtures ran with the final UIManager. They verified a single regional update for a moved Wi-Fi press, release and timer cleanup, the popup close refresh, drag routing and scroll clipping. Focus comparison covered 144 ARM requests. The 43 eligible requests changed only framebuffer dispatch, waveform and update mode. The other 101 matched stock. The fixtures covered full refresh cadence, merged and unrelated regions, color, night mode, idle, cue boundaries and the reversible checkbox. The native Wi-Fi helper passed twelve host cases and the isolated firmware Python ARM probe with a Linux IPv4 ioctl.

## 🎧 Physical comparison

⏳ Panel softness, ghosting, physical cue timing and native Wi-Fi timing are pending. Start with Wi-Fi off in Kobo Home, then open Fern from Apps and check that Wi-Fi joins. Check a Home popup, the cover grid and the reader footer. In an aligned book with plain text in Light mode, compare the same short passage and following page turn with **Tools → Audiobook (Read Aloud) → General settings → Daytime narration refresh trial** off and on. Keep the same dim, frontlight and full-refresh rate. The option starts **off** when the key is absent. Uncheck it to return to stock dispatch. If the existing **Avoid mandatory black flashes in UI** option already maps the cue to UI, the two passes can use the same waveform.

## ↩️ USB recovery

The manifest and transfer tool are local, untracked session records: `private/records/popup-wifi-focus-transfer.tsv` and `private/records/popup-wifi-focus-transfer.py`. The manifest records the twelve paths, both hashes and the expected USB mode. A dash means the press-feedback module was originally absent. The transfer tool checks identity and hashes, makes a private backup of actual originals and records the absence in its copied manifest. It stages replacements beside their targets, renames each into place and verifies USB readback. The normal restore and partial-failure recovery apply in reverse order. The trial's settings key is outside the transfer and any later checkbox choice persists if the code is restored and reapplied. Patch files and local fork history remain available for reconstructing a payload.

```sh
python3 private/records/popup-wifi-focus-transfer.py restore /Volumes/eReader private/popup-wifi-focus-20261209
```

## 🌿 Local audiobook source

The `kobo/daytime-narration-refresh` branch is at `ff3d9fea5e030adbdb7678faa6b9d4ec444febde`. The fork bundle (`private/bundles/audiobook-daytime-refresh.bundle`) adds the trial to the preceding Libra Colour bundle (`private/bundles/audiobook-local.bundle`). Both are local, untracked files. Fetch the preceding bundle first, then fetch the trial branch. A separate checkout restored the trial tip and both Lua files from those bundles. Bundle SHA-256 `dddcef4bdde6c614645bac423e8f302a483cebc3288433a33454f972c229ad2e`. The [runtime patch](../patches/koreader-v2026.07.1-daytime-narration.patch) applies from the volume root in staging and includes the pinned KOReader UIManager change.
