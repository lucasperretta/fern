# 🤖 Agent install guide

This page is written for an AI coding agent (Claude Code, Codex or similar) that a person asked to install Fern on their Kobo. People should read [install.md](install.md) instead.

You are working on someone's e-reader and its library. Go step by step, check before you write, and stop when a check fails. Reporting "I stopped at step 4 because X" is a good outcome. A half-installed device is not.

## 📏 Rules

1. **Supported device only.** Kobo Libra Colour, firmware 6.0.x. Fern is not confirmed compatible with anything else. If the device differs, stop and say so. Do not continue because the user insists unless they state that they accept the risk after you explained it.
2. **Back up before the first write**, and verify the backup.
3. **Merge, never replace.** Copy files into `.adds` and `.kobo`. Never delete or replace either folder.
4. **Verify every file you write** by SHA-256, reading it back from the Kobo.
5. **Stay inside the allowed paths** listed below.
6. **Keep secrets out of chat, logs and reports.** Existing settings and their private backup copies can contain tokens. See [Storyteller](#9-storyteller).
7. **No improvising.** If a step does not match what you find, stop and ask. Do not patch files by hand, download a different version, or skip a check.
8. **One writer.** Do not run two copies in parallel, and do not write while the user browses the drive.

### You may write

- On the computer, use private download and backup folders, including the change list. You may read all of `.adds/` to back it up and verify the copy.
- Create `.adds/` if absent, required subfolders and the single temporary file in step 5.
- Copy only files listed in the verified packages under `.adds/koreader/` and `.adds/kobo-launch/`. This includes `settings/filemanager_menu_order.lua` and `settings/reader_menu_order.lua` under KOReader.
- In `.adds/nm/`, write only `koreader`, `options-ui`, `.fern.png` and `.fern-active.png`.
- In `.kobo/`, stage only `Kobo.tgz` and add only the missing `[FeatureSettings]` section or `ExcludeSyncFolders` line to `Kobo/Kobo eReader.conf`. Read `version` without writing it.
- Remove only the verified retired files in step 7. Step 9 allows a first server address in `.adds/koreader/settings.reader.lua` and an optional new catalog in `.adds/koreader/settings/opds.lua`.
- For rollback, undo only this install’s recorded changes, including configuration edits and retired files. See [If something goes wrong](#-if-something-goes-wrong).

### Never touch

- Never change anything else, including other tools, settings, books, `.sdr` folders or Kobo databases. Never delete or replace `.adds` or `.kobo`.
- Never format, repartition or repair the drive, write `KoboRoot.tgz` or start a firmware update or factory reset.

### Stop and ask the user when

- the drive is not mounted or is read-only
- `.kobo/version` does not show firmware `6.0.` and a model ending in `390`
- KOReader is installed in another version than `v2026.07.1`
- a download's hash does not match
- a copy or readback fails
- there is too little space, or you find a pending archive or uninstall request
- a file conflicts with the install or a retired file has changed (step 5)

## 🪜 Steps

### 1. Ask first

Ask the user, in one message:

- Is this a Kobo Libra Colour, charged above 50%, connected by USB with **Connect** tapped?
- Where is it mounted, if you cannot find it yourself?
- Do they use Storyteller? If yes: the server address (for example `https://storyteller.example.com`) and, only for a new OPDS catalog, their username. **Tell them not to send a password or token.**
- Is KOReader or NickelMenu already installed, and did they customize it?

### 2. Find the drive

Look for a volume named `KOBOeReader` that contains `.kobo/version`: `/Volumes/KOBOeReader` on macOS, `/media/<user>/KOBOeReader` or `/run/media/<user>/KOBOeReader` on Linux, a drive letter on Windows. If there are several, ask. Call this path `KOBO`.

### 3. Check the device

Read `KOBO/.kobo/version`. It is one line with six comma-separated fields.

| Field | Meaning | Required |
|---|---|---|
| 1 | Serial number | **Private. Never print, log or report it.** |
| 3 | Firmware | Starts with `6.0.`. Reference build: `6.0.279225`. Another `6.0.x` build: warn the user that it is not confirmed and that the launch fix, the clean return to Kobo Home, and the Wi-Fi and Bluetooth launch helpers switch themselves off, so Exit can hang as in stock KOReader, then ask before going on |
| 6 | Model ID | Ends with `390` |

Stop and ask if `.kobo/Kobo.tgz` or `.adds/nm/uninstall` exists. Leave both untouched. The latter removes NickelMenu at startup.

**Going back or removing Fern?** With the owner’s consent, skip steps 4–10 and follow [Rollback](install.md#-rollback). Keep all prior backups. Before the first change, make and verify a separate owner-only backup as in step 5, check the required records and verify the SHA-256 of each file to restore, including any replacement `Kobo.tgz`, against the original records. Stop if files or records are missing, a file’s origin is unclear or a check fails. Copy any replacement archive last and verify the same hash on the Kobo. If rollback or removal fails after changes begin, stay connected. Remove only files added by that attempt, restore the files saved just beforehand and verify their hashes before ejecting.

For a fresh install require 500 MB free. Rely on the user for battery level.

If `.adds/koreader/` exists, stop unless `git-rev` reads `v2026.07.1`. In any existing `plugins/audiobook.koplugin/` under it, require version `0.6.20` in `_meta.lua` and nonempty `main.lua`, `audioout/audioout.bin`, `bin/ffmpeg.bin` and `bin/ffmpeg-legacy.bin`. Stop on a mismatch or partial install.

### 4. Download and verify

Download to a folder on the computer:

| File | From | Verify |
|---|---|---|
| `Fern-<version>-libra-colour.zip` and `.zip.sha256` | The latest release at `https://github.com/lucasperretta/fern/releases` | The ZIP's SHA-256 equals the `.sha256` file |
| `koreader-kobov5-v2026.07.1.zip` | `https://github.com/koreader/koreader/releases/tag/v2026.07.1` | SHA-256 `b20ec657a4abe745994590b7b1233c692909b8f4b4160643a4bd453622aba1e6` |
| Audiobook Read-Along v0.6.20 release bundle | `https://github.com/stradichenko/audiobook.koplugin/releases/tag/v0.6.20` | It unpacks to an `audiobook.koplugin` folder containing `main.lua` and `_meta.lua`. Record its SHA-256 in your report |

Reject incomplete packages. Unzip each verified archive separately. Check the plugin bundle as in step 3. Confirm there is space for all files to copy plus filesystem overhead. Read `INSTALL.txt`. You may skip a verified installed prerequisite’s download if you don’t need it for comparison.

For an update, get the previous version from `.adds/koreader/patches/fern-version.txt`. Verify its release package too. Compare the paths in the two **internal** `SHA256SUMS` files. List paths present only in the old package as retired. Stop if the previous version or manifest is uncertain.

### 5. Back up and check write access

For each backup, including before rollback, create a new folder on the computer accessible only to its owner. On macOS or Linux use `(umask 077 && mkdir "$BACKUP")` with a new dated path. On Windows restrict access to the owner. Stop if creation or permission checks fail. Copy into it:

- `KOBO/.adds/` in full, if it exists
- `KOBO/.kobo/Kobo/Kobo eReader.conf`

Verify the backup: same file count, and matching SHA-256 for every file. Tell the user where it is. The backup can contain settings and sign-in tokens, so do not upload it, print it or include it in the report.

**Resolve conflicts before the probe or any copy to the Kobo.** Check `ExcludeSyncFolders` in step 6 now. Stop on a conflicting value. Plan any step 9 edits with the owner before copying. Compare existing destinations against verified stock, plugin or previous Fern hashes. For any unrecognized replacement and **every** difference in `.adds/nm/koreader` or `.adds/nm/options-ui`, even from Fern, show a safe difference, verify the current copy in the backup and ask for permission. Never show secrets. Wait for all answers.

NickelMenu can rewrite `.adds/nm/doc` and `.adds/.nm.initialized` on restart. Record both and verify existing copies in the backup. If `doc` contains personal lines, stop and have the owner move them to a separate menu file before continuing. Refresh the backup in a new folder after any change.

Check each retired file still on the Kobo against its old SHA-256 and verified backup. If changed, leave it alone, stop and ask the owner. Never silently replace or remove a customization.

On the computer, record each destination **before** writing or removing it. Use the extracted file lists, including hidden files. Track which writes started, completed or failed, the hashes, retired paths and any new directories so you can undo a partial copy.

Now create `.adds` if missing. Record and create a uniquely named empty file there, verify its SHA-256 by reading it back, then delete only that file. Stop if the check fails.

### 6. KOReader and the plugin

Keep the installations checked in step 3. If KOReader is missing, copy the extracted `koreader` folder into `KOBO/.adds/`.

On every install and update, check this line under `[FeatureSettings]` in `KOBO/.kobo/Kobo/Kobo eReader.conf`. Add the section or line only if missing. Preserve line endings and all other settings.

```ini
ExcludeSyncFolders=(\\.(?!kobo|adobe).+|([^.][^/]*/)+\\..+)
```

If the plugin is missing, copy `audiobook.koplugin` into `KOBO/.adds/koreader/plugins/`. Read back every file you wrote against its source or intended edit before adding Fern.

### 7. Copy Fern

On updates, remove only the recorded, backed-up retired files under `.adds/` that still match their old hashes. Stop and ask if anything changed. Check that they are gone. In particular, `patches/2-fern-library-undo.lua` under KOReader still loads if left behind. See [Update Fern](install.md#-update-fern).

Merge only the package’s `.adds/` into `KOBO/.adds/`. Stop on any error. Leave `Kobo.tgz` for step 10.

- Never leave a backup or temporary file inside `KOBO/.adds/nm/`. NickelMenu reads every file there whose name does not start with a dot.
- On macOS, copy without resource forks (`ditto --norsrc --noextattr --noqtn`, or `cp -X`) so no `._` files are created.
- Do not copy `INSTALL.txt`, `SHA256SUMS`, `LICENSE` or `NOTICE` to the Kobo.

### 8. Verify

Read back every `.adds/` path in the package’s `SHA256SUMS` from `KOBO`. Stop on any missing file or SHA-256 mismatch. Do not stage `Kobo.tgz`.

Also confirm:

- `KOBO/.adds/koreader/git-rev` reads `v2026.07.1`
- `KOBO/.adds/koreader/plugins/audiobook.koplugin/btmanager.lua` has the SHA-256 that `INSTALL.txt` lists as `btmanager.lua`
- `KOBO/.adds/nm/` holds no file you created other than the four listed above

### 9. Storyteller

Skip this step if the user does not use Storyteller. The full picture is in [storyteller.md](storyteller.md).

**What Fern stores.** One setting, `storyteller_sync`, in `KOBO/.adds/koreader/settings.reader.lua`, with the fields `server_url` and `auth_token`. Both are **plain text**. Anyone who can read the Kobo's drive can read the token, so tell the user. The token is created by the server when the user approves a sign-in; no password is ever typed on the Kobo.

**A sign-in belongs to its server.** If an address is set, leave it and the token alone. For a different address, change nothing in Storyteller or OPDS and skip the rest of step 9. Have the owner change **Accounts → Storyteller → Server URL** on the Kobo and sign in there. Never pair an existing token with another address or send it to test a connection.

For a first address only, use the owner’s confirmed HTTPS host without credentials, path, query or fragment. Allow HTTP only if the owner confirms it is on their own network. If the settings file is missing, a token is present or the state is unclear, make no edit and leave setup to the owner. Otherwise save a separate private copy, keep the step 5 backup intact and set only `storyteller_sync.server_url`, creating the table if absent. Escape the value as a Lua string. Check syntax without executing the file (`luac -p`) and verify the write. On failure or if you cannot check, restore the separate copy and leave setup to the owner.

After restarting, the owner checks **Server URL** and chooses **Sign in** if needed. They approve the matching code in their own browser.

**Optional OPDS.** Leave existing catalogs untouched. For a requested new catalog only, use a separate API token issued for that confirmed server, never the sign-in token. Require HTTPS and a secure secret prompt. Add only that entry to `settings/opds.lua`, check syntax without executing the file and verify the write. If you cannot do that safely, leave [OPDS setup](storyteller.md#-optional-opds-catalog) to the owner. Never put a supplied secret in a command line, temporary file or backup. If pasted in chat, do not use or repeat it. Tell the owner to revoke it.

### 10. Hand over

Only after all writes and checks succeed, confirm `.kobo/Kobo.tgz` and `.adds/nm/uninstall` are still absent. Record and copy `.kobo/Kobo.tgz` last. Verify its SHA-256 on the Kobo against the package’s `SHA256SUMS`. On failure stay connected, undo only your failed archive write and stop. Never eject after a failed check.

Do not eject the drive yourself unless the user asked you to. Tell the user:

1. Eject the Kobo safely, then unplug it. It shows an update screen and restarts.
2. Tap the **Fern** tab on Kobo Home.
3. Do the short [first-run list](install.md#-first-run): quiet Wi-Fi, Storyteller sign-in, headphones.
4. If anything looks wrong, the [rollback section](install.md#-rollback) undoes it, and the backup is at the path you report.

## 🧾 Report

End with a report in this shape. Include no serial number, token, password, network name, IP or MAC address.

```text
Fern install report
Result:        installed | stopped at step N (reason)
Device:        Kobo Libra Colour, model …390, firmware 6.0.x
Fern:          <version>, ZIP sha256 <first 12 characters>
KOReader:      v2026.07.1 (already present | installed now)
Audio plugin:  v0.6.20 bundle (already present | installed now), sha256 <first 12 characters if downloaded>
Backup:        <path on the computer>, <N> files, verified
Files checked: <N> Fern manifest matches, <N> other source or settings readbacks
Replaced:      <user files replaced, each with its backup path> | none
Storyteller:   address set | unchanged | left for the owner | not used. Sign in on the Kobo if needed
Skipped:       <steps skipped and why>
Next for you:  <if stopped, the unresolved check or rollback, otherwise step 10>
```

## 🔙 If something goes wrong

- **Before restart**, stay connected. Follow the rollback safeguards in step 3, including the new backup, checks before writing and recovery on failure. Remove `.kobo/Kobo.tgz` only if this install staged it and it has not changed since. Use the original step 5 list to undo only writes that started, including partial copies and configuration edits. Keep later edits and stop if unsure which files this install changed. Restore replacements and retired files from the verified backup. Remove only this install’s additions and empty subfolders it created. Keep `.adds` and `.kobo`. Verify restored hashes and the absence of new files.
- **After restart**, take the rollback route in step 3 with the owner’s consent. Get permission for any separate NickelMenu package or uninstall outside this install’s allowed paths.
- Do not try repairs that this guide does not describe. Stop, report what you saw, and let the user decide.
