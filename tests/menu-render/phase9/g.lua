-- Stage phase9/v.lua as /patches/phase9-v.lua beside the player files.
assert(loadfile("/patches/phase9-v.lua"))(function(screen, newPlayer, _, emit)
    local cre = require("libs/libkoreader-cre")
    local util = require("ffi/util")
    local ffi = require("ffi")
    ffi.cdef[[int socketpair(int, int, int, int *);]]
    local UI = require("ui/uimanager")
    local time = require("ui/time")
    local key = "apps/reader/modules/readerfont"
    if not package.loaded[key] then
        local function noop() end
        package.loaded[key] = {onSetDimensions = noop, onIncreaseFontSize = noop,
            onDecreaseFontSize = noop, gesToFontSize = noop}
        dofile("/patches/2-fern-pinch.lua")
        cre.registerFont("/fonts/noto/NotoSerif-Regular.ttf")
        util.addRunInSubProcessAfterForkFunc("cre_skip_teardown", function() cre.setSkipTearDown(true) end)
    end
    local file = "/tmp/pinch.html"
    local f = assert(io.open(file, "w"))
    f:write("<html><body>", ("<p>Wind from the west pushed the small boat back toward the shore. The tide was turning.</p>"):rep(28),
        "</body></html>")
    f:close()
    local function draw(form, name, initial, delta, expected)
        local bar = newPlayer(form, 50)
        local view, handlers = { view_mode = "page", visible_area = screen:getSize(),
            state = {offset = {x = 0, y = 0}} }, {}
        function view:registerViewModule(_, widget) self.notice = widget end
        local engine = cre.newDocView(screen:getWidth(), screen:getHeight(), 1)
        engine:adjustFontSizes(screen:getDPI())
        engine:setVisiblePageCount(1)
        engine:setHeaderInfo(0)
        engine:setFontFace("Noto Serif")
        engine:setPageMargins(40, 40, 40, 40)
        engine:setFontSize(screen:scaleBySize(initial))
        engine:setStyleSheet("/data/epub.css", "")
        assert(engine:loadDocument(file))
        engine:renderDocument()
        engine:gotoPage(1)
        local anchor, old = engine:getXPointer(), engine:getFontSize()
        print("KOBO_CHECK", screen:getDPI(), initial, old, anchor)
        local doc = {render_color = true}
        function doc:engineInit() return cre end
        function doc:getFontSize() return engine:getFontSize() end
        function doc:setFontSize(px) engine:setFontSize(px) end
        function doc:getCurrentPos() return engine:getCurrentPos() end
        -- The child needs only the shared pixels. Check before any layout.
        local pair, pipe = ffi.new("int[2]"), ffi.new("int[2]")
        assert(ffi.C.socketpair(1, 1, 0, pair) == 0 and ffi.C.pipe(pipe) == 0)
        local function descriptors(open)
            for _, fd in ipairs{pair[0], pair[1], pipe[0], pipe[1]} do
                assert((ffi.C.fcntl(fd, 1) >= 0) == open, "unexpected inherited descriptor " .. fd)
                if open then ffi.C.close(fd) end
            end
        end
        function doc:setCallback()
            descriptors(false)
            engine:setCallback()
        end
        function doc:getPageFromXPointer(xp) return engine:getPageFromXPointer(xp) end
        function doc:drawCurrentViewByPage(bb, x, y, area, page)
            engine:gotoPage(page)
            engine:drawCurrentPage(bb, true, false, false, false)
            assert(engine:getFontSize() == screen:scaleBySize(expected))
            assert(engine:getPageFromXPointer(anchor) == engine:getCurrentPage())
        end
        local updates = 0
        local ui = {document = doc, rolling = {xpointer = anchor, updatePos = function() updates = updates+1 end},
            view = view, gestures = {gestures = {pinch_gesture = {decrease_font = 0}, spread_gesture = {increase_font = 0}}},
            audiobook = {media_sync = {playback_bar = bar}}}
        function ui:registerTouchZones(zones)
            for _, zone in ipairs(zones) do handlers[zone.ges] = zone.handler end
        end
        local font = setmetatable({ui = ui, font_face = name,
            configurable = {font_size = initial}}, {__index = package.loaded[key]})
        font:onReaderReady()
        local ev = {ges = "outward_pan", pos = {x = 550, y = 250}, start_span = 500, span = 500 + 81*delta}
        assert(handlers.outward_pan(ev))
        assert(view.notice.pill and view.notice.pill.items[5].widget.text == tostring(expected),
            "notice must be available before the preview starts")
        assert(not view.notice.preview)
        local limit = time.now() + time.s(8)
        while not view.notice.preview and time.now() < limit do
            util.usleep(20000)
            UI:_checkTasks()
        end
        descriptors(true)
        assert(view.notice.preview and updates == 0 and engine:getFontSize() == old and engine:getXPointer() == anchor,
            "preview must leave the real book alone")
        view.notice:paintTo(screen.bb, 0, 0)
        assert(bar:showVolumeIndicator())
        bar:paintTo(screen.bb, 0, 0)
        local d, volume = view.notice.pill.dimen, bar._volume_hud_rect
        assert(d.x >= 0 and d.x+d.w <= screen:getWidth())
        assert(d.y >= 0 and d.y+d.h < volume.y)
        assert(view.notice.pill.items[5].widget.text == tostring(expected))
        print("KOBO_GEOM", form, expected, d.x, d.y, d.w, d.h, volume.y)
        emit(form .. "-volume-" .. expected)
        if form == "minified" then
            assert(font:onBack() and updates == 0 and engine:getFontSize() == old)
        else
            handlers.two_finger_pan_release{ges = "two_finger_pan_release"}
            assert(updates == 1 and font.configurable.font_size == expected)
            assert(engine:getFontSize() == screen:scaleBySize(expected))
        end
        font:onCloseDocument()
        bar:hideVolumeIndicator(true)
        bar:free()
        engine:close()
    end
    draw("minified", "Noto Serif", 21, 1, 22)
    draw("none", "Tipografía de lectura con un nombre de familia muy largo", 160, 5, 161)
end)
