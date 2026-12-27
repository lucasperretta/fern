# 🧰 Support library for the Lua host tests

Shared setup for the Lua host tests: checks, stand-ins for the Kobo, and a few complete scenes. The files here are not tests, and nothing here checks Fern. `tests/support-library.lua` tests the library itself.

Stand-ins replace only what a computer lacks (the device, the clock, the log, fonts). Everything above them is the code of the pinned stock KOReader tree.

## 🚪 Load the library

The first line of a test depends on where the test is:

| Test | First line |
|---|---|
| `tests/name.lua` | `local T = dofile((arg[0]:match(".*/") or "./") .. "support/fern.lua")` |
| `tests/<area>/name.lua` | `local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")` |
| Audiobook Read-Along's `tests/name.lua` | `local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")` |

A test runs by hand with the LuaJIT that `tests/setup-host.sh` built. From the repo root that is `luajit tests/name.lua`; from another folder, give the path to the test from there.

| Input | Where it comes from |
|---|---|
| Stock KOReader | `KOREADER_STOCK`, else the tree `tests/setup-host.sh` made |
| `T.plugin()`, the Audiobook Read-Along tree under test | `AUDIOBOOK_FORK`, else `forks/audiobook.koplugin` |
| The pinned Storyteller Sync source, for `T.use("build")` | `STORYTELLERSYNC_SRC`, else the copy `tests/setup-host.sh` fetched (its commit `ef852ec`). Every build of Storyteller Sync needs it and compares each file with the SHA-256 in `patch-sets.lua`: another tree stops the test |
| The folder for temporary files | `TMPDIR`, else `/tmp`. A `TMPDIR` that is empty or that the test cannot write in fails the test |

## ✏️ A complete test

```lua
-- run-host:
-- covers: patches/2-fern-clock-format.lua
-- tier: everyday
-- A new install starts with the 12-hour clock. An existing one keeps its own.
local T = dofile((arg[0]:match(".*/") or "./") .. "support/fern.lua")

for _, case in ipairs({
    { "a new install", clock = true, changed = nil },
    { "an existing install", file = "file", clock = nil, changed = true },
}) do
    -- 1. The scene. A second call starts over.
    local k = T.koreader()
    -- 2. What only this case needs, before the patch loads.
    G_reader_settings.file = "/data/settings.reader.lua"
    require("libs/libkoreader-lfs").attributes = function() return case.file end
    -- 3. The patch, then what the reader does.
    T.patch("2-fern-clock-format")
    T.eq(k.settings.twelve_hour_clock, case.clock, case[1])
    G_reader_settings:flipTrue("twelve_hour_clock") -- the switch in Time and date
    T.patch("2-fern-clock-format") -- Fern starts again
    T.eq(k.settings.twelve_hour_clock, case.changed, case[1] .. ": the choice stays")
end
T.finish()
```

The first three lines are the header. `run-host:` lists the test's arguments (none here), `covers:` the files that select this test when they change, and `tier:` when it runs. `tests/run-host.sh --help` explains every header line. A run by hand ignores them.

`G_reader_settings` is stock's settings object. `k.settings` is the plain table behind it: read it in checks.

Keep the order: scene, stand-ins, patch, action, check. A patch keeps what it finds when it loads, so a stand-in that comes later is not seen. `T.koreader()` also comes before `T.use("widgets")` and `T.use("registry")`, because they belong to one scene.

With windows, act through the patch and look at what is shown:

```lua
local InfoMessage = require("ui/widget/infomessage")    -- after T.use("widgets")
k.ui.manager:show(InfoMessage:new{ text = "Offline" })
T.eq(#k.ui.windows(), 1, "one window")
T.check(k.ui.shown("Offline"), "it says so")
```

## 🙋 Ask for what the test needs

| Call | Gives |
|---|---|
| `T.koreader(options)` | settings, screen, device and UI manager. The options are listed at the top of `koreader.lua` |
| `T.use("widgets")` | sized text and icons, so stock's own buttons, dialogs and menus work; `class()` and `plain()` |
| `T.use("registry")` | the functions a patch registers for a plugin, run on request |
| `T.use("build")` | plugin and stock files with the source patches applied. The tests' only list of patches is in `patch-sets.lua` |
| `T.use("process")` | real child processes and real time |
| `T.use("running")` | whether a process, or any of a group, still runs. On Linux one that has ended doesn't, collected or not, which `kill -0` can't tell. On macOS a child of the test that has ended counts as running until the test collects it |
| `T.use("sync-world")` | a whole scene: an open book with Storyteller Sync and its server |
| `T.folder()`, `T.atexit(fn)` | an empty folder and a cleanup, both removed or run however the test ends |

Write the names in `T.patch("…")` and `T.use("…")` as plain strings. The runner reads them to find out which tests a change affects.

