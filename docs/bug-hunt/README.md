# 🐞 Fern bug hunt findings

Date: 2026-12-10 · code just after Fern 0.1 · Scope: Fern's own code (the KOReader patches and launcher, the Audiobook Read-Along fork, the page layout renderer fork) · Status: findings only; nothing was fixed or installed.

## 📊 Summary

- **41 bugs reached this report: 38 confirmed and 3 plausible.** 3 more were rejected (appendix). None crashes the device or loses data.
- **By severity:** 12 wrong behavior · 20 edge case · 9 minor.
- **By area:** 🎧 audiobook player 11 · 📄 page layout renderer 12 · 🌿 Fern interface and app 18.
- **How:** 6 reviewers (2 per area) hunted first, then 4 follow-up passes of 2 fresh reviewers each went where bugs clustered or coverage was thin. A fresh verifier tried to disprove every finding against the code. The follow-up passes kept finding bugs (17, then 6, 4, 5 and 6 per round); the loop stopped by its rule after two rounds in a row without a drop, so more bugs likely remain, mostly in the renderer and Storyteller sync.
- **Evidence level:** host only. Every finding except E10 (right-to-left flip, which needs a FriBidi build) has a reproduction test that fails on today's code; E20's test uses a stand-in for KOReader's JSON library. Nothing was run on the Kobo; each entry lists device steps where they help.
- **Verdicts:** CONFIRMED means the code shows the bug on a reachable path and a host test reproduces it. PLAUSIBLE means it is reachable in the code but not proven (an unmeasured rate, a missing build, or an input no server was shown to send).

![Findings by area and severity: audiobook player 5 wrong behavior, 3 edge case, 3 minor; page layout renderer 4, 7, 1; Fern interface and app 3, 10, 5](renders/findings-by-area.png)

## 🧭 Where bugs cluster

- **Renderer seam loop.** When a narrated sentence crosses a page, the fork lays the paragraph out a second time. Several bugs share that cause (W6–W9, E4–E10): upstream's formatter keeps state from the first layout, and the forced break ignores keeps that the line layout asked for. One fix for the inline-box state (clear the "positioned" and "rendered" marks on every inline box and embedded block before each re-layout) covers E7, E8 and E9 together.
- **Storyteller sync session.** Many paths leave the per-book session out of step with what the server holds (W10–W12, E13–E17, E20, M8–M9). The result is usually the same: close and sleep writes are skipped and the next open asks “Choose a reading position” again.
- **Shell commands and process lifetime in the audiobook player** (W1, E1, M3).

![Diagram: a narrated sentence would cross the page bottom, the fork sets a forced break and lays the paragraph out again; reused state causes E7, E8, E9 and lost keeps cause W6, W9, E5](renders/seam-loop.png)

The page renders in W6, W8, W9 and E5 are pixel renders by CREngine on a computer (not the device), stock on the left and Fern's fork on the right, with invented filler text.

## ◆ Decisions for the maintainer

1. **Which bugs to fix, and in what order.** A suggested order: W1 (shell quoting; a crafted file name runs a command as root), W3 (the updater can replace the fork), W2 and E2 (sleep path), W4 and W5 (read-along follow), then the renderer seam-loop group and the Storyteller session group.
2. **Audiobook “Check for updates” (W3):** hide or refuse it on Fern builds (low risk), or point it at Fern's own releases (a design change).
3. **Renderer fixes, full or narrow:** for drop caps, inline boxes and embedded blocks, either fix the seam loop properly or skip sentence planning for those paragraphs (simpler, but those paragraphs lose whole-sentence pages).
4. **Ruby (furigana) books in scope?** If narrated books with ruby matter, E7 is wrong behavior rather than an edge case.
5. **Protected paths:** fixes for W1, W2, E1, E2, M3 (audio, sleep) and E12, E14, E15, E18 (Wi-Fi) touch protected behavior and need the device checks in AGENTS.md after the change.
6. **E18 (quiet Wi-Fi drops actions)** matches stock KOReader's own behavior during its background reconnect; decide whether Fern should do better than stock here.
7. **E20 (null bookmark fields):** no real Storyteller client was shown to send them; decide whether to harden the validator anyway.

## 🧪 Reproduction tests and line numbers

- Every entry names its reproduction test. The tests are kept in the maintainer's working copy for review and are not part of this pull request: several of them build the renderer fork from its full source tree, which the public repo ships only as patches. Each test fails on today's code and should pass once its bug is fixed.
- The entries keep the names and results of the hunt. "(now …)" beside a name is the test that holds the case today: under `tests/reproductions/` it still fails, elsewhere it passes with the fix. A name without one was not carried over under that name; most were already part of another test when the hunt ended.
- The renderer's scripts, every `tests/bug-hunt/*pagination*.sh` named below, are now cases of [the page layout test](../../tests/reading/page-layout.py). They pass with the renderer's fixes.
- Line numbers refer to the code when the hunt ran (just after Fern 0.1). Audiobook player paths are inside `forks/audiobook.koplugin/`; renderer paths such as `src/lvrend.cpp` are in the CREngine fork, which this repo carries as the patches under `renderer/patches/`; Storyteller sync line numbers refer to the modules built from the `patches/storyteller-*.patch` files.

## 📋 Ranked list

| ID | Severity | Verdict | Area | Finding |
|---|---|---|---|---|
| W1 | wrong behavior | CONFIRMED | 🎧 Audiobook player | `$` and backticks in audio and book file names are expanded by the shell |
| W2 | wrong behavior | CONFIRMED | 🎧 Audiobook player | Sleep timer “put device to sleep” skips KOReader's suspend path |
| W3 | wrong behavior | CONFIRMED | 🎧 Audiobook player | “Check for updates” installs the upstream plugin over Fern's fork |
| W4 | wrong behavior | CONFIRMED | 🎧 Audiobook player | A reflow during narration stops page-follow until Return to narration is tapped |
| W5 | wrong behavior | CONFIRMED | 🎧 Audiobook player | A cross-part jump or skip while playing first plays the new part from 0:00, then seeks |
| W6 | wrong behavior | CONFIRMED | 📄 Page layout renderer | A moved first sentence strands the heading above it at the page bottom |
| W7 | wrong behavior | CONFIRMED | 📄 Page layout renderer | The in-page footnote guard is global, permanent and too late |
| W8 | wrong behavior | CONFIRMED | 📄 Page layout renderer | `::first-line` paragraphs: seam after line 0 and opening words drawn twice |
| W9 | wrong behavior | CONFIRMED | 📄 Page layout renderer | An inside list marker or `::before` text is stranded at the page bottom |
| W10 | wrong behavior | CONFIRMED | 🌿 Fern interface and app | Storyteller Home saves an empty sync settings table, hiding the plugin's defaults (opt-in auto-sync mode) |
| W11 | wrong behavior | CONFIRMED | 🌿 Fern interface and app | A sleep-time write killed after the server stored it makes the Kobo's own write look foreign |
| W12 | wrong behavior | CONFIRMED | 🌿 Fern interface and app | Keep Kobo is silently dropped when the page moves during the check |
| E1 | edge case | CONFIRMED | 🎧 Audiobook player | The Kobo audio worker outlives a killed KOReader and is never cleaned up |
| E2 | edge case | CONFIRMED | 🎧 Audiobook player | A rotation just before sleep restarts narration that sleep had paused |
| E3 | edge case | CONFIRMED | 🎧 Audiobook player | The narration position is saved only when narration stops; a crash loses the session's progress |
| E4 | edge case | CONFIRMED | 📄 Page layout renderer | A “don't split” block before narrated text is pushed to the next page by its own margin |
| E5 | edge case | CONFIRMED | 📄 Page layout renderer | A seam lands inside an `initial-letter` drop cap |
| E6 | edge case | CONFIRMED | 📄 Page layout renderer | A sentence that fits a fresh page is measured mid-line and stays split |
| E7 | edge case | CONFIRMED | 📄 Page layout renderer | After a seam, inline boxes (inline-block, ruby, MathML) keep their old position |
| E8 | edge case | CONFIRMED | 📄 Page layout renderer | After a seam, a block nested in an inline element becomes one unsplittable line |
| E9 | edge case | CONFIRMED | 📄 Page layout renderer | After a seam, a footnote linked from inside an inline box disappears from the pages |
| E10 | edge case | PLAUSIBLE | 📄 Page layout renderer | Right-to-left text without `dir` can flip to left-to-right after a seam |
| E11 | edge case | CONFIRMED | 🌿 Fern interface and app | Grid layout defaults are saved when read, so Landscape stops following Portrait |
| E12 | edge case | CONFIRMED | 🌿 Fern interface and app | The “never registered after a failed off” Wi-Fi radio fault can never be recorded |
| E13 | edge case | CONFIRMED | 🌿 Fern interface and app | With debug logging on, the sleep write throws after writing; the close write is skipped |
| E14 | edge case | CONFIRMED | 🌿 Fern interface and app | Turning Wi-Fi off after waking, during the sleep-time connection, starts the 30-minute backoff |
| E15 | edge case | CONFIRMED | 🌿 Fern interface and app | Waking during the sleep-time connection and asking for the network: the request is dropped |
| E16 | edge case | CONFIRMED | 🌿 Fern interface and app | Keep Kobo whose write landed but whose readback failed leaves the session on the old bookmark |
| E17 | edge case | CONFIRMED | 🌿 Fern interface and app | Use Storyteller whose jump falls back to a percentage never records the accepted bookmark |
| E18 | edge case | CONFIRMED | 🌿 Fern interface and app | Network actions during quiet Wi-Fi's post-failure power-off are dropped silently |
| E19 | edge case | CONFIRMED | 🌿 Fern interface and app | USB batch tool: a torn `git-rev` write is reported as an identity change; the printed rollback fails |
| E20 | edge case | PLAUSIBLE | 🌿 Fern interface and app | A server bookmark with a null field is treated as a network failure, so the book never syncs |
| M1 | minor | CONFIRMED | 🎧 Audiobook player | Volume debounce never cancels, so spaced presses restart audio repeatedly |
| M2 | minor | CONFIRMED | 🎧 Audiobook player | With a sync offset set, pause and resume step the highlight forward then back |
| M3 | minor | PLAUSIBLE | 🎧 Audiobook player | The audio clock log in `/tmp` grows for the whole stream |
| M4 | minor | CONFIRMED | 📄 Page layout renderer | Every page/scroll view switch now fully re-renders the book |
| M5 | minor | CONFIRMED | 🌿 Fern interface and app | Host test `kobo-menu-audio-rows` ignores `AUDIOBOOK_FORK` (test only) |
| M6 | minor | CONFIRMED | 🌿 Fern interface and app | Theme & colors still describes the removed Soft level and the old Medium default |
| M7 | minor | CONFIRMED | 🌿 Fern interface and app | The status-bar Wi-Fi popup's Disconnect doesn't leave the access point |
| M8 | minor | CONFIRMED | 🌿 Fern interface and app | A new sign-in orphans hidden partial downloads that still use disk space |
| M9 | minor | CONFIRMED | 🌿 Fern interface and app | “Sync now” does nothing visible while a Keep Kobo check runs |

# 🔎 Findings in detail

## 🟠 Wrong behavior

### 🟠 W1 · CONFIRMED · wrong behavior · 🎧 Audiobook player · `$` and backticks in audio and book file names are expanded by the shell


- **Sources:** A-1, B-3.
- **Where:**
  - `mediaengine.lua:1888` `local path = self.current_path:gsub('"', '\\"')`, used in Fern's Kobo PulseAudio command `mediaengine.lua:2018-2022` (Fern's) and the non-Pulse variants `:2005-2014` (upstream). The session-recording paths at `:1997-2000` and `_playGstPlay` `:2060` use the same quoting.
  - `mediaengine.lua:943-951` `_probeDurationFfprobe`, `:964-968` gst-discoverer, `:985-989` mpv (upstream).
  - `main.lua:1831` `_documentIsStrippedReadalong` (upstream; `:1803` right above it uses `util.shell_escape` correctly).
  - `epubmediaoverlay.lua:100-110` `_validateZipMember` accepts `$`, backticks and `$(…)` (its comment claims "covers … $() separators", but `%c` matches only control characters).
- **Trigger:**
  - A book or audio file whose name contains `$` followed by a digit or name, or a backtick. Storyteller Home keeps both: `Model.filename` (`patches/storyteller-home/StorytellerHomeModel.lua:167-168`) removes only `<>:"/\|?*` and control characters, and `StorytellerHome.lua:757-758` names the download after the title. Files copied over USB can have any name too. Example: "Ten $100 Tricks.m4b".
  - A media-overlay EPUB whose SMIL `audio src` names a member such as `Audio/$(cmd).mp3`. Extraction is single-quoted and safe (`epubmediaoverlay.lua:620-627`), but the cache path then reaches the Pulse command in double quotes. This needs a crafted EPUB; Storyteller's own member names are plain.
- **Evidence:**
  ```lua
  local path = self.current_path:gsub('"', '\\"')                                   -- mediaengine.lua:1888
  '("%s" -loglevel error%s -i "%s"%s -ar 44100 -ac 2 -f s16le -%s || echo decoder > %s) | (%s || echo headphones > %s)'  -- :2021
  '"%s" -v error -show_entries format=duration -of csv=p=0 "%s" 2>/dev/null'         -- :948
  io.popen('unzip -l "' .. doc_path:gsub('"', '\\"') .. '" 2>/dev/null | grep -i "storyteller-readaloud.css"')  -- main.lua:1831
  if path:find("%c") then return false end   -- epubmediaoverlay.lua:104, the only character check
  ```
  Inside double quotes, `sh` still expands `$name`, `$1`, `$(…)` and backticks. KOReader runs as root on Kobo.
- **Correction to the reviewers:** a failed ffprobe probe does not by itself lose the duration. `probeDuration` falls back to the bundled ffmpeg banner, and that command is single-quoted (`mediaengine.lua:1038-1041`). The user-visible failure is the playback command and the stripped read-along hint.
- **Reproduction:** `tests/bug-hunt/audiobook-shell-quoting.lua <fork> <empty tmp dir>` (now `forks/audiobook.koplugin/tests/kobo-file-names.lua` (the fixed places) and `tests/reproductions/read-along-shell-names.lua`). Result: **fails, 7 of 8 checks** (exit 1). It builds the real Pulse command with `_playFfmpegPipe(gen, sink)` (the spawn is replaced to capture the command), runs it with `sh` and a fake ffmpeg that records its `-i` argument:
  - `Ten $100 Tricks.m4b` → ffmpeg received `…/Ten 00 Tricks.m4b`;
  - ``A `touch INJECTED` B.m4b`` → ffmpeg received `…/A  B.m4b`, and the file `INJECTED` was created;
  - ffprobe probe received `Ten 00 Tricks.m4b`;
  - `_documentIsStrippedReadalong` returns true for a plain name (control) and false for `$100 Story.epub`;
  - `_validateZipMember("Audio/$(touch OVERLAY_INJECTED).mp3")` is true, the member extracts, and playing the extracted path created `OVERLAY_INJECTED`.
- **Device steps (not run):** copy any short m4b to the Kobo as `Ten $100 Tricks.m4b`, open it with the audiobook player and press Play with headphones connected. Expected today: "Kobo audio playback failed: decoder".
- **Suggested fix:** quote every path in a shell command with single quotes and `'\''` (`EpubMediaOverlay:_quoteShell` or `util.shell_escape`): `path`, `wav_path`, `audio_dir` and `ffmpeg` in `_playFfmpegPipe`, the probe functions, `_playGstPlay`, and `main.lua:1831`. Optionally also reject `$` and backticks in `_validateZipMember`. **Risk:** low. It touches the audio launch command on a protected path (the Kobo Pulse pipeline), so rerun `tests/run-host.sh --fork` and the audio device checks after the change. Keep the `2>%s` and `> %s` redirects to `/tmp` files unchanged (fixed names).

### 🟠 W2 · CONFIRMED · wrong behavior · 🎧 Audiobook player · Sleep timer “put device to sleep” skips KOReader's suspend path


- **Source:** B-1.
- **Where:** `main.lua:3661-3665` (upstream lines), inside `_scheduleSleepTimerCheck`. The toggle is at `main.lua:1357-1365`, in the plugin menu that Fern exposes as Settings › Audio (`patches/kobo-menu-plan.lua:85`, `menu_items.audiobook`).
- **Trigger:** turn on "Put device to sleep when timer ends", set a sleep timer, let it run out on the Kobo.
- **Evidence:**
  ```lua
  if self:getSetting("sleep_timer_suspend_device", false) then
      pcall(function()
          Device:suspend()
      end)
  end
  ```
  On Kobo, `Device:suspend()` is only the kernel step: write `/sys/power/state-extended`, then `_doSuspend` writes `mem` 2 s later (stock `frontend/device/kobo/device.lua:1361-1409, 1412-1471`). The normal path is `UIManager:suspend()` (stock `uimanager.lua:1601-1608`) → the `Suspend` handler → `Device:onPowerEvent("Suspend")` (stock `generic/device.lua:457-491`). That path broadcasts `Suspend` to widgets (this plugin's `onSuspend`, which releases the paused Pulse stream and cancels Bluetooth work, and Fern's other suspend handlers), shows the screensaver, calls `powerd:beforeSuspend()` (frontlight off) and only then schedules `Device:suspend`. Calling it directly skips all of that. KOReader also never enters `screen_saver_mode`. Reading stock `onPowerEvent`, the power press after wake is then handled as a new "Power" request: it shows the screensaver and schedules another suspend. That last point is from reading the code, not from the device. No Fern patch wraps `Device:suspend` (grep of `patches/`).
- **Reproduction:** `tests/bug-hunt/audiobook-sleep-timer-suspend.lua <fork>` (now `forks/audiobook.koplugin/tests/kobo-sleep-bluetooth.lua`). Result: **fails** (exit 1): "suspend path taken: Device:suspend (kernel step only, no Suspend event)"; the plugin's `onSuspend` did not run. It runs the real `_scheduleSleepTimerCheck` on a virtual clock.
- **Device steps (not run):** turn the setting on, set a 15-minute timer during narration, wait. Today, expect no sleep screen, and the frontlight is not turned off by KOReader; then press Power once and note whether the device shows the sleep screen instead of waking.
- **Suggested fix:** replace `Device:suspend()` with `UIManager:suspend()`. **Risk:** low. It is the stock entry point and runs the same handlers as the power button. It is on the protected sleep path, so test sleep and wake on the device separately from audio.

### 🟠 W3 · CONFIRMED · wrong behavior · 🎧 Audiobook player · “Check for updates” installs the upstream plugin over Fern's fork


