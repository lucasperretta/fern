# 📦 Recovery and upgrades

## 🔁 Current recovery path

Restore the audiobook plugin from its fork and recovery bundle as described in [plugin maintenance](plugin-maintenance.md#-recovery), and the native EPUB renderer as described in [sentence pagination](sentence-pagination.md). Restore the EPUB indicator user patch and the native reading settings from [the display notes](display.md). Keep the firmware-specific [entry, sleep and normal-exit repairs](firmware-launcher.md) when installing the same KOReader release. Device files are installed and rolled back with the [batch transfer tool](usb.md#-manifest-batch-transfer-tool).

Before updating a component, compare each local change with the new upstream version. Follow [updating upstream code](agents/upstream-update.md) for [the audio device checks](agents/upstream-update.md#-device-checks-for-audio-changes) and for recording version pins, rollback and results. To remove a plugin change, follow the rollback in [plugin maintenance](plugin-maintenance.md). Disable the page tweak separately with the [display controls](display.md). Preserve newer reading data when restoring settings.

The pinned packages and backups live outside Git. Back up the project directory and its Git history to preserve both. Keep private settings backups, account tokens, keys and library files out of shareable repositories.

## 🧾 Pre-reset baseline

The local software-only recovery ZIP (`recovery/Kobo-readalong-recovery.zip`, kept outside Git) preserves the original packages and the plugin changes from before the device reset. The instructions inside it describe that pre-reset installation only. At that time KOReader and Storyteller Sync came from upstream and Audiobook Read-Along was the only local derivative, kept as a code-only patch with a separate [global CSS](../styles/Keep_Storyteller_sentences_together.css). The plugin has since moved to a Git fork.

To verify the saved baseline:

1. From `recovery/`, run `shasum -a 256 -c ../private/records/archive.sha256`. The ZIP's SHA-256 is `187ab60967546f27e6ad6622ead15a4ed467057d894707056a860d8af34062a3`.
2. From `recovery/Kobo-readalong-recovery/`, run `shasum -a 256 -c ../../private/records/SHA256SUMS`. Both checksum lists are local, untracked records, like the archive they describe.
3. Check the official v0.6.20 Audiobook Read-Along ZIP against SHA-256 `17f46fb59e2e4e56102fb37dcf9595b5cf73cbd63e188743e354ff4abd9c023b`. Check the [portable patch](../patches/audiobook-read-along-v0.6.20-kobo.patch) against SHA-256 `a4ed981d87c407de659da7bab6b71807cfaf0bff833214aa86c4f62be2f124c2`.
4. Apply the patch to a fresh upstream extraction: unpack the pinned v0.6.20 plugin in a temporary directory and, from inside `audiobook.koplugin`, apply the portable patch with `patch -p1`. Compare the five modified files with `audiobook-plugin-overrides` in the recovery archive. Then run Lua 5.1 or LuaJIT on `tests/pulse-clock.lua` with two arguments: a new temporary clock-log path and the patched `mediaengine.lua` path. For a later upstream version, recheck the test against its playback interface first. On 2026-12-08 it reproduced all five files byte for byte. The [clock test](../tests/pulse-clock.lua) checks the simulated media engine. See [audio and Bluetooth](audio-bluetooth.md) for the separate device results.