`T.use` looks in the `support/` folder beside the test first, then here. A file there with the name of one of these files replaces it, also for the library itself.

A second `T.koreader()` starts over. What a scene may change, and what happens to it:

| Changed by a scene | After the second `T.koreader()` |
|---|---|
| Stock's modules, `T.module()` stand-ins, the results of `T.use("widgets")`, `T.use("registry")`, a world or a file of the test's own `support/` | gone: they load again |
| Lua's own libraries, the methods of strings, `package.path`, `package.preload` and `package.loaders` | as before the first scene |
| `T.use("process")`: `usleep`, `now`, `waitpid`, `signal` and the others, `expected_error` | the library's own again, no expectation |
| `T.use("build").sets`: added sets, and the source, patches and offsets of the library's sets | as in `patch-sets.lua` |
| The functions in `T` | the library's own again |
| The reader settings, also those given as `settings` in the options | the scene has a copy, so the table given stays as it was |
| Global names Lua has, and the metatable of the globals | as before the first scene |
| Global names and fields of `T` that the test added, the counts, folders, cleanups and child processes | they stay: they belong to the test, not to a scene |

What is set before the first `T.koreader()` holds in the first scene. For a later one, set it after the call.

## ⏱️ Time and windows

The UI manager records plain tables such as `{ text = "Searching…" }` as windows. Pass `ui = "stock"` for stock's own UI manager with real widgets. Both have the same helpers:

| Helper | Does | Needs |
|---|---|---|
| `k.ui.tick()` | runs the tasks due now | nothing |
| `k.ui.advance(seconds)` | moves the clock and runs each task at its time | the scene's own clock: not with `now =` in the options |
| `k.ui.wait(done, seconds)` | lets real time pass until `done()` is true, and runs tasks when they fall due. Fails after `seconds`, or 10 | nothing. Real time also moves the scene's own clock. With `now =`, tasks fall due by that clock, so it has to move |
| `k.ui.reset()` | forgets windows, tasks, records, silent mode and repaints not made yet | nothing. Settings, stand-ins and the clock stay |

The clock (`k.clock`, in µs) starts at 1,000 seconds. It moves only with `advance`, `wait` and the scene's `usleep`. The stock UI manager's `getTime()` is the time of the last tick, and so is the recorder's.

## 🔁 Change a stand-in

- **A module**, before the patch loads: `T.module("ui/presets", { getPresets = function() return {} end })`.
- **One function**: assign it, as in `k.device.isKobo = function() return false end`.
- **A local that a patch keeps**: `T.upvalue(fn, "Device", stand_in)`. It is an error when the name is gone.
- **Source patches up to one step**: `T.use("build")("storyteller-sync", files, "storyteller-book-sync")`. Without the last argument the files are the ones that ship.
- **What stock's framebuffer has from the start**: set it, as in `k.screen.waveform_color_reagl = 1`. `screen.lua` lists these names.

## 🧩 What a stand-in knows

When a name is missing, the stand-in looks it up in stock's source. A function fails the test, even inside `pcall`. A field gives stock's value when that is written out, such as `true` or `5`, and fails the test when it is not. A capability (`yes` or `no`) answers as stock lists it. A name stock lacks too gives `nil`, as on the Kobo.

| Stand-in | A name stock has is one in |
|---|---|
| device | `frontend/device/kobo/device.lua` (the Kobo Libra Colour, then every Kobo), `frontend/device/generic/device.lua` |
| power device | `frontend/device/kobo/powerd.lua`, `frontend/device/generic/powerd.lua` |
| input | `frontend/device/input.lua` |
| screen | `ffi/framebuffer_mxcfb.lua`, `ffi/framebuffer_linux.lua`. What these leave to `ffi/framebuffer.lua` works: it is stock's own |
| UI manager (recorder) | `frontend/ui/uimanager.lua` |
| TextWidget | `frontend/ui/widget/textwidget.lua` |
| TextBoxWidget | `frontend/ui/widget/textboxwidget.lua`. InputContainer, which it extends, is stock's own |
| IconWidget | `frontend/ui/widget/iconwidget.lua`, `frontend/ui/widget/imagewidget.lua` |
| font, text renderer, image renderer | `frontend/ui/font.lua`, `rendertext.lua`, `renderimage.lua` |
| data storage, utf8proc | `datastorage.lua`, `ffi/utf8proc.lua` |
| file system | the functions of the C library, listed in `koreader.lua` |

A stand-in that extends a stock class answers with the class only what stock's own table leaves to it. So `k.screen:refreshWaitForLast()` fails the test: the Kobo's framebuffer waits there, and the class does nothing.

Only names in the table itself or written `function Name:…` and `Name.… =` count. A field that stock sets later, inside a function, gives `nil`, with one exception: what the Kobo's framebuffer sets when it starts fails the test. `screen.lua` lists those names with their lines in stock's source. `hasBGRFrameBuffer` of the device is one of them: stock asks the framebuffer.

