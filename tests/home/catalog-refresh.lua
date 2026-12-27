-- run-host:
-- covers: patches/storyteller-home/StorytellerHome.lua patches/storyteller-home/StorytellerHomeModel.lua
-- tier: everyday
-- When Home asks Storyteller for its catalog again, and what it shows of the answer: after Sync,
-- a wake or Wi-Fi connecting, with one quiet retry after a network failure. The download queue and the covers
-- have their own tests.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local H = T.use("controller")

local function uuid(n) return ("00000000-0000-0000-0000-%012d"):format(n) end
local function catalog(title) -- as the server sends it
    return { { uuid = uuid(1), title = title or "First", ebook = { fileSize = 10 } },
        { uuid = uuid(2), title = "Second", ebook = { fileSize = 20 } } }
end
local offline = { nil, "Storyteller network request failed.", "offline" }
local answer = { catalog() }
local transport = {
    redact = function(text) return (tostring(text):gsub("%a+://%S+", "<url>")) end,
    catalog = function() return unpack(answer, 1, 3) end,
}
local Home = H.start(transport)
local shown, rebuilds = true, 0
-- Home's FileManager window, and what lies above it.
local home_window = {}
local windows = { home_window }
function H.manager.topdown_widgets_iter()
    local index = 0
    return function() index = index + 1; return windows[index] end
end
local function newHome()
    local view = Home.new({ path = "/Books", path_items = {}, ui = home_window, refreshPath = function() end },
        function() return shown end, function() end)
    function view.rebuild() rebuilds = rebuilds + 1 end -- luacheck: ignore
    return view
end
local view = newHome()
local state = view.state
local function requests() return #H.workers end
local function retries()
    local count = 0
    for _, task in ipairs(H.tasks) do if task.delay == 5 then count = count + 1 end end
    return count
end
local function logged(text)
    for _, line in ipairs(H.logged) do if line:find(text, 1, true) then return true end end
    return false
end
-- One automatic refresh from start to end, well after any other.
local function refresh()
    H.now = H.now + 600
    view:refresh(false)
    H.finish()
end

-- ── The account ─────────────────────────────────────────────────────────
-- A saved sign-in gets the plugin's missing defaults, but never auto_sync: the plugin reads a stored
-- auto_sync as the user's choice.
T.eq(H.sign_in.sync_forward, 1, "the sign-in has the plugin's default for a newer position")
T.eq(H.sign_in.pages_before_update, 5, "and for the pages before an update")
T.eq(H.sign_in.auto_sync, nil, "Home stores no auto_sync")

