-- run-host:
-- covers: forks/audiobook.koplugin/focusdim.lua forks/audiobook.koplugin/highlightmanager.lua
-- covers: forks/audiobook.koplugin/mediaengine.lua forks/audiobook.koplugin/pagebuttons.lua
-- covers: forks/audiobook.koplugin/utils.lua patches/FernHardcover.lua patches/FernHardcoverCover.lua
-- covers: patches/FernFields.lua patches/FernWindow.lua
-- tier: everyday
-- The Undo bar and page buttons on stock's window stack, with every input hook installed in device order: the
-- dialogs' page buttons, the physical page hold, the reader's close refresh and the narration page buttons.
-- The bar sits above every window in its own box, never blocks or flashes the book, runs undo once and
-- closes on a tap, a key, its timer or a full-screen window. A toast or the bar closing on a page key passes
-- the whole key on; a dialog that closes on it keeps it. Last, a jump offers its way back.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local k = T.koreader{ ui = "stock", color = false }
local widgets = T.use("widgets")
local check, ui, noop = T.check, k.ui.manager, function() end
local W, H = 1264, 1680
T.module("audiobook_gettext", require("gettext"))
T.module("ui/widget/textviewer", widgets.class{ init = function() end }) -- stock's needs the PDF library
T.module("ui/network/manager", {}) -- the file browser's helpers ask for it; nothing here goes online
T.module("kobo_theme", { press = function() return false, nil, 0.1 end })
k.settings.home_dir = "/Books"
local Geom, Notification = require("ui/geometry"), require("ui/widget/notification")
-- Stock's reader of the key events; the page-hold hook wraps it.
function k.device.input.handlePowerManagementOnlyEv() end
function k.device.input:handleKeyBoardEv(raw)
    return { handler = raw.handler, args = { { key = raw.key, modifiers = {},
        match = function(self, sequence)
            local keys = type(sequence[1]) == "table" and sequence[1] or sequence
            for _, key in ipairs(keys) do if key == self.key or key == "Any" then return true end end
        end } } }
end
k.device.input.group.Any = { "Any" }

local Popup = T.patch("KoboPopup")
local over_reader = true
Popup.overReader = function() return over_reader end
local Shared = T.patch("2-fern-dialogs-shared")
T.patch("2-physical-page-hold")
T.patch("2-reader-close-refresh")
local PageButtons = dofile(T.plugin() .. "/pagebuttons.lua")
local HighlightManager = dofile(T.plugin() .. "/highlightmanager.lua")
local Undo = T.patch("KoboUndo")
check(package.loaded.kobo_undo == Undo, "KoboUndo publishes package.loaded.kobo_undo")

-- Draw what is due; how many of the refreshes since the last call flash the whole screen.
local function fulls()
    local count = 0
    ui:forceRePaint()
    for i = #k.screen_refreshes, 1, -1 do
        if k.screen_refreshes[i].mode == "Full" or k.screen_refreshes[i].mode == "FlashUI" then count = count + 1 end
        k.screen_refreshes[i] = nil
    end
    return count
end
local frame = fulls

