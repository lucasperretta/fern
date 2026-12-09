# 📦 Recovery and upgrades

For the current post-reset setup, restore the [audio plugin branch](plugin-maintenance.md) and [native EPUB renderer](sentence-pagination.md) from their local bundles. The older ZIP below records the pre-reset build.

The local software-only recovery ZIP (`recovery/Kobo-readalong-recovery.zip`, kept outside Git) preserves the original packages and reproducible plugin changes. The instructions inside the ZIP describe the pre-reset installation. Use the current plan (the local project plan, `STATE.md`) for authorization and the next device change.

## 🧾 Verify the saved baseline

1. From `recovery/`, run `shasum -a 256 -c ../private/records/archive.sha256`. The ZIP's SHA-256 is `187ab60967546f27e6ad6622ead15a4ed467057d894707056a860d8af34062a3`.
2. From `recovery/Kobo-readalong-recovery/`, run `shasum -a 256 -c ../../private/records/SHA256SUMS`. Both checksum lists are local, untracked records, like the archive they describe.
3. Check the official v0.6.20 Audiobook Read-Along ZIP against SHA-256 `17f46fb59e2e4e56102fb37dcf9595b5cf73cbd63e188743e354ff4abd9c023b`. Check the [portable patch](../patches/audiobook-read-along-v0.6.20-kobo.patch) against SHA-256 `a4ed981d87c407de659da7bab6b71807cfaf0bff833214aa86c4f62be2f124c2`.
4. Apply the patch to a fresh upstream extraction as described in [AGENTS.md](../AGENTS.md). On 2026-12-08 it reproduced all five files byte for byte. The [clock test](../tests/pulse-clock.lua) checks the simulated media engine. See [audio and Bluetooth](audio-bluetooth.md) for the separate device results.

For the post-reset reading setup, additionally apply the latency and chapter-title patches after rebuilding this archived plugin baseline. Restore the separate EPUB indicator user patch and five native reading settings from [the display notes](display.md). For the current plugin, use the pinned release ZIP and the exact runtime delta from the [local plugin branch and recovery bundle](plugin-maintenance.md). Keep the firmware-specific [entry, sleep and normal-exit repairs](firmware-launcher.md) when installing the same KOReader release.

The following describes the pre-reset bundle. KOReader and Storyteller Sync came from upstream. Audiobook Read-Along was the only local plugin derivative. The patch contains code only. The [global CSS](../styles/Keep_Storyteller_sentences_together.css) is separate. No Git fork, release or upstream PR was created.

## ↩️ Rollback and update

Compare the files belonging to the change you want to remove against their pristine counterparts. Restoring all five pristine plugin files removes the Bluetooth adaptation and the local yellow style. Choose an upstream highlight style afterward. Disable the page tweak separately using the [display controls](display.md). Preserve newer reading data when restoring settings.

Before updating, save the patch and compare each change with the new upstream version. Recheck audible page turns, pause/resume and the selected style on the device. Follow [the maintenance instructions](../AGENTS.md) for the broader device checks and for documenting version pins, rollback and results.

The pinned packages and backups live outside Git. Back up the project directory and its Git history to preserve both. Keep private settings backups, account tokens, keys and library files out of shareable repositories.
