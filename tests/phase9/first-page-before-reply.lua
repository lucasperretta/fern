-- run-host:
-- covers: patches/*.lua patches/*.patch tests/phase9/support/account.lua
-- covers: tests/sync/support/registered.lua tests/sync/support/storyteller.lua
-- tier: everyday
-- A page turned while the first check is pending must count as reading on close.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local A = T.use("account")()
local W, server = A.W, A.server
require("LocatorHelper").buildEpubSpine = function() return {} end
require("ui/network/manager").quietWifi = {
    connectFor = function() error("Wi-Fi is already connected") end,
}
A.settings.auto_sync_choice = true
A.settings.sync_on_book_boundaries = true

local function turnTo(page)
    W.page = page
    A.ui.rolling.xpointer = "/p" .. page
    A.plugin:onPageUpdate(page)
end
local function firstVisit(case)
    local saved = { storyteller_book_uuid = "book", last_xpointer = "/p10" }
    G_reader_settings:delSetting("storyteller_waiting")
    server.forget()
    server.put(case.prior, 1)
    server.read_delay = 2.5
    A.open(saved)
    A.ui.rolling.xpointer = saved.last_xpointer
    A.plugin:onReaderReady()
    W.pass(0.1)
    local book = A.plugin.book_sync
    assert(book.compare_job and server.requests() == 1, "opening read is in flight")
    if case.early then turnTo(case.early) end
    if case.returned then turnTo(10) end
    W.pass(3)
    assert(not book.compare_job and not book.dialog, "comparison finished without a position choice")
    if case.late then turnTo(case.late) end
    server.read_delay = 0
    A.plugin:onCloseDocument()
    -- KOReader saves the local pointer after CloseDocument, before closing the widget.
    saved.last_xpointer = A.ui.rolling.xpointer
    A.plugin:onCloseWidget()
    local mark = server.get()
    local page = mark and mark.locator.page
    local waiting = G_reader_settings:readSetting("storyteller_waiting") or {}
    print(("%s: local %s, Storyteller %s, writes %d, waiting %s")
        :format(case.label, saved.last_xpointer, tostring(page), server.writes(), tostring(next(waiting) ~= nil)))
    T.eq(page, case.expected, case.label .. " saves the correct Storyteller bookmark")
    T.eq(saved.last_xpointer, "/p" .. case.local_page, case.label .. " retains the local page")
    return page
end

firstVisit{ label = "no turn", local_page = 10 }
firstVisit{ label = "turn and return before reply", early = 11, returned = true, local_page = 10 }
firstVisit{ label = "turn after empty reply", late = 11, expected = 11, local_page = 11 }
firstVisit{ label = "turn before empty reply", early = 11, expected = 11, local_page = 11 }
firstVisit{ label = "real bookmark matches live page, then turn", early = 11, prior = 11, late = 12,
    expected = 12, local_page = 12 }
T.finish()