- **Source:** B-2.
- **Where:** `main.lua:1492-1511` (menu entry, upstream; in the same plugin menu Fern exposes under Settings › Audio), `updater.lua:56-57` (`REPO = "stradichenko/audiobook.koplugin"`), `updater.lua:346-360` (version compare and ConfirmBox), `:572-574` (`cp -rf` over `plugin_dir`), `:625` (backup removed on success), `_meta.lua:17` (`version = "0.6.20"`).
- **Trigger:** with Wi-Fi on, tap Check for updates once upstream has published any release newer than 0.6.20, then tap Update. Whether such a release exists today was not checked (no network calls were made).
- **Evidence:**
  ```lua
  local current = installedVersion()                       -- "0.6.20" from Fern's _meta.lua
  if compareVersions(release.version, current) <= 0 then ... return end
  UIManager:show(ConfirmBox:new{ text = T(_("Update available: v%1 (installed: v%2)..."), ...
      ok_callback = function() Updater._performUpdate(plugin, release) end,
  ```
  `_performUpdate` copies the upstream archive over the plugin folder. That overwrites `main.lua`, `mediaengine.lua`, `btui.lua` and the hash-pinned shipped `btmanager.lua`, then deletes the backup. The Libra Colour would then run upstream code without Fern's PulseAudio route and Choose headphones dialog, and Fern's install and rollback records would no longer describe the device. Fern's release build ships `updater.lua` unchanged (`release/build-release.py` copies the fork).
- **Reproduction:** `tests/bug-hunt/audiobook-updater-upstream.lua <fork>` (now `forks/audiobook.koplugin/tests/kobo-updater-fern.lua`). Result: **fails** (exit 1). With the fetch replaced by a fake upstream release 0.6.21, the real `Updater.checkForUpdate` shows "Update available: v0.6.21 (installed: v0.6.20). Download and install?", and its OK callback calls `_performUpdate`.
- **Suggested fix:** in the fork, hide the menu entry (and its help text) on Fern builds, or make the updater refuse when a Fern marker is present (for example a `fern = true` field in `_meta.lua`), or point it at Fern's own releases. **Risk:** low for hiding or refusing. Pointing it at Fern's releases is a design change and needs the maintainer.

### 🟠 W4 · CONFIRMED · wrong behavior · 🎧 Audiobook player · A reflow during narration stops page-follow until Return to narration is tapped


**Why CONFIRMED and not design.** I checked whether showing Return after a reflow is a recorded choice. It is not:
- `docs/sentence-pagination.md:3` sets the goal: "Preserve playback and position after reflow, including font, margins, player geometry and rotation changes."
- The Return acceptance rules (`docs/menu-redesign/README.md` "Return to narration acceptance", the same list as `KOBO-PLAN.md` in) say the control shows when "the visible page differs from the narrated one" and hides "after a tap, a manual page turn, or narration catching up". They assume the reader moved the view. None of them covers a layout change or says that page-follow should stop after one.
- The Return commits in the fork's history () and in the working repo () record nothing about reflow. handles rotation only for the return-tap guard.
- The plugin has no `DocumentRerendered` handler and never compares `rendering_hash` on the page-turn path (grep over `main.lua`, `mediasync.lua` and `highlightmanager.lua`).

So the behavior departs from the documented goal; it is not a design choice.

**Files and lines.** `main.lua:4730-4739` (`onPageUpdate` → `_handlePageTurnFollow`), `main.lua:4796-4815`, `mediasync.lua:2342-2369` (`refreshCueForView`, Fern:), `mediasync.lua:2207-2216` (the tick while browsing away), `mediasync.lua:1507-1510` (resume). Stock: `readerrolling.lua:1028-1058` (`updatePos`), `:1088-1096` (`onRedrawCurrentView`), `readerview.lua:892-917` (`rotate` → `SetDimensions`).

**Trigger.** Narration is playing or paused with page-follow on. The reader changes the font size, line spacing or margins, or rotates the device between portrait and landscape, and after the re-render the narrated cue is no longer on the page that holds the old page-top xpointer. A larger layout pushes the lower part of the old page onto the next page.

**Evidence.**
- Stock `updatePos` sends a `PageUpdate` that no turn caused:
  ```lua
  -- readerrolling.lua:1056-1058
  self:_gotoXPointer(self.xpointer)
  self.ui:handleEvent(Event:new("DocumentRerendered"))
  ```
  `_gotoXPointer` → `_gotoPage` → `self.ui:handleEvent(Event:new("PageUpdate", ...))` (`:1180-1196`). `rendering_hash` is updated before this (`:1037`).
- The plugin counts it as a manual turn, because only its own turns raise the counter:
  ```lua
  -- main.lua:4807-4810
  if (self._media_sync_page_follow_count or 0) > 0 then return end
  ...
  local ok, err = pcall(self.media_sync.refreshCueForView, self.media_sync)
  ```
- `refreshCueForView` repaints with `fragment_only`. With focus dim at its default (60, `focusdim.lua:24`), `_boxesMatchCurrentView` fails on the new `rendering_hash` and screen size (`highlightmanager.lua:121-123`). With dim off it fails on the changed page number or position. The cue is off the page, so:
  ```lua
  -- mediasync.lua:2361-2367
  self.plugin._readaloud_browsing_away = not visible
  ...
  self:clearSentenceHighlight()
  self.plugin:_showReturnToReadAloudButton()
  ```
- After that the tick only calls `refreshCueForView` (`mediasync.lua:2213-2216`) and never reaches the jump at `:2238`. When the next cue is not on the current page, follow does not come back. The `_paused_seek_away` reset (`:2154-2166`) does not apply, because `refreshCueForView` clears that flag (`:2344`).
- The reviewer's claim about rotation order holds. `ReaderView:onSetRotationMode` → `rotate` → `SetDimensions` (`readerview.lua:907-910`) runs before the plugin's `onSetRotationMode` (`main.lua:5578-5609`), so narration is still PLAYING when the `PageUpdate` arrives. The plugin then pauses and resumes 0.5 s later, and `resume()` calls `refreshCueForView` again (`mediasync.lua:1508-1509`), which keeps the Return state.

**Reproduction.** `tests/bug-hunt/pass4-reflow-follow.lua` (now `forks/audiobook.koplugin/tests/kobo-reflow-follow.lua`). It runs the real `Audiobook._handlePageTurnFollow` from `main.lua` with the real MediaSync and MediaEngine. The view stays on page 1 while cue `a3` and every later cue move one page on, as a larger layout does.
- "Playing: font size grows…": FAIL, "Return to narration is up (browsing away); view on page 1, narration on page 3; highlight nil, narration at a5".
- "Rotation while playing (plugin pauses, resumes after 0.5 s)…": FAIL, the same result.
- "Paused: change the font, then Play…": FAIL, "view on page 1, narration on page 2; highlight nil, narration at a4".
- Control (the same steps without the reflow): 3 of 3 pass.
- Device steps (not run): start narration, let the highlight reach the lower third of a page, open the bottom menu and raise the font size two steps (or rotate to landscape). Expected: the page keeps following. Today: Return to narration appears, the highlight goes and the page stays put while the narration moves on.

**Ownership.** `refreshCueForView` and the paused-mark handling are Fern's. The rule that every `PageUpdate` means a manual turn comes from upstream.

**Suggested fix.** In `_handlePageTurnFollow`, tell a re-render apart from a turn. When `ui.rolling.rendering_hash` or the screen size differs from the values stored at the last paint (HighlightManager already keeps them as `_focus_layout`, `_focus_width` and `_focus_height`, but only when dim is on, so store them always) and the reader was not already browsing away:
- while playing, keep `_readaloud_browsing_away = false` and set `_current_sentence_idx = 0` so the next tick jumps;
- while paused, set `_paused_seek_away` so Play turns to the mark.

Risk: low to medium. A reader who had already browsed away must stay away. A partial-rerender build (`isRerenderingDelayed`) returns before the `PageUpdate`, so it is not affected. Moving `ui.rolling.xpointer` to the cue before the reflow, the alternative, needs a hook before the reflow, and ShowConfigMenu never reaches the plugin (`main.lua:4905-4907`). That makes it less reliable. Turn the reproduction test into a fork test.

---

### 🟠 W5 · CONFIRMED · wrong behavior · 🎧 Audiobook player · A cross-part jump or skip while playing first plays the new part from 0:00, then seeks


**Files and lines.** `mediasync.lua:3745-3776` (`_seekToOverlayFileTime`, the playing branch is upstream code), `main.lua:3011-3020` (`_playAudioFile` SMIL branch), `mediasync.lua:833-840` (`start`), `mediaengine.lua` `load` (`self._seek_offset = 0`), `mediasync.lua:2238-2258` (jump), `mediaengine.lua:246-251` (`prepareKindleTrackAdvance` calls back at once when not on a Kindle). Fern paths that reach it: `seekToOverlayChapter` (`:3693-3698`), `seekToOverlayProgress` (`:3701-3743`), and Skip back/forward through `_skipOverlayBy`.

**Trigger.** Narration is playing. The reader picks a chapter in another audio part from the chapter list, or skips or drags the scrubber across a part boundary. The paused branch, which is Fern's, is correct.

**Evidence.**
```lua
-- mediasync.lua:3768-3774
self:_bridgeKindleA2dpForTrackChange(function()
    if self.plugin and self.plugin._playAudioFile then
        self.plugin:_playAudioFile(audio_path, self.playlist_files)   -- no position
    end
    after_audio_ready()                                                -- scheduleIn(0.2, seekToTime)
end)
```
`_playAudioFile` passes `paused_at` (nil) as `start_position`. In `start()`, `resume_pos = self.media_engine._seek_offset or 0`, and `load()` has just reset that to 0. The part plays from 0. The first tick maps clock 0 to cue 1, which is not on screen, and nothing suppresses follow, so `_gotoSmilFragment` turns to cue 1's page. At 0.2 s `seekToTime` starts the seek-by-restart, and the page jumps again, to the target.

**Reproduction.** `tests/bug-hunt/pass4-cross-part-seek.lua` (now `forks/audiobook.koplugin/tests/kobo-restart-gap-seek.lua`), with the real MediaEngine and MediaSync and the Pulse clock. The session plays part two at about 5 s.
- "Chapter list: pick a chapter in another part while playing" (target `b1`, page 4): FAIL. "page jumped to a1 (page 1) before b1 (page 4)", "part one played from 0.00 s (target 31.40 s)", "2 audio streams started for part one, expected 1".
- "Skip back 30 s across the part boundary while playing" (target `b3`, page 4): FAIL with the same three symptoms.
- In both cases the view ends on the right page, so only the detour is wrong.
- The existing `tests/kobo-paused-skip.lua:150-154` pins the current playing-branch sequence (`seeks[#seeks] == 290`) with the highlight path stubbed out, and it would need updating with a fix.

**Device visibility.** The detour page turn is a full e-ink page change, a part's length away (up to 3 pages back in the test book, more in a real one), then a second turn about 0.3–0.8 s later. Whether the first 0.2 s of the part is audible depends on Pulse start latency. The extra worker start, kill and restart is certain. Not tried on the device.

**Suggested fix.** Hand the target time to the new part the way the paused branch does: `_playAudioFile(audio_path, playlist, nil, { start_at = local_time })`, and in the SMIL branch pass it as `start_position` to `media_sync:start`. Don't use the third argument: it routes to `_doPlayAudioFile`, not the SMIL branch. Keep the 0.2 s settle seek only behind `_isKindle()`.

Risk: low to medium. It touches the Kindle A2DP path and the protected pause and resume audio clock path, and `kobo-paused-skip.lua` case 2 needs its playing half updated, so run the speed tests (`--fork`).

---

### 🟠 W6 · CONFIRMED · wrong behavior · 📄 Page layout renderer · A moved first sentence strands the heading above it at the page bottom

![Stock keeps the heading with its paragraph; the fork leaves the heading alone at the page bottom](renders/page-w6-stranded-heading.png)


