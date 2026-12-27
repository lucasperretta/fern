# 📦 Recovery and upgrades

## 🔁 Current recovery path

Restore Audiobook Read-Along from its fork and recovery bundle as described in [plugin maintenance](plugin-maintenance.md#-recovery), and CREngine as described in [sentence pagination](sentence-pagination.md). Restore the EPUB indicator user patch and the native reading settings from [the display notes](display.md). Keep the firmware-specific [entry, sleep and normal-exit repairs](firmware-launcher.md) when installing the same KOReader release. Device files are installed and rolled back with the [batch transfer tool](usb.md#-manifest-batch-transfer-tool).

Before updating a component, compare each local change with the new upstream version. Follow [updating upstream code](agents/upstream-update.md) for [the audio device checks](agents/upstream-update.md#-device-checks-for-audio-changes) and for recording version pins, rollback and results. To remove a plugin change, follow the rollback in [plugin maintenance](plugin-maintenance.md). See [renderer rollback](sentence-pagination.md) to restore ordinary pagination. Preserve newer reading data when restoring settings.

The pinned packages and backups live outside Git. Back up the project directory and its Git history to preserve both. Keep private settings backups, account tokens, keys and library files out of shareable repositories.

## 💾 Settings file

[2-fern-settings-save.lua](../patches/2-fern-settings-save.lua) saves KOReader's global settings (`settings.reader.lua`) soon after they change. Stock KOReader keeps a change in memory until sleep, Exit, restart, USB storage, or opening or closing a book, so a crash or a dead battery could take back a whole setup session. Remove the file to return to the stock saves; the settings file keeps the stock format.

- **When.** 3 seconds after the last change or touch. A longer series is saved 12 seconds after its first change, then goes on the same way. If the page turned since the last look or a repaint is waiting, the save waits 1 second more, up to 15 seconds after the first unsaved change. Then a waiting repaint still goes first and the save follows it at once. Touches start a check too, because some screens change a table inside the settings without telling anyone. The check compares the settings with the last save, and nothing is written when they are equal.
- **What can still be lost.** A crash or a dead battery takes back the last seconds: normally the last 3, at most about 15 while changes or page turns go on, plus the time of a save in progress. A change that a plugin makes on its own inside a stored table, without a touch, is not noticed until the next touch or stock save, and can be lost until then. So can a change made during sleep, and one whose save failed. KOReader can drop its waiting tasks, for example after a question at startup; the next touch or change starts the save again.
- **Stock saves.** Sleep, Exit, restart and USB storage save at the same moments as before, and each save drops the timer. One of them writes nothing when no setting changed since the last save and the file still holds exactly the text that save forced to storage; the backup then stays as it is too. The first save after Fern starts always writes. No timer starts while the Kobo is asleep. A setting that changes during sleep is saved after the first touch.
- **How.** Every save of this file that has something to write, stock ones included, first writes `settings.reader.lua.new` and forces it to storage. When the current file is more than a minute old, as in stock, and still reads, a copy of it (`settings.reader.lua.old.new`) then becomes `settings.reader.lua.old` in the same way. Last, the new file is renamed over the current one. This way the settings get the room before their backup when storage is almost full: if the copy can't be written, the older backup stays and the save goes on. The current file is never moved away, because the launcher reads only that one to see whether the reader turned Wi-Fi off. Stock moves it to the backup, then writes the new one in its place, and its next save could move a damaged file over the good backup.
- **After a cut.** KOReader reads `settings.reader.lua`, then `.old` if the first is damaged or missing. A leftover `.new` or `.old.new` is never read; the next save replaces the first and removes the second before it writes. All four hold the same private data.
- **Failed save.** Without room for the new file, the last good file and its backup stay, the log gets one line, and the next try comes after a minute, with a touch or a change. Sleep and Exit still try at once.
- **Not covered.** The files of single books and of plugins with their own settings files keep their ways of saving.

Host-tested only ([test](../tests/tools/settings-save.lua), with simulated power cuts). Not yet checked on a Kobo: how long a save takes, and that narration and page turns stay smooth during one.

## 🧾 Pre-reset baseline

The local software-only recovery ZIP (`recovery/Kobo-readalong-recovery.zip`, kept outside Git) preserves the original packages and the plugin changes from before the device reset. The instructions inside it describe that pre-reset installation only. At that time KOReader and Storyteller Sync came from upstream and Audiobook Read-Along was the only local derivative, kept as a code-only patch with a separate global CSS file; the archive holds both. The plugin has since moved to a Git fork, whose history starts with those changes, and [automatic narration cue layout](sentence-pagination.md) replaced the CSS.

To verify the saved baseline:

1. From `recovery/`, run `shasum -a 256 -c ../private/records/archive.sha256`. The ZIP's SHA-256 is `187ab60967546f27e6ad6622ead15a4ed467057d894707056a860d8af34062a3`.
2. From `recovery/Kobo-readalong-recovery/`, run `shasum -a 256 -c ../../private/records/SHA256SUMS`. Both checksum lists are local, untracked records, like the archive they describe.
3. Check the official v0.6.20 Audiobook Read-Along ZIP against SHA-256 `17f46fb59e2e4e56102fb37dcf9595b5cf73cbd63e188743e354ff4abd9c023b`.
4. The plugin changes of that baseline are commit `ffc234e`, the first one after tag `v0.6.20` in the [plugin's Git history](plugin-maintenance.md#-recovery). List them and unpack that version, from the project root:

   ```sh
   git -C forks/audiobook.koplugin diff --stat v0.6.20 ffc234e
   baseline=$(mktemp -d)
   git -C forks/audiobook.koplugin archive ffc234e | tar -x -C "$baseline"
   ```

   Compare the five files of the list with `audiobook-plugin-overrides` in the recovery archive. Then run `AUDIOBOOK_FORK="$baseline" tests/run-host.sh --only reading/pulse-clock`. The [clock test](../tests/reading/pulse-clock.lua) checks the simulated media engine; for another upstream version, recheck it against that version's playback interface first. On 2026-12-25 all five files matched byte for byte, and the test passed. See [audio and Bluetooth](audio-bluetooth.md) for the separate device results.

The public repository has the plugin's files without this history. The archive also holds the same changes as `audiobook-read-along-v0.6.20-kobo.patch` (SHA-256 `a4ed981d87c407de659da7bab6b71807cfaf0bff833214aa86c4f62be2f124c2`), which applies to the official v0.6.20 plugin with `patch -p1` from inside `audiobook.koplugin`.