local function buttonText(undo) return undo.button[1][1][1].text end
local function screenful() return Geom:new{ x = 0, y = 0, w = W, h = H } end
-- A window that records what reaches it as "handler:gesture or key".
local got
local function open(view, consumes)
    k.ui.reset()
    view.covers_fullscreen, view.dimen, view.paintTo = true, screenful(), noop
    function view:handleEvent(event)
        local argument = event.args and event.args[1]
        got[#got + 1] = event.handler .. ":" .. tostring(type(argument) == "table" and (argument.ges or argument.key) or "")
        return consumes
    end
    got = {}
    ui:show(view)
    frame()
    got = {}
    return view
end
local function openBook() return open({ name = "ReaderUI", document = {} }) end
local function count(what)
    local n = 0
    for _, event in ipairs(got) do if event == what then n = n + 1 end end
    return n
end
local function received(what) return count(what) > 0 end
local function gesture(kind, x, y)
    ui:handleInputEvent({ handler = "onGesture", args = { { ges = kind, pos = Geom:new{ x = x, y = y, w = 0, h = 0 } } } })
end
local function key(handler, name, time)
    ui:handleInputEvent(k.device.input:handleKeyBoardEv{ handler = handler, key = name, code = 194,
        time = { sec = 0, usec = time } })
end
-- A page key held for so long: the press, two repeats and the release.
local function hold(name)
    key("onKeyPress", name, 100000)
    key("onKeyRepeat", name, 200000)
    key("onKeyRepeat", name, 300000)
    key("onKeyRelease", name, 400000)
end

-- ── The bar ─────────────────────────────────────────────────────────────
-- Toast layer: above a modal window, and its box is its own.
openBook()
local dial_events = 0
local dial = { modal = true, name = "SpeedDial", handleEvent = noop, paintTo = noop,
    dimen = Geom:new{ x = 300, y = 900, w = 600, h = 500 } }
ui:show(dial); frame()
local undone = 0
local bar = Undo.show{ text = "Speed removed", undo = function() undone = undone + 1 end }
check(ui._window_stack[#ui._window_stack].widget == bar, "the Undo is not on top of the modal dial")
check(bar.toast == true and bar.fern_no_close_flash == true, "the Undo is not a passive toast")
check(bar.timeout == Undo.TIMEOUT, "the Undo does not carry its timeout")
check(bar.dimen.w < W and bar.dimen.h < H and bar.dimen.y > 0, "the Undo's window box is the screen")
local b = bar:bounds()
check(bar.dimen.x == b.x and bar.dimen.y == b.y and bar.dimen.w == b.w and bar.dimen.h == b.h,
    "the Undo's window box is not its painted box")
check(b.y + b.h <= H - math.floor(12 * W / 420 + 0.5), "the Undo sits on the screen edge over a book")

-- A tap on the button: undo once, no window sees the touch or the tap.
local bx, by = bar.button.dimen.x + 5, bar.button.dimen.y + 5
dial.handleEvent = function() dial_events = dial_events + 1 end
local asked = #k.ui.refreshes
gesture("touch", bx, by); k.ui.advance(0.2)
check(#k.ui.refreshes == asked, "touching Undo refreshed the screen")
gesture("tap", bx, by)
check(undone == 1, "a tap on Undo ran undo " .. undone .. " times")
check(dial_events == 0, "a tap on the Undo button reached the window beneath")
check(Undo.current() == nil and not ui:isWidgetShown(bar), "the Undo stayed after Undo")
gesture("tap", bx, by)
check(undone == 1, "undo ran twice")
ui:close(dial)
check(fulls() == 1, "closing the dial over the book should flash once (not the Undo's doing)")

-- Leaving on its timer over a book: no full flash.
openBook()
bar = Undo.show{ text = "Highlight deleted", undo = noop }
frame()
k.ui.advance(Undo.TIMEOUT)
check(not ui:isWidgetShown(bar), "the timer did not close the Undo")
check(fulls() == 0, "the Undo's timed close flashed the book")

-- A tap elsewhere: closes, the reader still gets the touch and the tap, no flash.
openBook()
local expired = 0
bar = Undo.show{ text = "Note deleted", undo = noop, expire = function() expired = expired + 1 end }
frame()
gesture("hold_release", 600, 300)
check(ui:isWidgetShown(bar), "the release of the hold that showed the Undo closed it")
gesture("touch", 600, 300)
check(ui:isWidgetShown(bar), "a touch alone closed the Undo")
gesture("tap", 600, 300)
check(not ui:isWidgetShown(bar) and expired == 1, "a tap elsewhere did not close the Undo once")
check(received("onGesture:touch") and received("onGesture:tap"), "the reader missed the touch or tap under the Undo")
check(fulls() == 0, "a tap that closed the Undo flashed the book")

-- A tap on the label area passes through to the page.
openBook()
bar = Undo.show{ text = "Bookmark removed", undo = function() error("label tap ran undo") end }
frame()
gesture("tap", bar.frame_rect.x + 20, bar.frame_rect.y + 20)
check(not ui:isWidgetShown(bar), "a tap on the label did not close the Undo")
check(received("onGesture:tap"), "a tap on the label did not reach the page")

-- A page press: closes the Undo and still turns the page through the page-hold hook.
openBook()
bar = Undo.show{ text = "Highlight deleted", undo = noop }
frame()
key("onKeyPress", "RPgFwd", 100000)
check(not ui:isWidgetShown(bar), "a page press did not close the Undo")
key("onKeyRelease", "RPgFwd", 200000)
check(received("onKeyPress:RPgFwd"), "the page press did not reach the reader through the page-hold hook")
check(fulls() == 0, "a page press that closed the Undo flashed the book")

-- Narration: the page buttons still find the player while the Undo shows, and the bar stays above the
-- minified player.
local reader = openBook()
local store = { getSetting = function(_, _, default) return default end }
local player = { _plugin_chrome = true, plugin = store, visible = true, _minimized = true, ui_widget = reader,
    _applyVolume = noop, onPlayPause = noop, onSkipForward = noop, handleEvent = noop, paintTo = noop,
    dimen = Geom:new{ x = 400, y = H - 200, w = 460, h = 120 } }
store.media_sync = { playback_bar = player, state = "playing" }
ui:show(player)
bar = Undo.show{ text = "Speed removed", undo = noop }
check(PageButtons.player() == player, "the page buttons lost the narration player under the Undo")
local fb = bar:bounds()
check(fb.y + fb.h <= player.dimen.y, "the Undo covers the minimized narration player")

-- The narration highlight refreshes the page around the Undo.
local before = #k.ui.refreshes
local highlight = setmetatable({ ui = { dialog = reader }, plugin = { media_sync = store.media_sync } },
    { __index = HighlightManager })
highlight:_refreshReader("ui", { x = 0, y = 0, w = W, h = H })
local pieces = {}
for i = before + 1, #k.ui.refreshes do
    local refresh = k.ui.refreshes[i]
    if refresh.widget == reader and refresh.region then pieces[#pieces + 1] = refresh.region end
end
check(#pieces > 0, "the narration highlight refresh was skipped with the Undo up")
for _, r in ipairs(pieces) do
    local inside = r.x >= fb.x and r.y >= fb.y and r.x + r.w <= fb.x + fb.w and r.y + r.h <= fb.y + fb.h
    check(not inside, "a highlight refresh piece lies under the Undo")
end
Undo.dismiss()
check(Undo.current() == nil, "dismiss did not close the Undo")

-- At Home: above the footer; an optional button label, with no message.
openBook()
over_reader = false
bar = Undo.show{ button = "Back to p. 123", undo = noop }
check(bar.label == nil and buttonText(bar) == "Back to p. 123", "the button label option did not apply")
check(bar:bounds().w < math.min(W - 64, math.floor(372 * W / 420)), "a button-only Undo is as wide as a message bar")
local footer = math.floor(39 * W / 420 + 0.5)
check(bar:bounds().y + bar:bounds().h <= H - footer, "the Undo covers Home's footer")
-- A new Undo replaces the last one, whose action stays done.
local first_expired = false
Undo.show{ text = "Removed from history", undo = noop, expire = function() first_expired = true end }
Undo.show{ text = "Removed from collection", undo = noop }
check(first_expired, "a new Undo did not close the previous one")
Undo.dismiss()
over_reader = true

-- A full-screen window opening closes the bar (its action stays done); a modal popup or sheet over the
-- page does not.
openBook()
local kept = 0
bar = Undo.show{ text = "Speed removed", undo = noop, expire = function() kept = kept + 1 end }
local popup = { modal = true, handleEvent = noop, paintTo = noop, dimen = screenful() }
ui:show(popup)
check(ui:isWidgetShown(bar), "a popup opening closed the Undo")
ui:close(popup)
local full = { covers_fullscreen = true, handleEvent = noop, paintTo = noop, dimen = screenful() }
ui:show(full)
check(not ui:isWidgetShown(bar) and kept == 1, "a full-screen window opening did not close the Undo once")
check(fulls() <= 1, "closing the Undo for a full-screen window added a flash")
ui:close(full)

-- Kept toasts take the Undo's place.
openBook()
local px, py = Undo.place(600, 100)
check(px == math.floor((W - 600) / 2), "Undo.place is not centered")
check(py + 100 <= H - math.floor(12 * W / 420 + 0.5), "Undo.place lies on the screen edge")

-- ── Page buttons that close something ──────────────────────────────────────
check(type(Shared) == "table" and Shared.PAGE_KEYS, "the restyle does not publish its page buttons")
local function toast(text)
    local notice = Notification:new{ text = text }
    ui:show(notice)
    check(notice.toast == true, "the stock Notification is not a toast")
    return notice
end

-- A stock toast over a list: the whole held press reaches the list.
open({ name = "TOC" }, true)
local notice = toast("Font size set to: 22")
hold("RPgFwd")
check(not ui:isWidgetShown(notice), "the page press did not close the toast")
check(count("onKeyPress:RPgFwd") == 1, "the press that closed a toast did not reach the list")
check(count("onKeyRepeat:RPgFwd") == 2, "a toast closing swallowed the held key's repeats (got "
    .. count("onKeyRepeat:RPgFwd") .. ")")
check(count("onKeyRelease:RPgFwd") == 1, "a toast closing swallowed the key's release")
check(next(Shared._swallowed) == nil, "the hook still holds a key after the release")

-- A stock toast over the book: the page turns and the release arrives; the next press turns again.
open({ name = "ReaderUI", document = {} }, true)
notice = toast("Selection copied to clipboard.")
key("onKeyPress", "RPgFwd", 100000)
key("onKeyRelease", "RPgFwd", 150000)
check(not ui:isWidgetShown(notice), "the page press did not close the toast over the book")
check(count("onKeyPress:RPgFwd") == 1 and count("onKeyRelease:RPgFwd") == 1,
    "the reader missed the press or release that closed a toast")
key("onKeyPress", "RPgFwd", 300000)
key("onKeyRelease", "RPgFwd", 350000)
check(count("onKeyPress:RPgFwd") == 2, "the next press after a toast did not turn the page")

-- The Undo bar over a list: same as a toast.
open({ name = "Bookmarks" }, true)
bar = Undo.show{ text = "Bookmark removed", undo = noop }
hold("RPgBack")
check(not ui:isWidgetShown(bar), "the page press did not close the Undo")
check(count("onKeyPress:RPgBack") == 1 and count("onKeyRepeat:RPgBack") == 2
    and count("onKeyRelease:RPgBack") == 1, "the Undo closing swallowed part of a held page key")

-- A dismissable dialog that closes on the press keeps that press.
open({ name = "TOC" }, true)
local dialog = { name = "ConfirmBox", modal = true, paintTo = noop, dimen = Geom:new{ x = 100, y = 500, w = 1000, h = 400 } }
function dialog:handleEvent(event)
    if event.handler == "onKeyPress" then ui:close(self); return true end
end
ui:show(dialog)
got = {}
hold("RPgFwd")
check(not ui:isWidgetShown(dialog), "the page press did not close the dialog")
check(#got == 0, "a held key that closed a dialog went on to the list: " .. table.concat(got, ", "))
hold("RPgFwd")
check(count("onKeyPress:RPgFwd") == 1 and count("onKeyRepeat:RPgFwd") == 2,
    "the next held press after a dialog did not page the list")

-- A Notification that is not a toast consumes the key it closes on.
open({ name = "TOC" }, true)
notice = Notification:new{ text = "Stays until tapped", toast = false }
ui:show(notice)
got = {}
hold("RPgFwd")
check(not ui:isWidgetShown(notice), "a page press did not close a non-toast Notification")
check(#got == 0, "a non-toast Notification passed its key on: " .. table.concat(got, ", "))

-- ── Narration page buttons installed over the hooks ─────────────────────
-- On the device they wrap the input entry point after the Undo loads and keep a press while narrating to
-- themselves; the page-hold hook keeps a long hold. Both must still close the bar.
PageButtons.install()
G_reader_settings:saveSetting("audiobook_settings", { page_buttons_on_down = false }) -- a hold still jumps
player.ui_widget = openBook()
ui:show(player)
bar = Undo.show{ text = "Highlight deleted", undo = noop }
check(PageButtons.player() == player, "the narration player is not found before the press")
key("onKeyPress", "RPgFwd", 100000)
check(not ui:isWidgetShown(bar), "a page press while narrating did not close the Undo")
key("onKeyRelease", "RPgFwd", 200000)
ui:close(player)
openBook()
bar = Undo.show{ text = "Note deleted", undo = noop }
key("onKeyPress", "RPgBack", 100000)
check(not ui:isWidgetShown(bar), "a long page hold did not close the Undo at its press")
key("onKeyRelease", "RPgBack", 900000)
check(received("onGoToBeginning:"), "the long page hold no longer reaches the reader")

-- ── The way back from a jump ────────────────────────────────────────────
local page, went_back = 3, 0
local book = { document = {}, getCurrentPage = function() return page end,
    pagemap = { wantsPageLabels = function() return true end, getCurrentPageLabel = function() return "iii" end } }
local link = { ui = book, location_stack = {} }
function link:getCurrentLocation() return { page = page } end
function link:addCurrentLocationToStack(origin)
    self.location_stack[#self.location_stack + 1] = origin or self:getCurrentLocation()
end
function link:onGoBackLink()
    page = table.remove(self.location_stack).page
    went_back = went_back + 1
end
book.link = T.module("apps/reader/modules/readerlink", link)
local go_to = T.module("apps/reader/modules/readergoto", { ui = book, gotoPage = function() page = 7 end })
T.patch("2-fern-consistency-jump-undo")

-- The Undo a jump offers, once what it had to finish is done.
local function offered()
    k.ui.tick()
    return Undo.current()
end
link:addCurrentLocationToStack()
check(not offered(), "recording a location without a jump showed Undo")
link:addCurrentLocationToStack()
page = 9
bar = offered()
check(bar and buttonText(bar) == "Back to p. iii", "a jump did not offer the source page label")
bar.undo()
check(page == 3 and went_back == 1, "one tap did not return to the exact source through the native stack")
bar.undo()
check(went_back == 1, "a stale Undo returned to an older location")
Undo.dismiss()
link:addCurrentLocationToStack()
book.tearing_down = true
page = 11
check(not offered(), "Undo appeared after closing the book")
book.tearing_down = nil
page = 3
go_to:gotoPage()
bar = offered()
check(page == 7 and bar and buttonText(bar) == "Back to p. iii", "labeled Go to page lost its return")
bar.undo()
check(page == 3 and went_back == 2, "labeled Go to page did not return in one tap")

T.finish()