-- ── What a refresh changes ──────────────────────────────────────────────
view:refresh(true)
T.eq(view:catalogStatus(), "refreshing", "Home knows a refresh runs")
H.finish()
T.check(rebuilds == 1 and #state.books == 2, "the first catalog is shown")
T.eq(H.value(H.dir .. "catalog.json").books, state.books, "and saved")
T.eq(#H.signs, 1, "a requested refresh reports success")
T.check(H.signs[1].kind == "sync" and H.signs[1].detail:find("catalog", 1, true), "and says it is about the catalog")
local books = state.books
H.files[H.dir .. "catalog.json"] = nil
view:refresh(true)
H.finish()
T.check(rebuilds == 1 and state.books == books and not H.files[H.dir .. "catalog.json"],
    "an unchanged catalog keeps the current grid")
answer = { catalog("New title") }
view:refresh(true)
H.finish()
T.check(rebuilds == 2 and state.books[1].title == "New title", "a changed catalog updates the grid")
T.check(H.files[H.dir .. "catalog.json"], "and the saved copy")
T.check(#H.signs == 3 and H.signs[2].kind == "sync" and H.signs[3].kind == "sync", "each requested refresh has its sign")

-- ── One quiet retry after a network failure ─────────────────────────────
-- It runs 5 s later on connected Wi-Fi, or with the next refresh, whichever comes first. Home never waits on
-- the quiet Wi-Fi DNS check or starts a connection for it.
require("ui/network/manager").quietWifi = { whenOnline = function() error("Home must not wait on the quiet Wi-Fi check") end }
answer = offline
local before, signs = requests(), #H.signs
refresh()
T.check(requests() == before + 1 and retries() == 1, "one pending retry after a network failure")
T.eq(view:catalogStatus(), "unreachable", "a first network failure is not an error")
T.eq(#H.signs, signs, "and shows no sign")
T.check(logged("catalog refresh failed: offline Storyteller network request failed."), "its cause is logged")
T.check(logged("retrying once"), "and the retry")
H.now = H.now + 5
H.run(5)
T.eq(requests(), before + 2, "the retry runs 5 s later on connected Wi-Fi")
H.finish()
T.eq(retries(), 0, "a failed retry is not retried again")
T.eq(view:catalogStatus(), "error", "a network failure that outlasts the retry is an error")
T.eq(#H.signs, signs + 1, "with one sign")
T.check(H.signs[#H.signs].kind == "sync-failed" and H.signs[#H.signs].detail == offline[2], "that gives the cause")
-- The timed retry opens a 3 s merge window like any automatic refresh.
H.now = H.now + 1
view:refresh(false)
T.eq(requests(), before + 2, "a refresh within 3 s of the timed retry is merged")

-- A refresh before the timer (Wi-Fi connecting with Home on screen) is the retry.
before = requests()
refresh()
T.check(retries() == 1 and view:catalogStatus() == "unreachable", "away from a wake it is retried the same way")
H.now = H.now + 1
view:refresh(false)
T.eq(requests(), before + 2, "the pending retry is never merged away")
H.finish()
T.check(view:catalogStatus() == "error" and retries() == 1, "the event's refresh used up the retry: only its old timer is left")
T.eq(#H.signs, signs + 1, "a repeated automatic failure shows no new sign")
H.run(5)
T.eq(requests(), before + 2, "the timer of a used retry sends nothing")

-- Success ends the pending retry.
before = requests()
refresh()
T.check(requests() == before + 1 and retries() == 1, "a new failure has a new retry")
answer = { catalog("New title") }
H.now = H.now + 1
view:refresh(false)
H.finish()
T.eq(view:catalogStatus(), "ready", "a refresh that succeeds clears the failure")
T.eq(#H.signs, signs + 1, "an automatic refresh finishes quietly")
H.run(5)
T.eq(requests(), before + 2, "no retry after a success")

-- Without a connection the timer leaves the retry for the connection's refresh.
answer = offline
before = requests()
refresh()
T.eq(retries(), 1, "a retry is pending as Wi-Fi goes away")
H.connected = false
H.run(5)
T.eq(requests(), before + 1, "no retry while disconnected")
H.connected = true
H.now = H.now + 1
view:refresh(false)
T.eq(requests(), before + 2, "the connection's refresh is the retry")
H.finish()
T.eq(view:catalogStatus(), "error", "and its failure is final")

-- No retry for a failure that is not the network's, or without Wi-Fi.
answer = { nil, "Storyteller rejected the saved sign-in.", "login" }
refresh()
T.check(retries() == 0 and view:catalogStatus() == "login", "a sign-in failure is reported at once")
answer, before = offline, requests()
H.connected = false
H.now = H.now + 600
view:refresh(false)
T.check(requests() == before and retries() == 0, "no request and no retry while disconnected")
H.connected = true

-- A requested refresh remains requested when the automatic retry takes over.
signs = #H.signs
view:refresh(true)
H.finish()
T.check(view:catalogStatus() == "unreachable" and #H.signs == signs, "a requested refresh waits for its retry too")
answer = { catalog("New title") }
H.now = H.now + 5
H.run(5)
H.finish()
T.check(view:catalogStatus() == "ready" and #H.signs == signs + 1 and H.signs[#H.signs].kind == "sync",
    "and shows its sign after the retry")
T.eq(H.wifi_requests, 0, "none of this touched Wi-Fi")

-- ── What the log says of a worker ───────────────────────────────────────
H.logged = {}
H.now = H.now + 600
view:refresh(false)
H.killedByKernel()
T.check(logged("catalog_job worker ended without a result") and not logged("network request failed"),
    "a worker that was killed is not logged as a network error")
-- On the Kobo a worker first makes itself the kernel's first choice when memory runs out, then checks its parent.
H.system.os = "Linux"
local order = {}
function H.open(path, mode)
    if path ~= "/proc/self/oom_score_adj" or mode ~= "w" then return nil end
    return { write = function(_, text) order[#order + 1] = "score " .. text; return true end, close = function() return true end }, true
end
function H.prctl(option, signal, a, b, c)
    T.check(option == 1 and signal == 9 and a == 0 and b == 0 and c == 0, "the worker asks to be stopped with its parent")
    order[#order + 1] = "parent"
    return 0
end
transport.catalog = function() error("socket failure for https://fixture.invalid/api", 0) end
H.logged = {}
refresh()
T.eq(table.concat(order, ", "), "score 1000, parent", "a worker prepares for low memory before anything else")
T.check(logged("catalog_job worker error: socket failure for <url>"), "a worker's own error is logged")
T.check(not logged("fixture.invalid"), "without the server's address")
H.system.os, H.open = "Other", nil

-- ── Wi-Fi connecting and a wake, with Home on screen ────────────────────
transport.catalog = function() return catalog() end
Home = H.start(transport)
view = newHome()
H.now = H.now + 600
local start = #H.workers
local function sent() H.run(0); return #H.workers - start end
H.listener.onNetworkConnected({})
T.eq(sent(), 1, "Wi-Fi connecting refreshes the catalog while Home shows")
H.listener.onResume({})
T.eq(sent(), 1, "no second request while one runs")
H.finish()
H.now = H.now + 1
H.listener.onResume({})
T.eq(sent(), 1, "a wake less than 3 s after the last refresh is merged")
H.now = H.now + 5
H.listener.onResume({})
T.eq(sent(), 2, "a wake refreshes the catalog while Home shows")
H.finish()
H.now = H.now + 5
H.listener.onResume({})
H.listener.onNetworkConnected({})
H.listener.onNetworkConnected({})
T.eq(sent(), 3, "events in the same moment make one request")
H.finish()
H.now, shown = H.now + 5, false
H.listener.onNetworkConnected({})
H.listener.onResume({})
T.eq(sent(), 3, "no refresh while Home isn't on screen")
-- A wake before Wi-Fi is back waits for the connection, then refreshes once.
shown, H.connected = true, false
H.listener.onResume({})
T.eq(sent(), 3, "no request before Wi-Fi is connected")
H.connected = true
H.listener.onNetworkConnected({})
T.eq(sent(), 4, "the connection after a wake refreshes the catalog")
H.finish()
-- Home under full-screen History is not on screen.
H.now = H.now + 5
windows = { { covers_fullscreen = true }, home_window }
H.listener.onNetworkConnected({})
T.eq(sent(), 4, "no refresh while History covers Home")
windows = { { toast = true }, home_window }
H.listener.onNetworkConnected({})
T.eq(sent(), 5, "a small window over Home doesn't stop the refresh")

-- ── Leaving Home ────────────────────────────────────────────────────────
-- Opening a book stops a catalog request still running and its pending retry.
local kills = H.kills
T.eq(view:catalogStatus(), "refreshing", "a request runs as a book opens")
Home.stopCatalog()
T.check(H.kills == kills + 1 and view:catalogStatus() ~= "refreshing", "it is stopped")
H.run()
T.check(view:catalogStatus() ~= "error", "a stopped request publishes nothing")
view:dispose()
H.now = H.now + 5
H.listener.onNetworkConnected({})
T.eq(sent(), 5, "no refresh after Home is gone")
T.eq(H.wrong_kills, 0, "every worker that was stopped was running, and was killed")
T.finish()
