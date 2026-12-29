-- run-host: {repo}
-- covers: tests/support/** patches/*.patch patches/2-fern-clock-format.lua release/build-release.py
-- tier: tools
-- Host test for tests/support, the library the Lua host tests share. It does not load the library
-- itself: a broken one would check itself. Small tests run on a copy, each in its own process, and
-- this file compares what they print and their exit status with values written out here.
local lua, here = arg[-1], arg[0]:match(".*/") or "./"
local checks, failures = 0, 0
local function check(ok, message)
    checks = checks + 1
    if not ok then failures = failures + 1; print("FAIL " .. message) end
end
local function eq(got, want, message)
    check(got == want, ("%s:\n  expected %s\n  got      %s"):format(message, (tostring(want):gsub("\n", "\n           ")),
        (tostring(got):gsub("\n", "\n           "))))
end
local function quote(text) return "'" .. text:gsub("'", "'\\''") .. "'" end
local function shell(command)
    local pipe = io.popen(command); local out = pipe:read("*a"); pipe:close()
    return out
end
local function read(path) local f = assert(io.open(path)); local text = f:read("*a"); f:close(); return text end
local repo = shell("cd " .. quote(here .. "..") .. " && pwd -P"):gsub("\n$", "")
local folder = shell('cd "${TMPDIR:-/tmp}" && mktemp -d "$PWD/support-library.XXXXXX"'):gsub("\n$", "")
local fern = shell("cd " .. quote(folder) .. " && pwd -P"):gsub("\n$", "") .. "/fern"
local function write(path, text) local f = assert(io.open(fern .. "/" .. path, "w")); f:write(text); f:close() end

local LOAD = 'local T = dofile((arg[0]:match(".*/") or "./") .. "support/fern.lua")\n'
-- What a test with this body prints, its exit status, and what it leaves in TMPDIR. Its first line loads
-- the library, so the body starts on line 2. options: env, input (a command), file (in the copy), load, from (the
-- folder it starts in), path (the file as named from there).
local function run(body, options)
    options = options or {}
    local file = options.file or "tests/one.lua"
    write(file, (options.load or LOAD) .. body)
    local out = shell(("cd %s && %s TMPDIR=%s %s %s %s 2>%s; echo \"exit $?\"; ls -A %s"):format(quote(options.from or "/"), options.input or "", quote(fern .. "/tmp"),
        options.env or "", quote(lua), quote(options.path or fern .. "/" .. file), quote(fern .. "/errors"), quote(fern .. "/tmp")))
    return (out:gsub("\n$", ""))
end
local function done(count) return count .. " checks, 0 failures\nexit 0" end
local function early(count, others) -- others: checks that failed before
    return ("FAIL the test ended before T.finish()\n%d checks, %d failures\nexit 1"):format(count, (others or 0) + 1)
end

local function ends()
    eq(run("T.folder(); T.check(true, 'yes'); T.eq(1, 1, 'one'); T.finish()"), done(2), "a test that passes")
    eq(run("T.folder(); T.check(false, 'the sheet')\nT.eq(nil, 'Offline', 'the row')\nT.eq(1, 2)\nT.check(true); T.finish()"),
        'FAIL tests/one.lua:2: the sheet\nFAIL tests/one.lua:3: the row: expected "Offline", got nil\n'
        .. "FAIL tests/one.lua:4: nil: expected 2, got 1\n4 checks, 3 failures\nexit 1", "failed checks name their lines")
    eq(run("T.check(false, 'one'); T.finish()"), "FAIL tests/one.lua:2: one\n1 checks, 1 failures\nexit 1", "one failed T.check")
    eq(run("T.eq(1, 2, 'one'); T.finish()"), "FAIL tests/one.lua:2: one: expected 2, got 1\n1 checks, 1 failures\nexit 1", "one failed T.eq")
    eq(run("T.folder(); T.finish()"), "FAIL no check ran\n0 checks, 1 failures\nexit 1", "a test without checks fails")
    -- However a test ends, the result comes last.
    eq(run("T.folder(); T.check(true)"), early(1), "a test without T.finish() fails")
    eq(run("T.folder(); T.check(true); os.exit(0)"), early(1), "a test that leaves with exit 0 fails")
    eq(run("T.folder(); T.check(true); error('broken')"), early(1), "a test that raises fails")
    eq(run("T.atexit(function() T.check(false, 'late') end); T.check(false, 'one'); error('broken')"),
        "FAIL tests/one.lua:2: one\nFAIL tests/one.lua:2: late\n" .. early(2, 2), "with the checks that failed before, and in a cleanup")

    -- Cleanups
    eq(run([[T.atexit(function() print("first") end)
        T.atexit(function() print("second"); T.atexit(function() print("added") end) end); T.check(true); T.finish()]]),
        "second\nadded\nfirst\n" .. done(1), "cleanups run newest first, and one that a cleanup adds")
    eq(run("T.atexit(function() print('other') end); T.atexit(function() error('left over', 0) end); T.folder(); T.check(true); T.finish()"),
        "FAIL cleaning up: left over\nother\n1 checks, 1 failures\nexit 1", "a cleanup that raises fails the test")
    for _, call in ipairs({ "os.exit", "T.finish" }) do
        eq(run("T.atexit(function() print('other') end); T.atexit(function() " .. call .. "(0) end); T.folder(); T.check(true); T.finish()"),
            "FAIL a cleanup called " .. call .. "()\nother\n1 checks, 1 failures\nexit 1", call .. "() in a cleanup skips nothing")
    end
    eq(run("T.atexit(function() T.check(false, 'late') end); T.check(true); T.finish()"),
        "FAIL tests/one.lua:2: late\n2 checks, 1 failures\nexit 1", "a check in a cleanup counts")
    eq(run("os.execute, io.open, print = nil, nil, nil; T.folder(); T.check(true); T.finish()"), done(1), "the end works without the test's os.execute")
    write("bin/rm", "#!/bin/sh\nexit 1\n")
    os.execute("chmod +x " .. quote(fern .. "/bin/rm"))
    eq((run("T.folder(); T.check(true); T.finish()", { env = "PATH=" .. quote(fern .. "/bin") .. ':"$PATH"' }):gsub("fern%-lua%-test%.%w+", "NAME")),
        ("FAIL cannot remove %s/tmp/NAME\n1 checks, 1 failures\nexit 1\nNAME"):format(fern), "a folder that stays fails the test")
    os.execute("rm -rf " .. quote(fern .. "/tmp") .. "/*")

    -- TMPDIR
    os.execute("mkdir " .. quote(fern .. "/temp space"))
    for name, tmp in pairs({ absolute = fern .. "/temp space", relative = "temp space" }) do
        eq(run([[local path = T.folder(); require("ffi").cdef("int chdir(const char *);"); require("ffi").C.chdir("/")
            local file = io.open(path .. "/file", "w"); T.check(file, "a file in it"); file:close()
            local folder = T.use("build")("storyteller-sync", { "StorytellerBookmarkJob.lua" })
            T.check(io.open(folder .. "/StorytellerBookmarkJob.lua"), "a build"); print(path:match("^/.*/(temp space)/") or path); T.finish()]],
            { env = "TMPDIR=" .. quote(tmp), from = fern }), "temp space\n" .. done(2), "TMPDIR with a space, " .. name)
        eq(shell("ls -A " .. quote(fern .. "/temp space")), "", "nothing stays in it, " .. name)
    end
    os.execute("mkdir " .. quote(fern .. "/locked") .. " && chmod 500 " .. quote(fern .. "/locked"))
    local root = shell("id -u") == "0\n" -- may write anywhere
    for name, tmp in pairs({ empty = "", missing = fern .. "/none", locked = not root and fern .. "/locked" or nil, ["a file"] = fern .. "/tests/one.lua" }) do
        eq(run("T.check(true); T.finish()", { env = "TMPDIR=" .. quote(tmp) }),
            ('FAIL TMPDIR is not a folder this test can write in: "%s"\n0 checks, 1 failures\nexit 1'):format(tmp), "TMPDIR " .. name)
    end
    eq(run("print(T.folder():match('/tmp/fern%-lua%-test')); T.check(true); T.finish()", { env = "env -u TMPDIR" }), "/tmp/fern-lua-test\n" .. done(1), "TMPDIR unset")
end