- **Sources:** B-a1 (reviewer a), B1 (reviewer b).
- **Where:** `src/lvrend.cpp:7446-7450` (seam flags set on the cue's first line, also when `first == 0`); `src/lvpagesplitter.cpp:1293` (`RN_INLINE_SENTENCE_START` overrides the AVOID check); `src/lvpagesplitter.cpp:193-195` (trial start uses the same exception).
- **Trigger:** a heading (stock `html5.css` gives `h1`–`h6` `page-break-after: avoid`) or any block with `page-break-after: avoid`. It is followed by an eligible narrated paragraph whose **first** cue spans several lines, fits on one page, and would cross the page bottom.
- **Evidence:**
  ```cpp
  // lvrend.cpp:7446
  if (RENDER_RECT_HAS_FLAG(box, SENTENCE_STARTS_PAGE)) {
      flags[first] &= ~RN_SPLIT_BEFORE_AVOID;
      flags[first] |= RN_SPLIT_BEFORE_ALWAYS | RN_INLINE_SENTENCE_START;
      if (first > 0) flags[first - 1] &= ~RN_SPLIT_AFTER_AVOID;
  ```
  ```cpp
  // lvpagesplitter.cpp:1293
  if ( (cur_after==RN_SPLIT_AVOID || nxt_before==RN_SPLIT_AVOID) && !(nxt_line->flags & RN_INLINE_SENTENCE_START) ) {
      continue; // Should stick together
  ```
  With `first == 0`, the line before is the heading/margin line carrying `AFTER_AVOID`. The INLINE flag skips that AVOID, and `BEFORE_ALWAYS` forces the break between heading and paragraph. Both reviewers traced this correctly.
- **Reproduction:** `tests/bug-hunt/pagination-heading-keep-with-next.sh` → **FAIL (exit 1)**. Across 31 heading positions the fork strands the heading in 6 and stock in 0. Example (filler=106): fork page 0 ends `"... f104 f105  Chapter Two"`, and the paragraph starts on page 1. Stock keeps the heading with the paragraph's first lines.
- **Fix:** when `first == 0`, don't force a break. Leave line 0's flags alone and glue lines `1..last` with `RN_SPLIT_BEFORE_AVOID`, as the "fitted sentence" loop at `:7478-7482` already does, so the splitter moves the whole keep chain (heading included) to the next page. Also don't persist `SENTENCE_STARTS_PAGE` for such a cue. `renderFinalBlock` adds no newline for the first child anyway, and leaving the flag unset keeps the loop's "one new flag per `true`" termination rule.
  **Risk:** low to medium. When heading plus cue exceed a page, the splitter falls back to its normal over-tall-group split, which can still split the cue, as stock does. Add an `<h2>` + long opening cue case to `tests/sentence-pagination/synthetic.py`.

### 🟠 W7 · CONFIRMED · wrong behavior · 📄 Page layout renderer · The in-page footnote guard is global, permanent and too late


- **Sources:** B-a2 (the "too late" half), B2 (latch, too late, full vs partial render). Merged: both describe the same guard.
- **Where:** `src/lvpagesplitter.cpp:130,142` (`has_sentence_footnotes = true`, never reset); `include/lvpagesplitter.h:586` `allowsSentencePreview()`; preview at `src/lvrend.cpp:7455-7462`. Full render uses one `LVRendPageContext` for the whole book (upstream `lvtinydom.cpp:5663`); partial re-render uses one per DocFragment (`lvtinydom.cpp:5441`).
- **Reachability:** higher than both reviewers said. KOReader turns **In-page EPUB footnotes** on by default for new installs (`frontend/ui/data/css_tweaks.lua:27`, `DEFAULT_GLOBAL_STYLE_TWEAKS["footnote-inpage_epub"] = true`). It applies `-cr-hint: footnote-inpage` to any `*[type~="footnote"|"endnote"|"rearnote"|"note"]` or `doc-*note` role. Any EPUB3 book with publisher notes therefore hits this path.
- **Evidence:**
  ```cpp
  bool allowsSentencePreview() const { return page_list && !curr_note && !has_sentence_footnotes && current_flow == 0; }
  ```
  The flag is set in `enterFootNote` and never cleared. Before the first body, paragraphs that link to notes are planned while their `LVFootNote`s are still empty, so the preview reserves no footnote room. `Finalize()` then reserves it.
- **Reproduction:** `tests/bug-hunt/pagination-footnote-guard.sh` → **FAIL (exit 1)** on both checks.
  - Check 1 (latch): a narrated paragraph with no links, placed anywhere from 20 to 300 filler words after an early note. Split cues: **0** with no earlier note body, **34** with one note body at the start of the document. One note anywhere earlier turns the feature off for the rest of the book in a full render.
  - Check 2 (too late): a cue links to a note whose body is later in the document. At filler=70 the fork produces `page 1 y=432 h=0 text=""`. The draw trace shows that page holds only the footnote's tail (`n11 … n29`), with no body text. Stock has no such page for the same input.
  - Full vs partial render giving different pages for the same book is shown by code only (a fresh context per DocFragment in `partialRender`); not reproduced.
- **Fix:** drop the global latch. Skip planning only for a final block that itself adds footnote links (or holds note references) while in-page footnotes are possible. For example, check whether the context's links count grew while this block's lines were added, or scan the block's words for `LTEXT_WORD_IS_LINK_START` targets. Keep skipping inside a footnote body (`curr_note`). Optionally scope the guard to the preview window (`sentence_trial_start`) instead of the whole document.
  **Risk:** medium. The preview's `PageSplitState2` sees footnote lines of earlier pages, so planning still has to stay off wherever notes would land in the previewed window. Add an in-page footnote fixture to the text-integrity suite.

### 🟠 W8 · CONFIRMED · wrong behavior · 📄 Page layout renderer · `::first-line` paragraphs: seam after line 0 and opening words drawn twice

![The fork draws a first-line paragraph's opening words on both pages](renders/page-w8-first-line-twice.png)


- **Sources:** B4 (reviewer b). Reviewer a's unverified `::first-line` lead (not counted there) asked whether lvtextfm "repeats or drops text". It repeats.
- **Where:** owner mapping `src/lvrend.cpp:7414-7421` (clone sources under `pseudoElem[FirstLine]` climb to the pseudo element, so line-0 words get owner `-1`). Seam applied at `src/lvrend.cpp:3401-3408` to the original span, whose head was already laid out by the clone line.
- **Trigger:** an eligible paragraph with a `::first-line` rule (publisher CSS for chapter or scene openers: small caps, bold), whose first cue spans several lines and crosses the page bottom after line 0.
- **Evidence:**
  ```cpp
  auto * node = static_cast<ldomNode *>(text->GetSrcInfo(i)->object);
  while (node && node != block && node->getParentNode() != block)
      node = node->getParentNode();
  auto it = std::find(cues.begin(), cues.end(), node);
  ```
  The first cue's extent starts at line 1, so `flags[1]` gets `BEFORE_ALWAYS | INLINE` and the span gets the seam. At `:3401` the original span then receives `LTEXT_FLAG_NEWLINE` and `indent = 0`. lvtextfm lays out the original span's text again from its start on a new line, after the clone line already showed its head.
- **Reproduction:** `tests/bug-hunt/pagination-first-line-duplicate.sh` (trace build) → **FAIL (exit 1)**. At filler=136 the words actually drawn are:
  ```
  draw 0 … Opening x0 x1 x2 x3 x4 x5 x6 x7 x8 x9                 (bold ::first-line, bottom of page 0)
  draw 1 Opening x0 x1 x2 … x9 x10 x11 … x29 end. …            (top of page 1: the opening repeated)
  ```
  The same paragraph without the hint draws each word once (control in the same test). Without `::first-line`, planning moves the whole cue cleanly. `getPageText` hides the duplication (it reads the DOM), so only the draw trace shows it. On screen the reader sees the opening line twice, split across a page turn, and the cue is still split across two pages.
- **Fix:** exclude from planning any final block that has a `::first-line` pseudo element. Check for a `pseudoElem` FirstLine child, or the clone sources in `txform`, before collecting cues. This is a small change in `renderBlockElementEnhanced`'s `allow_sentence_plan`.
  **Risk:** low. Those openers fall back to stock pagination. Mapping clones back to their originals would keep the feature, but it needs lvtextfm work on resuming a span after the clone line: higher risk.

### 🟠 W9 · CONFIRMED · wrong behavior · 📄 Page layout renderer · An inside list marker or `::before` text is stranded at the page bottom

![The fork leaves an inside list bullet alone at the page bottom](renders/page-w9-stranded-list-marker.png)


- **Where:** `src/lvrend.cpp:3401-3408` together with `:7446-7449`.
- **Trigger:** a block's first cue is preceded on line 0 by generated inline content and crosses the page bottom: `li { list-style-position: inside }`, `::before` content on the block (dialogue dashes, numbered paragraphs, "Note:" labels), and likewise an inline image or icon lead-in. Outside list markers are not affected (the whole item moves).
- **Evidence:**
  ```cpp
  if ( isNarratedSentence(enode) && !enode->getDocument()->getDocFlag(DOC_FLAG_SCROLL_VIEW) &&
          !(flags & LTEXT_FLAG_NEWLINE) ) {
      RenderRectAccessor cue_rect(enode);
      if ( RENDER_RECT_HAS_FLAG(cue_rect, SENTENCE_STARTS_PAGE) ) {
          flags |= styleToTextFmtFlags(true, style, 0, direction) & (LTEXT_FLAG_NEWLINE | ...);
  ```
  In a plain paragraph the block's `LTEXT_FLAG_NEWLINE` is still pending at the first cue, so no newline is added: the cue's first line is line 0 and the planner's `RN_SPLIT_BEFORE_ALWAYS` moves the whole paragraph. When a marker or `::before` source comes first it consumes that newline; the first cue then gets a forced line break after the marker, the planner forces a page break before the cue's new line and clears the keep after line 0 (`:7449`), so line 0 holds only the marker.
- **Reproduction:** `tests/bug-hunt/pass1-pagination-marker-stranded.sh` → **FAIL (exit 1)**, as expected on today's code.
  - Inside marker and `p.n::before { content: "Note: " }`, filler 132–148 words, fork-trace draw of pages 0 and 1.
  - With the hint: 8 of 10 layouts draw the marker as the last thing on page 0 (`… f135 •` or `… f139 Note:`), and page 1 starts `Opening sentence w0 …` with no marker. The fork's page 0 is `h=405` while the filler ends at y=378: one extra line holding only the marker.
  - Control, same documents without the hint: 0 of 10. Stock splits c1 across pages 0–1 (`y=378-486`); a plain `<p>` in the fork moves whole (`c1 y=378`, page 0 `h=378`).
- **Suggested fix:** treat the first cue as the paragraph start when everything before it on line 0 is generated content (list marker text, `pseudoElem`) or a non-text object: do not add the seam newline, and let the planner set `RN_SPLIT_BEFORE_ALWAYS` on line 0 so the item moves whole. Risk: low to medium; the "only generated content before it" test must recognize the inside-marker source (its object is the block itself, so `owners` is -1) and `::before` pseudo elements, and must still seam after real prose, which is the documented intent.

### 🟠 W10 · CONFIRMED · wrong behavior · 🌿 Fern interface and app · Storyteller Home saves an empty sync settings table, hiding the plugin's defaults (opt-in auto-sync mode)


- **Sources:** a-1.
- **File:line:** `patches/storyteller-home/StorytellerHome.lua:138` (Fern).
- **Evidence:**
  ```lua
  -- StorytellerHome.lua:137-138
  local function accountState()
      local settings = G_reader_settings:readSetting("storyteller_sync", {})
  ```
  Stock `frontend/luasettings.lua:89-99`: `if not self:has(key) then self.data[key] = default end`. A non-false default is stored in the settings data, and the next flush writes it to disk.
  The pinned plugin's `main.lua:51-61` (`is_doc_only = true`, so it loads only in the reader):
  ```lua
  StorytellerSync.default_settings = { server_url = nil, auth_token = nil, auto_sync = false,
      pages_before_update = 5, sync_forward = SYNC_STRATEGY.PROMPT, sync_backward = SYNC_STRATEGY.DISABLE }
  function StorytellerSync:init()
      self.settings = G_reader_settings:readSetting("storyteller_sync", self.default_settings)
  ```
- **Trigger:** `storyteller_sync` is absent. That is the case on a fresh install, or before any book opens with the plugin. Fern starts at Home: `2-clean-library-grid.lua:292` calls `Home.new`, which calls `accountState()`, and that stores `{}`. On the first book open the plugin gets that `{}` back, and its defaults never apply. Signing in writes `server_url` and `auth_token` into the same table, so it stays that way.
- **Effect:** only in the opt-in legacy mode ("Sync on open and close" off, "Automatically sync" on; the second toggle is enabled only when the first is off, `main.lua:128`):
  - `sync_forward` is nil. `StorytellerSyncEngine.lua:552-578` then matches neither DISABLE, SILENT nor PROMPT, so a newer server position is silently ignored. The default is to prompt.
  - `pages_before_update` is nil. `StorytellerSyncEngine.lua:120-121` then never fires the periodic push. The menu shows "Sync every # pages (disabled)", where the default is 5.
  - No menu item sets `sync_forward` or `sync_backward`, so the user can't repair it from the UI.

  The default mode (sync on open and close) is unaffected. `docs/agent-install.md:139-148` seeds exactly these defaults when it creates the table, which confirms they are meant to be present. When the table already exists, that same procedure keeps it as it is, so an install where Home already saved `{}` stays broken.
- **Tried to disprove:** I looked for another writer that runs earlier (installer, launcher, settings files); none creates the key. The only other readers are the plugin's own `main.lua` hunks, which pass `self.default_settings`. The catalog test of the time (now `tests/home/catalog-items.lua`) faked `readSetting` without storing and pre-seeded the key, so it couldn't see this.
- **Reproduction:** `tests/bug-hunt/fern-ui-storyteller-sync-defaults.lua` (now `tests/sync/home-account.lua`). It uses the real stock `LuaSettings` and the real `StorytellerHome.lua`, then reads the key the way the plugin does. **FAIL** today (`got {}`, `sync_forward` nil, `pages_before_update` nil). With line 138 changed to `readSetting("storyteller_sync")` in a scratch copy, it passes.
- **Suggested fix:** `local settings = G_reader_settings:readSetting("storyteller_sync")`; the existing `type(settings) ~= "table"` check already handles nil. Existing installs also need a one-time repair: fill in only the missing default keys (`auto_sync`, `pages_before_update`, `sync_forward`, `sync_backward`) and keep `server_url` and `auth_token`.
- **Fix risk:** low. Home only reads the table. The repair must never replace the table or drop the sign-in fields.

### 🟠 W11 · CONFIRMED · wrong behavior · 🌿 Fern interface and app · A sleep-time write killed after the server stored it makes the Kobo's own write look foreign


**A sleep-time Storyteller write killed after the server stored it leaves the session stale. The close write is skipped, later sleep writes in the session are skipped too, and the next open asks the user to choose against this Kobo's own position.**

- **Lines (all Fern's):**
  - `StorytellerBookSync.lua:308-318` `suspendWork`, `:322-333` `applySuspendResult`, `:339-350` `writeBeforeWifiOff` (`storyteller-suspend-sync.patch:47-89`)
  - `StorytellerBookSync.lua:67-71` `unchanged`, `:364-383` `close` (`storyteller-book-sync.patch:71`, `:218`)
  - `StorytellerSuspendSync.lua:116-128` `onResume`, `:215-232` `write` (`storyteller-suspend-sync.patch:297`, `:396`)
  - `StorytellerBookmarkJob.lua:19-29` `stop`, `:63-82` `Job.start`, `:88-112` `Job.run` (keep-kobo-responsive-v2 and suspend-sync patches)
- **Trigger:** "Sync on open and close" is on (the default: `sync_on_book_boundaries ~= false`). The user reads, then locks the Kobo. The child process that writes the position is killed after the server stored the write but before the parent read the result. The test reproduces two ways this happens:
  - The user wakes the Kobo during the "writing" phase, so `onResume` calls `cancel_write`.
  - Wi-Fi is on at lock, so `writeBeforeWifiOff` runs its three requests inside the 3-second `WIFI_OFF_TIMEOUT`, and the deadline kills the child.

  The `Job.start` deadline (`math.max(1, seconds(job.deadline))`) is a third way. The user then reads on and closes the book, or reopens it later.
- **The window is wider than the review says.** The control run showed that a wake up to 0.25 s *after* the child has finished also discards the result. `stop()` sees the child is done, deletes the result file, and never reads it (`StorytellerBookmarkJob.lua:23-28`). So the result is lost if the wake lands any time from the server storing the write until the parent's next 0.25-s poll. That covers the readback request and up to one poll interval after it.
- **Evidence:**
  ```lua
  -- suspendWork (child): the server stores the position with the child's own read time
  local ok, write_code = self:writeLocal(uuid, position, latest)      -- timestamp = latest.checked_at
  local saved = ok and self:readRemote(uuid) or nil
  -- BookmarkJob stop (wake via cancel_write, or the Job.start deadline)
  if not FFIUtil.isSubProcessDone(job.pid) then ffi.C.kill(job.pid, 9); reap(job)
  else os.remove(job.output) end                                       -- the result is dropped either way
  -- applySuspendResult: result is nil, so session.remote and session.position stay at their open-time values
  if type(result) ~= "table" or not result.ok or self.session ~= session then return false end
  -- close()
  local remote = self:readRemote(uuid)
  if not unchanged(session.remote, remote) then return end             -- timestamps differ: treated as a foreign change
  ```
  Later sleeps in the same session hit the same mismatch in `suspendWork` (`if not unchanged(accepted, latest) then return { changed = true } end`). So every later sleep write is skipped too, not just the close write. This is from reading the code; the test doesn't exercise it.
- **Not a duplicate:** F5 is a throw in `BookmarkJob.stop` when debug logging is on. This finding needs no debug logging and no error: the job is killed cleanly, and the cause is the session bookkeeping.
- **Reproduction:** `tests/bug-hunt/pass1-sleep-write-killed.lua <repo> <stock> <tmp>` (now `tests/sync/sleep.lua`) builds the real modules. The fake server keeps its bookmark in a file, so the child's write is visible to the parent, and the child's readback after the write is slow. **Result: FAIL, exit 1**, on both paths:
  ```
  FAIL: A (Wi-Fi off bound): close saves page 30 (server had page 20 after the killed write; after close: page 20)
  FAIL: A (Wi-Fi off bound): reopening shows no prompt (shown: Choose a reading position / Kobo: 30.0%   Storyteller: 20.0%)
  FAIL: B (wake during write): close saves page 30 (server had page 20 after the killed write; after close: page 20)
  FAIL: B (wake during write): reopening shows no prompt (shown: Choose a reading position / Kobo: 30.0%   Storyteller: 20.0%)
  ```
  Controls: with a fast readback on path A, and with the wake after the result is collected on path B, all four checks pass.
- **Severity:** kept at wrong behavior. No position is lost on the Kobo, and the user can recover with "Keep Kobo". But it happens in the default mode, the only condition is timing, and it shows a false conflict and silently stops sync for the rest of the session.
- **Suggested fix:** keep `suspend_attempt` (already set in `begin` and `writeBeforeWifiOff`) as "this Kobo's own pending write". In `suspendWork`, `close()` and `compare()`, if `unchanged(session.remote, remote)` is false but `Locator.locatorsEqual(remote.locator, self.suspend_attempt)`, adopt `remote` as `session.remote` (and the attempt as `session.position`), then continue. A smaller extra step: in `stop()`, when the child has already exited, read its result file before deleting it.
  - **Risk:** low. The check compares locators only. If another device happened to store the identical locator, adopting it is harmless because the positions are the same. Keep it limited to the current session's `suspend_attempt`.

### 🟠 W12 · CONFIRMED · wrong behavior · 🌿 Fern interface and app · Keep Kobo is silently dropped when the page moves during the check


- **Where:** `StorytellerBookSync.lua:229` (built), from `patches/storyteller-keep-kobo-responsive-v2.patch:130`. Effects at `:276-277` (`suspendCandidate`) and `:371` (`close`).
- **Trigger:**
  1. A linked book opens online and the server bookmark is on another page, so "Choose a reading position" is shown.
  2. The user taps **Keep Kobo**. The dialog closes and the read runs in a forked worker, which takes 12 s at most and usually a second or two. The reader stays usable; that is the point of v2.
  3. Before the result is polled back, the position changes. Either the user turns a page or read-along narration turns it.
- **Evidence:**
  ```lua
  end, function(result)
      local latest = result.latest
      if not latest or not NetworkMgr:isConnected() then
          checkFailed(result.code)
          return
      end
      if not Locator.locatorsEqual(self:localPosition(), position) then return end   -- :229
  ```
  - The return is silent and sets no baseline. `presentComparison` creates `self.session` without `remote` (`:113-118`), and only a match, Use Storyteller or a confirmed write sets it.
  - With `session.remote == nil`, `close()` returns at `:371` (`not session.remote`) and `suspendCandidate()` returns at `:277`. So no close-time or sleep-time write happens for the rest of the session.
  - The next online open asks again.
  - `docs/library-sync.md:21,29` say the close check uploads changed progress whenever the server bookmark still matches the accepted one, and that Keep Kobo "asks again if the remote bookmark changed". Here the bookmark did not change and the user chose the Kobo side, yet nothing is ever uploaded.
  - **Related trigger, same cause and fix (code read only).** The guard at `:167-168` behaves the same way. If narration turns the page while the dialog is still open (the dialog doesn't stop playback), tapping Keep Kobo closes the dialog and does nothing else, with no notice and no baseline.
- **Not a duplicate:**
  - C-N2 is a failed readback after a stored write. Its fix is in the write-result branch.
  - C-N3 is Use Storyteller.
  - L-N1 is a sleep-time write that gets killed.
  - This finding has a different trigger (the position moves before any write) and a different fix (`:229` and `:168`).
- **Reproduction:** `tests/bug-hunt/pass4-keep-kobo-page-moved.lua` (now `tests/sync/choice.lua`), exit 1. The book opens at page 10 and the server holds page 20. The user taps Keep Kobo, which runs a 0.3 s forked check, and the page turns to 11 during the check. The user reads to page 40 and closes.
  ```
  after Keep Kobo + page turn: 0 new message(s); server page 20; session.remote=nil
  FAIL: close saves page 40 (server page after close: 20)
  FAIL: reopening shows no prompt (shown: Choose a reading position / Kobo: 40.0%   Storyteller: 20.0%)
  ```
  The control (the same script without the page turn) passes both checks: the server ends at page 40 and reopening shows no prompt.
- **Suggested fix:** when the position moved but `unchanged(remote, latest)` holds, record the checked bookmark as the session baseline: `session.remote = latest`, keeping `session.position = position`. The existing close-time and sleep-time writes then upload the newer page under the same conditional rule. Apply the same at `:168`: when the position moved, set `session.remote = remote` instead of returning.
  - **Risk:** low. The write rules don't change; only the baseline is recorded. Writing `self:localPosition()` immediately instead is also possible, but it adds a second write path.

## 🟡 Edge case

### 🟡 E1 · CONFIRMED · edge case · 🎧 Audiobook player · The Kobo audio worker outlives a killed KOReader and is never cleaned up


- **Source:** A-2. Severity adjusted from wrong behavior to edge case: it needs KOReader to crash or be killed while narration plays or is paused.
- **Where:** `mediaengine.lua:1615-1633` `_spawnPulseWorker` (Fern's: `setpgid(0,0)`, then `execl("/bin/sh", "sh", "-c", cmd)`); `main.lua:4197-4300` `_killOrphanProcessesFromPreviousSession` (upstream) and `main.lua:124-134` (startup ffmpeg kill, inside `if Device:isKindle()`).
- **Trigger:** KOReader is killed (OOM, crash, SIGKILL) while the Pulse worker runs. Then the user restarts KOReader and presses Play, or goes back to Nickel.
- **Evidence:** the worker runs in its own process group, so nothing signals it when its parent dies. The startup cleanup kills only `audioout`, `gst-launch`, `piper`, `espeak-ng`, PID-file feeders, `audiobook_pipeline.sh`, `piper_server_*.sh` and LIPC watchers. The only `ffmpeg` pattern is Kindle-only. The Pulse branch of `_playFfmpegPipe` returns before the `killall -9 ffmpeg …` at `mediaengine.lua:2036`. Outside the fork, `paplay` appears only in unapplied `patches/audiobook-*.patch` files, and the launcher's exit patch (`koreader-v2026.07.1-monza-entry.patch`) kills neither `paplay` nor `ffmpeg`.
- **Reproduction:** `tests/bug-hunt/audiobook-orphan-pulse-worker.lua <fork> <empty tmp dir>` (now `forks/audiobook.koplugin/tests/kobo-pulse-stop.lua`). Result: **fails, 2 of 2 checks** (exit 1).
  - Part 1 runs the real cleanup on a Kobo stub with `io.popen` and `os.execute` recorded (nothing actually runs). No command mentions `paplay`, `pulse` or `ffmpeg`.
  - Part 2 forks a stand-in "KOReader" that starts a looping worker through the real `_spawnPulseWorker`, then SIGKILLs it. The worker keeps writing 0.3 s later. The test kills the worker group at the end.
- **Device steps (not run, needs SSH):** start narration over headphones, then `kill -9` the KOReader process. Audio keeps playing. Restart KOReader, open the book and press Play: two streams mix.
- **Suggested fix:** at spawn, write the worker's pgid to a `/tmp` PID file and remove it on stop. At startup, check that `/proc/<pid>/cmdline` is `sh -c` with `paplay --server=unix:/run/pulse/native`, then `kill -9 -<pgid>`. Alternatively, add a Kobo branch that runs `pkill -9 -f '/usr/bin/[p]aplay --verbose --latency-msec=100 --server=unix:/run/pulse/native'` plus the matching ffmpeg. **Risk:** low to medium. A pattern that is too broad could kill Nickel's own audio after an exit to Home. Keep the match specific to the plugin's command line.

### 🟡 E2 · CONFIRMED · edge case · 🎧 Audiobook player · A rotation just before sleep restarts narration that sleep had paused


- **Source:** A-3.
- **Where:** `main.lua:5594-5609` `onSetRotationMode` (upstream lines), `main.lua:4955-4991` `onSuspend` (Fern's `releasePausedPulse`), `mediasync.lua:1459-1510` `MediaSync:resume` (no `_bt_suspended` or `_paused_by_suspend` check). The TTS branch at `main.lua:5611-5628` has the same pattern.
- **Trigger:** narration plays with the player bar visible; the screen rotates (gsensor or rotation action); Power is pressed, or the cover closes, within 0.5 s. On Kobo the kernel suspend comes `suspend_wait_timeout` (15 s) after the Suspend event (stock `generic/device.lua:84, 491`), so the scheduled task runs in between.
- **Evidence:**
  ```lua
  if media_playing then self.media_sync:pause() end
  media_bar:onSetDimensions({ w = cur_w, h = cur_h })
  if media_playing then
      UIManager:scheduleIn(0.5, function()
          if self.media_sync and self.media_sync:isPaused() then
              self.media_sync:resume()
  ```
  `onSuspend` finds the session already paused. It releases the Pulse stream, sets `_paused_by_suspend = true` and `_media_was_playing = false`. The scheduled task is never unscheduled, and `resume()` (with `auto = nil`) restarts playback through `engine:resume()` → `play()` whenever the headphone sink is still present. That contradicts onSuspend's own rule that all audio must be gone before hardware sleep. On wake, `_media_was_playing` is false, so state and audio disagree. If the sink is gone, `resume` instead calls `_startReaderAudiobook` (the headphone wait) while the device is going to sleep.
- **Reproduction:** `tests/bug-hunt/audiobook-rotation-suspend-resume.lua <fork>` (now `forks/audiobook.koplugin/tests/kobo-sleep-bluetooth.lua`). Result: **fails** (exit 1): "events: 0.0 pause; 0.5 resume (spawns Pulse worker); releasePausedPulse calls: 1", with `_paused_by_suspend=true, _media_was_playing=false`. The real `onSetRotationMode` and `onSuspend` run on a virtual clock. MediaSync is a stand-in with the real state rules, so the test shows that resume is called, not the Pulse spawn itself.
- **Device steps (not run):** with auto-rotation on and narration playing, turn the device and press Power within half a second. Today, expect audio to resume behind the sleep screen.
- **Suggested fix:** store the scheduled closure in a field and unschedule it in `onSuspend` (and `onCloseDocument`). Also make the callback return when `self._bt_suspended` or `self._paused_by_suspend` is set. **Risk:** low. It is on the protected pause and resume path; device-check rotation during narration afterwards.

### 🟡 E3 · CONFIRMED · edge case · 🎧 Audiobook player · The narration position is saved only when narration stops; a crash loses the session's progress


**The narration position of a read-along session is saved only when the session stops, never on sleep or on a settings flush. After a crash or power loss, the next open restores the session-start sentence.**

- **Lines (upstream code on Fern's path; the same shape is in `v0.6.20`):**
  - Fork `main.lua:3317-3346` `_saveCurrentAlignedProgress`. Its only runtime caller is `mediasync.lua:968-971`, inside `MediaSync:stop()`.
  - The only other writer of the aligned mark is `main.lua:2760` in `do_start`, which saves the start entry.
  - `main.lua:4956-5011` `onSuspend` pauses and releases Pulse but doesn't save the mark. `main.lua:5886-5894` `onFlushSettings` and `onSaveSettings` flush only the SMIL xpointer cache.
  - The restore: `main.lua:5331-5362` `onReaderReady`, then `:5364-5379` `_restoreAlignedOverlaySession`, then `_startSmilPlayback(..., { prepare_only = true })`. At `:2878-2891` that uses `_resumeEntryFromSave`, and `do_start` then calls `navigateToSentenceEntry` (`:2830-2840`).
- **Trigger:** a long read-along session, with or without sleeps in between, that ends without `CloseDocument` or `MediaSync:stop()` running: KOReader crashes or is killed, or the Kobo loses power or the battery dies while asleep.
- **Effects on the next open:**
  - With "keep bar" on (`keep_media_overlay_bar`): the restore arms the stale sentence *and navigates the view to it* on open. So the reader page, which KOReader had saved as current, is moved back to the session start. This is stronger than the review's "Play then jumps".
  - With "keep bar" off: the menu start offers "Continue listening from <session start>?". The user can still pick "Start from current page".
- **Evidence:**
  ```lua
  -- mediasync.lua:968-971: the only runtime save
  if self.overlay_mode and was_playing and not track_transition
      and self.plugin and self.plugin._saveCurrentAlignedProgress then
      pcall(function() self.plugin:_saveCurrentAlignedProgress() end)
  -- main.lua:5888-5890
  function Audiobook:onFlushSettings()
      self:_flushSmilXPointerCache()
  end
  ```
  Searching for every writer (`_saveAlignedPosition(` / `_saveCurrentAlignedProgress`) finds only `main.lua:2760`, `:3345` and `mediasync.lua:970`. The ABS tick at `main.lua:6143` saves only the non-aligned `audio_positions`, and only for Audiobookshelf items.
- **Not a duplicate:** the known list has nothing about the narration mark. V2, V4 and V5 are other suspend problems.
- **Reproduction:** `tests/bug-hunt/pass1-narration-checkpoint.lua <fork>` (now `forks/audiobook.koplugin/tests/kobo-narration-checkpoint.lua`) loads the real fork `main.lua`, the same way the existing `audiobook-*` tests do. A stand-in MediaSync and engine are used, and a flush copies `G_reader_settings` to a "disk" table. The test starts a session (the mark is saved at 12 s), plays on to 3600 s, then runs the real `onSuspend` and `onFlushSettings`, a settings flush, and a "crash". **Result: FAIL, exit 1:**
  ```
  narration at 3600 s (Chapter 7, sentence s900); saved mark after the crash: 12 s (Chapter 1, sentence nil)
  BUG REPRODUCED: sleep and FlushSettings left the session-start mark on disk; the next open restores it
  ```
  Control: adding `_saveCurrentAlignedProgress()` after `onFlushSettings` makes it pass (3600 s, s900). That shows the snapshot function itself works; it's just never called on these paths.
- **Severity:** kept at edge case. It needs the session to end without a clean close. When that happens, with "keep bar" on, the reader is moved back by up to a whole session.
- **Suggested fix:** in `onSuspend`, inside the existing `pcall` and right after `self.media_sync:pause()` (before `releasePausedPulse()`), call `self:_saveCurrentAlignedProgress()`. The engine's paused position is set at that point. Optionally also call it in `onFlushSettings` while `media_sync.overlay_mode` is set and a session is playing or paused.
  - **Risk:** this is on the protected sleep and pause/resume-clock path. The call only reads the engine position and writes settings, with a flush that KOReader does at suspend anyway. Keep it inside `pcall`, so an error can't stop `releasePausedPulse()` from running. Check on the device that the pause/resume audio clock is unchanged.

### 🟡 E4 · CONFIRMED · edge case · 📄 Page layout renderer · A “don't split” block before narrated text is pushed to the next page by its own margin


- **Sources:** B-a3 (reviewer a, "edge case"), B6 (reviewer b, "minor").
- **Where:** `src/lvrend.cpp:9159` (`flow->pushVerticalMargin();` before planning). Compare upstream `addContentLine` at `src/lvrend.cpp:6089-6113`, which first handles `avoid_pb_inside_just_toggled_off` (an empty `RN_SPLIT_BOTH_AUTO` line, then `last_split_after_flag = RN_SPLIT_AUTO`) and only then pushes the margin.
- **Trigger:** narrated prose (multi-line, eligible) right after a block with `page-break-inside: avoid` and a non-zero collapsed margin between them. The block must fit at the foot of a page while block + margin does not. Every narrated paragraph that has cues and more than one line takes the early push, even when no cue moves.
- **Evidence:**
  ```cpp
  // lvrend.cpp:9157-9160
  if (!sentence_cues.empty() && txform->GetLineCount() > 1 && !txform->GetFloatCount()) {
      flow->pushVerticalMargin();
      while (planSentenceLines(enode, txform, sentence_cues, flow, sentence_flags)) {
  ```
  The margin is emitted while `last_split_after_flag` is still the avoid block's `AVOID`, so it becomes `AFTER_AVOID` (glued, not discardable). The empty AUTO line comes after it.
- **Reproduction:** `tests/bug-hunt/pagination-avoid-block-margin.sh` → **FAIL (exit 1)**. Across 96 positions, a 3-line stanza (`.poem { page-break-inside: avoid; margin-bottom: 3em }`) is on a different page in the fork in **8** of them. Example (filler=126): stock keeps the stanza on page 0 (y 351–432 of a 480 px page); the fork moves it to page 1 and page 0 ends at 351. The narrated paragraph after it is on page 1 in both.
- **Severity note:** a gap at the bottom of a page and a moved block. No text is lost or repeated, and it needs publisher CSS (`page-break-inside: avoid`) right before narrated prose, so it stays an edge case.
- **Fix:** don't push early. Compute `top` read-only as `flow->getCurrentAbsoluteY()` plus the pending collapsed margin (a small const accessor on `FlowState`). Or apply the `avoid_pb_inside_just_toggled_off` empty line before the early push, as `addContentLine` does.
  **Risk:** low. Rerun the text-integrity audit; the preview's `top` must match where `addContentLine` places line 0.

### 🟡 E5 · CONFIRMED · edge case · 📄 Page layout renderer · A seam lands inside an `initial-letter` drop cap

![The fork breaks the page after the first line beside a drop cap, and part of the cap shows again on the next page](renders/page-e5-drop-cap-seam.png)


- **Where:** `src/lvrend.cpp:3401-3408` (seam newline), `:7428` and `:7446-7449` (`planSentenceLines`), `src/lvpagesplitter.cpp:1293` (`RN_INLINE_SENTENCE_START` beats any AVOID). Upstream: `src/lvtextfm.cpp:3644-3646`, `:5643`.
- **Trigger:** publisher CSS `p::first-letter { initial-letter: 3 }` (stock KOReader ships no style tweak that sets `initial-letter`; float drop caps are excluded by the float check). The paragraph's first cue is short enough to end on line 0, the next cue starts on line 0 and crosses the page bottom. Most drop caps open a chapter at the top of a fresh page, where this cannot happen, so it needs a drop cap in mid-chapter (section openings) near a page bottom.
- **Evidence:**
  - The formatter keeps the lines beside a sinking initial letter together:
    ```cpp
    if ( m_initial_letter_exclusion.active && m_y < m_initial_letter_exclusion.end_y && !first ) {
        // Avoid page split alongside a sinking initial letter
        frmline->flags |= LTEXT_LINE_SPLIT_AVOID_BEFORE;
    ```
  - The planner then forces a break before the cue's first line and drops any keep there:
    ```cpp
    flags[first] &= ~RN_SPLIT_BEFORE_AVOID;
    flags[first] |= RN_SPLIT_BEFORE_ALWAYS | RN_INLINE_SENTENCE_START;
    if (first > 0) flags[first - 1] &= ~RN_SPLIT_AFTER_AVOID;
    ```
  - Correction to the reviewer's mechanism: after the seam re-render the cue's new line is the first line of a new formatter paragraph (`addLine(..., pos==0, ...)` at `lvtextfm.cpp:5643`, so `first` is true), and the formatter does not set `LTEXT_LINE_SPLIT_AVOID_BEFORE` on it at all. The keep is lost because the seam turns that line into a paragraph start, and the planner override then forces the break. The exclusion itself stays active across the formatter's paragraphs, so the lines after it are still flagged and still wrap around the cap.
- **Reproduction:** `tests/bug-hunt/pass1-pagination-initial-letter-seam.sh` → **FAIL (exit 1)**, as expected on today's code.
  - Sweeps 116–144 filler words before `<p class="dc"><span cue c1>Once upon a time.</span> <span cue c2>Second sentence w0…w29 end.</span> <span cue c3>…</span></p>`.
  - Fork: 8 of 15 layouts end a page right after line 0. Example, filler 126: page 0 `h=378` ends `… f125 Once upon a time.`, `c1 y=348-378`, page 1 starts `Second sentence …` at y=378. The three-line cap sinks to about y=429, so its lower two thirds lie past the end of page 0.
  - Stock: 0 of 15 (control). At filler 126 stock keeps page 0 at `h=459` and splits c2 lower down.
  - Later confirmed on host by the pixel render above: part of the cap is also drawn at the top of the next page. The verifier's text-run trace could not show this, because it records text runs, not pixels.
- **Why the severity changed:** the output is visibly wrong when it happens, but the trigger needs publisher `initial-letter`, a cue ending on line 0, and the drop-cap paragraph near a page bottom in mid-chapter.
- **Suggested fix:** do not seam a cue whose new first line would sit inside an initial-letter exclusion. Simplest: skip sentence planning for a final block whose first letter is an applied initial-letter inline box (the formatter knows via `getInitialLetterInlineBoxPseudoElem`). The reviewer's first option (check the cue's new first line for `LTEXT_LINE_SPLIT_AVOID_BEFORE` after the re-render) would not work as written, because that line is a formatter paragraph start and never gets the flag; check the line after it, or the exclusion's `end_y`, instead. Risk: low; it only removes seams in drop-cap paragraphs, which fall back to stock page flow.

### 🟡 E6 · CONFIRMED · edge case · 📄 Page layout renderer · A sentence that fits a fresh page is measured mid-line and stays split


- **Where:** `src/lvrend.cpp:7466-7469`
  ```cpp
  const auto * first = text->GetLineInfo(extent.first);
  const auto * last = text->GetLineInfo(extent.last);
  if (last->y + last->height - first->y > static_cast<unsigned>(context->getPageHeight()))
      continue;
  ```
- **Trigger:** a long cue that starts mid-line after a previous cue, whose height from that mid-line start is one line more than a page, while started on its own line it fits exactly. The window is about one line of height per cue length, so it is rare but deterministic.
- **Evidence:** the extent is measured on the current layout, before any seam, so the cue's first line still holds the previous cue's tail. The `continue` drops the cue for this pass and every later pass (no seam is ever set, so the layout never changes for it) and also skips the glue loop below it.
- **Reproduction:** `tests/bug-hunt/pass1-pagination-oversized-before-seam.sh` → **FAIL (exit 1)**, as expected on today's code.
  - Each cue length is first rendered alone in a paragraph to prove it fits on one page: 136, 138 and 140 words all give `pages=0-0 y=0-459` (exactly the page height).
  - Then placed after a 3, 6 or 9-word lead cue below 20 filler words: 5 of 9 layouts leave it split. Example: 138 words after a 6-word lead → `id c2 pages=0-1 y=54-540` (486 px measured). With a 3-word lead the same cue gets the seam and fits (`pages=1-1 y=81-540`).
  - Stock also splits these cues, so this is a missed promise of the feature ("move a complete cue when it fits on a fresh page"), not a regression against stock.
- **Suggested fix:** measure the cue as it would be after the seam. Either allow one line of slack in this check and, after the seam re-render, clear the flag again if the cue still exceeds the page (keeping a per-pass "tried" set so the loop still ends), or format the cue's height from a line start before deciding. Risk: low to medium; the first option adds one extra re-render per borderline cue and must keep the loop's termination guarantee (each `true` return sets a new flag and none is cleared today).

---

### 🟡 E7 · CONFIRMED · edge case · 📄 Page layout renderer · After a seam, inline boxes (inline-block, ruby, MathML) keep their old position


- **Verdict:** CONFIRMED. The code shows it and a host test reproduces it.
- **Severity:** edge case (the reviewer said wrong behavior). The effect is wrong behavior with visible text loss, but the trigger is rare outside ruby books (see Reachability).
- **Where:** `src/lvrend.cpp:9160-9163` (Fern) · `src/lvtextfm.cpp:3273-3278` and `:6537-6540` (upstream, unchanged).
- **Trigger:** page mode with the hint on, in any enhanced render mode. A paragraph gets a seam, and an inline box (`display: inline-block` or `inline-table`, ruby, MathML) sits on a line whose x or y changes after the seam. That is any line at or after the seam line, plus the line just before it, whose alignment changes.
- **Evidence:**
  ```cpp
  // lvtextfm.cpp:3273-3278 (alignLine; runs even in light formatting when the line has inline boxes, :3326)
  RenderRectAccessor fmt( node );
  if ( RENDER_RECT_HAS_FLAG(fmt, BOX_IS_POSITIONNED) )
      continue;
  RENDER_RECT_SET_FLAG(fmt, BOX_IS_POSITIONNED);
  fmt.setX( frmline->x + word->x );
  fmt.setY( (int)frmline->y + (int)frmline->baseline - (int)word->o.baseline + (int)word->y );
  // lvtextfm.cpp:6537-6540 (Draw uses the stored position, not the word's current slot)
  RenderRectAccessor fmt( node );
  int x0 = x + fmt.getX();
  int y0 = y + fmt.getY();
  ```
  The only places in the tree that touch `BOX_IS_POSITIONNED` are those two lines. The flag is cleared only when render data is reset (full or partial render). The first layout in Fern's loop stores the boxes' positions, and every later layout, including the one that is kept, skips them. Draw-time reformatting reapplies the seam, because `SENTENCE_STARTS_PAGE` is persisted on the cue, but still skips the boxes. `getRect()` climbs through the same accessor, so selection, highlights, link taps and cue rectangles inside the box are stale too. The stale values are also written to the cache file.
- **Reproduction:** `tests/bug-hunt/pass2-pagination-inline-box-stale.sh` (run, **FAIL, exit 1**). Settings: 400×500 page, 20 px Noto Sans, flags `0x7fffffff`, hint CSS. Document: filler paragraph (132–156 words), then a paragraph with cues `c1` (short), `c2` (`REF <inline-block>BOX</inline-block> NXT Long …`, crossing page 0) and `c3`. It checks that `BOX` is reported on `REF`'s or `NXT`'s line.
  - Output: `cases=10 fork_stale_box=8 stock_stale_box=0` and `FAIL: inline-block keeps its pre-seam position (filler=138 pre=0: REF page 1 y=405, BOX page 0 y=378, NXT page 1 y=405)`.
  - In the fork, `c2` moves to page 1 (y 405) and `REF` and `NXT` go with it. `BOX` still reports y 378 on page 0, its pre-seam line, where `Short one.` now ends page 0. `getPageText` puts `REF BOX NXT` on page 1. So the box's line is drawn on page 1, but the box itself is drawn at y 378, above that page's top, and clipped. It is invisible on both pages, and a highlight on it lands on page 0. The clipping is inferred from the Draw code: the probe's draw trace records text runs, not pixels. Stock gives `BOX` the same line as its neighbours in all 10 cases.
  - I did not re-measure the reviewer's same-line x shift (their table), because the shared probe prints only y. The cross-page case above proves the same mechanism more strongly.
- **Suggested fix:** before each re-layout in the `while (planSentenceLines(...))` loop, clear `BOX_IS_POSITIONNED` on every inline box laid out by this final block. Walk `enode`'s inline subtree and stop at the boxes, since their inner final blocks are separate. Include `::first-line` clones (`getEffectiveNode()` and its clone) and reset `BOX_IS_DISCARDED` consistently. Then `push()`. The kept layout then stores the final positions. **Risk:** low to moderate. Missing a clone leaves P3-like first-line oddities. Clearing the flag on nodes owned by a nested final block could reposition boxes relative to the wrong container. MathML vertical-stretch state (`ensureMathMLVerticalStretch`) is also recomputed per layout and should be checked. Alternative, lowest risk: skip planning when the final block contains any inline box, like the existing `GetFloatCount()` exclusion, at the cost of losing whole-cue pages in those paragraphs. Add this test to the host suite.

---

### 🟡 E8 · CONFIRMED · edge case · 📄 Page layout renderer · After a seam, a block nested in an inline element becomes one unsplittable line


- **Verdict:** CONFIRMED. The code shows it and a host test reproduces it.
- **Severity:** edge case (the reviewer said wrong behavior). It produces sliced text lines, but block-in-inline markup inside a narrated paragraph is invalid HTML that CREngine tolerates, and it is rare (see Reachability).
- **Where:** `src/lvrend.cpp:9160-9163` (Fern) · `src/lvtextfm.cpp:5687-5751` (first-layout branch) and `:5752-5768` (later layouts), upstream and unchanged.
- **Trigger:** page mode with the hint on, in any enhanced mode. A narrated paragraph contains an inline element that wraps a block (`<span>lead <span style="display:block">…</span> tail</span>`, `<a>`/`<small>` around a `<div>`). CREngine wraps that block in `<inlineBox T="EmbeddedBlock">` (`lvtinydom.cpp:7619-7665`). The same paragraph gets a seam, before or after the block.
- **Evidence:**
  ```cpp
  // lvtextfm.cpp:5687-5692, 5719-5724: first layout forwards the block's own lines and marks it rendered
  RenderRectAccessor fmt( node );
  if ( RENDER_RECT_HAS_FLAG(fmt, BOX_IS_RENDERED) ) already_rendered = true;
  ...
  fmt.setY(m_y);
  RENDER_RECT_SET_FLAG(fmt, BOX_IS_RENDERED);
  // :5752-5768: any later layout emits one line for the whole block
  int height = fmt.getHeight();
  frmline->height = height;
  frmline->flags = 0; // no flags needed once page split has been done
  ```
  The lines that Fern sends to the page splitter come from the final `txform` (`lvrend.cpp:9274-9276`, where `sentence_flags` is sized from that same `txform` in `planSentenceLines`, so no index mismatch). After a seam, the final layout is a re-layout, so the whole block reaches the splitter as one line. The splitter cannot break inside a line: a line taller than the page is sliced at the page height, and a shorter one is pushed whole. The block's stored y (`fmt.setY(m_y)`) is also written only on the first layout. If the seam changes how many lines come before the block, it is drawn at the old y. That last part is inferred from the code: my runs happened to keep the line count before the block unchanged.
- **Reproduction:** `tests/bug-hunt/pass2-pagination-embedded-block-slice.sh` (run, **FAIL, exit 1**). Same page settings. Document: filler (132–150 words), then `c1 · c2 (crosses page 0) · <span>lead <span style="display:block" id="eb">Block … (150 or 400 words)</span> tail</span> · c3`. It checks that every page start inside the block falls on a 27 px line boundary measured from the block's top.
  - Output: `cases=8 fork_sliced=6 stock_sliced=0` and `FAIL: embedded block sliced through text lines after a seam (filler=138 block=150 words: block y=486-999, pages start mid-line at y=885)`.
  - Fork pages are 405 / **480** / 168. The block's lines start at 486 + 27k, so the page edge at 885 cuts the line at 864–891: 21 px end page 1 and 6 px start page 2. Stock pages for the same document are 459 / 459 / 135, all whole lines. With 400 words the fork gives 405 / 480 / 480 / 480 / 153, sliced at every page. The filler-120 rows did not reproduce, because there `c2` fits page 0 and no seam is made. The reviewer's 120-word rows used a longer `c2`.
- **Suggested fix:** in the same pre-relayout walk as N1, clear `BOX_IS_RENDERED` on `isEmbeddedBlockBoxingInlineBox()` nodes, so the kept layout forwards per-line output again and stores the current y. **Risk:** moderate. The first branch re-runs `renderBlockElement` on the inner block for each pass, which costs extra work per seam (bounded by the cue count) and sets `is_reusable=false`, already upstream behavior. Inner floats in the embedded block need checking. Clearing `BOX_IS_RENDERED` on plain inline-block boxes too would force their re-measure, which is harmless but unnecessary. Lowest-risk alternative: skip planning for final blocks that contain an embedded block, as the reviewer suggested. Add this test to the host suite.

---

### 🟡 E9 · CONFIRMED · edge case · 📄 Page layout renderer · After a seam, a footnote linked from inside an inline box disappears from the pages


**Verdict reason.** I traced the code, and a host test reproduces the bug against stock. Planning causes it: with the hint off, or at sizes where no cue crosses a page, the fork keeps the note. Inline-block and ruby both lose it, whether the link sits before or after the seam. A plain `<a>` keeps the note. The note text is also missing from the drawn pages, not just from the page's footnote list.

**Not a duplicate.** R2-N1, R2-N2 and this finding share a root cause: upstream sets per-render box flags once, and Fern's second layout reuses them. The symptoms and code paths differ, though:
- R2-N1 is `BOX_IS_POSITIONNED` in `alignLine` (stale position). Clearing that flag does not re-render the box, so its links stay lost.
- R2-N2 is `BOX_IS_RENDERED` on the embedded-block path (`lvtextfm.cpp:5687-5724`, block inside an inline element). This finding is `BOX_IS_RENDERED` on the separate inline-box path (`lvtextfm.cpp:2329-2397`, `INLINEBOX_CHAR_INDEX`). A fix scoped to embedded blocks, as R2-N2 is recorded, does not reach it.
- It touches P2 (the footnote guard) only in that P2's late guard lets the paragraph be planned. Fixing P2 as recorded (guard global, permanent, too late) would not stop this: the paragraph comes before the note body, so the guard has not fired yet, and the planner has no view of links inside inline boxes. Once P2 is fixed to skip planning for paragraphs that link to a later note, it would cover this only if it also finds links nested in inline boxes.

Judged on its own. **Recommendation:** fix it together with R2-N1 and R2-N2, by resetting the box flags of every inline-box and embedded-block source before each re-layout.

**Severity: edge case** (reviewer's rating kept). The visible effect is wrong: the note body appears on no page, and the fork-trace draw of every page lacks its text. Tapping the link still works. Reaching it, though, takes four opt-in or uncommon conditions together.

**File:line.**
- Fern: `src/lvrend.cpp:9157-9163`, the seam loop that removes the cached block and calls `renderFinalBlock` again.
- Upstream code reached a second time:
  - `src/lvtextfm.cpp:2333-2397`: the box is rendered once and its links are stored.
  - `src/lvtextfm.cpp:5906-5917`: `Format()` clears the link table.
  - `src/lvtextfm.cpp:3975-3984`: the word gets its link flag only from that table.
  - `src/lvrend.cpp:9291-9303`: links are added to the page context from the kept layout only.

**Trigger.** All of these together:
- In-page footnotes are on: KOReader's "In-page EPUB footnotes" style tweak, or `-cr-hint: footnote-inpage`.
- The keep-narrated-sentences style is on.
- A narrated paragraph holds a noteref inside an inline box: `display: inline-block`, inline-table, ruby (a link in `<rt>` was tested) or MathML.
- The note body comes after the paragraph, and no earlier note body has latched the P2 guard.
- Some cue in the paragraph crosses a page, so a seam is set and the paragraph is laid out again. The link can be in any cue.

**Reachability in Storyteller EPUBs: low.** Storyteller keeps the publisher's markup and wraps each sentence in a cue span, so a publisher noteref that is an inline-block, or that sits inside ruby or MathML, survives into a narrated paragraph. That markup is uncommon in narrated trade books. In-page footnotes are an opt-in tweak, off by default. Because of the P2 latch, only paragraphs before the document's first note body are planned at all. So this is real, but it needs an unusual book plus a non-default setting.

**Evidence (code).**
```cpp
// lvtextfm.cpp:2336-2341, 2377-2395  (first Format only)
if ( RENDER_RECT_HAS_FLAG(fmt, BOX_IS_RENDERED) ) { already_rendered = true; }
if ( !already_rendered ) {
    LVRendPageContext alt_context( NULL, m_pbuffer->page_height, 0, false );
    ... renderBlockElement( alt_context, node, ... );
    RENDER_RECT_SET_FLAG(fmt, BOX_IS_RENDERED);
    lString32Collection * link_ids = alt_context.getLinkIds();
    if (link_ids->length() > 0) { ... m_pbuffer->inlineboxes_links->set(key, links); ... }
}
// lvtextfm.cpp:5906-5917  (start of every Format: table dropped)
if (m_pbuffer->inlineboxes_links) { ... free( m_pbuffer->inlineboxes_links ); }
m_pbuffer->inlineboxes_links = NULL;
// lvtextfm.cpp:3975-3984  (word flagged only if the table has the box)
if ( m_pbuffer->inlineboxes_links ) { ... if ( ...->get(key, links) ) word->flags |= LTEXT_WORD_IS_LINK_START; }
// lvrend.cpp:9160-9162  (Fern: second layout of the same paragraph)
enode->getDocument()->getRendBlockCache().remove(enode);
final_h = enode->renderFinalBlock(txform, &fmt, inner_width, &float_footprint);
```
Even if `renderFinalBlock` reused the same `LFormattedText`, `Format()` would still clear the table. Because `BOX_IS_RENDERED` is still set, the second pass never refills it, so the kept layout has no links for the box. Stock formats a paragraph only once while it builds pages; it formats again only for drawing, where links are not needed. So stock is unaffected.

**Reproduction.** Test file: `tests/bug-hunt/pass3-pagination-inline-box-footnote.sh`, in the scratch worktree. It adds the helper `tests/bug-hunt/pass3-footnote-probe.cpp`, which prints each page's in-page footnote count and links against the `libcre.a` files that `pagination-build.sh` builds. The existing helpers are reused unchanged.
- **Setup:** 400×500 page, 20 px font, `footnotes 1`, the hint, and the footnote-inpage CSS from `pagination-footnote-guard.sh`. The document is:
  - `Filler ×n`
  - a `<p>` with three cues: c1 `Short one<span style="display:inline-block"><a href="#n1">1</a></span>.`, c2 (40 words) and c3 (20 words)
  - `<aside type="footnote" id="n1">`
  - 200 words of trailing text
- **Result: FAIL (exit 1) on today's fork, as intended.** For filler n = 120…156 (7 sizes), stock shows 1 in-page footnote and the fork shows 0 at every size. The plain-`<a>` control keeps the note in the fork (1) at every size. Output: `cases=7 fork_lost=7 stock_lost=0 plain_link_lost=0`.
- **Stock passes its side:** with no losses on stock, the check is valid.
- **Extra controls, run by hand with the same probes:**

  | Case | Stock | Fork |
  |---|---|---|
  | n = 162 or 168 (no cue crosses) | — | 1 |
  | Hint off, n = 126 or 144 | — | 1 |
  | Link in c3 (after the seam), n = 126 or 144 | 1 | 0 |
  | Ruby (`<ruby>X<rt><a href="#n1">1</a></rt></ruby>`), n = 126 or 144 | 1 | 0 |
  | `footnotes 0` | 0 | 0 |

  The fork-trace draw of pages 0 to 3 at n = 126 never draws "The note text".
- **Run with:** `CRENGINE_FORK=<repo>/forks/crengine XXHASH_INCLUDE=<folder with xxhash.h> tests/bug-hunt/pass3-pagination-inline-box-footnote.sh`

**Suggested fix and risk.**
1. **Preferred.** Before each re-layout in the seam loop, walk the paragraph's sources and clear `BOX_IS_RENDERED` and `BOX_IS_POSITIONNED` on each inline-box and embedded-block node. This one change also fixes R2-N1 and R2-N2. The kept layout then renders the box again, which refills `inlineboxes_links` and the width and baseline.
   - Risk: low to moderate. The box is rendered again, with its own nested floats and links, in a throwaway `alt_context`, as on a first render. Nested paragraphs inside the box are not planned, because the alt context has no `page_list`. Cost: each crossing paragraph renders its boxes once more.
2. **Narrow.** Carry the first layout's `inlineboxes_links` table into the new layout before `Format()` clears it. This fixes only this symptom.
3. **Lowest risk.** Skip planning for any paragraph that contains an inline box. Whole-cue pages are then lost for those paragraphs.

For any fix, add this test to the host suite. It should find the note on the link's page, or on the next page when the note is delayed.

---

No repo or fork file was changed. The two new files above are the only additions to the scratch worktree. Builds ran in my session scratchpad and were removed.

### 🟡 E10 · PLAUSIBLE · edge case · 📄 Page layout renderer · Right-to-left text without `dir` can flip to left-to-right after a seam


- **Where:** `src/lvrend.cpp:3401-3408` (seam adds `LTEXT_FLAG_NEWLINE`). Upstream: `src/lvtextfm.cpp:5796-5811` (one `processParagraph` per `LTEXT_FLAG_NEWLINE`), `:1197-1210` and `:1759-1769` (direction resolved per formatter paragraph), `:1864-1865`.
- **Trigger:** a device build (FriBidi on), an RTL book whose paragraphs have no `dir=` and no CSS `direction` (`renderBlockElementEnhanced` leaves `REND_DIRECTION_UNSET`, `lvrend.cpp:7531-7556`), and a seamed cue that starts with an LTR strong character or contains no RTL characters at all.
- **Evidence (code reading):**
  - The seam splits the source run, so the cue starts a new `processParagraph` call (`lvtextfm.cpp:5796-5811`), which resets `m_para_dir_is_rtl = false` and rescans only its own text for RTL characters.
  - With an unset direction the base direction is `FRIBIDI_PAR_WLTR` resolved from that segment's first strong character; with no RTL characters FriBidi is skipped and the segment is LTR. Upstream's own comment names the gap ("the bidi direction, if determined from the text itself … must follow up to next paragraphs … we might need some state").
  - So alignment, word order and `LTEXT_LINE_PARA_IS_RTL` (footnote link order, `lvrend.cpp:9286`) can differ between the part before and after the seam, and the same paragraph renders differently with the style on and off. A publisher `<br>` already behaves this way upstream; the seam adds such a break where the publisher put none.
- **Why not CONFIRMED:** the host probe is built with `USE_FRIBIDI 0` (`tests/sentence-pagination/probe-config.h`), FriBidi is not installed on this host, and installing packages is out of scope. Reachability also depends on RTL EPUBs without any `dir` (many set `dir="rtl"` on `<html>` or `<body>`, which avoids it). No test written.
- **Device steps (if wanted):** with the style on, open a Hebrew or Arabic EPUB whose `<html>`, `<body>` and paragraphs carry no `dir`, find a paragraph where a cue starting with a Latin word (or a fully English sentence) is pushed to the next page; compare its alignment and word order with the style off.
- **Suggested fix:** carry the paragraph's resolved base direction into the formatter paragraph that a seam starts (for example a source flag that makes `processParagraph` reuse the previous `m_para_bidi_type`), or skip planning for blocks with an unset direction that contain RTL characters. Risk: the first touches upstream bidi code shared with `<br>`; the second is low risk and only disables the feature in that case.

### 🟡 E11 · CONFIRMED · edge case · 🌿 Fern interface and app · Grid layout defaults are saved when read, so Landscape stops following Portrait


- **Sources:** a-2.
- **File:line:** `patches/2-clean-library-grid.lua:16-18` (`gridSetting`), `:47` (menu values), `:92-97` (`orientedGridSetting`), used at `:106, 646-647, 761` (Fern).
- **Evidence:**
  ```lua
  local function gridSetting(key, default)
      return G_reader_settings:readSetting(key, default)   -- stores the default (stock luasettings.lua:96-98)
  end
  local function orientedGridSetting(key, default)
      local saved = gridSetting(key, default)
      if Screen:getWidth() > Screen:getHeight() then
          return gridSetting(key .. "_landscape", saved)   -- stores the current portrait value as landscape
      end
      return saved
  end
  ```
  The intended behavior is stated, not inferred. `docs/display.md:49`: "Landscape values inherit portrait values until overridden."
- **Trigger:** lay out the Home grid in landscape once, or show the Landscape page of Grid layout (its `text_func` calls `value()`). Later, change Cover spacing, Side margins, Corner rounding or Cover crop tolerance under Portrait. Landscape keeps the old value.
- **Side effect:** the first portrait layout also freezes the built-in defaults (gap 8, margin 16, radius 4, tolerance 12) into settings. Later default changes never reach existing installs.
- **Reproduction:** `tests/bug-hunt/fern-ui-grid-landscape-inherit.lua`. It cuts `gridSetting` and `orientedGridSetting` verbatim from the patch and runs them against stock `LuaSettings`. Steps: portrait, landscape, back to portrait, set the gap to 20, then landscape again. **FAIL**: landscape gap 8, with `library_grid_gap_landscape = 8` saved.
- **Suggested fix:** a non-storing read: `local v = G_reader_settings:readSetting(key); if v == nil then return default end; return v`. Only the SpinWidget callbacks should write.
- **Fix risk:** low for new installs. Installs that already have auto-saved `_landscape` values can't tell them apart from values the user set. A heuristic cleanup (delete a `_landscape` key that equals its portrait value) is the only option, and it is optional.

### 🟡 E12 · CONFIRMED · edge case · 🌿 Fern interface and app · The “never registered after a failed off” Wi-Fi radio fault can never be recorded


- **Sources:** C-b1. Severity lowered from wrong behavior: the trigger is a specific, rare hardware state, and nobody has shown that it happens.
- **File:line:** `patches/koreader-v2026.07.1-wifi-radio-fault.patch`: the new `wmt-wifi-power.sh` `power_on` (patch lines 367-376) and `unregistered` (patch lines 421-426), and the `enable-wifi.sh` call sites (patch lines 16 and 36). All Fern's.
- **Evidence:**
  ```sh
  power_on() {
      if [ -e "${OFF_FAILED}" ]; then
          if ! wmt_write 0; then radio_fault "MediaTek power-off still fails"; fi
          rm -f "${OFF_FAILED}"          # removed before any exit 0
      fi
      if wmt_write 1; then powered_on; fi
      ...
  unregistered() {
      if [ -e "${OFF_FAILED}" ]; then
          radio_fault "MediaTek power-off had failed and ${INTERFACE} never registered"
      fi
      exit 1
  }
  ```
  `enable-wifi.sh` runs `./wmt-wifi-power.sh on || exit $?` and reaches `./wmt-wifi-power.sh unregistered` only after that call succeeded. Every successful `on` has already deleted `OFF_FAILED`, so `unregistered` always exits 1. `unregistered` has no other caller. `docs/wifi-radio.md:38` says this case "is treated as the same fault (exit 3)". `tests/wifi-radio.py::test_unregistered` runs the helper alone with the marker pre-made, so it misses the composition.
- **Trigger:** two failed power-offs (`/tmp/fern-wifi-off-failed` exists). Then a `--monza-manual` enable where the repeated `0` and the `1` both succeed, but `wlan0` doesn't register within 5 s.
- **Effect:** the failure is treated as ordinary: no `/tmp/fern-wifi-radio-fault` and no "Restart the Kobo" notice. Background restores and quiet connections keep retrying. This is the protected Wi-Fi path. How often the state occurs on real hardware is unknown (device only).
- **Reproduction:** `tests/bug-hunt/fern-ui-wifi-unregistered-fault.py` reuses `tests/wifi-radio.py`'s staged core tree and fake radio. Setup: the off-failure marker is present, the writes are `["ok", "late"]` (the `1` succeeds, the interface never appears). **FAIL**: writes `write 0`, `write 1`; "did not come up"; no fault marker; exit 1, not 3.
- **Suggested fix:** keep the evidence until `wlan0` registers. In `power_on`, rename `OFF_FAILED` to a second marker (for example `/tmp/fern-wifi-off-recovered`) instead of deleting it. `unregistered` checks either marker, and `enable-wifi.sh` deletes both once the interface is up. Add an `enable()` test case like the one above.
- **Fix risk:** moderate. It changes the protected Wi-Fi path. If the second marker isn't cleared on every successful registration, a later ordinary failure would wrongly show the restart notice. Needs the host suite plus a device Wi-Fi on/off/sleep check.

### 🟡 E13 · CONFIRMED · edge case · 🌿 Fern interface and app · With debug logging on, the sleep write throws after writing; the close write is skipped


- **Sources:** C-b2.
- **File:line:** built `StorytellerBookmarkJob.lua:19-29` (`stop`), `:54-61` (`collect`), `:88-112` (`Job.run`), from `patches/storyteller-keep-kobo-responsive-v2.patch` and `patches/storyteller-suspend-sync.patch`. Caller: built `StorytellerBookSync.lua:339-350` (`writeBeforeWifiOff`), through `main.lua:368-372`. All Fern's.
- **Evidence:**
  ```lua
  local function stop(job)
      if job.stopped then return end
      job.stopped = true
      UIManager:unschedule(job.poll)   -- Job.run never sets job.poll
      ... os.remove(job.output)
  ```
  On its success path, `Job.run` calls `collect(job)`, which calls `stop(job)`. Stock `frontend/ui/uimanager.lua:450-451`: `dbg:guard(UIManager, 'unschedule', function(self, action) assert(action ~= nil) end)`. With "Enable debug logging" set, stock `reader.lua:73` runs `dbg:turnOn()` before `ui/uimanager` loads. Early user patches don't load it either: `1-storyteller-pagination.lua` doesn't require it. So the guard is live, and `assert(nil ~= nil)` raises.
- **Trigger:** debug logging on (takes effect at the next start). A book open with sync on open and close, Wi-Fi connected, the position moved, then the device locks. `disableWifi` broadcasts `NetworkDisconnecting`, and `writeBeforeWifiOff` runs.
- **Effect:**
  - The child has already written to Storyteller. The error then skips `applySuspendResult`, so `session.position` and `session.remote` stay stale. `suspend_attempt` is already set, so that position isn't retried.
  - At close, `BookSync:close` reads the server bookmark, whose new timestamp differs from the stale `session.remote` (`unchanged` is false), and returns without writing. Pages read after waking aren't pushed at close. The next open shows the "Choose a reading position" dialog, so nothing is lost for good.
  - The job's result file in `/tmp` leaks once per sleep.
  - `pcall` in `_onNetworkDisconnecting` logs "sleep write failed".
- **Reproduction:** `tests/bug-hunt/fern-ui-sleep-write-debug-guard.lua` (now `tests/sync/sleep.lua`). It builds the modules from the patches and runs the real `BookSync:writeBeforeWifiOff` with a forked child. Debug off: `OK` (session page 20, no file left). Then it runs stock `dbg:turnOn()` plus the guard cut verbatim from stock `uimanager.lua`: **FAIL** (`assertion failed!`, session page 10, result file left).
- **Device steps (optional):** turn on "Enable debug logging" and restart KOReader. Open a linked book with Wi-Fi connected, turn a few pages, lock. `crash.log` should show "Storyteller book sync: sleep write failed … assertion failed!".
- **Suggested fix:** in `stop`, `if job.poll then UIManager:unschedule(job.poll) end`.
- **Fix risk:** minimal. Non-debug behavior is unchanged, since `unschedule(nil)` removes nothing today.

### 🟡 E14 · CONFIRMED · edge case · 🌿 Fern interface and app · Turning Wi-Fi off after waking, during the sleep-time connection, starts the 30-minute backoff


- **Sources:** C-b3.
- **File:line:** built `StorytellerSuspendSync.lua:178-186` (`connected`), from `patches/storyteller-suspend-sync.patch`. Also `QuietWifi:connectFor` and `QuietWifi:cancel` in the built `koboquietwifi.lua:78-90, 305-332`, from the quiet-wake and radio-fault patches. All Fern's.
- **Evidence:** `QuietWifi:cancel()` bumps `generation`, unschedules the worker's `poll` and kills the worker. The request's `complete` (and with it `on_failure`) never runs, so only `connectFor`'s own timer answers: `timer = function() finish(false, "timeout") end`. The patched `NetworkMgr:disableWifi` (manager.lua:469-473) calls `quiet_wifi:cancel()` first. `SuspendSync:onResume` sets `job.aborted` but keeps a `"connecting"` job alive. Then:
  ```lua
  if not ok then
      if reason == "timeout" or reason == "failed" then
          SuspendSync.backoff_until = os.time() + SuspendSync.BACKOFF   -- 1800 s, even for an aborted job
  ```
  The backoff comment (`onSuspend`, line 99) says it is meant for "a failed bring-up (out of range)".
- **Trigger:** a lock starts the quiet bring-up for a significant position change. The user wakes the Kobo within the bound (15 s), then turns Wi-Fi off (the menu toggle or the Wi-Fi popup's Off) while that connection is still running.
- **Effect:** for 30 minutes no lock brings Wi-Fi up to save the position, even in range. Close-time sync and the next open's comparison still work, so nothing is lost. The timing window is narrow.
- **Reproduction:** `tests/bug-hunt/fern-ui-sleep-sync-off-backoff.lua`. It uses the real built `koboquietwifi.lua` with a real forked worker that is still associating, plus the real `StorytellerSuspendSync.lua`. Steps: lock, wake, then the user's Off (the quiet-path part of the patched `disableWifi`). **FAIL**: the backoff is set, 1800 s left.
- **Suggested fix:** in `connected`, set the backoff only when the attempt itself failed. Skip it when `job.aborted` is set or `Radio.generation() ~= job.generation`.
- **Fix risk:** low. Worst case, a genuinely out-of-range attempt cut short by a wake doesn't back off, which costs one more quiet attempt at the next lock.

### 🟡 E15 · CONFIRMED · edge case · 🌿 Fern interface and app · Waking during the sleep-time connection and asking for the network: the request is dropped


**Wake during the sleep-time connection, then a network action that joins it: the sleep sync powers Wi-Fi off just as it connects, and the action never runs.**

- **Lines (all Fern's):**
  - `StorytellerSuspendSync.lua:178-198` `connected`, `:200-213` `poll` (`storyteller-suspend-sync.patch:381-394`; `keep_on` at `:388`)
  - `koboquietwifi.lua:141-151` `runCallbacks`, `:206-214` `joinJob`, `:219-227` `request`, `:273-280` success path (`koreader-v2026.07.1-quiet-wake.patch:198`, `:302-307`; `persist` hunk in `wifi-radio-fault.patch:196`)
  - The quiet branches in `manager.lua` for `turnOnWifiAndWaitForConnection`, `beforeWifiAction`, `runWhenConnected`, `willRerunWhenConnected` and `runWhenOnline` (`quiet-wake.patch:448-528`)
- **Trigger:**
  - Settings: `wifi_enable_action = "turn_on"` (not the stock default, which is `"prompt"`) and `auto_restore_wifi` off (the stock default).
  - Steps:
    1. The user locks with Wi-Fi off and a significant position change, which starts a quiet `connectFor` of up to 15 s.
    2. The user wakes the Kobo before it connects. `onResume` leaves the connection running, as designed.
    3. The user does something that needs the network.
- **Evidence:**
  - Order of events on success. `pending_connection = false` is set before the callbacks run. `callbacks[1]` is `connectFor`'s `finish`, which is reached synchronously. In `connected`, `job.aborted` is true, so it goes to `poll`. There, `keep_on` is false (because `auto_restore_wifi` is off), `brought_up` is true, the generations match and `pending_connection` is false, so `Radio.powerOff()` runs. That calls `NetworkMgr:disableWifi()` and then `quietWifi:cancel()`, which does `generation + 1`.
  - Back in `runCallbacks`, `if self.generation ~= generation ... then return end` stops before `callbacks[2]`, which is the user's callback.
  - `joinJob` had set `persist = true`, so `wifi_was_on` is saved as true while the radio ends off.
  ```lua
  -- koboquietwifi.lua:273-280
  network.pending_connection = false
  if job.persist then network.wifi_was_on = true; G_reader_settings:makeTrue("wifi_was_on") end
  UIManager:broadcastEvent(Event:new("NetworkConnected"))
  self:runCallbacks(callbacks, generation)
  -- StorytellerSuspendSync.lua:207-210
  local keep_on = job.aborted and NetworkMgr.wifi_was_on and G_reader_settings:isTrue("auto_restore_wifi")
  if job.brought_up and Radio.on() and not keep_on and Radio.generation() == job.generation
          and not NetworkMgr.pending_connection then
      Radio.powerOff()
  ```
- **Not a duplicate:** F6 is the user's own Wi-Fi Off after waking, which is reported as a timeout and starts the backoff. Here the user asks for the network, and the sleep sync turns Wi-Fi off and drops the request. Different trigger, different code (`poll`/`keep_on` vs. `connected`'s reason handling), different effect.
- **Reproduction:** `tests/bug-hunt/pass1-wake-join-dropped.lua <repo> <stock> <tmp>` builds the real `koboquietwifi.lua` and `StorytellerSuspendSync.lua`. A real forked worker connects after 1 s. The network action goes through the patched `runWhenConnected` quiet branch, copied verbatim. **Result: FAIL, exit 1:**
  ```
  FAIL: the user's network action ran after the connection completed
  FAIL: Wi-Fi is still on for the user (radio on: false)
  FAIL: saved Wi-Fi state matches the radio (wifi_was_on=true, radio on=false)
  events: NetworkConnecting, NetworkConnected, NetworkDisconnecting
  ```
  Control: the same run with `auto_restore_wifi` on passes all three checks (the callback runs and Wi-Fi stays on). That shows the power-off decision in `poll` is the cause.
- **Severity:** kept at edge case. It needs a non-default setting, a wake inside the connection window, and a network action before the connection completes. No data is lost. The action silently doesn't happen, and Wi-Fi ends off.
- **Suggested fix:** in `poll`, don't power off once the user has claimed the connection. Quiet Wi-Fi already tracks this in `job.persist`. Expose it, for example by keeping `self.claimed = job.persist` on the quiet object until the next `cancel()`, and add `and not claimed` to the power-off condition. Dropping the `auto_restore_wifi` term from `keep_on` alone is not enough: `wifi_was_on` can be true from an older session even when nobody joined.
  - **Risk:** this touches the Wi-Fi and sleep paths, which are protected. A missed power-off would leave Wi-Fi on after a wake where nobody asked for it, so the flag must be set only by `joinJob` from a non-`keep_choice` caller. A `nextTick` deferral of `powerOff` is riskier, because the user's callback would run and then lose the connection anyway.

### 🟡 E16 · CONFIRMED · edge case · 🌿 Fern interface and app · Keep Kobo whose write landed but whose readback failed leaves the session on the old bookmark


- **Verdict:** CONFIRMED. This is not a duplicate of L-N1. L-N1 is the sleep-time write being killed after it is stored, and its result is lost entirely. Here the Keep Kobo job completes with `ok = true`, and only its readback GET fails. The trigger is different, and so is the fix: Keep Kobo lacks the fallback that `applySuspendResult` already has. (Keep Kobo's own 22 s deadline killing the child after the server stored the write gives `write = {}`, and that sub-case shows "Could not confirm…". It is the L-N1 pattern and is not counted here.)
- **File:line:** shipped `StorytellerBookSync.lua:235-258` (`storyteller-keep-kobo-responsive-v2.patch`, Keep Kobo write stage). Compare with `:322-331` (`applySuspendResult`).
- **Trigger:** the open-time dialog appears, and the user taps "Keep Kobo". The read succeeds and the write POST succeeds, but the readback `getPosition` in the same child fails (network blip, server 5xx or timeout), so `saved == nil`.
- **Evidence:**
  ```lua
  local ok, code = self:writeLocal(uuid, position, latest)
  local saved
  if ok or code == 409 then saved = self:readRemote(uuid) end   -- nil on failure
  ...
  if write.ok and saved and saved.timestamp == latest.checked_at
          and Locator.locatorsEqual(saved.locator, position) then
      session.remote = saved
  elseif saved and not unchanged(remote, saved) then ... return end
  if write.ok then
      showNotice(_("Kobo position saved to Storyteller."))
  ```
  `session.remote` keeps the pre-write bookmark, but the server now holds `{position, latest.checked_at}`. Three things follow:
  - `close()` stops at `if not unchanged(session.remote, remote) then return end` (`:378`).
  - Every sleep write returns `{ changed = true }` (`:313`).
  - The next open compares the Kobo's later page with the server's Keep Kobo page and asks again.

  `applySuspendResult` covers the same case with `session.remote = { locator = position, timestamp = result.checked_at }`.
- **Reproduction:** `tests/bug-hunt/pass3-keep-kobo-readback.lua` (now `tests/sync/choice.lua`). It uses the modules built from the three patches, a file-backed fake server shared with the forked jobs, and a real `BookmarkJob` fork. The book opens at page 10 with the server at page 20, and the user taps "Keep Kobo". The write stores page 10, then the readback returns 503. The user reads to page 30, closes and reopens. Result **FAIL**:
  ```
  after Keep Kobo: Kobo position saved to Storyteller. (server page 10)
  OK:   the user was told the Kobo position was saved
  FAIL: close saves page 30 (server page after close: 10)
  FAIL: reopening shows no prompt (shown: Choose a reading position / Kobo: 30.0%   Storyteller: 10.0%)
  ```
  Control: the same test with the readback succeeding passes all three checks (run from a temp copy, not committed).
- **Suggested fix:** in the write-stage callback, when `write.ok` and there is no usable `saved`, set `session.remote = { locator = position, timestamp = latest.checked_at }`, the same fallback `applySuspendResult` uses. Risk: low. It relies on the server storing the timestamp it is sent, which the sleep path already relies on. If the server stored something else, the next close would fall back to today's skip-and-ask, so it is no worse than now.

### 🟡 E17 · CONFIRMED · edge case · 🌿 Fern interface and app · Use Storyteller whose jump falls back to a percentage never records the accepted bookmark


- **Verdict:** CONFIRMED (host test). It depends on a server locator that resolves neither to an xpath nor to a page in this EPUB. The spine is built from the local file, so this happens when the server's `href` is not in `_epub_spine_map` (an href form or edition mismatch that the base plugin's normalization in `getPageFromLocator` does not cover), or when `buildEpubSpine` failed for the file. `syncToRemoteLocator` then uses its `GotoPercent` fallback (base plugin `StorytellerSyncEngine.lua:611-617`, upstream). That fallback cannot satisfy `matchesScreen()`, because no page or xpath is available for it to check, and the local href differs.
- **File:line:** shipped `StorytellerBookSync.lua:173-182` (`storyteller-book-sync.patch:184-193`).
- **Trigger:** dialog → "Use Storyteller" with such a locator.
- **Evidence:**
  ```lua
  plugin.engine:syncToRemoteLocator(remote.locator, xpath)
  if matchesScreen() then
      self.session.position = self:localPosition() or local_position
      self.session.remote = remote
  end
  ```
  In the dialog branch, `presentComparison` creates `self.session` without `remote` (`:113-118`). Both `close()` (`:371`) and `suspendCandidate()` (`:277`) stop on `not session.remote`. The user chose the server bookmark explicitly, and the server still holds it. Even so, nothing the user reads afterwards is written, and the next open offers the choice again. `docs/library-sync.md:21` says the close check uploads progress when the server bookmark "still matches the one accepted in that session". Here it matches, but it is never recorded as accepted.
- **Reproduction:** `tests/bug-hunt/pass3-use-storyteller-unverified.lua` (now `tests/sync/choice.lua`). It uses the built modules. The engine stub does what the upstream fallback does (`GotoPercent(totalProgression*100)`), and the server href is `Text/missing.xhtml`, which is not in the spine. The book opens at page 10 with the server at 20 %. The user taps "Use Storyteller", lands on page 21, reads to page 30, closes and reopens. Result **FAIL**:
  ```
  after Use Storyteller: on page 21; session.remote nil
  FAIL: close saves page 30 (writes: 0, server page: 20)
  FAIL: reopening shows no prompt (shown: Choose a reading position / Kobo: 30.0%   Storyteller: 20.0%)
  ```
  Limit: the test stubs `LocatorHelper` and the engine. That the trigger occurs on the device depends on such a locator existing for a real book, which was not shown here.
- **Suggested fix:** once `currentContext()` passes, always set `self.session.remote = remote`. Set `self.session.position` to the position after the jump, so `close()` writes only if the user moves on from where they landed. Keep `matchesScreen()` only to decide whether to show a short notice. Risk: low to medium. If the jump did not move the reader at all (a locator with no `totalProgression`), the user stays on the Kobo page. Reading on from there would then overwrite the server bookmark they had chosen. To avoid that, set `remote` only when the page changed or `matchesScreen()` is true.

### 🟡 E18 · CONFIRMED · edge case · 🌿 Fern interface and app · Network actions during quiet Wi-Fi's post-failure power-off are dropped silently


- **Verdict:** CONFIRMED. A background quiet connection that fails leaves `network.pending_connection = true` and starts the `cleanup` job (`turnOffWifi` in a child, bounded at 15 s). `pending_connection` is cleared only in cleanup's `disconnected()`. During that window every helper loses the action:
  - `runWhenConnected` and `beforeWifiAction` take the `pending_connection` or quiet branch and call `QuietWifi:request(callback)`. That returns `false` because `cleanup` is set, and the return is ignored.
  - `runWhenOnline` and `willRerunWhenOnline` call `whenOnline()`, which returns `true` ("will rerun") without queuing anything.

  Nothing is shown. Outside this window the same actions start a new attempt. The control below confirms it.
- **Scope note:** this is not a regression from stock. Stock KOReader also drops callbacks silently (EBUSY in `turnOnWifiAndWaitForConnection`) for the whole of its own background restore attempt. Fern's quiet path shortens that to the cleanup window by joining callers during the connection. The cleanup window and the false "will rerun" are Fern's code, so the finding is in scope.
- **File:line:** shipped `frontend/ui/network/koboquietwifi.lua:222-224` (request guard), `:263-270` (failure → cleanup, `pending_connection` still true), `:336-338` (whenOnline guard). Shipped `frontend/ui/network/manager.lua:690-697` (`beforeWifiAction` quiet branch), `:787-791` (`runWhenOnline`), `:806-809` (`runWhenConnected`), `:824-827` (`willRerunWhenOnline`). All come from `koreader-v2026.07.1-quiet-wake.patch` and `…-wifi-radio-fault.patch`.
- **Trigger:** startup with `wifi_was_on` and `auto_restore_wifi` (`manager.lua:196-201` → `quietWifi:restore()`) out of range of any saved network. The worker fails, and while the radio powers off (seconds, at most 15) the user starts a network action, for example a Wikipedia lookup, an OPDS or Storyteller Home refresh, or a sync.
- **Evidence:**
  ```lua
  -- QuietWifi:request
  if self.suspended or self.disabling or self.cleanup then
      return false
  end
  -- QuietWifi:whenOnline
  if self.suspended or self.disabling or self.cleanup then
      return true
  end
  -- NetworkMgr:beforeWifiAction (quiet branch)
  else
      self.quietWifi:request(callback)
  end
  return
  ```
- **Reproduction:** `tests/bug-hunt/pass3-quiet-cleanup-drops-actions.lua`. It builds the shipped `koboquietwifi.lua` and `manager.lua` from stock plus the launch-trace, quiet-wake and radio-fault patches. The four helpers are extracted verbatim from the built `manager.lua`, and real forked workers run with a stub backend. The worker fails, and during the 1.5 s cleanup the test calls each helper once. Result **FAIL**:
  ```
  willRerunWhenOnline returned true (the caller stops and waits for the rerun)
  FAIL: runWhenConnected action: ran=false, retried after cleanup=false, message shown=false
  FAIL: runWhenOnline action: ran=false, retried after cleanup=false, message shown=false
  FAIL: willRerunWhenOnline action: ran=false, retried after cleanup=false, message shown=false
  FAIL: beforeWifiAction action: ran=false, retried after cleanup=false, message shown=false
  events: NetworkConnecting, NetworkDisconnected
  ```
  Control: the same actions issued after cleanup ends each start a new attempt, and all four checks pass (temp copy, not committed).
- **Suggested fix:** while `cleanup` is set, keep the callbacks (as `manual_callbacks` does for a manual connection). Start a new `request()` from `disconnected()` once the radio is off, or at least show the stock "A previous connection attempt is still ongoing" notice and return `false` from `whenOnline`, so the caller isn't told it will be rerun. Risk: medium. This is protected Wi-Fi code. Starting a request right after a failed one powers the radio straight back up, so limit it to callers that asked during the window and leave background restores alone.

### 🟡 E19 · CONFIRMED · edge case · 🌿 Fern interface and app · USB batch tool: a torn `git-rev` write is reported as an identity change; the printed rollback fails


- **Where:** `recovery/kobo-batch-transfer.py`:
  - `:487-498` `check_identity`, called first in `rollback` (`:1323`), `compare_installed` (`:1252`) and `compare_restored` (`:1416`)
  - `:1326-1334` the torn-file (`UNKNOWN_LIVE`) check, which this case never reaches
  - `:1611-1632` `install_next_steps`
  - `:1635-1640` `gone_steps`

  Fern's code. The `shipped` exception was added in.
- **Trigger:** a batch that ships `.adds/koreader/git-rev`, for example a KOReader upgrade. `docs/usb.md:83` names this case, and the host test `test_ra_batch_that_ships_git_rev` covers its clean path. The write of `git-rev` stops partway:
  - an I/O error;
  - a cable pull between `write` and `truncate` in `put_file` (`:988-989`) when the old file is longer than the new one;
  - any torn write the docstring at `:977` admits ("A write that stops partway leaves a torn file; preimages, readback and rollback cover that").
- **Evidence:**
  ```python
  # check_identity, :487-498
  live_rev = rev_signature(volume)
  shipped = planned["desired"].get(str(GIT_REV), {}).get("sha256")
  if live_rev not in (recorded_rev, shipped):
      change["koreader_git_rev"] = {...}
  ...
  require(accept_change, "The device identity changed since install (...: firmware or KOReader update, or a different device). Pass --accept-identity-change ...")
  ```
  ```python
  # install_next_steps, :1624
  if UNKNOWN_LIVE in str(receipt.get("auto_rollback")):
      ... command("rollback", ..., "--force")
  return lines + [... command("rollback", batch_dir, volume, fake)]
  ```
  - A torn `git-rev` hashes to neither the recorded nor the shipped value, so `check_identity` refuses before rollback's `UNKNOWN_LIVE` check runs.
  - The auto-rollback text therefore never contains `UNKNOWN_LIVE`, and the next step printed is a plain `rollback`.
  - `docs/usb.md:100` promises otherwise: "After a cable pull or a torn write … Rollback then refuses and names the file with its live, original and installed hashes until `--force` is given. When the auto-rollback was refused for this reason, the printed next step is the `rollback --force` command." For this file the tool breaks that contract.
  - `gone_steps` (`:1638`) also says rollback "accepts files already restored, still installed or missing". That holds, but a torn file still needs two flags here.
- **Reproduction:** `tests/bug-hunt/pass2-torn-git-rev.py` (now `tests/tools/usb-batch-transfer.py`), run with `TMPDIR=<worktree>/private/agent/bug-hunt-tmp python3 -B tests/bug-hunt/pass2-torn-git-rev.py`. It uses the fixture from `tests/kobo-batch-transfer-test.py` on a fake volume only. The hook writes the new, shorter `git-rev` without truncating it (`v2026.07.1\n` becomes `v2026.09\n1\n`), then raises `EIO`. **Result: FAILED (2 failures), as expected on today's code.**
  - `test_torn_shipped_git_rev_is_a_torn_file_not_an_identity_change`:
    - Auto-rollback gives `failed: TransferError: The device identity changed since install (koreader_git_rev: firmware or KOReader update, or a different device)…`.
    - The printed next step is a plain `rollback … --volume … --fake-volume`.
  - `test_rollback_after_reconnect_names_the_torn_file`: a plain `rollback` (the `gone_steps` path) reports the identity change, not `UNKNOWN_LIVE`.
  - Walking the same steps by hand on the fixture, outside the test file:

    | Command | Result |
    |---|---|
    | `verify` | identity error |
    | `rollback` | exit 1, identity error |
    | `rollback --accept-identity-change` | exit 1, `UNKNOWN_LIVE … pass --force` |
    | `rollback --accept-identity-change --force` | exit 0; `git-rev` is back to `v2026.07.1\n` and the volume equals its initial snapshot |
- **Disproof attempts:**
  - Each error names the next flag, so the operator is not stuck: the "loop" in the reviewer's title is a two-step detour, not an endless one.
  - Nothing is lost: the torn bytes go to `displaced-*`.
  - The rollback receipt does record a false `identity_change`.
  - The bug is still real: the printed command fails, the diagnosis ("firmware or KOReader update, or a different device") is wrong, and the documented contract is broken. It needs a batch that ships `git-rev` plus a torn write of that small file, which is rare, hence Edge case rather than Wrong behavior.
- **Severity:** Edge case. The reviewer said Minor; I raise it because a documented recovery contract of the tool that writes to the device fails, even though the trigger is rare and there is no data loss.
- **Suggested fix:** in `check_identity`, when the plan ships `git-rev`, do not record a `koreader_git_rev` change for a live hash that matches neither value. Leave it to the per-file check, which already lists `git-rev` in `preimage["files"]` and reports it under `UNKNOWN_LIVE`. That restores the documented `--force` next step.
  - **Risk:** low. This only narrows identity checking for batches that replace `git-rev` themselves. In that case the `.kobo/version` check and the serial/model guard still identify the device. A real KOReader update after such an install would then show up as `UNKNOWN_LIVE` instead of an identity change, which is still a refusal.
  - **Alternative:** teach `install_next_steps` and `gone_steps` to add `--accept-identity-change --force` in this case. That is a wider change and keeps the wrong diagnosis.
  - Add the reproduction as a host test.

### 🟡 E20 · PLAUSIBLE · edge case · 🌿 Fern interface and app · A server bookmark with a null field is treated as a network failure, so the book never syncs


- **Where:** `StorytellerBookSync.lua:42-65` (built), `validLocator` and `readRemote`, from `patches/storyteller-book-sync.patch:47-56`. Callers: `compare` `:100-104`, `close` `:377`, `suspendWork` `:311-312`.
- **Trigger:** the server's stored locator for the book is valid JSON but fails `validLocator`. That happens when `locations.fragments` or `locations.totalProgression` is JSON `null`, or when `locations` is missing (or not an object).
- **Evidence:**
  - **`null` decodes to a function.** On the device, `require("json")` is LuaJSON (`common/json.lua` in the stock tree). Its default decode mode maps `null` to `json.util.null`, which is a function (`common/json/decode/others.lua:22-26`; `common/json/util.lua:74-76`; `decode.lua:148`: the default mode is used when none is given). `StorytellerApi.lua:72` calls `JSON.decode(content)` with no mode.
  - **The validator rejects it.** `type(fragments) == "table"` and `type(totalProgression) == "number"` both fail for a function, and a missing `locations` fails `type(locator.locations) ~= "table"`. `readRemote` then logs and returns `nil, 200`. That is the same result as a network error.
  - **Effect.** `compare` creates no session. "Sync now" reports "Could not check Storyteller. Check Wi-Fi and the book link." With no session, `close` and the sleep paths never write. The Kobo can't record its position for this book until another client replaces the bookmark.
- **Reachability:** not shown.
  - The server stores whatever client JSON it receives. The Storyteller server's position route casts `request.json()` to `Position` with no validation. `upsertPosition` stores `JSON.stringify(locator)` (`kobo-bookmark-v2-position-db.ts`), which keeps explicit `null`s, and GET returns the parsed value. The server type marks `locations` optional (`locations?: ReadiumLocation`).
  - So a client that posts `null` fields, or a locator without `locations`, makes the server return them.
  - I found no local evidence that any real Storyteller client or the server's v3-to-v2 conversion (`locatorFromReferences`, not available locally) produces such a locator.
  - This plugin's own `LocatorHelper.buildCurrentLocator` always writes `locations`, never `null`. Fern's docs and fixtures don't cover it.
  - No network calls were made. The mechanism is confirmed; real-world reachability is unproven, so the verdict is PLAUSIBLE.
- **Reproduction:** `tests/bug-hunt/pass4-null-bookmark-field.lua` (now `tests/sync/choice.lua`), exit 1. The GET response carries the real `json.util.null` loaded from the stock tree. The LuaJSON decoder itself can't run on the host because its `lpeg.so` is ARM.
  ```
  fragments null: readRemote code 200; Sync now shows: Could not check Storyteller. Check Wi-Fi and the book link.
  FAIL: fragments null: a 200 bookmark is read as a server position, not a Wi-Fi failure
  totalProgression null: readRemote code 200; Sync now shows: Could not check Storyteller. Check Wi-Fi and the book link.
  FAIL: totalProgression null: …
  no locations: readRemote code 200; Sync now shows: Could not check Storyteller. Check Wi-Fi and the book link.
  FAIL: no locations: …
  ```
- **Suggested fix:**
  1. Before validating, replace `require("json").util.null` with `nil` inside `locator.locations`.
  2. For a 2xx bookmark that still can't be used, return a result that means "server position unknown" (keep its `timestamp`), not `nil`. Then offer Keep Kobo or the conditional write against that timestamp, and log the shape.
  - **Risk:** low for step 1. Step 2 changes what `describe` and `matchesScreen` see (`describe` already handles a missing progression), so it needs a host test for each shape.

## ⚪ Minor

### ⚪ M1 · CONFIRMED · minor · 🎧 Audiobook player · Volume debounce never cancels, so spaced presses restart audio repeatedly


- **Source:** B-4.
- **Where:** `audiobookplayer.lua:2696-2702` (upstream lines). Reached from Fern's `pagebuttons.lua:133-134` (page key → `_applyVolume`). Each apply calls `MediaEngine:setVolume`, which forces a seek-restart, `mediaengine.lua:4337-4348` (Fern's).
- **Trigger:** several volume steps less than 0.6 s apart, but more than about 0.1 s apart, while narration plays.
- **Evidence:**
  ```lua
  if self._vol_apply_timer then UIManager:unschedule(self._vol_apply_timer) end
  self._vol_apply_timer = UIManager:scheduleIn(0.6, function() ... self.on_volume(self.volume_pct) end)
  ```
  Stock `UIManager:scheduleIn` returns nothing (`uimanager.lua:335-340`), so `_vol_apply_timer` is always nil and no earlier apply is cancelled. Each apply that sees a new level restarts ffmpeg | paplay. `MediaEngine:setVolume` drops applies with an unchanged level (`mediaengine.lua:4312`), so presses packed tightly together cost less than the reviewer implied. The final volume is right.
- **Reproduction:** `tests/bug-hunt/audiobook-volume-debounce.lua <fork>` (now `forks/audiobook.koplugin/tests/kobo-volume-indicator.lua`). Result: **fails** (exit 1): "3 presses 0.5 s apart: 3 applies, 2 pipeline restarts, final level 70%" (expected 1 restart). It uses the real `AudiobookPlayer:_applyVolume` with a scheduler shaped like stock (no return value).
- **Suggested fix:** use the closure itself as the handle, as Fern already does for `_speed_timer` and `_sync_timer`: `local apply; apply = function() if self._vol_apply_timer ~= apply then return end; self._vol_apply_timer = nil; ... end; self._vol_apply_timer = apply; UIManager:scheduleIn(0.6, apply)`, and unschedule `apply`. **Risk:** low.

### ⚪ M2 · CONFIRMED · minor · 🎧 Audiobook player · With a sync offset set, pause and resume step the highlight forward then back


**Files and lines.** Tick with the offset: `mediasync.lua:2084-2089`. Without it: `pause()` `:1442-1447` (upstream), `resume()` `:1508`/`:1512` (Fern with upstream lines), `_reconcilePausedMark` `:1633` (Fern), `_followRepaintGuard` `:2133-2134` (Fern), and the paused branch of `refocusToCurrentSentence` `:3296-3300` (Fern).

**Trigger.** The reader has a non-zero `smil_sync_offset_ms`, set from the read-along mini bar's − / + buttons (`audiobookplayer.lua:2346-2349`, `mediasync.lua:2986-2993`, 100 ms a tap) or from the "Overlay sync offset" menu item (`main.lua:1367-1391`). They then pause near a cue boundary, or jump while paused (Back, Skip, chapter), and press Play. Chapter starts and cue-aligned seeks land exactly on a boundary, so with any positive offset a paused chapter jump followed by Play always shows the step back.

**Evidence.**
```lua
-- tick, mediasync.lua:2089
self:_updateHighlightAtTime(math.max(0, pos - lat - off))
-- pause, mediasync.lua:1442 · paused seek, :1633 · resume, :1508
local sent_idx = self:_findSentenceAtTime(pos)
```

**Reproduction.** `tests/bug-hunt/pass4-sync-offset-paused.lua` (now `forks/audiobook.koplugin/tests/kobo-sync-offset-paused.lua`), offset +0.5 s.
- "Pause within the offset after a cue boundary, then Play": FAIL. The highlight paint order is `a1 a2 a1 a2`: pause moved a1 → a2, and Play stepped back to a1 and forward again.
- "Paused chapter or Back jump to a cue start, then Play": FAIL. The paint order is `a1 a2 a5 a4 a5`.
- Control at offset 0: 2 of 2 pass.
- Each step is an extra e-ink repaint of the highlight.

**Severity.** Minor. The default offset is 0, the step is one cue, and it lasts at most the offset.

**Suggested fix.** Add one helper, for example `MediaSync:_heardPosition(pos)` returning `math.max(0, pos - (engine.position_latency_s or 0) - offset)`, and use it in the tick, `pause`, `resume`, `_reconcilePausedMark`, `_followRepaintGuard` and the paused branch of `refocusToCurrentSentence`. Seek targets stay raw audio times. Risk: low. Check that `_followRepaintGuard` still matches the group the tick painted.

---

### ⚪ M3 · PLAUSIBLE · minor · 🎧 Audiobook player · The audio clock log in `/tmp` grows for the whole stream


- **Sources:** A-4 (minor), B-5 (edge case). Kept at minor: the cost is RAM in tmpfs; filling `/tmp` would need a very small `/tmp`, which nobody has shown.
- **Where:** `mediaengine.lua:1928-1936` (Fern's): `paplay --verbose … 2>/tmp/koreader-pulse-time-<gen>`; read by `pulsePosition` `:4005-4017` (tail 512 bytes); removed only at `:1933` (new stream), `:3342` (`releasePausedPulse`) and `:3527` (`stop`).
- **Trigger:** one long stream with no seek, speed or volume change, part change or paused release. An example is a multi-hour single-file m4b from Storyteller Home played straight through. A pause that is not released (SIGSTOP) keeps the same file.
- **Evidence:** nothing truncates or bounds the file while the stream plays. The growth rate comes from upstream PulseAudio `pacat.c` (verbose timer `TIME_EVENT_USEC` = 50 ms, one `Time: … sec; Latency: … usec.        \r` status per tick, matching the format in `tests/reading/pulse-clock.lua`). It was not measured on the device's `paplay` build, which is why the verdict is PLAUSIBLE, not CONFIRMED.
- **Reproduction:** `tests/bug-hunt/audiobook-pulse-clock-growth.lua <fork> <empty tmp dir>` (now `tests/reproductions/read-along-clock-file.lua`). Result: **fails** (exit 1): "after 10 simulated minutes: clock file 572 KB … (~3.4 MB per hour)". It feeds paplay-format output at the upstream rate while the real `getPosition()` polls each second. The position stays correct; only the size is unbounded. The test proves the missing bound, not the device's write rate.
- **Device check (not run):** after 30 minutes of uninterrupted narration, `ls -l /tmp/koreader-pulse-time-*` and `df -k /tmp`.
- **Suggested fix:** open the log with `2>>` (O_APPEND), and have `pulsePosition` truncate it (`io.open(path, "w"):close()`) once it passes about 64–256 KB. With append mode, paplay's next write lands at the new end. **Risk:** low to medium. It touches the protected audio-clock path: a truncation between a write and the tail read could drop one sample, but `clock.last` keeps the previous value. Check on the device.

---

### ⚪ M4 · CONFIRMED · minor · 📄 Page layout renderer · Every page/scroll view switch now fully re-renders the book


- **Source:** B5 (reviewer b).
- **Where:** `src/lvdocview.cpp:3111` `m_doc->setDocFlag(DOC_FLAG_SCROLL_VIEW, m_view_mode == DVM_SCROLL);` before `m_doc->render(...)`. Upstream `checkRenderContext` compares `_docFlags` (`lvtinydom.cpp:19147`), and `calcStyleHash` mixes in `docFlags` (`lvtinydom.cpp:18444`).
- **Trigger:** switching between page and continuous view on any CRE document, including books with no Storyteller markup and with the style tweak off.
- **Reproduction:** `tests/bug-hunt/pagination-view-switch-rerender.sh` → **FAIL (exit 1)**. A 300-paragraph document with no markup and no hint, loaded once and then switched four times: full renders **stock = 1, fork = 5** (counted through `LVDocViewCallback::OnFormatStart`).
- **Severity note:** no wrong output, only cost. On the device a long book's full re-render takes seconds, and the disk cache is marked stale. With KOReader's partial re-rendering the work is spread out, but it still happens. View switches are rare for read-along users, so it stays minor.
- **Fix:** let the view mode take part in the render context only when it can change the layout. For example, set `DOC_FLAG_SCROLL_VIEW` only when the stylesheet uses `keep-inline-sentence`, or only when the last render flagged a cue.
  **Risk:** low, as long as a document that uses the hint still re-renders on a switch (needed: page mode and scroll mode lay out differently).

### ⚪ M5 · CONFIRMED · minor · 🌿 Fern interface and app · Host test `kobo-menu-audio-rows` ignores `AUDIOBOOK_FORK` (test only)


- **Sources:** a-3. Reviewer b reported the same false failure in its Host tests section, citing line 38; the line is 37.
- **File:line:** `tests/kobo-menu-audio-rows.lua:37` (Fern).
- **Evidence:** `local fork = root .. "/forks/audiobook.koplugin"`. The runner resolves the fork as `FORK=${AUDIOBOOK_FORK:-$REPO/forks/audiobook.koplugin}` (`tests/run-host.sh:77`) and documents `AUDIOBOOK_FORK` in its header. This test gets only `{repo} {stock}` (its `-- run-host:` line), so it never sees that variable.
- **Trigger:** running the host suite from any checkout without `forks/`: a scratch worktree, or a delegate setup.
- **Effect:** a false FAIL in the host suite. There is no device or product effect, and the maintainer's runs from the main checkout pass. That keeps it at minor.
- **Reproduction:** now a case of `tests/panel/audio.lua`, "a plugin installed elsewhere brings its rows", which passes. The script it replaces ran the test from the worktree with `AUDIOBOOK_FORK` set. **FAIL**, exit 1: `FAIL: Audio tab order, got Speed | Sleep timer | Chapters | …`, then `attempt to index local 'row' (a nil value)` at line 138.
- **Suggested fix:** `local fork = os.getenv("AUDIOBOOK_FORK") or (root .. "/forks/audiobook.koplugin")`. Alternatively, add a `{fork}` placeholder to the test's `-- run-host:` line, which makes the runner skip it when no fork is available.
- **Fix risk:** none to the product.

### ⚪ M6 · CONFIRMED · minor · 🌿 Fern interface and app · Theme & colors still describes the removed Soft level and the old Medium default


- **Where:** `patches/kobo-theme-menu.lua`:
  - `:854`, the caption of "Restore the default look"
  - `:649`, the grayscale note on the Intensity page

  Fern's code, from. Both strings were copied from the approved preview `docs/menu-redesign/theme.html:307,314` ().
- **Trigger:**
  - Restore caption: change any theme setting (for example Intensity to Medium) so the "Restore the default look" row appears, then read its caption and tap it.
  - Grayscale note: open Settings › Theme & colors › Intensity ("Compare levels ›").
- **Evidence:**
  ```lua
  -- kobo-theme-menu.lua:847-855
  if not Theme.isDefault() then
      rows[#rows + 1] = captioned({ text = _("Restore the default look"), ...
          callback = function(panel) ... if Theme.reset() then ... end end,
      }, _("Sage, Medium, everywhere"), true)
  -- :649
  rows[#rows + 1] = note(_("In grayscale the press darkens 6, 10, 15 or 20 percent, following this level."))
  ```
  ```lua
  -- KoboTheme.lua:99-106, 236-237, 382-388
  Theme.levels = { {id="medium", gray=10}, {id="strong", gray=15}, {id="vivid", gray=20} }
  Theme.defaults = { palette = "sage", intensity = "strong", press = "everywhere", ... }
  function Theme.reset() ... for name in pairs(Theme.defaults) do write(PREFIX .. name, nil) end ...
  ```
- **History and docs (shipped behavior vs. text):**
  - Commit ("Make Strong the default theme intensity and drop Soft", 2026-12-09) changed `Theme.defaults` and `Theme.levels` and updated `docs/menu-redesign/theme-notes.md`: "The default intensity is Strong … The Soft level was removed". It did not touch `kobo-theme-menu.lua`.
  - `STATE.md:19` lists "saved Soft becomes Strong" among the standing small choices.
  - The intended default is Strong with three levels; the strings are left over from the approved preview, written before that decision. `theme.html` still shows the old text, but it is a preview from before the change, and the notes doc supersedes it.
- **Is it more than wording?**
  - **Caption:** yes. It tells the user what the control will do, and the control does something else. A user on Medium who taps Restore expecting "Sage, Medium" gets Strong.
  - **Grayscale note:** it lists four amounts under three level rows, one of them for a level that no longer exists. That is a stale statement about the controls directly above it, not a matter of taste. It does not change any behavior.
  - Hence Minor for both.
- **Reproduction:** `tests/bug-hunt/pass2-theme-default-text.lua`, run with `luajit tests/bug-hunt/pass2-theme-default-text.lua patches` using the pinned LuaJIT 2.1. It uses the same stubs as `tests/kobo-theme.lua` (now `tests/panel/theme.lua`), builds the real Theme & colors menu, sets Medium, reads the Restore row's `kobo_caption` and taps it. It then compares the note's numbers with `Theme.levels[*].gray`. **Result: FAILED 2, exit 1, as expected on today's code:**
  - `caption "Sage, Medium, everywhere", intensity after Restore: Strong`, so the check "the Restore caption names the intensity Restore gives (Strong)" fails.
  - `note lists 6, 10, 15, 20; Theme.levels gray is 10, 15, 20`, so the check "the grayscale note lists exactly the levels' press darkening" fails.
- **Severity:** Minor (agrees with the reviewer).
- **Suggested fix:**
  - Build the caption from `Theme.palettes[Theme.defaults.palette].name`, `Theme.level[Theme.defaults.intensity].name` and the default scope's name, or simply use `_("Sage, Strong, everywhere")`.
  - Build the note from `Theme.levels` (`T(_("… darkens %1 percent …"), …)`), or use `_("… darkens 10, 15 or 20 percent …")`.
  - Optionally refresh the stale header comment `KoboTheme.lua:10-11` ("the defaults reproduce the look from before this module exactly"). It is only a comment, not part of the bug.
  - **Risk:** very low. Text only; translations would need the new strings. Check the render harness for caption width if the generated form is longer.

---

### ⚪ M7 · CONFIRMED · minor · 🌿 Fern interface and app · The status-bar Wi-Fi popup's Disconnect doesn't leave the access point


- **Verdict:** CONFIRMED. This is a Fern defect, not stock behavior. Stock's network picker disconnects through `NetworkItem:disconnect()` (`networksetting.lua:252-266`, stock). It passes a `getNetworkList()` entry, which carries `wpa_supplicant_id` (`wpa_supplicant.lua:68`), so `REMOVE_NETWORK` is sent and wpa_supplicant disassociates, and then it calls `releaseIP`. Fern's popup passes `getCurrentNetwork()`'s `{ id, ssid, bssid }` instead (from lj-wpaclient's `getConnectedNetwork`, upstream `wpaclient.lua:324-339`). `disconnectNetwork` begins `if not network.wpa_supplicant_id then return end` (shipped `wpa_supplicant.lua:191-192`, unchanged by Fern), so it returns nothing. The popup treats `nil, nil` as success and only releases the lease.
- **User-visible effect on the Kobo:** the radio stays on in both stock and Fern. The difference is that Fern's Kobo stays associated with the access point (wpa_supplicant `COMPLETED`), with no address. The popup row then reads "Associated · No local network address" with a "Connect" button instead of "Not connected", and the router still lists the Kobo as a connected client. Because there is no address, network use stops, so this is wrong behavior in a minor form rather than a functional leak.
- **File:line:** `patches/KoboStatusPopups.lua:237-250` (`wifiDisconnect`), shown at `:255-267`.
- **Trigger:** Wi-Fi connected → status-bar Wi-Fi popup → "Disconnect".
- **Evidence:**
  ```lua
  local network = Network:getCurrentNetwork()
  if network then
      local ok, err = Network:disconnectNetwork(network)   -- returns nothing: no wpa_supplicant_id
      if ok == false or err then
          ...
      else
          Network:releaseIP()
  ```
- **Reproduction:** `tests/bug-hunt/pass3-wifi-popup-disconnect.lua`. It builds the shipped `wpa_supplicant.lua` (stock plus quiet-wake) over stock `lj-wpaclient/wpaclient.lua`, with a fake `wpa_ctrl` that reports `wpa_state=COMPLETED`, `id=0`. `wifiDisconnect()` is extracted verbatim from `patches/KoboStatusPopups.lua`. Result **FAIL**, with the control passing:
  ```
  OK:   control: a getNetworkList entry (wpa_supplicant_id) sends REMOVE_NETWORK 0
  getCurrentNetwork(): id=0 ssid=home wpa_supplicant_id=nil
  after Disconnect: failure=nil, releaseIP calls=1, events=NetworkDisconnected, commands=STATUS,STATUS,STATUS
  FAIL: Disconnect tells wpa_supplicant to drop the network (REMOVE_NETWORK)
  FAIL: after Disconnect the Kobo is no longer associated (associated with: home)
  ```
- **Suggested fix:** call `Network:disconnectNetwork({ wpa_supplicant_id = network.id, ssid = network.ssid })`, which matches what stock's picker sends. Risk: low, but check one thing on the device. After `REMOVE_NETWORK`, the popup's "Connect" (`wifiConnect` → `enableWifi`) must re-add the saved network through the stock reconnect path, as it does after the stock picker's Disconnect. Renaming the action does not fix the association, so it is not recommended.

---

### ⚪ M8 · CONFIRMED · minor · 🌿 Fern interface and app · A new sign-in orphans hidden partial downloads that still use disk space


- **Where:** `patches/storyteller-home/StorytellerHome.lua:145` (account key `sha256(server_url .. "\0" .. auth_token)`) and `:706` (the partial name includes `state.key:sub(1, 12)`). Other relevant lines:
  - `:64-74` (`clearJob` keeps a download's partial unless `discard_partial` is set)
  - `:133-135` (`stopWorkers` keeps it)
  - `StorytellerHomeTransport.lua:455-461` (a failed transfer with a valid checkpoint keeps it)
- **Trigger:**
  1. A download is interrupted while it holds a resume checkpoint: a network drop, KOReader quitting (`Home.stopWorkers`), or a 401 after the session expired.
  2. The user signs in again. Device authorization stores a new `access_token` (`StorytellerAuth.lua:136`), so the account key changes.
- **Evidence:**
  ```lua
  local key = sha256(settings.server_url .. "\0" .. settings.auth_token)            -- :145
  local partial = folder .. "/.storyteller-" .. book.uuid .. "-" .. state.key:sub(1, 12) .. ".part"   -- :706
  local previous = lfs.attributes(partial .. ".resume", "mode") == "file" and (lfs.attributes(partial, "size") or 0) or 0
  local remaining = math.max(0, book.file_size - previous)
  if free and free < reserved + remaining + 24 * 1024 * 1024 then
      announce(_("There is not enough space to download this book."))
  ```
  - The new key gives a new partial name, so the old checkpoint isn't found and the download restarts from zero.
  - Nothing removes `.storyteller-<uuid>-<oldkey>.part` or its `.resume` again. The only removals are the job's own partial on cancel, on discard and after publishing.
  - KOReader's file chooser hides dot files unless "Show hidden files" is on (`frontend/ui/widget/filechooser.lua:118`), so by default the user can't see or delete them.
  - The orphan still uses disk space. For a large readaloud or audiobook, `free` can fall below `remaining + 24 MiB` and the book is refused, while most of it sits hidden in the same folder.
  - The old `cache/storyteller-home/<oldkey>/` folder (catalog and covers) is also left behind, which is minor.
- **Not a duplicate:** F1 is about Home's settings read. No known finding covers Home's partial-download naming.
- **Reproduction:** `tests/bug-hunt/pass4-relogin-orphan-partial.lua` (now `tests/sync/home-account.lua`), exit 1. It loads `StorytellerHome.lua` with stubs over an in-memory folder whose free space is a 140 MiB capacity minus the files in it. A 100 MiB download is started and then stopped by `Home.stopWorkers()` at 90 MiB. The user signs in again with a new token and taps the book.
  ```
  interrupted partial: /Books/.storyteller-…-0001-enonekotdila.part
  after a new login: There is not enough space to download this book.; new partial none; old partial still on disk
  FAIL: the download starts after a new login (shown: There is not enough space to download this book.)
  FAIL: the earlier hidden partial is reused or removed
  ```
  The control (the same script with the same token) resumes from the checkpoint and starts the download.
- **Severity:** minor. It needs an interrupted download followed by a new sign-in, the cost is disk space, and the space refusal needs a nearly full device.
- **Suggested fix:** derive the partial name from the server and book only, for example `sha256(server_url)`, without the token. The resume metadata (strong ETag plus SHA-256, checked on 206) already ties the bytes to the server file. Alternatively, when a download starts, remove `.storyteller-<uuid>-*.part{,.resume,.resume.tmp}` files whose key doesn't match.
  - **Risk:** low. A running job in the old account state could share the same name for a moment after a change of account. `startJob` keys jobs per state, so either guard the name against an active job in another state, or keep the key and clean up instead.

### ⚪ M9 · CONFIRMED · minor · 🌿 Fern interface and app · “Sync now” does nothing visible while a Keep Kobo check runs


- **Where:** `StorytellerBookSync.lua:97` (built), from `storyteller-keep-kobo-responsive-v2.patch:20`. Menu path: `main.lua:170-174` "Sync now" calls `sync()` (`:257-259`), which calls `book_sync:compare(true)`.
- **Trigger:** the user taps Keep Kobo, then opens the menu and taps **Sync now** while the worker runs. The check can take up to 12 s and the write up to 22 s; it is usually a second or two.
- **Evidence:**
  ```lua
  function BookSync:compare(show_errors)
      if self.closed or self.dialog or self.keep_kobo_job then return end
  ```
  - `show_errors` is the menu's request for feedback, and every other outcome of `compare(true)` shows a notice. During a Keep Kobo job, the tap produces nothing until the job reports on its own.
  - When the early return is caused by `self.dialog` instead, the dialog is already on screen, so only the job case is silent.
- **Reproduction:** `tests/bug-hunt/pass4-sync-now-during-keep-kobo.lua` (now `tests/sync/panel-worker.lua`), exit 1. Keep Kobo is tapped with a 1.5 s forked check, then `compare(true)` runs while the check is pending.
  ```
  FAIL: Sync now during Keep Kobo shows a notice (shown: nothing)
  Keep Kobo then reported: Kobo position saved to Storyteller.
  ```
- **Severity:** minor. The pending job reports its outcome a little later, and nothing is lost.
- **Suggested fix:** in `compare`, when `show_errors` is set and `keep_kobo_job` is pending, show a short notice such as "Saving the Kobo position to Storyteller…" before returning.
  - **Risk:** negligible. It changes UI only, on a path that already returns.

---


# 🗂️ Appendix · Rejected findings

Each was disproved by its verifier; the reason is in the entry.

### ❌ X1 · REJECTED · Stale sentence breaks after switching to legacy render mode


- **Source:** B3 (reviewer b).
- **Claim:** a full re-render does not reset inline elements' render rects, so a `SENTENCE_STARTS_PAGE` seam from an enhanced render is applied at `src/lvrend.cpp:3401` after switching to Legacy (or after loading a cache written in an enhanced mode).
- **Why it's wrong:** block rendering flags are part of the style hash (`lvtinydom.cpp:18441`, `res = res * 31 + _renderBlockRenderingFlags`). A change therefore fails `checkRenderContext`. The full render path then drops styles and calls `getRootNode()->initNodeRendMethodRecursive()` (`lvtinydom.cpp:5635`). Partial re-render calls the same on the DocFragment (`:5436`). `updateRendMethod` runs `RenderRectAccessor fmt(node); fmt.clear(); fmt.push();` on every element (`lvtinydom.cpp:20300-20309`), inline spans included, so the seam flag is cleared. A cache written in enhanced mode and opened in legacy mode fails the same hash check and goes through the same path. A legacy render never sets the flag. Reviewer a reached the same conclusion under "Stale persisted flag".
- **Reproduction:** `tests/bug-hunt/pagination-legacy-stale-seam.sh` → **PASS (exit 0)**, evidence against the claim. In the enhanced render, cue 8 is moved by its seam (top y=432). After switching the same live document to legacy (flags 0), cue 8 is at y=405, identical to a fresh legacy render. The disk-cache reload was judged from the code above, not run.

---

### ❌ X2 · REJECTED · Offline “Sync now” then sleep throws away the sleep write


- **Verdict:** REJECTED. The finding quotes the `_onNetworkConnected` hunk from `storyteller-book-sync.patch:335`. The third sync patch, `storyteller-suspend-sync.patch:480`, replaces that line, and the shipped handler ignores a connection made while the sleep screen is up:
  ```lua
  -- shipped main.lua:374-381
  function StorytellerSync:_onNetworkConnected()
      logger.dbg("StorytellerSync: onNetworkConnected")
      if self.book_sync.active then
          -- A connection made for the sleep write must not open the choice on the sleep screen.
          if self.book_sync.waiting_for_wifi and not Device.screen_saver_mode then self.book_sync:open() end
  ```
  `SuspendSync:begin` (shipped `StorytellerSuspendSync.lua:158`) starts the bring-up only while `Device.screen_saver_mode` is set. `QuietWifi`'s success path broadcasts `NetworkConnected` and runs the sleep job's callback in the same poll (shipped `koboquietwifi.lua:279-280`). So while the device sleeps, the broadcast reaches the guard and `open()` is never called. The session is not replaced, the sleep write's result is applied, and no dialog is painted over the sleep screen.
- **Remaining variant (not a defect):** the user wakes the Kobo before the connection completes. Then `screen_saver_mode` is false when the broadcast arrives, and `open()` runs. By then `SuspendSync:onResume` has marked the job aborted, and `connected()` goes straight to `"off"` without writing (`StorytellerSuspendSync.lua:179-197`), so no sleep write is thrown away. The comparison that follows is the deferred check that the user's offline "Sync now" asked for, which is what `waiting_for_wifi` exists for. The wake-during-connection window itself is the known L-N2.
- **Severity:** none.
- **Reproduction:** none. The claimed path cannot be reached.

### ❌ X3 · REJECTED · Keep Kobo after waking offline fails and is not retried

**Since December 23, 2026,** the next save tries again: see [Keep Kobo until it is saved](../library-sync.md#-keep-kobo-until-it-is-saved). The verdict below is the hunt's.

- **Where:** `StorytellerBookSync.lua:215-218` (built). `main.lua` `_onNetworkConnected`, from `storyteller-suspend-sync.patch:480`.
- **What the code does:** the reviewer's mechanism is accurate.
  - The choice can stay open across sleep: nothing dismisses it on suspend, and `suspendCandidate` refuses while `self.dialog` is set.
  - If Wi-Fi is down when Keep Kobo is tapped, the user sees "Could not check Storyteller. The Kobo position was kept." and `session.remote` stays `nil`.
  - `waiting_for_wifi` was already cleared at open, so nothing reruns automatically when Wi-Fi returns.
- **Why rejected:** this is the documented offline behavior, not a defect.
  - `docs/library-sync.md:21` says: "Offline progress remains on the Kobo until positions can be compared online."
  - `:31` lists "Keep Kobo … with Wi-Fi off" as a device check whose expectation is only that the local page stays usable.
  - The notice tells the user the check failed and what was kept.
  - Recovery exists. "Sync now" re-offers the choice; if tapped while still offline, it sets `waiting_for_wifi` (`:99`) and reruns on connect. The next online open re-offers it too.
  - Sleep isn't specific to the finding: any Wi-Fi loss between the dialog and the tap behaves the same way.
  - An automatic retry would be a design change. The reviewer flagged this possibility too.
- **Not a duplicate:** C-N1 (offline Sync now, then sleep) is a different path. The trigger is also distinct from P4R1-1, but this one is rejected on design grounds.
- **Reproduction:** none written, since the finding is rejected.
