# 🤖 Agent install guide

This page is written for an AI coding agent (Claude Code, Codex or similar) that a person asked to install Fern on their Kobo. People should read [install.md](install.md) instead.

You are working on someone's e-reader and its library. Go step by step, check before you write, and stop when a check fails. Reporting "I stopped at step 4 because X" is a good outcome. A half-installed device is not.

## 📏 Rules

1. **Supported device only.** Kobo Libra Colour, firmware 6.0.x. Fern is not confirmed compatible with anything else. If the device differs, stop and say so. Do not continue because the user insists unless they state that they accept the risk after you explained it.
2. **Back up before the first write**, and verify the backup.
3. **Merge, never replace.** Copy files into `.adds` and `.kobo`. Never delete or replace either folder.
4. **Verify every file you write** by SHA-256, reading it back from the Kobo.
5. **Stay inside the allowed paths** listed below.
6. **Secrets never enter the chat, your logs, your report or any file except the one setting that needs them.** See [Storyteller](#9-storyteller).
7. **No improvising.** If a step does not match what you find, stop and ask. Do not patch files by hand, download a different version, or skip a check.
8. **One writer.** Do not run two copies in parallel, and do not write while the user browses the drive.

### You may write

- `.adds/koreader/` and everything under it
- `.adds/kobo-launch/`
- `.adds/nm/koreader`, `.adds/nm/options-ui`, `.adds/nm/.fern.png`, `.adds/nm/.fern-active.png`
- `.kobo/Kobo.tgz`
- `.kobo/Kobo/Kobo eReader.conf`, only to add the one `ExcludeSyncFolders` line in step 6
- a backup folder and a download folder on the computer, both outside the Kobo

### Never touch

- Anything else under `.kobo/`, especially `KoboReader.sqlite`, `BookReader.sqlite`, `Kobo/` other than the line above, `kepub/`, `dict/`, `version` (read it, never write it)
- `.adobe-digital-editions/`, `.kobo-images/`
- The user's books and documents anywhere on the drive, and the `.sdr` folders beside them
- Other files in `.adds/nm/` and other folders in `.adds/`: they belong to the user's other tools
- `settings.reader.lua` and `settings/*.lua` under `.adds/koreader/`, except for the single edit in step 9
- Never format, repartition or run a filesystem repair on the drive. Never write a `KoboRoot.tgz`. Never start a firmware update or factory reset.

### Stop and ask the user when

- the drive is not mounted or is read-only
- `.kobo/version` does not show firmware `6.0.` and a model ending in `390`
- KOReader is installed in another version than `v2026.07.1`
- a download's hash does not match
- a file fails verification twice
- less than 300 MB is free on the Kobo
- you find something under an allowed path that Fern did not put there and your step would overwrite it (for example a customized `.adds/nm/koreader` or `options-ui`): show the difference, back it up, and ask

## 🪜 Steps

### 1. Ask first

Ask the user, in one message:

- Is this a Kobo Libra Colour, charged above 50%, connected by USB with **Connect** tapped?
- Where is it mounted, if you cannot find it yourself?
- Do they use Storyteller? If yes: the server address (for example `https://storyteller.example.com`) and their username. **Tell them not to send a password or token.**
- Is KOReader or NickelMenu already installed, and did they customize it?

### 2. Find the drive

Look for a volume named `KOBOeReader` that contains `.kobo/version`: `/Volumes/KOBOeReader` on macOS, `/media/<user>/KOBOeReader` or `/run/media/<user>/KOBOeReader` on Linux, a drive letter on Windows. If there are several, ask. Call this path `KOBO`. Confirm you can write by creating and deleting an empty file in `KOBO/.adds/` (create `.adds` if it is missing).

### 3. Check the device

Read `KOBO/.kobo/version`. It is one line with six comma-separated fields.

| Field | Meaning | Required |
|---|---|---|
| 1 | Serial number | **Private. Never print, log or report it.** |
| 3 | Firmware | Starts with `6.0.`. Reference build: `6.0.279225`. Another `6.0.x` build: warn the user that it is not confirmed and that the launch fix, the clean return to Kobo Home, and the Wi-Fi and Bluetooth launch helpers switch themselves off, so Exit can hang as in stock KOReader, then ask before going on |
| 6 | Model ID | Ends with `390` |

Check free space on `KOBO`: at least 300 MB. You cannot read the battery over USB; rely on the user's answer.

### 4. Download and verify

Download to a folder on the computer:

| File | From | Verify |
|---|---|---|
| `Fern-<version>-libra-colour.zip` and `.zip.sha256` | The latest release at `https://github.com/lucasperretta/fern/releases` | The ZIP's SHA-256 equals the `.sha256` file |
| `koreader-kobov5-v2026.07.1.zip` | `https://github.com/koreader/koreader/releases/tag/v2026.07.1` | SHA-256 `b20ec657a4abe745994590b7b1233c692909b8f4b4160643a4bd453622aba1e6` |
| Audiobook Read-Along v0.6.20 release bundle | `https://github.com/stradichenko/audiobook.koplugin/releases/tag/v0.6.20` | It unpacks to an `audiobook.koplugin` folder containing `main.lua` and `_meta.lua`. Record its SHA-256 in your report |

Never use a Fern ZIP whose name ends in `-incomplete`. Skip the KOReader and plugin downloads if `.adds/koreader/git-rev` already reads `v2026.07.1` and the plugin folder exists (see step 6). Unzip each archive into its own empty folder. Read the package's `INSTALL.txt`: it lists the components and pinned hashes of that release.

### 5. Back up

Create `kobo-backup-<date>-<time>` on the computer, outside the Kobo. Copy into it:

- `KOBO/.adds/` in full, if it exists
- `KOBO/.kobo/Kobo/Kobo eReader.conf`

Verify the backup: same file count, and matching SHA-256 for every file. Tell the user where it is. The backup contains their settings and, if they used Storyteller before, a login token, so do not upload it, print it or include it in the report.

### 6. KOReader and the plugin

- If `KOBO/.adds/koreader/git-rev` exists and reads `v2026.07.1`: keep it.
- If it reads anything else: **stop and ask.** Replacing a KOReader install is the user's decision.
- If KOReader is absent: copy the unzipped `koreader` folder to `KOBO/.adds/koreader`.

Then, in `KOBO/.kobo/Kobo/Kobo eReader.conf`, make sure the `[FeatureSettings]` section contains exactly this line. Add the section at the end if it is missing. Change nothing else and keep the file's line endings.

```ini
ExcludeSyncFolders=(\\.(?!kobo|adobe).+|([^.][^/]*/)+\\..+)
```

If `KOBO/.adds/koreader/plugins/audiobook.koplugin/` is absent, copy the unpacked bundle's `audiobook.koplugin` folder there. If it is present, keep it.

### 7. Copy Fern

Merge the package's `.adds/` into `KOBO/.adds/` and copy `.kobo/Kobo.tgz` to `KOBO/.kobo/Kobo.tgz`.

- Before overwriting an existing `KOBO/.adds/nm/koreader` or `KOBO/.adds/nm/options-ui` that differs from the package's file, confirm it is in the backup and tell the user it is being replaced.
- Never leave a backup or temporary file inside `KOBO/.adds/nm/`. NickelMenu reads every file there whose name does not start with a dot.
- On macOS, copy without resource forks (`ditto --norsrc --noextattr --noqtn`, or `cp -X`) so no `._` files are created.
- Do not copy `INSTALL.txt`, `SHA256SUMS`, `LICENSE` or `NOTICE` to the Kobo.

### 8. Verify

From `KOBO`, check every line of the package's `SHA256SUMS` against the files on the Kobo. All must match. Copy a failing file once more; if it fails again, stop.

Also confirm:

- `KOBO/.adds/koreader/git-rev` reads `v2026.07.1`
- `KOBO/.adds/koreader/plugins/audiobook.koplugin/btmanager.lua` has the SHA-256 that `INSTALL.txt` lists as `btmanager.lua`
- `KOBO/.kobo/Kobo.tgz` exists (the Kobo deletes it after installing, so check now)
- `KOBO/.adds/nm/` holds no file you created other than the four listed above

### 9. Storyteller

Skip this step if the user does not use Storyteller. The full picture is in [storyteller.md](storyteller.md).

**What Fern stores.** One setting, `storyteller_sync`, in `KOBO/.adds/koreader/settings.reader.lua`, with the fields `server_url` and `auth_token`. Both are **plain text**. Anyone who can read the Kobo's drive can read the token, so tell the user. The token is created by the server when the user approves a login; no password is ever typed on the Kobo.

**What you do: set the server address.** The address is not a secret.

1. Check its shape: `https://` plus a host, no path, no trailing slash, no username or password inside it. Refuse `http://` unless the user confirms the server is only on their own network.
2. If `settings.reader.lua` does not exist (KOReader has never run on this Kobo), do not create it. Give the user the address to type on the device (step 10) and move on.
3. If it exists, copy it to the backup folder first. Then:
   - if it has a `["storyteller_sync"]` table, set `["server_url"]` in it and leave every other field, including `["auth_token"]`, exactly as it is;
   - otherwise add this entry inside the top-level table:

     ```lua
     ["storyteller_sync"] = {
         ["auto_sync"] = false,
         ["pages_before_update"] = 5,
         ["server_url"] = "https://storyteller.example.com",
         ["sync_backward"] = 3,
         ["sync_forward"] = 1,
     },
     ```

4. Confirm the file still parses as Lua (`luac -p`, or load it with any Lua interpreter). If you cannot check, or the check fails, restore the copy and leave the address to the user.

**What the user does: log in.** After the restart, in Fern, they open any book, then the panel → **More → Storyteller → Account → Login**. The Kobo shows a QR code and a short code. They scan it or open the address on a phone or computer where they are signed in to Storyteller, and approve. This is the preferred route: no credential passes through you.

**If a credential must be entered by you.** The only such case is an optional OPDS catalog, which takes the username and a Storyteller *API token* (never the account password) and stores them in plain text in `KOBO/.adds/koreader/settings/opds.lua`.

- If your platform has a secure way to receive a secret (a secret prompt, credential tool or secret store that keeps the value out of the conversation), use it, write the value only to that file, and never echo it.
- If it has none, do **not** ask for the token. Tell the user to add the catalog on the device instead: panel → **More → Libraries & services → OPDS catalog**.
- Never ask for, accept or type a password or token in the chat. If the user pastes one anyway, do not repeat or use it, and tell them to revoke it in Storyteller and create a new one.
- Never put a secret in a command line, environment dump, log, report, commit, temporary file or backup you create.

### 10. Hand over

Do not eject the drive yourself unless the user asked you to. Tell the user:

1. Eject the Kobo safely, then unplug it. It shows an update screen and restarts.
2. Tap the **Fern** tab on Kobo Home.
3. Do the short [first-run list](install.md#-first-run): cover grid, quiet Wi-Fi, Storyteller login, headphones.
4. If anything looks wrong, the [rollback section](install.md#-rollback) undoes it, and the backup is at the path you report.

## 🧾 Report

End with a report in this shape. Include no serial number, token, password, network name, IP or MAC address.

```text
Fern install report
Result:        installed | stopped at step N (reason)
Device:        Kobo Libra Colour, model …390, firmware 6.0.x
Fern:          <version>, ZIP sha256 <first 12 characters>
KOReader:      v2026.07.1 (already present | installed now)
Audio plugin:  v0.6.20 bundle (already present | installed now), sha256 <first 12 characters>
Backup:        <path on the computer>, <N> files, verified
Files written: <N>, all verified against SHA256SUMS
Replaced:      <user files replaced, each with its backup path> | none
Storyteller:   server address set | left for the user to enter | not used. Login: to be done on the device
Skipped:       <steps skipped and why>
Next for you:  eject, restart, tap Fern, first-run list
```

## 🔙 If something goes wrong

- Before the restart, nothing has changed how the Kobo starts. Restoring the backup over `.adds/` and deleting `.kobo/Kobo.tgz` returns the device to where it was.
- After the restart, follow [Rollback](install.md#-rollback).
- Do not try repairs that this guide does not describe. Stop, report what you saw, and let the user decide.
