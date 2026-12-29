-- run-host:
-- covers: patches/storyteller-sign-in-landscape.patch patches/storyteller-auto-sync-default.patch
-- covers: patches/storyteller-book-sync.patch patches/storyteller-keep-kobo-responsive-v2.patch
-- covers: patches/storyteller-session-fixes.patch patches/storyteller-suspend-sync.patch
-- covers: patches/FernHardcover.lua patches/FernHardcoverCover.lua patches/FernScrollBar.lua
-- covers: patches/KoboPressFeedback.lua
-- covers: patches/storyteller-home-sync.patch
-- covers: patches/FernFields.lua patches/FernWindow.lua
-- covers: patches/storyteller-continuous-sync.patch
-- tier: everyday
-- Storyteller Sync's sign-in window. In landscape the code to scan, the text and Cancel fit the screen, also with a
-- long server address and with larger text: the code gives way first, down to about 15 mm. In portrait the code is
-- always half the screen's width. Closing the window in any way ends the sign-in: the server is not asked again.
-- The window, its buttons, the code and its encoder are stock's own at the Kobo Libra Colour's size, in Fern's
-- dialog style. Only the letters are stand-ins, so how the window looks still needs a render.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local noop = function() end
local MM = 300 / 25.4 -- pixels
local SHORT = "https://storyteller.example.com/device"
local LONG = "https://" .. ("a-long-name-for-a-server-at-home."):rep(2) .. "example.com/a/folder/device"

-- A Kobo of its own, with Fern's dialogs and the plugin's sign-in.
local function kobo(landscape, dpi)
    local k = T.koreader{ ui = "stock", settings = { screen_dpi = dpi, flash_ui = false } }
    local widgets = T.use("widgets")
    k.screen:setRotationMode(landscape and k.screen.DEVICE_ROTATED_CLOCKWISE or k.screen.DEVICE_ROTATED_UPRIGHT)
    local Box = widgets.TextBoxWidget
    local init = Box.init
    Box._evalCharWidthList = noop
    function Box:init() -- the restyle tells a text box by its lines
        init(self)
        self.vertical_string_list = {}
        for line = 1, self.lines do self.vertical_string_list[line] = line end
    end
    T.module("ui/network/manager", { willRerunWhenOnline = function() return false end })
    k.device.setIgnoreInput = noop
    T.module("StorytellerApi", {}) -- the server
    T.module("ui/widget/textviewer", widgets.class{ init = noop }) -- stock's needs the PDF library
    T.patch("KoboTheme")
    T.patch("KoboPopup")
    T.patch("2-fern-dialogs-shared")
    T.use("storyteller")({ "StorytellerAuth.lua" })
    return k
end
-- The window as it is painted.
local function signIn(landscape, address, dpi)
    local k = kobo(landscape, dpi)
    local QRWidget, code, codes = require("ui/widget/qrwidget"), nil, 0
    local new = QRWidget.new
    function QRWidget.new(...) code, codes = new(...), codes + 1; return code end
    local cancelled = 0
    local whole_address = address .. "?user_code=FERN-2468"
    local dialog = require("StorytellerAuth").createLoginDialog(address, whole_address, "FERN-2468",
        function() cancelled = cancelled + 1 end)
    dialog:paintTo(k.screen.bb, 0, 0)
    return { k = k, dialog = dialog, code = code, codes = codes, text = whole_address, cancelled = function() return cancelled end }
end
local function tap(k, x, y)
    k.ui.manager:sendEvent(require("ui/event"):new("Gesture", { ges = "tap", time = 0,
        pos = require("ui/geometry"):new{ x = x, y = y, w = 0, h = 0 } }))
end
local function whole(window, name, smallest)
    local screen, at = window.k.screen, window.code.dimen
    local tall = screen:getHeight()
    local frame, cancel = window.dialog.movable.dimen, window.dialog.buttontable.dimen
    check(frame.y >= 0 and frame.y + frame.h <= tall and not window.dialog.cropping_widget,
        ("%s: the code, the text and Cancel fit (%d of %d px)"):format(name,
            window.dialog.title_group:getSize().h + window.dialog.buttontable:getSize().h, tall))
    check(cancel and at.y + at.h <= cancel.y, name .. ": Cancel is below the code")
    -- The code is on the screen as the encoder made it: a pixel in every square, at least.
    local wrong = 0
    for y = 0, at.h - 1, 7 do
        for x = 0, at.w - 1, 7 do
            local inside = at.x + x >= 0 and at.x + x < screen:getWidth() and at.y + y >= 0 and at.y + y < tall
            if not inside or screen.bb:getPixel(at.x + x, at.y + y):getColor8().a ~= window.code.image:getPixel(x, y):getColor8().a then
                wrong = wrong + 1
            end
        end
    end
    eq(wrong, 0, name .. ": the code is drawn whole")
    check(at.w >= smallest * MM, ("%s: the code is at least %d mm wide, to scan it (%.1f mm)"):format(name, smallest, at.w / MM))
    window.k.ui.manager:show(window.dialog)
    tap(window.k, cancel.x + cancel.w / 2, cancel.y + cancel.h / 2)
    window.k.ui.advance(1)
    eq(window.cancelled(), 1, name .. ": a tap on Cancel cancels")