The screen starts as stock starts it on the Kobo Libra Colour, with the scene's settings for Night mode, rotation, DPI and dithering. Night mode inverts in hardware there: `k.screen:getHWNightmode()` says so, and the picture in memory (`k.screen.bb`) stays as it is.

## 👶 Child processes

- Only the test itself ends the test. A child never runs its cleanups, removes its folders or prints a result line. `T.finish()` in a child is a failure.
- A check that fails in a child fails the test. Checks that pass there are not counted.
- An error that ends a child fails the test. Stock only logs it, so a test about such an error says which one before it starts the child: `T.use("process").expected_error = "no connection"`. The text has to be in the error's own message, without the `file:line:` that Lua puts before it. What a child sets there does not count for itself.
- `os.exit()` in a child only ends the child. An exit status other than 0 fails the test.
- A signal that ends a child fails the test, unless the test asked for it with `terminateSubProcess`.
- A process that ends, the test or a child, first collects the children it started. They get a moment (0.2 s, or 0.05 s in a child), then they are stopped, and what they had not checked yet does not count. Wait for a child whose result matters, and put a process that may end right before the test's last line into a group of its own.
- A child that cannot be stopped within 2 s fails the test. `P.signal`, replaced in a test, returns `false` when it could not send the signal.
- Only the test removes folders. Call `T.folder()` once in the test before a child calls it.

## 🚨 Read a failure

```
FAIL tests/reading/dictionary.lua:198: offline: the row says so: expected "Offline · Connect", got nil
75 checks, 1 failures
```

- `T.check` and `T.eq` count and go on. Use `assert` only for a step the rest depends on.
- The result line comes last, however the test ends. The exit status is 0 only when no check failed.
- `FAIL no check ran`: the test checked nothing.
- `FAIL the test ended before T.finish()`: an error, an early `os.exit` or a missing `T.finish()`. It counts as one more failure.
- `FAIL …: the device stand-in has no setupChargingLED, stock has one`: add the function in the test.
- `FAIL …: the screen stand-in has no waveform_color_reagl, stock sets one at start (…)`: set it in the test. The line in stock's source says to what.
- `FAIL …: an error ended the child process: …`, `… the child process ended with exit status 7`, `… signal 15 ended the child process`, `… child process 123 could not be stopped`: see above. The line is the one that started the child.
- `FAIL a child process ran on to the end of the test`: a child forked without `T.use("process")` came back from its function.
- `FAIL TMPDIR is not a folder this test can write in: …`: no test ran.
- `FAIL cleaning up: …`, `FAIL cannot remove …`, `FAIL a cleanup called os.exit()`: the checks ran, the cleanup did not work. The other cleanups still run.
- `….patch does not apply cleanly in the set …`: a source patch no longer fits, or is in the source already. `hunk 3 is 7 lines off, not 0`: it fits at another line than in the pinned source. Make the patch again, or, when the release builds from it as it is, put the offset on record in `patch-sets.lua`.
- `….patch has 9 hunks for …, and patch-sets.lua has offsets for 10`: the patch lost or gained a hunk. If that is right, change the record.
- `….patch creates …, and the source has it already`, `"…" does not name a file inside the build folder`: the patch, or the list of files, is wrong. When the name is from a patch, the patch comes first.

## 🚧 Limits

- **A stopped child's own children** are stopped too, and a check that failed in one of them counts. How one of them ended before that is not seen: an exit status or a signal there does not fail the test. Let the child end by itself when that matters.
- **A second `T.koreader()`** does not undo a metatable set on one of Lua's libraries (such as `os`) or a Lua global that was deleted (such as `pairs`). C types and functions declared with `ffi.cdef` stay declared, so that modules can load again.

## 📏 Rules

1. No checks about Fern in this folder. It may only refuse impossible requests.
2. Something moves in when a third test needs it, and out when fewer than two do.
3. No test loads another test. A shared scene becomes a world file, like `sync-world.lua`.
4. No switches for one test. The test overrides what it needs.
5. Stock's own code is better than a stand-in. A stand-in that imitates stock needs a step in `tests/support-library.lua`.
6. A world builds a scene and returns it. It never runs steps and never checks.
7. About 100 lines for a general file and 350 for a world. Past that, split it or question it.
8. A change here can break any test that uses the changed file, so run them all: `python3 tests/run_host.py --for tests/support/ui.lua`. The runner follows `T.use("…")` and `T.patch("…")`, also from one support file to the next.
9. Change the general files by adding, never by renaming: the Audiobook Read-Along tests use them from another repository.

Keep in the test what it is about: the flow copied from stock on purpose, the replies that define a case, deliberate oddities (with a comment) and every expected value.