local function children()
    local CHILD = [[local P = T.use("process"); local kept = T.folder()
        T.atexit(function() print("cleanup") end); local function child(fn) P.isSubProcessDone(P.runInSubProcess(fn), true) end
        T.check(true) ]]
    local function failed(lines, count) return lines .. "cleanup\n1 checks, " .. count .. " failures\nexit 1" end
    eq(run(CHILD .. "\nchild(function() T.check(false, 'in the child') end); T.finish()"),
        failed("FAIL tests/one.lua:5: in the child\n", 1), "a check that fails in a child fails the test")
    eq(run(CHILD .. "\nchild(function() T.check(false, 'in the child') end); error('broken')"),
        "FAIL tests/one.lua:5: in the child\ncleanup\n" .. early(1, 1), "also when the test ends early")
    eq(run(CHILD .. "\nchild(function() T.check(false, 'in the child'); T.finish() end)\nT.check(io.open(kept), 'the folder stays'); T.finish()"),
        "FAIL tests/one.lua:5: in the child\nFAIL tests/one.lua:5: T.finish() in a child process\ncleanup\n2 checks, 2 failures\nexit 1",
        "T.finish() in a child ends only the child")
    eq(run(CHILD .. "\nchild(function() T.check(true); T.finish() end); T.finish()"),
        failed("FAIL tests/one.lua:5: T.finish() in a child process\n", 1), "even when its checks pass")
    eq(run(CHILD .. "\nchild(function() os.exit(0) end); T.finish()"), "cleanup\n" .. done(1), "os.exit() in a child ends the child")
    local out = run(CHILD .. "\nchild(function() error('no connection') end); T.finish()")
    check(out:find("^error in subprocess:\t[^\n]*no connection\nstack traceback:"), "an error in a child is logged as in stock: " .. out)
    eq(((out:match("\n(FAIL.*)$") or out):gsub("process: [^\n]*/tests/", "process: tests/")), failed("FAIL tests/one.lua:3: an error ended the child process: "
        .. "tests/one.lua:5: no connection\n", 1), "and fails the test")
    out = run(CHILD .. "\nP.expected_error = 'no connection'; child(function() error('no connection') end); T.finish()")
    check(out:find("^error in subprocess:") and out:sub(-#("cleanup\n" .. done(1))) == "cleanup\n" .. done(1) and not out:find("FAIL"),
        "an expected error is only logged: " .. out)
    check(run(CHILD .. "\nP.expected_error = 'no connection'; child(function() error('other') end); T.finish()"):find("\n1 checks, 1 failures\nexit 1$"),
        "another error than the expected one fails the test")
    for name, body in pairs({ ["set by the child"] = "child(function() P.expected_error = 'no connection'; error('no connection') end)",
            ["found in the traceback"] = "P.expected_error = 'process.lua'; child(function() error('no connection') end)",
            ["found in the line that raised it"] = "P.expected_error = 'one.lua'; child(function() error('no connection') end)",
            ["found in the line of a caller"] = "P.expected_error = 'one.lua'; child(function() local function fails() error('no connection', 2) end; fails(); return 1 end)" }) do
        out = run(CHILD .. "\n" .. body .. "; T.finish()")
        check(out:find("one.lua:5: no connection\ncleanup\n1 checks, 1 failures\nexit 1", 1, true), "an expected error " .. name .. ": " .. out)
    end
    write("tests/colon:source.lua", "error('actual problem')")
    for expected, count in pairs({ ["colon:source.lua"] = 1, ["actual problem"] = 0 }) do
        check(run(CHILD .. "\nP.expected_error = '" .. expected .. "'; child(function() dofile(T.repo .. '/tests/colon:source.lua') end); T.finish()")
            :find("\n1 checks, " .. count .. " failures\nexit " .. count .. "$"), "an error in a file with a colon in its name, expected: " .. expected)
    end
    check(run(CHILD .. "\nP.expected_error = 'fixture'; child(function() error('fixture.lua:42: real message', 0) end); T.finish()"):find("\n" .. done(1) .. "$"),
        "a message that starts like a line is still the message")
    check(run(CHILD .. "\nP.expected_error = 'table: '; child(function() error({}) end); T.finish()"):find("\n" .. done(1) .. "$"), "an error that is not a text")
    eq(run(CHILD .. "\nchild(function(pid) print(pid == require('ffi').C.getpid()) end); T.finish()"), "true\ncleanup\n" .. done(1), "a child gets its number")

    -- How a child ended
    local KILL = "local C = require('ffi').C; C.kill(C.getpid(), %d)"
    for body, ending in pairs({ ["os.exit(7)"] = "the child process ended with exit status 7", [KILL:format(15)] = "signal 15 ended the child process",
            [KILL:format(9)] = "signal 9 ended the child process" }) do
        eq(run(CHILD .. "\nchild(function() " .. body .. " end); T.finish()"), failed("FAIL tests/one.lua:3: " .. ending .. "\n", 1), ending .. ", collected")
        eq(run(CHILD .. "\nP.runInSubProcess(function() " .. body .. " end); T.finish()"),
            "cleanup\nFAIL tests/one.lua:5: " .. ending .. "\n1 checks, 1 failures\nexit 1", ending .. ", collected at the end")
    end
    eq(run(CHILD .. "\nlocal stopped = P.runInSubProcess(function() P.usleep(20000000) end)\nchild(function() " .. KILL:format(9)
        .. " end); P.terminateSubProcess(stopped); P.isSubProcessDone(stopped, true); T.finish()"),
        failed("FAIL tests/one.lua:3: signal 9 ended the child process\n", 1), "a stop asked for one child says nothing about another")
    eq(run(CHILD .. [[; P.signal = function() io.open(kept .. "/go", "w"):close() end
        local pid = P.runInSubProcess(function() while not io.open(kept .. "/go") do P.usleep(1000) end; os.exit(7) end)
        P.terminateSubProcess(pid); P.isSubProcessDone(pid, true); T.finish()]]),
        failed("FAIL tests/one.lua:5: the child process ended with exit status 7\n", 1), "a stop explains a signal, not an exit status")

    -- Children of a child. mark() and seen() tell the processes how far another one is; "late" is never reached.
    local NESTED = CHILD .. [[; local function mark(name) io.open(kept .. "/" .. name, "w"):close() end
        local function seen(name) while not io.open(kept .. "/" .. name) do P.usleep(1000) end end; local function late() P.usleep(700000); print("late") end
        ]]
    local ERROR = "FAIL tests/one.lua:3: an error ended the child process: broken\n"
    for ending, own in pairs({ ["return"] = "", ["error('broken', 0)"] = ERROR, ["os.exit(0)"] = "",
            ["T.finish()"] = "FAIL tests/one.lua:6: T.finish() in a child process\n" }) do
        local count = own == "" and 0 or 1
        local function nested(body)
            return (run(NESTED .. "child(function() P.runInSubProcess(function() " .. body .. " end); seen('there'); " .. ending .. " end); T.finish()")
                :gsub("error in subprocess:.-\nFAIL", "FAIL"))
        end
        eq(nested("T.check(false, 'below'); mark('there')"), failed("FAIL tests/one.lua:6: below\n" .. own, count + 1), "a check of a child's child, " .. ending)
        eq(nested("mark('there'); os.exit(3)"), failed(own .. "FAIL tests/one.lua:6: the child process ended with exit status 3\n", count + 1),
            "how a child's child ended, " .. ending)
        eq(nested("mark('there'); late()"), count == 0 and "cleanup\n" .. done(1) or failed(own, 1), "a child's child still running, " .. ending)
    end
    eq((run(CHILD .. "\nP.runInSubProcess(function() T.check(false, 'at once') end); T.finish()"):gsub("cleanup\n", "")), -- printed before or after
        "FAIL tests/one.lua:5: at once\n1 checks, 1 failures\nexit 1", "a check that fails right after the start, with no wait for the child")
    eq(run(CHILD .. "\nchild(function() P.runInSubProcess(function() T.check(false, 'at once') end) end); T.finish()"),
        failed("FAIL tests/one.lua:5: at once\n", 1), "nor for a child's child")
    eq(run(NESTED .. [[local pid = P.runInSubProcess(function() P.runInSubProcess(function() T.check(false, "below"); mark("there"); late() end); late() end)
        seen("there"); P.terminateSubProcess(pid); T.finish()]]), failed("FAIL tests/one.lua:6: below\n", 1), "a child's child whose own parent was stopped")
    eq(run([[T.atexit(function() T.use("process").runInSubProcess(function() T.use("process").usleep(700000); print("late") end) end)
        T.use("process").runInSubProcess(function() end); T.check(true); T.finish()]]), done(1), "a child that a cleanup starts")
    local began = os.time()
    -- In a group of its own, because the runner takes no result while others of this test's group run.
    eq(run(CHILD .. "\nchild(function() require('ffi').C.setpgid(0, 0); os.execute('sleep 9 >/dev/null 2>&1 &') end); T.finish()"),
        "cleanup\n" .. done(1), "a program that goes on is not a child")

    -- A stop that does not work
    for name, signal in pairs({ ["is refused"] = "return false", ["does nothing"] = "" }) do
        eq((run("local P = T.use('process'); T.check(true)\nP.signal = function() " .. signal .. " end; local pid = P.runInSubProcess(function() P.usleep(9000000); print('late') end)\n"
            .. "print(P.terminateSubProcess(pid)); T.finish()")
            :gsub("process %d+", "process N")), tostring(signal == "") .. "\nFAIL tests/one.lua:3: child process N could not be stopped\n1 checks, 1 failures\nexit 1", "a stop that " .. name)
    end
    eq((run([[local P, ffi = T.use("process"), require("ffi"); P.runInSubProcess(function() P.usleep(9000000); print("late") end); T.check(true)
        P.waitpid = function() ffi.errno(4); return -1 end; T.finish()]]):gsub("process %d+", "process N")),
        "FAIL tests/one.lua:2: child process N could not be stopped\n1 checks, 1 failures\nexit 1", "a wait that is always interrupted")
    check(os.time() - began < 8, "the test does not wait for such a child")
    eq(run([[local P, ffi = T.use("process"), require("ffi"); local there = T.folder() .. "/there"; ffi.cdef("void *signal(int, void *);")
        P.runInSubProcess(function() ffi.C.signal(15, ffi.cast("void *", 1)); io.open(there, "w"):close(); P.usleep(9000000) end)
        while not io.open(there) do P.usleep(1000) end; T.check(true); T.finish()]]), done(1), "a child that ignores the polite signal")
    eq(run(CHILD .. "\nlocal C = require('ffi').C; local pid = C.fork(); if pid > 0 then C.waitpid(pid, nil, 0); T.finish() end"),
        failed("FAIL a child process ran on to the end of the test\n", 1), "a child forked by hand cannot end the test")
    eq(run([[T.stock(); require("ffi/posix_h"); local C = require("ffi").C; local pid = C.fork()
        if pid == 0 then print(select(2, pcall(T.folder)):match("call T.folder.. once")) os.exit(0) end
        C.waitpid(pid, nil, 0); T.check(true); T.finish()]]), "call T.folder() once\n" .. done(1), "a child cannot make a folder nobody removes")

    -- What goes wrong while a process collects its children counts, and takes no longer than it has to.
    eq(run(CHILD .. "\nchild(function() P.runInSubProcess(function() P.usleep(9000000) end); P.waitpid = function() error('lost', 0) end end); T.finish()"),
        failed("FAIL the end of a child process: lost\n", 1), "a child that cannot collect its children")
    eq(run([[local P, C = T.use("process"), require("ffi").C; P.isSubProcessDone(P.runInSubProcess(function() end), true); T.check(true)
        if C.fork() == 0 then C.close(1); C.usleep(900000); C.usleep(900000); C.usleep(900000); C._exit(0) end; T.finish()]]),
        "FAIL child process unknown could not be stopped\n1 checks, 1 failures\nexit 1", "a process that is left over, and that the library did not start")
    eq((run([[local P, began; T.atexit(function() print(P.now() - began < 1500000) end); P = T.use("process"); T.check(true)
        P.signal = function() return false end; P.runInSubProcess(function() P.usleep(9000000) end); began = P.now(); T.finish()]]):gsub("process %d+", "process N")),
        "FAIL tests/one.lua:3: child process N could not be stopped\ntrue\n1 checks, 1 failures\nexit 1", "no wait for a child that got no signal")
    eq(run([[local P, quickest = T.use("process"), math.huge; for _ = 1, 10 do
            local began = P.now(); P.isSubProcessDone(P.runInSubProcess(function() P.runInSubProcess(function() P.usleep(9000000) end) end), true)
            quickest = math.min(quickest, P.now() - began); if quickest < 150000 then break end
        end; T.check(quickest < 150000, quickest); T.finish()]]), done(1), "a child gives its children less time than the test does")

    -- Children still running at the end
    for ending, want in pairs({ ["T.finish()"] = done(1), ["error('broken')"] = early(1), ["os.exit(0)"] = early(1) }) do
        eq(run("local P = T.use('process'); T.check(true); P.runInSubProcess(function() P.usleep(1500000); print('still here') end); " .. ending),
            want, "a running child is stopped by " .. ending)
    end
    for _, arguments in ipairs({ "true", "false, true" }) do
        eq(run("local P = T.use('process'); T.check(true)\npcall(P.runInSubProcess, function() end, " .. arguments .. "); T.finish()"),
            "FAIL tests/one.lua:3: the runInSubProcess stand-in has no pipes and no double fork, stock has both\n1 checks, 1 failures\nexit 1",
            "a child with a pipe or a double fork is reported: " .. arguments)
    end

    -- waitpid, and who gets a signal
    eq(run([[local P, ffi = T.use("process"), require("ffi"); local signals, signal, waitpid = 0, P.signal, P.waitpid
        P.signal = function(pid) signals = signals + 1; signal(pid) end
        local function show(...) print(signals, ...) end
        local quick, slow = P.runInSubProcess(function() end), P.runInSubProcess(function() P.usleep(20000000) end)
        show("slow", P.isSubProcessDone(slow)); show("quick", P.isSubProcessDone(quick, true))
        P.waitpid = function() print("asked about a collected child"); return 0 end
        show("collected", P.terminateSubProcess(quick)); P.waitpid = waitpid
        show("running", P.terminateSubProcess(slow)); show("then", P.isSubProcessDone(slow, true))
        local ended = P.runInSubProcess(function() end); P.usleep(100000)
        show("ended by itself", P.terminateSubProcess(ended))
        local asked, child = 0, P.runInSubProcess(function() P.usleep(20000000) end)
        local function answers(...)
            local errors = { ... }
            P.waitpid = function(...) asked = asked + 1; local err = table.remove(errors, 1); if not err then return waitpid(...) end; ffi.errno(err); return -1 end
        end
        answers(4, 4); show("interrupted", P.isSubProcessDone(child), asked)
        answers(22, 22); show("other error", P.isSubProcessDone(child), P.terminateSubProcess(child))
        answers(4); show("still listed", P.terminateSubProcess(child), P.isSubProcessDone(child, true))
        child = P.runInSubProcess(function() end); waitpid(child, nil, 0); P.waitpid = waitpid
        show("collected elsewhere", P.isSubProcessDone(child), P.terminateSubProcess(child))
        T.check(true); T.finish()]]), ([[0|slow|false
0|quick|true
0|collected|false
1|running|true
1|then|true
1|ended by itself|false
1|interrupted|false|3
1|other error|false|false
2|still listed|true|true
2|collected elsewhere|true|false
]]):gsub("|", "\t") .. done(1), "a child is asked before it is signaled")
    eq((run([[local P, ffi = T.use("process"), require("ffi"); P.runInSubProcess(function() end); T.check(true)
        P.waitpid = function() ffi.errno(22); return -1 end; T.finish()]]):gsub("process %d+", "process N")),
        "FAIL tests/one.lua:2: child process N could not be stopped\n1 checks, 1 failures\nexit 1", "a child that cannot be asked about at the end is reported")
end

-- running.lua, with real processes. macOS has no /proc, so there its lines are written from what ps says: ended
-- processes that nobody collected are in both lists.
local function processes()
    local PROC = [[local open, popen = io.open, io.popen
        if not open("/proc/self/stat") then
            local function lines(which) return popen("ps " .. which .. " -o pid=,stat=,ppid=,pgid= | awk '{ print $1, \"(a) R 1 (b))\", substr($2, 1, 1), $3, $4, 0 }'") end
            io.open = function(path, ...)
                local pid = path:match("^/proc/(%w+)/stat$")
                if pid then return lines("-p " .. (pid == "self" and require("ffi").C.getpid() or pid)) end
                return open(path, ...)
            end
            io.popen = function(command) return command:find("/proc/[0-9]*/stat", 1, true) and lines("-ax") or popen(command) end
        end
        ]]
    eq(run("local P, C, folder = T.use('process'), require('ffi').C, T.folder(); " .. PROC .. [[
        local running = T.use("running"); io.open, io.popen = open, popen
        local function start(name, work)
            local pid = P.runInSubProcess(function() C.setpgid(0, 0); io.open(folder .. "/" .. name, "w"):close(); work() end)
            while not io.open(folder .. "/" .. name) do P.usleep(1000) end
            return pid
        end
        local function ends(target) for _ = 1, 2000 do if not running(target) then return true end; P.usleep(1000) end; return false end
        local function show(name, pid) print(name, running(pid), running(-pid)) end
        local stays = start("stays", function() P.usleep(20000000) end)
        show("runs", stays); C.kill(stays, require("ffi").os == "OSX" and 17 or 19); show("stopped", stays)
        local ended = start("ended", function() end)
        print("ended", ends(ended), ends(-ended), "kill finds it", C.kill(ended, 0) == 0)
        P.isSubProcessDone(ended, true); show("collected", ended)
        local first = start("first", function() os.execute("sleep 20 >/dev/null 2>&1 &") end)
        print("the first has ended", ends(first), "its program runs", running(-first))
        C.kill(-first, 9); print("and that has ended", ends(-first))
        P.terminateSubProcess(stays); T.check(true); T.finish()]]), ([[
runs|true|true
stopped|true|true
ended|true|true|kill finds it|true
collected|false|false
the first has ended|true|its program runs|true
and that has ended|true
]]):gsub("|", "\t") .. done(1), "which processes run")

    -- Made-up lists for a group that is there. A program that starts a child after the listing and ends before its own
    -- line is read is ended in the first list, and its child is only in the second.
    eq(run([[local ffi, listings, asked = require("ffi"), nil, nil
        ffi.cdef("int getpgrp(void);")
        local group = ffi.C.getpgrp()
        local open, popen, ended, child = io.open, io.popen, ("7 (a) Z 1 %d 0\n"):format(group), ("8 (b) S 1 %d 0\n"):format(group)
        io.open = function() return { close = function() end } end
        io.popen = function()
            asked = asked + 1
            return { lines = function() return listings[asked]:gmatch("[^\n]+") end, close = function() end }
        end
        local running = T.use("running"); io.open, io.popen = open, popen
        local function show(name, ...) listings, asked = { ... }, 0; print(name, running(-group), asked) end
        show("started meanwhile", ended, ended .. child); show("ended", ended, ended); show("runs", child)
        T.check(true); T.finish()]]), ("started meanwhile|true|2\nended|false|2\nruns|true|1\n"):gsub("|", "\t") .. done(1),
        "a group is gone only after a second look")
end

local function scenes()
    eq(run([[local m = T.koreader().ui.manager
        local function action() end
        T.check(not pcall(m.schedule, m, -1, action), "negative time")
        T.check(not pcall(m.schedule, m, 0, nil), "missing action")
        T.check(not pcall(m.scheduleIn, m, -1, action), "negative delay")
        T.check(not pcall(m.scheduleIn, m, 0, nil), "missing delayed action")
        T.check(not pcall(m.nextTick, m, nil), "missing next action")
        T.check(not pcall(m.unschedule, m, nil), "missing action to remove")
        T.eq(#m._task_queue, 0, "no invalid tasks")
        m:schedule(0, action)
        T.check(m:unschedule(action), "zero is valid")
        T.finish()]]), done(8), "the recorder rejects the same task arguments as stock's debug guards")
    local STEPS = "T.check(true); print(table.concat(dofile(T.repo .. '/tests/support/selftest/steps.lua')(T, %q), '\\n')); T.finish()"
    local recorder, stock = run(STEPS:format("recorder")), run(STEPS:format("stock"))
    eq(recorder, stock, "the recorder does what stock's UI manager does")
    check(stock:find("clock 1006 tick at 1002", 1, true), "the clock ends where it was moved to, after the last task: " .. stock)
    check(stock:find("windows: b,a,modal,toast,toast 2 top: toast 2", 1, true) and stock:find("\n0 0 0 0 false\n", 1, true), "the steps ran")
    eq(run([[local k = T.koreader({ ui = "stock" }); T.eq(debug.getinfo(k.ui.manager.show, "S").source, "@" .. T.stock() .. "/frontend/ui/uimanager.lua", "stock")
        k.ui.manager:show(require("ui/widget/widget"):new{ paintTo = function() print("painted") end }, "ui"); k.ui.manager:setDirty(nil, function() print("asked") end)
        k.ui.reset(); k.ui.manager:forceRePaint(); T.eq(#k.screen_refreshes, 0, "no refresh"); T.finish()]]), done(2),
        "stock's UI manager is stock's, and a reset drops its repaints")
    for _, kind in ipairs({ "recorder", "stock" }) do
        eq(run("local k, ran = T.koreader({ ui = '" .. kind .. "' }); k.ui.manager:scheduleIn(0.01, function() ran = true end)\n"
            .. "k.ui.wait(function() return ran end); T.check(k.clock > 1000010000 and k.clock < 1005000000, 'the clock went on')\n"
            .. "T.check(not pcall(k.ui.wait, function() end, 0.01), 'an error after the time given'); T.finish()"), done(2), "a wait runs due tasks: " .. kind)
    end
    eq(run([[local P, time, asked = T.use("process"), 0, 0; local k = T.koreader(); P.usleep = function() end
        P.now = function() time = time + 100000; return time end; print(pcall(k.ui.wait, function() asked = asked + 1 end))
        print(asked > 90 and time < 11000000); T.check(true); T.finish()]]):gsub("[^\t]*ui.lua:%d+: ", ""), "false\ttimed out waiting\ntrue\n" .. done(1), "a wait gives up after 10 s")
    eq(run([[local P = T.use("process"); local k, ran = T.koreader({ now = P.now }); k.ui.manager:scheduleIn(0.01, function() ran = true end)
        k.ui.wait(function() return ran end); T.check(not pcall(k.ui.advance, 1), "no advance on another clock"); T.finish()]]), done(1), "a wait on another clock")

    -- The leaves
    local GAP = 'FAIL tests/one.lua:%d: the %s stand-in has no %s, stock has one\n'
    local gaps = { { "device", "setupChargingLED", "k.device" }, { "device", "frontlight_settings", "k.device" }, { "power device", "setIntensityHW", "k.device.powerd" },
        { "input", "waitEvent", "k.device.input" }, { "screen", "isB288", "k.screen" }, { "screen", "fbinfoOverride", "k.screen" },
        { "screen", "refreshWaitForLastImp", "k.screen" }, { "screen", "setHWRotation", "k.screen" }, { "screen", "close", "k.screen" },
        { "UI manager", "runOnce", "k.ui.manager" }, { "IconWidget", "getScaleFactor", "W.IconWidget:new{}" }, { "IconWidget", "_render", "W.IconWidget:extend{}:new{}" },
        { "TextWidget", "updateSize", "W.TextWidget:new{}" }, { "TextBoxWidget", "getCharPos", "W.TextBoxWidget:new{ face = W.Font:getFace('cfont') }" },
        { "font", "getAdjustedFace", "W.Font" }, { "utf8proc", "lowercase", "require('ffi/utf8proc')" }, { "file system", "mkdir", "require('libs/libkoreader-lfs')" } }
    local body, want = "local k = T.koreader(); local W = T.use('widgets')\n", ""
    for i, gap in ipairs(gaps) do
        body = body .. ("pcall(function() return %s.%s() end)\n"):format(gap[3], gap[2])
        want = want .. GAP:format(i + 2, gap[1], gap[2])
    end
    eq(run(body .. "T.check(true); T.finish()"), want .. "1 checks, " .. #gaps .. " failures\nexit 1", "names stock has are reported, inside pcall too")
    eq((run([[local k = T.koreader(); local S = k.screen; T.check(true); pcall(function() S:refreshWaitForLast() end)
        S:beforePaint(); S:afterPaint(); S:toggleNightMode(); T.finish()]]):gsub("/[^\n]*/ffi/", "ffi/")),
        "FAIL ffi/framebuffer.lua:244: the screen stand-in has no refreshWaitForLastImp, stock has one\n1 checks, 1 failures\nexit 1", "a wait for the panel is not a silent nothing")
    -- Hardware inversion, as the Kobo keeps it: nothing in memory is inverted.
    eq(run([[local S = T.koreader().screen; print(S:getHWNightmode()); S:setHWNightmode(true); print(S:getHWNightmode(), S.night_mode); S:setHWNightmode(nil); print(S:getHWNightmode())
        S:toggleNightMode(); print(S:getHWNightmode(), S.night_mode, S.bb:getInverse()); S:toggleNightMode(); print(S:getHWNightmode(), S.night_mode)
        S = T.koreader({ settings = { night_mode = true } }).screen; print(S:getHWNightmode(), S.night_mode); T.check(true); T.finish()]]),
        "false\ntrue\tfalse\nfalse\ntrue\ttrue\t0\nfalse\tfalse\ntrue\ttrue\n" .. done(1), "the hardware's Night mode is set and read")
    -- What Device:init does with the settings
    eq(run([[for _, settings in ipairs({ {}, { low_pan_rate = false, screen_dpi = 160, closed_rotation_mode = 1 }, { dev_no_hw_dither = true }, { dev_no_hw_dither = true, dev_no_sw_dither = true } }) do
            local S = T.koreader({ settings = settings }).screen
            print(S.hw_dithering, S.sw_dithering, S.low_pan_rate, S:getDPI(), S:scaleBySize(10), S:getRotationMode(), S:getWidth())
        end; T.check(true); T.finish()]]), "true\tfalse\ttrue\t300\t22\t0\t1264\ntrue\tfalse\tfalse\t160\t16\t1\t1680\nfalse\ttrue\ttrue\t300\t22\t0\t1264\nfalse\tfalse\ttrue\t300\t22\t0\t1264\n"
        .. done(1), "the screen starts as the settings say")
    -- What stock's framebuffer gets at start: each name on its line, and none forgotten.
    eq(run([[local k = T.koreader(); local _, at_start = dofile(T.repo .. "/tests/support/screen.lua")(T, k.strict); local found = {}
        for file, part in pairs({ ["ffi/framebuffer_mxcfb.lua"] = { "elseif self.device:isKobo%(%) then", "elseif self.device:isPocketBook%(%) then" },
                ["ffi/framebuffer_linux.lua"] = { "^function framebuffer:init%(%)", "^function framebuffer:setHWNightmode%(" },
                ["frontend/device/kobo/device.lua"] = { "^function Kobo:init%(%)", "^end" }, ["frontend/device/generic/device.lua"] = { "^function Device:init%(%)", "^end" } }) do
            local number, inside = 0, false
            for line in io.lines(T.stock() .. "/" .. file) do
                number = number + 1
                if line:find(part[1]) then inside = true elseif line:find(part[2]) then inside = false end
                local name = inside and (file:find("^ffi") and line:match("^%s*self%.([%w_]+) = ") or line:match("self%.screen[.:]([%w_]+) = ") or line:match("function self%.screen:([%w_]+)%("))
                if name == "isBGRFrameBuffer" or name and not file:find("^ffi") then T.devices = (T.devices or 0) + 1 end
                if name and rawget(k.screen, name) == nil then found[name] = found[name] or {}; found[name][file .. ":" .. number] = true end
            end
        end
        for name, line in pairs(at_start) do T.check(found[name] and found[name][line], name .. " is set at " .. line); found[name] = nil end
        T.eq(next(found), nil, "listed"); T.eq(T.devices, 8, "the names Device:init sets"); T.eq(T.checks, 33, "checks"); T.finish()]]), done(34), "the framebuffer's names from the start")
    eq(run([[local k = T.koreader(); pcall(function() return k.screen.mech_wait_update_complete end); pcall(function() return k.screen.waveform_color_reagl end)
        pcall(function() return k.screen.dither_alignment_constraint end); pcall(function() return k.screen.isBGRFrameBuffer() end); pcall(function() return k.device:hasBGRFrameBuffer() end)
        k.screen.waveform_color_reagl = 9; print(k.screen.waveform_color_reagl, k.screen.is_always_portrait, k.screen.mxcfb_bypass_wait_for, k.screen.wait_for_submission_before)
        print(T.koreader({ width = 1680, height = 1264 }).screen:getWidth()); T.check(true); T.finish()]]),
        "FAIL tests/one.lua:2: the screen stand-in has no mech_wait_update_complete, stock sets one at start (ffi/framebuffer_mxcfb.lua:1009)\n"
        .. "FAIL tests/one.lua:2: the screen stand-in has no waveform_color_reagl, stock sets one at start (ffi/framebuffer_mxcfb.lua:1035)\n"
        .. "FAIL tests/one.lua:3: the screen stand-in has no dither_alignment_constraint, stock sets one at start (ffi/framebuffer_mxcfb.lua:1019)\n"
        .. "FAIL tests/one.lua:3: the screen stand-in has no isBGRFrameBuffer, stock sets one at start (frontend/device/generic/device.lua:273)\n"
        .. "FAIL tests/one.lua:3: the device stand-in has no hasBGRFrameBuffer, stock sets one at start (frontend/device/kobo/device.lua:708)\n"
        .. "9\ttrue\tfalse\tfalse\n1680\n1 checks, 5 failures\nexit 1", "a name from the start is missing until the test sets it")
    eq(run([[local k = T.koreader(); local util = require("ffi/util"); util.usleep(5); print(k.clock); util.sleep(2); print(k.clock); T.check(true); T.finish()]]),
        "1000000005\n1002000005\n" .. done(1), "sleeping moves the clock on")
    eq(run([[local k = T.koreader({ settings = { kept = 1 } }); local W = T.use("widgets"); local D = k.device
        print(D.fern_unknown, k.screen.fern_unknown, W.IconWidget.fern_unknown, k.ui.manager.fern_unknown)
        print(D:isMTK(), D:hasGSensor(), D:hasDPad(), D:isKindle(), D.suspend_wait_timeout, W.IconWidget:new{}.original_in_nightmode, k.screen.refresh_pixel_size)
        print(k.screen:scaleBySize(10), k.screen:getWidth(), k.screen:getHeight(), k.screen:getDPI())
        k.screen:setRotationMode(1); print(k.screen:getSize().w, k.screen:getSize().h)
        k.screen:refreshUI(1, 2, 3, 4); print(#k.screen_refreshes, k.screen_refreshes[1].mode, k.screen_refreshes[1].w)
        print(G_reader_settings:readSetting("new", 5), k.settings.new, k.settings.kept); G_reader_settings:saveSetting("kept", 2); print(k.settings.kept)
        k = T.koreader({ scale = function(n) return n * 3 end, width = 600, height = 800, color = false, settings = { night_mode = true } })
        print(k.screen:scaleBySize(10), require("device").screen:getWidth(), k.device:hasColorScreen(), k.screen.night_mode)
        pcall(function() require("ffi/util").runInSubProcess(function() end) end)
        local kept = 3; local function keeps() return kept end
        print(T.upvalue(keeps, "kept", 7), keeps(), pcall(T.upvalue, keeps, "gone")); T.check(true); T.finish()]]), ([[
nil nil nil nil
true true false false 15 true 1
22 1264 1680 300
1680 1264
1 UI 3
5 5 1
2
30 600 false true
]]):gsub(" ", "\t") .. 'FAIL tests/one.lua:11: ffi/util.runInSubProcess needs real child processes: T.use("process")\n'
        .. "3\t7\tfalse\tthe function keeps no local named gone\n1 checks, 1 failures\nexit 1", "the leaves answer as on the Kobo Libra Colour")

    -- Sizes: 20 * 1264 / 600, rounded up, is 43; 40 is 85.
    eq(run([[local k = T.koreader(); local W = T.use("widgets"); local face = W.Font:getFace("cfont", 20)
        local function size(widget) local s = widget:getSize(); print(s.w, s.h) end
        print(face.size, face.orig_size); size(W.TextWidget:new{ text = "año", face = face }); size(W.TextWidget:new{ text = "año", face = face, max_width = 20 })
        size(W.IconWidget:new{}); size(W.IconWidget:new{ width = 30, height = 20 })
        local box = W.TextBoxWidget:new{ text = "a\nb", face = face, width = 200 }; size(box); print(box:getAllLineCount())
        print(require("ui/widget/buttondialog"):new{ title = "Title", buttons = { { { text = "OK" } } } }.movable:getSize().w)
        local text = W.TextWidget:new{ text = "a", face = face }; text:setText("four"); size(text)
        W.plain("ui/widget/infomessage"); print(require("ui/widget/infomessage"):new{ text = "said" }.text)
        local made = W.class({ kind = "base", init = function(self) self.made = true end }):extend{ kind = "sub" }:new{ id = 3 }
        print(made.made, made.kind, made.id); T.check(true); T.finish()]]),
        "43\t20\n65\t69\n20\t69\n85\t85\n30\t20\n200\t112\n2\n1137\n86\t69\nsaid\ntrue\tsub\t3\n" .. done(1), "sized widgets, and stock's own dialog on them")

    eq(run([[T.koreader(); local plugins, userpatch = T.use("registry"), require("userpatch")
        for i, name in ipairs({ "coverbrowser", "any name at all", "coverbrowser" }) do
            userpatch.registerPatchPluginFunc(name, function(plugin) print(i, name, plugin.id) end)
        end
        plugins.functions.coverbrowser.note = "not a function in the list"
        plugins.run("any name at all", { id = 1 }); print(plugins.run("coverbrowser", { id = 2 }).id)
        print(#plugins.functions.coverbrowser, table.concat(plugins.names, ",")); print(pcall(plugins.run, "statistics", {})); T.check(true); T.finish()]]),
        "2\tany name at all\t1\n1\tcoverbrowser\t2\n3\tcoverbrowser\t2\n2\n2\tcoverbrowser,any name at all\nfalse\tno patch registered a function for the plugin statistics\n" .. done(1), "the registry takes any plugin")

    -- Starting over
    eq(run([[T.module("ui/presets", { stand_in = true }); local k = T.koreader(); T.use("widgets"); print(require("ui/presets").stand_in)
        local path, tmpname, BB = package.path, os.tmpname, require("ffi/blitbuffer")
        local kept = { "ffi/framebuffer", "ffi/util", "gettext", "ui/time", "ffi/posix", "ffi/blitbuffer" }
        for _, name in ipairs(kept) do require(name).changed = true; require(name).template = "changed" end
        BB.HIGHLIGHT_COLORS.red, BB.TYPE_TO_BPP.changed, BB.new = "changed", 1, nil
        os.tmpname, string.changed, package.path = nil, true, "/nowhere/?.lua;" .. path; package.preload.changed = function() end
        T.module("ui/size", {}); k.device.isKobo = nil; T.use("own").count = 5; function Helper() return "helper" end
        k = T.koreader()
        for _, name in ipairs(kept) do T.eq(require(name).changed, nil, name); T.check(require(name).template ~= "changed", name) end
        T.eq(BB.HIGHLIGHT_COLORS.red, "#FF3300", "a table of a module"); T.eq(BB.TYPE_TO_BPP.changed, nil, "and a new field"); T.check(BB.new, "a function")
        T.eq(os.tmpname, tmpname, "os.tmpname"); T.eq(string.changed, nil, "string"); T.eq(package.path, path, "the search path"); T.eq(package.preload.changed, nil, "preload")
        T.eq(package.loaded["ui/presets"], nil, "a stand-in from before the first scene"); T.check(require("ui/size").padding, "one from the scene")
        T.check(k.device:isKobo(), "the device"); T.eq(package.loaded["ui/widget/textwidget"], nil, "the widgets"); T.eq(T.use("own").count, 0, "a support file of the test")
        T.eq(Helper(), "helper", "the test's own functions stay"); T.finish()]], { file = "tests/area/one.lua", load = LOAD:gsub('"support', '"../support') }),
        "true\n" .. done(25), "a second T.koreader() starts over")
    eq(run([[local path = T.koreader() and package.path; local tmpname = os.tmpname; local W = T.use("sync-world"); W.server.put(20, 1000); W.page = 30
        T.check(os.tmpname ~= tmpname and package.path ~= path, "the world changes them")
        T.koreader(); T.eq(os.tmpname, tmpname, "os.tmpname"); T.eq(package.path, path, "the search path"); T.eq(package.loaded.StorytellerApi, nil, "its modules")
        T.check(not pcall(require, "StorytellerBookSync"), "its built files"); T.check(T.use("sync-world") ~= W, "a new world"); T.eq(T.use("sync-world").page, 10, "its state"); T.finish()]]),
        done(7), "nor does a world stay")
    eq(run([[local P, build = T.use("process"), T.use("build"); local k, count = T.koreader(), 0
        local usleep, waitpid, base, first = P.usleep, P.waitpid, build.sets.koreader.base, build.sets.koreader.patches[1]
        P.usleep, P.waitpid, P.expected_error, P.added = nil, print, "broken", true
        build.sets.added = {}; build.sets.koreader.base = nil; table.remove(build.sets.koreader.patches, 1); build.sets.koreader.offsets.added = {}
        T.eq, T.patch = print, nil; T.helper = "kept"; setmetatable(_G, { __index = function() return "anything" end }); getmetatable("").__call = print
        for i, loader in ipairs(package.loaders) do package.loaders[i] = function(...) count = count + 1; return loader(...) end end
        table.insert(package.loaders, 1, function(name) if name == "luasettings" then return function() return "wrong" end end end)
        k = T.koreader(); require("ui/size")
        T.eq(P.usleep, usleep, "P.usleep"); T.eq(P.waitpid, waitpid, "P.waitpid"); T.eq(P.expected_error, nil, "P.expected_error"); T.eq(P.added, nil, "a field of P")
        T.eq(build.sets.added, nil, "a set"); T.eq(build.sets.koreader.base, base, "the base of a set"); T.eq(build.sets.koreader.patches[1], first, "its patches")
        T.eq(build.sets.koreader.offsets.added, nil, "their offsets"); T.check(T.patch, "T.patch"); T.eq(T.helper, "kept", "the test's own"); T.eq(rawget(_G, "nothing"), nothing, "_G")
        T.eq(getmetatable("").__call, nil, "strings"); T.eq(count, 0, "package.loaders"); T.check(require("luasettings") ~= "wrong", "a loader")
        T.check(T.use("process") == P and T.use("build") == build, "the same helpers"); P.isSubProcessDone(P.runInSubProcess(function() error("broken") end), true); T.finish()]])
        :match("\n(FAIL.*)$"):gsub("process: [^\n]*: broken", "process: broken"), "FAIL tests/one.lua:14: an error ended the child process: broken\n15 checks, 1 failures\nexit 1", "nor what a scene changed in the library")
    eq(run([[local options = { settings = { value = 1, list = { 1 } } }; local k = T.koreader(options); G_reader_settings:saveSetting("value", 2); table.insert(k.settings.list, 2)
        k = T.koreader(options); T.eq(k.settings.value, 1, "a setting"); T.eq(#k.settings.list, 1, "and a list"); T.eq(options.settings.value, 1, "the table given"); T.finish()]]), done(3),
        "nor what a scene saved in the settings it was given")
    eq(run([[local W = T.use("sync-world"); W.server.put(20, 1000); local book, api = W.open(), require("StorytellerApi")
        W.page = 30; print(book.plugin.ui.document:getCurrentPage()); print(select(2, api.getPosition()).locator.page)
        W.server.answer = { locator = { page = 5 } }; print(select(2, api.getPosition()).locator.page); T.check(true); T.finish()]]), "30\n20\n5\n" .. done(1), "the world's page and server")
    -- A child process can be stopped at any point of its write, and the test reads meanwhile.
    eq(run([[local server, open, seen = T.use("sync-world").server, io.open, {}; server.put(20, 1000)
        io.open = function(path, mode)
            local file = open(path, mode)
            if mode == "wb" then local at = server.get(); seen[#seen + 1] = at and at.locator.page or "nothing" end
            return file
        end
        server.put(30, 2000); io.open = open; print(table.concat(seen, " "), server.get().locator.page); T.check(true); T.finish()]]),
        "20\t30\n" .. done(1), "the server's bookmark is the old one until the new one is whole")
end

local function builds()
    -- The lists
    local out = run([[for _, set in ipairs({ "koreader", "storyteller-sync" }) do
            print(set, table.concat(T.use("build").sets[set].patches, " "))
        end; T.check(true); T.finish()]])
    local builder = io.open(repo .. "/release/build-release.py")
    if builder then
        local release = builder:read("*a"); builder:close()
        for set, name in pairs({ koreader = "CORE_PATCHES", ["storyteller-sync"] = "SYNC_PATCHES" }) do
            local shipped = {}
            for patch in release:match("\n" .. name .. " = (%b[])"):gmatch('"patches/([^"]+)%.patch"') do shipped[#shipped + 1] = patch end
            eq(out:match(set:gsub("%-", "%%-") .. "\t([^\n]+)"), table.concat(shipped, " "), set .. ": the release's patches, in its order")
        end
        local count = 0 -- entries of CORE_PATCHES: the patch, the folder it applies in
        for name, place in release:match("\nCORE_PATCHES = (%b[])"):gmatch('%("patches/([^"]+)%.patch", ([%w"]+)%),\n') do
            count = count + 1
            local root, wrong = place == "KOREADER", {}
            for file in read(repo .. "/patches/" .. name .. ".patch"):gmatch("\n%+%+%+ b/([^\t\n]+)") do
                if (file:sub(1, 15) == ".adds/koreader/") == root then wrong[#wrong + 1] = file end
            end
            eq(table.concat(wrong, " "), "", name .. " names its files from the folder the release applies it in")
        end
        eq(count, 17, "the release's entries read")
        local pins = {} -- of the files the builds use: the release has the two others as well
        for file, sum in release:match("\nSYNC_STOCK = (%b{})"):gmatch('"([^"]+%.lua)": "(%x+)"') do pins[#pins + 1] = file .. " " .. sum end
        table.sort(pins)
        eq(#pins, 9, "the release's files of Storyteller Sync read")
        eq(run([[local list = {}; for file, sum in pairs(T.use("build").sets["storyteller-sync"].source) do list[#list + 1] = file .. " " .. sum end
            table.sort(list); print(table.concat(list, "\n")); T.check(true); T.finish()]]), table.concat(pins, "\n") .. "\n" .. done(1), "the pinned source, as in the release")
    else
        print("SKIP the order of the source patches: no release builder in this copy")
    end

    -- What ships
    eq(run([[local build, quiet = T.use("build"), "frontend/ui/network/koboquietwifi.lua"
        local function read(path) local f = assert(io.open(path)); local text = f:read("*a"); f:close(); return text end
        local folder = build("koreader", { quiet, "koreader.sh" })
        T.check(loadfile(folder .. "/" .. quiet), "a file the patches create"); T.check(read(folder .. "/koreader.sh") ~= read(T.stock() .. "/koreader.sh"), "a stock file is patched")
        T.eq(io.popen("find '" .. folder .. "' -name '*.orig' -o -name '*.rej'"):read("*a"), "", "nothing else")
        local sync = "StorytellerBookSync.lua"
        T.check(#read(build("storyteller-sync", { sync }, "storyteller-book-sync") .. "/" .. sync) < #read(build("storyteller-sync", { sync }) .. "/" .. sync), "up to a patch")
        for _, wrong in ipairs({ { "koreader", { "frontend/none.lua" } }, { "koreader", { quiet }, "none" }, { "none", { quiet } }, { "koreader" } }) do
            print((select(2, pcall(build, unpack(wrong))):gsub("^.-:%d+: ", "")))
        end
        T.finish()]]), "the set koreader has no frontend/none.lua\nno patch none in the set koreader\nno such patch set: none\nname the files wanted from the set koreader\n"
        .. done(4), "builds of what ships")

    -- Every file the source patches ship, so also every offset on record.
    out = run([[local build, sections = T.use("build"), dofile(T.repo .. "/tests/support/patch-file.lua")
        for name, set in pairs(build.sets) do
            local files, seen = {}, {}
            for _, patch in ipairs(set.patches) do
                for _, section in ipairs(sections(T.repo .. "/patches/" .. patch .. ".patch")) do
                    if not seen[section.name] then seen[section.name] = true; files[#files + 1] = section.name end
                end
            end
            build(name, files); print(name, #files); T.check(true)
        end; T.finish()]])
    check(out:find("koreader\t20\n", 1, true) and out:find("storyteller-sync\t", 1, true) and out:find("\n" .. done(2), 1, true), "every file that ships: " .. out)

    -- Storyteller Sync comes from its pinned source with all of its patches, or not at all.
    local BUILD = [[local ok, result = pcall(T.use("build"), "storyteller-sync", %s)
        print(ok and shell("cd '" .. result .. "' && ls") or (result:gsub("^.*/source is", "source is"))); T.check(true); T.finish()]]
    BUILD = "local function shell(c) return (io.popen(c):read('*a'):gsub('%%s+', ' ')) end\n" .. BUILD
    local ONE = '{ "StorytellerSuspendSync.lua" }' -- a file that a patch creates
    local pinned = run([[print(T.use("build").sets["storyteller-sync"].base()); T.check(true); T.finish()]]):match("^[^\n]+")
    local given = { env = "STORYTELLERSYNC_SRC=" .. quote(fern .. "/plugin/source") }
    local function source(change)
        os.execute(("rm -rf %s && mkdir -p %s && cd %s && { %s; }"):format(quote(fern .. "/plugin"), quote(fern .. "/plugin/source"), quote(fern .. "/plugin/source"), change))
    end
    local COPY = "cp " .. quote(pinned) .. "/*.lua ."
    source(COPY .. " && echo more >more.lua")
    eq(run(BUILD:format(ONE), given), "StorytellerSuspendSync.lua \n" .. done(1), "only the files asked for")
    eq(run(BUILD:format("nil"), given), "CacheManager.lua LocatorHelper.lua StorytellerApi.lua StorytellerAuth.lua StorytellerBookLink.lua StorytellerBookSync.lua "
        .. "StorytellerBookmarkJob.lua StorytellerQueue.lua StorytellerSuspendSync.lua StorytellerSyncEngine.lua _meta.lua main.lua \n" .. done(1), "all of it, and nothing else that is in the folder")
    local WRONG = "source is not the pinned source of the set storyteller-sync: %s. Run tests/setup-host.sh\n" .. done(1)
    for change, why in pairs({ ["true"] = "CacheManager.lua is missing", [COPY .. " && rm main.lua"] = "main.lua is missing",
            [COPY .. " && echo >>StorytellerSyncEngine.lua && echo ef852ec05e04b62569a83805ba7f54a7a9246d90 >.commit"] = "StorytellerSyncEngine.lua is another one" }) do
        source(change)
        eq(run(BUILD:format(ONE), given), WRONG:format(why), "a file the patches create, from a source where " .. why)
    end
    eq(run(BUILD:format(ONE), { env = "STORYTELLERSYNC_SRC=plugin/none/source", from = fern }), WRONG:format("CacheManager.lua is missing"), "a source that is not there")
    for _, patch in ipairs({ "storyteller-auto-sync-default", "storyteller-session-fixes" }) do
        eq(run("local list = T.use('build').sets['storyteller-sync'].patches; for i = #list, 1, -1 do if list[i] == '" .. patch .. "' then table.remove(list, i) end end\n" .. BUILD:format(ONE)),
            ("patches/%s.patch belongs to the set storyteller-sync and is not in its list in patch-sets.lua\n"):format(patch) .. done(1), "a list without " .. patch)
    end
    local WHERE = [[print(T.use("build").sets["storyteller-sync"].base()); T.check(true); T.finish()]]
    write("cache/host-env", "KOREADER_STOCK=/x\nSTORYTELLERSYNC_SRC=/from/the/cache\n")
    local cache = " FERN_TEST_CACHE=" .. quote(fern .. "/cache")
    eq(run(WHERE, { env = "STORYTELLERSYNC_SRC=/from/the/environment" .. cache }), "/from/the/environment\n" .. done(1), "its source from STORYTELLERSYNC_SRC")
    eq(run(WHERE, { env = "STORYTELLERSYNC_SRC=" .. cache }), "/from/the/cache\n" .. done(1), "its source from tests/setup-host.sh's cache")
    eq(run(WHERE, { env = "STORYTELLERSYNC_SRC= FERN_TEST_CACHE=/none" }), early(0), "its source nowhere")

    -- Patches that do not apply cleanly
    local function patch(name, hunk, from, to) write("patches/" .. name .. ".patch", hunk and ("--- %s\n+++ %s\n%s"):format(from or "a/file.lua", to or "b/file.lua", hunk) or "") end
    local DIRTY, WHY, THERE = ".patch does not apply cleanly in the set fixture: ", "patch says why on standard error", "a file it changes is missing, or one it creates is there"
    local lines = {}
    for i = 1, 9 do lines[i] = "line " .. i end
    write("source/file.lua", table.concat(lines, "\n") .. "\n")
    patch("good", "@@ -4,3 +4,3 @@\n line 4\n-line 5\n+line five\n line 6\n")
    patch("back", "@@ -4,3 +4,3 @@\n line 4\n-line five\n+line 5\n line 6\n")
    patch("other", "@@ -4,3 +4,3 @@\n line 4\n-line V\n+line five\n line 6\n")
    patch("fuzzy", "@@ -2,7 +2,7 @@\n line two\n line 3\n line 4\n-line 5\n+line five\n line 6\n line 7\n line 8\n")
    patch("moved", "@@ -5,3 +5,3 @@\n line 4\n-line 5\n+line five\n line 6\n")
    patch("creates", "@@ -0,0 +1 @@\n+line fresh\n", "/dev/null", "b/new.lua"); patch("again", "@@ -0,0 +1 @@\n+other\n", "a/new.lua", "b/new.lua")
    patch("taken", "@@ -0,0 +1 @@\n+other\n", "/dev/null")
    patch("empty")
    local HUNK = "@@ -4,3 +4,3 @@\n line 4\n-line 5\n+line five\n line 6\n"
    patch("two", HUNK .. "--- a/other.lua\n+++ b/other.lua\n" .. HUNK); write("source/other.lua", table.concat(lines, "\n") .. "\n")
    patch("missing", HUNK, "a/gone.lua", "b/gone.lua")
    patch("renames", HUNK, "a/other.lua"); patch("deletes", HUNK, nil, "/dev/null")
    for name, path in pairs({ up = "../file.lua", inner = "x/../../file.lua", root = "/file.lua", kobo = ".adds/koreader/../../file.lua", dot = "./file.lua" }) do
        patch(name, HUNK, "a/" .. path, "b/" .. path)
    end
    -- A build of a set with these patches: prints the last changed line of the file, or why there is none.
    local function fixture(patches, file, options)
        options = options or {}
        return run(([[local build = T.use("build"); build.sets.fixture = { base = function() return T.repo .. "/source" end, patches = {}, offsets = %s }
            for name in ("%s"):gmatch("%%S+") do table.insert(build.sets.fixture.patches, name) end
            local ok, result = pcall(build, "fixture", { "%s" }); if ok then for line in io.lines(result .. "/%s") do T.last = line:match("^line [f5].*") or T.last end end
            print(ok and T.last or result:match("[%%w]+%%.patch.*") or result:gsub("^.-:%%d+: ", "")); T.check(true); T.finish()]]):format(options.offsets or "nil", patches, file, file), options)
    end
    for _, case in ipairs({ { "good", "line five" }, { "good good", "good" }, { "back", "back" }, { "good back", "line 5" }, { "other", "other" }, { "good fuzzy", "fuzzy" },
            { "fuzzy", "fuzzy" }, { "creates", "line fresh", "new.lua" }, { "creates again", "again", "new.lua", THERE } }) do
        local want = case[2]:find("^line") and case[2] or case[2] .. DIRTY .. (case[4] or WHY)
        -- No terminal and input that would say yes: patch must not ask.
        eq(fixture(case[1], case[3] or "file.lua", { input = "yes y |" }), want .. "\n" .. done(1), "patches " .. case[1])
    end
    eq(fixture("missing", "gone.lua"), "the set fixture has no gone.lua\n" .. done(1), "a file nobody has")
    -- Offsets: "moved" fits one line above the one it states, and so does the second hunk of "later".
    patch("later", "@@ -1,2 +1,2 @@\n-line 1\n+line first\n line 2\n@@ -8,3 +8,3 @@\n line 7\n-line 8\n+line five\n line 9\n")
    eq(fixture("moved", "file.lua"), "moved" .. DIRTY .. "file.lua, hunk 1 is -1 lines off, not 0\n" .. done(1), "a hunk that fits at another line")
    eq(fixture("later two", "file.lua"), "later" .. DIRTY .. "file.lua, hunk 2 is -1 lines off, not 0\n" .. done(1), "a later hunk, and the first patch that is wrong")
    for offsets, want in pairs({ ["{ -1 }"] = "line five", ["{ 1 }"] = "moved" .. DIRTY .. "file.lua, hunk 1 is -1 lines off, not 1" }) do
        eq(fixture("moved", "file.lua", { offsets = '{ moved = { ["file.lua"] = ' .. offsets .. " } }" }), want .. "\n" .. done(1), "an offset that is on record: " .. offsets)
    end
    -- The same offsets, and a patch that lost its last hunk or has an offset too many on record
    patch("lost", "@@ -1,2 +1,2 @@\n-line 1\n+line first\n line 2\n")
    for _, case in ipairs({ { "later", "0, -1", "line five" }, { "lost", "0, -1", 1, 2 }, { "later", "0, -1, 0", 2, 3 }, { "later", "0", 2, 1 }, { "gone", "0", 0, 1, "good" } }) do
        local name = case[5] or case[1]
        eq(fixture(name, "file.lua", { offsets = ('{ %s = { ["%s.lua"] = { %s } } }'):format(name, case[5] and case[1] or "file", case[2]) }),
            (case[4] and ("%s.patch has %d hunks for %s.lua, and patch-sets.lua has offsets for %d"):format(name, case[3], case[5] and case[1] or "file", case[4]) or case[3]) .. "\n" .. done(1),
            "as many offsets as hunks: " .. case[1] .. ", " .. case[2])
    end
    eq(fixture("good", "file.lua", { offsets = '{ good = { ["file.lua"] = { 1 } } }' }), "good" .. DIRTY .. "file.lua, hunk 1 is 0 lines off, not 1\n" .. done(1), "a record that is no longer true")
    eq(fixture("taken", "file.lua"), "taken.patch creates file.lua, and the source has it already\n" .. done(1), "a created file that is there")
    eq(fixture("good taken", "other.lua"), "taken.patch creates file.lua, and the source has it already\n" .. done(1), "also one that was not asked for")
    for _, file in ipairs({ "file.lua", "other.lua" }) do
        eq(fixture("two", file), "line five\n" .. done(1), "a patch for two files, " .. file)
    end
    for _, name in ipairs({ "renames", "deletes" }) do
        check(fixture(name, "file.lua"):find(name .. ".patch does more than change or create a file: +++ ", 1, true), "a patch that " .. name)
    end
    -- Paths stay inside the build folder.
    local OUTSIDE = '"%s" does not name a file inside the build folder\n' .. done(1)
    for name, path in pairs({ up = "../file.lua", inner = "x/../../file.lua", root = "/file.lua", kobo = "../../file.lua", dot = "./file.lua" }) do
        eq(fixture(name, "file.lua"), name .. ".patch: " .. OUTSIDE:format(path), "a patch for " .. path)
        eq(fixture("good", path), OUTSIDE:format(path), "a request for " .. path)
    end

    -- A patch program that works around what the build checks
    local program = shell("command -v patch"):gsub("\n$", "")
    os.execute("rm -f " .. quote(fern .. "/bin/rm"))
    for name, case in pairs({
        ["patch gets no input"] = { 'if read -r answer; then exit 1; fi\nexec PROGRAM "$@"', "good", "line five" },
        ["a reject file without a word"] = { 'PROGRAM "$@" && : >file.lua.rej', "good", "good" .. DIRTY .. WHY },
        ["fuzz without an error"] = { 'PROGRAM "$@" | sed "s/ at 4/ at 4 with fuzz 1/"', "good", "good" .. DIRTY .. "file.lua, hunk 1 is nil lines off, not 0" },
        ["a hunk without a word"] = { 'PROGRAM "$@" | grep -v Hunk', "good", "good" .. DIRTY .. "file.lua, hunk 1: patch says nothing about it" },
        ["another hunk's number"] = { 'PROGRAM "$@" | sed "s/^Hunk #1/Hunk #2/"', "good", "good" .. DIRTY .. "file.lua, hunk 1: patch says nothing about it" },
        ["a hunk too many"] = { 'PROGRAM "$@" | sed "/^Hunk/p"', "good", "good" .. DIRTY .. "patch says something about 2 hunks, not 1" },
        ["patch looks for no missing file"] = { 'echo ran >>"$TMPDIR/../ran"; exec PROGRAM "$@"' },
    }) do
        write("bin/patch", "#!/bin/sh\n" .. case[1]:gsub("PROGRAM", function() return quote(program) end) .. "\n")
        os.execute("chmod +x " .. quote(fern .. "/bin/patch"))
        local env = "PATH=" .. quote(fern .. "/bin") .. ':"$PATH"'
        if case[2] == "good" then eq(fixture("good", "file.lua", { env = env, input = "yes y |" }), case[3] .. "\n" .. done(1), name)
        else -- only a build of the whole plugin gets as far as patch without a file to change
            eq(run([[local build = T.use("build"); table.insert(build.sets["storyteller-sync"].patches, 1, "missing")
                print(select(2, pcall(build, "storyteller-sync")):match("[^ ]+%.patch.*")); T.check(true); T.finish()]], { env = env }),
                "missing" .. DIRTY:gsub("fixture", "storyteller-sync") .. THERE .. "\n" .. done(1), name)
            eq(shell("cat " .. quote(fern .. "/ran") .. " 2>/dev/null"), "", name .. ": it did not run")
        end
    end
    check(run([[local build = T.use("build"); build.sets.fixture = { base = function() return T.repo .. "/source" end, patches = { "empty" } }
        print(pcall(build, "fixture", { "file.lua" })); T.check(true); T.finish()]]):find("empty.patch changes no file", 1, true), "an empty patch is an error")
    eq(run([[local build, sets = T.use("build"), T.use("build").sets; local first = sets.koreader.patches[1]
        local again = build("koreader", { "koreader.sh" }, first); sets.koreader.base = function() return again end
        print(select(2, pcall(build, "koreader", { "koreader.sh" })):match("[^ ]+%.patch.*")); T.check(true); T.finish()]]),
        "koreader-v2026.07.1-fern-brand" .. DIRTY:gsub("fixture", "koreader") .. WHY .. "\n" .. done(1), "a source that has the first patch already")
    -- All of Storyteller Sync, from a source named from the folder the test starts in
    source(COPY)
    eq(run(BUILD:format(ONE), { env = "STORYTELLERSYNC_SRC=plugin/source", from = fern }), "StorytellerSuspendSync.lua \n" .. done(1), "a source named from there")
end

local function trees()
    local STOCK = "print(T.stock(), package.path:match('^[^;]*'), package.cpath); T.check(true); T.finish()"
    local function at(tree) return tree .. "\t" .. tree .. "/frontend/?.lua\t\n" .. done(1) end
    write("cache/host-env", "LUAJIT=/x\nKOREADER_STOCK=/from/the/cache\n"); write("home/.cache/fern-test/host-env", "KOREADER_STOCK=/from/home\n")
    local cache, home = " FERN_TEST_CACHE=" .. quote(fern .. "/cache"), " HOME=" .. quote(fern .. "/home")
    eq(run(STOCK, { env = "KOREADER_STOCK=/from/the/environment" .. cache .. home }), at("/from/the/environment"), "stock from KOREADER_STOCK")
    eq(run(STOCK, { env = "KOREADER_STOCK=" .. cache .. home }), at("/from/the/cache"), "stock from tests/setup-host.sh's cache")
    eq(run(STOCK, { env = "KOREADER_STOCK=" .. home .. " env -u FERN_TEST_CACHE" }), at("/from/home"), "stock from the cache in the home folder")
    check(run(STOCK, { env = "KOREADER_STOCK= FERN_TEST_CACHE=/none" }):find(early(0), 1, true), "no stock anywhere")

    local PLUGIN = "print(T.plugin()); T.check(true); T.finish()"
    eq(run(PLUGIN, { env = "AUDIOBOOK_FORK=" }), fern .. "/forks/audiobook.koplugin\n" .. done(1), "the plugin checkout in the repo")
    eq(run(PLUGIN, { env = "AUDIOBOOK_FORK=" .. quote(fern .. "/other") }), fern .. "/other\n" .. done(1), "the plugin in AUDIOBOOK_FORK")
    eq(run(PLUGIN, { env = "AUDIOBOOK_FORK=" .. quote(fern .. "/none") }), early(0), "no plugin there")

    -- The load lines of the README
    local readme, lines = read(repo .. "/tests/support/README.md"), {}
    for line in readme:gmatch("| `(local T = [^`]*)` |") do lines[#lines + 1] = line .. "\n" end
    eq(#lines, 3, "the README has three load lines")
    local OWN = "print(T.use('own').count, T.use('build') == 'local', T.use('process').now ~= nil, T.repo); T.check(true); T.finish()"
    local function loaded(own, collides) return ("%s\t%s\ttrue\t%s\n"):format(own, collides, fern) .. done(1) end
    for _, from in ipairs({ { fern, "" }, { fern .. "/tests", "../" }, { "/", fern .. "/" } }) do
        for i, file in ipairs({ "tests/one.lua", "tests/area/one.lua", "forks/audiobook.koplugin/tests/one.lua" }) do
            eq(run(i == 1 and "print(T.repo); T.check(true); T.finish()" or OWN, { file = file, load = lines[i], from = from[1], path = from[2] .. file, env = "env -u FERN_TESTS" }):gsub("\t", " "),
                (i == 1 and fern .. "\n" .. done(1) or loaded("0", "true")):gsub("\t", " "), file .. " run from " .. from[1])
        end
    end
    os.execute("mkdir -p " .. quote(fern .. "/plugin/tests"))
    eq(run("print(T.repo); T.check(true); T.finish()", { file = "plugin/tests/one.lua", load = lines[3], env = "FERN_TESTS=" .. quote(fern .. "/tests") }),
        fern .. "\n" .. done(1), "a plugin test finds the library through FERN_TESTS")

    -- The README's test works as it stands, and fails without its patch.
    local example = readme:match("\n```lua\n(%-%- run%-host:.-)```")
    write("patches/2-fern-clock-format.lua", read(repo .. "/patches/2-fern-clock-format.lua"))
    eq(run(example, { load = "" }), done(4), "the README's test")
    write("patches/2-fern-clock-format.lua", "")
    check(run(example, { load = "" }):find("\n4 checks, 2 failures\nexit 1$"), "the README's test without its patch")
    local windows = readme:match("```lua\n(local InfoMessage.-)```")
    eq(run("local k = T.koreader(); T.use('widgets')\n" .. windows .. "T.finish()"), done(2), "the README's window example")
end

local ok, err = xpcall(function()
    assert(folder ~= "" and os.execute(("mkdir -p %s && cd %s && mkdir -p patches tests/area/support forks/audiobook.koplugin/tests/support other bin tmp source cache home/.cache/fern-test && cp -R %s tests/ && cp %s/patches/*.patch patches/")
        :format(quote(fern), quote(fern), quote(repo .. "/tests/support"), quote(repo))) == 0, "cannot copy the library")
    for _, place in ipairs({ "tests/area", "forks/audiobook.koplugin/tests" }) do
        write(place .. "/support/own.lua", "return function() return { count = 0 } end"); write(place .. "/support/build.lua", "return function() return 'local' end")
    end
    write("forks/audiobook.koplugin/mediaengine.lua", ""); write("other/mediaengine.lua", "")
    ends(); children(); processes(); scenes(); builds(); trees()
end, debug.traceback)
if folder ~= "" then os.execute("chmod -R u+rwx " .. quote(folder) .. "; rm -rf " .. quote(folder)) end
if not ok then check(false, tostring(err)) end
print(("%d checks, %d failures"):format(checks, failures))
os.exit(failures == 0 and 0 or 1)