end

-- The code has whole pixels for each of its squares, so it is drawn a little smaller than half the width.
local function asEver(window, name)
    local _, squares = require("ffi/qrencode").qrcode(window.text)
    eq(window.code.dimen.w, math.floor(632 / #squares) * #squares, name .. ": the code is half the screen's width")
    eq(window.codes, 1, name .. ": the window is built once")
end

-- ── It fits ─────────────────────────────────────────────────────────────
-- An address of so many characters.
local function address(length) return "https://" .. ("a-long-name."):rep(30):sub(1, length - 15) .. "/device" end
local LARGE, LARGEST = 480, 640 -- the DPI of KOReader's two largest text sizes
for _, case in ipairs({ { "", SHORT, nil, 30 }, { ", long address", LONG, nil, 30 }, { ", larger text", SHORT, LARGE, 30 },
        { ", larger text and long address", LONG, LARGE, 20 }, { ", largest text", SHORT, LARGEST, 15 } }) do
    local portrait = signIn(false, case[2], case[3])
    if case[3] ~= LARGEST then whole(portrait, "portrait" .. case[1], 30) end
    asEver(portrait, "portrait" .. case[1])
    whole(signIn(true, case[2], case[3]), "landscape" .. case[1], case[4])
end
-- Known limit: too much text even for the smallest code, and Cancel is off the screen. The code shrinks no further.
local smallest = signIn(true, LONG, LARGEST).code.dimen.w / MM
check(smallest >= 12 and smallest < 16, ("landscape, largest text and long address: the code stops at about 15 mm (%.1f mm)"):format(smallest))
-- Close to the limit, where the window still fits but leaves less room around it.
local limit = signIn(false, address(247))
whole(limit, "portrait, 247 characters", 30)
asEver(limit, "portrait, 247 characters")

-- ── It ends ─────────────────────────────────────────────────────────────
local function key(k, name)
    for _, handler in ipairs({ "onKeyPress", "onKeyRelease" }) do
        k.ui.manager:handleInputEvent({ handler = handler, args = { require("device/key"):new(name, {}) } })
    end
end
for name, close in pairs({
    ["the page button forward"] = function(k) key(k, "RPgFwd") end,
    ["the page button back"] = function(k) key(k, "RPgBack") end,
    ["a tap outside"] = function(k) tap(k, 600, 5) end,
    ["Cancel"] = function(k, dialog)
        local at = dialog.buttontable.dimen
        tap(k, at.x + at.w / 2, at.y + at.h / 2)
    end,
}) do
    local k = kobo(false)
    local Api, sign_ins, asked = require("StorytellerApi"), 0, {}
    function Api.startDeviceAuth()
        sign_ins = sign_ins + 1
        asked[sign_ins] = 0
        return true, { user_code = "FERN-2468", device_code = sign_ins, interval = 5, verification_uri = "/device" }
    end
    function Api.pollDeviceToken(_, _, sign_in)
        asked[sign_in] = asked[sign_in] + 1
        return false, "authorization_pending"
    end
    local plugin = { settings = { server_url = "https://storyteller.example.com" } }
    local Auth, windows = require("StorytellerAuth"), k.ui.windows
    Auth.startLogin(plugin)
    k.ui.advance(5)
    check(asked[1] == 1 and #windows() == 1, name .. ": the window waits and asks the server every 5 seconds")
    k.ui.manager:forceRePaint()
    close(k, windows()[1])
    k.ui.advance(1) -- a button's callback runs a moment after the tap
    eq(#windows(), 0, name .. " closes the window")
    check(not plugin.device_auth_polling, name .. " ends the sign-in")
    -- Another sign-in within those 5 seconds goes on alone.
    Auth.startLogin(plugin)
    k.ui.advance(20)
    eq(asked[1], 1, name .. ": the server is not asked again for the sign-in that ended")
    check(asked[2] == 4 and #windows() == 1, name .. ": the next sign-in waits as usual")
end
T.finish()
