-- Home with its status bar, title row and footer: tests/support/grid.lua with 2-material-library-icons.lua and
-- Home's sheets on top. Thirty books in the Home folder, five in Sea, forty in Sea/Deep.
--   local H = T.use("bars")       after T.koreader({ ui = "stock" }); H.start() shows Home
--   H.status()                    the status bar, nil in a folder above Home; H.slot.CLOCK … the numbers of its slots
--   H.takes(widget, ges, x, y)    sends a gesture through the window and says whether this widget took it: true, or
--                                 false when it went on to what lies below; nil when it never reached the widget
--   H.slotTakes(i, ges)           the same for the status bar and the middle of a slot
--   H.tapSlot(i, hold)            a tap (or a hold) there; the bar has to take it
--   H.buttons()                   the icon buttons of the footer, by icon name
--   H.press(name)                 a tap on a footer button, which has to take it unless a window lies over Home
--   H.tap(x, y)                   a tap anywhere on the screen
--   H.power, H.radios, H.network  what the battery, the radios and the network manager say
--   H.storyteller(controller)     puts another Storyteller controller on Home, or none
--   H.events                      the names of the events sent to everyone, in order
--   H.missing_icons               the icons the bars asked for that Fern does not ship
return function(T)
    local k, home, W = T.k, T.use("grid"), T.use("widgets")
    local Event, Geom, BD = require("ui/event"), require("ui/geometry"), require("ui/bidi")
    local manager = k.ui.manager
    local H = { home = home, power = { level = 99 }, radios = { wifi = "off", bluetooth = "off" }, events = {}, missing_icons = {}, mirrored = false,
        slot = { BACK = 1, BATTERY = 2, WIFI = 3, BLUETOOTH = 4, CLOCK = 5, SCREEN = 6, ROTATION = 7, SEARCH = 8, SIGN = 9 } }
    W.TextWidget.use_xtext = true -- the footer sets the page count on one baseline with stock's text shaping
    BD.mirroredUILayout = function() return H.mirrored end
    for _, name in ipairs({ "socket", "socket.http", "ssl.https" }) do T.module(name, {}) end
    H.network = T.module("ui/network/manager", { isWifiOn = function() return false end, isConnected = function() return false end })
    T.module("ui/widget/networksetting", {})
    T.module("apps/reader/modules/readermenu", W.class{})
    T.module("apps/reader/readerui", W.class{})
    local powerd = k.device.powerd
    function powerd.getCapacity() return H.power.level end
    function powerd.isCharging() return H.power.charging or false end
    function powerd.isCharged() return H.power.charged or false end
    function powerd.invalidateCapacityCache() end
    function manager.waitForVSync() end
    k.device.hasGSensor = function() return true end
    -- Without the Kobo's own framebuffer code the status bar's updates go KOReader's way, recorded by the screen of the scene. How Fern
    -- sends them on Home in Light mode: panel/status-bar-refresh.lua, which gives the screen that code first.
    if rawget(k.screen, "_isKaleidoWaveFormMode") == nil then k.screen._isKaleidoWaveFormMode = false end
    G_reader_settings.flush = function() end
    local Icon = W.IconWidget
    local init = Icon.init
    function Icon:init()
        local name = not self.file and self.icon:match("^lucide%-fine/(.+)")
        local file = name and io.open(T.repo .. "/icons/lucide-fine/" .. name .. ".svg")
        if file then file:close() elseif name then H.missing_icons[#H.missing_icons + 1] = name end
        return init(self)
    end
    local paintIcon = Icon.paintTo
    function Icon:paintTo(bb, x, y) -- as stock's, it knows where it was painted
        self.dimen = Geom:new{ x = x, y = y, w = self.width, h = self.height }
        return paintIcon(self, bb, x, y)
    end
    function Icon:_render() self._bb = require("ffi/blitbuffer").new(self.width, self.height) end -- a tinted glyph is read
    local broadcast = manager.broadcastEvent
    function manager.broadcastEvent(self, event)
        H.events[#H.events + 1] = event.handler:sub(3)
        return broadcast(self, event)
    end

    home.addBooks(30)
    home.addBooks(5, "/library/Sea")
    home.addBooks(40, "/library/Sea/Deep")
    home.link("patches")
    function H.start()
        if not home.manager then home.start() end -- a test that loads patches in between started it
        T.patch("2-kobo-home-sheets")
        T.patch("2-material-library-icons")
        H.chrome = package.loaded.kobo_reader_chrome
        -- Nothing is known before the radios are asked, as in the first window after a start.
        H.chrome.StatusPopups.status = function(_, known) return not known and H.radios or nil end
        home.show()
        return home.chooser()
    end
    function H.storyteller(controller)
        home.chooser()._storyteller_home = controller
        home.chooser():updatePageInfo()
    end
    function H.status() return home.chooser().custom_title_bar._home_controls end
    function H.gesture(ges, x, y)
        manager:sendEvent(Event:new("Gesture", { ges = ges, time = 0, pos = Geom:new{ x = x, y = y, w = 0, h = 0 } }))
    end
    function H.tap(x, y) H.gesture("tap", x, y) end
    function H.takes(widget, ges, x, y)
        local handle, own, taken = widget.handleEvent, rawget(widget, "handleEvent"), nil
        function widget:handleEvent(event)
            local answer = handle(self, event)
            if event.handler == "onGesture" then taken = answer and true or false end
            return answer
        end
        H.gesture(ges, x, y)
        widget.handleEvent = own
        return taken
    end
    function H.slotTakes(i, ges)
        local status = H.status()
        local region = status.slots[i].region
        return H.takes(status, ges, status.dimen.x + region.x + math.floor(region.w / 2), status.dimen.y + math.floor(region.h / 2))
    end
    function H.tapSlot(i, hold)
        local ges = hold and "hold" or "tap"
        T.eq(H.slotTakes(i, ges), true, "the status bar takes the " .. ges .. " on slot " .. i)
    end
    local function collect(widget, found)
        if type(widget) ~= "table" then return found end
        if widget.icon and widget.callback then found[widget.icon:match("[^/]+$")] = widget end
        for _, child in ipairs(widget) do collect(child, found) end
        return found
    end
    function H.buttons() return collect(home.chooser()._kobo_bottom_panel, {}) end
    function H.press(name)
        local button = assert(H.buttons()[name], "the footer has no " .. name)
        local windows, d = k.ui.windows(), button.dimen
        local on_top = windows[#windows] == home.manager.instance or nil
        T.eq(H.takes(button, "tap", d.x + math.floor(d.w / 2), d.y + math.floor(d.h / 2)), on_top,
            on_top and "the footer's button takes the tap: " .. name or "a window over the footer gets the tap, not " .. name)
        k.ui.tick()
    end
    return H
end
