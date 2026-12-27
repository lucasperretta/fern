-- The same steps on the UI manager of a scene: the recorder ("recorder") or stock's own ("stock").
-- Returns what happened, one line per step. tests/support-library.lua compares the two.
return function(T, kind)
    local k = T.koreader({ ui = kind })
    local ui, M, log = k.ui, k.ui.manager, {}
    local function add(...)
        local words = table.pack(...)
        for i = 1, words.n do words[i] = tostring(words[i]) end
        log[#log + 1] = table.concat(words, " ")
    end
    local function note(text) return function(...) add(text, ...) end end
    local function window(text, options)
        options = options or {}
        options.text = text
        for _, name in ipairs({ "Show", "FlushSettings", "CloseWidget", "Ping" }) do
            options["on" .. name] = function(self) add(text, name, M:isWidgetShown(self)); return name == "Ping" and text == "a" end
        end
        return require("ui/widget/widget"):new(options)
    end
    local function stack()
        local texts = {}
        for i, widget in ipairs(ui.windows()) do texts[i] = widget.text end
        local top = M:getTopmostVisibleWidget()
        local first, second, beyond = M:getNthTopWidget(), M:getNthTopWidget(2), M:getNthTopWidget(#texts + 1)
        add("windows:", table.concat(texts, ","), "top:", top and top.text or "none")
        add("from the top:", first and first.text or "none", second and second.text or "none", beyond and beyond.text or "none")
    end
    local function dirty()
        for _, call in ipairs(ui.refreshes) do add("dirty", call.widget.text, call.mode, call.region and call.region.w or "-") end
    end

    -- Windows
    local a, b = window("a"), window("b")
    M:show(nil); M:close(nil)
    M:show(a, "ui"); M:show(b); M:close(a); stack()
    add(ui.shown("a"), ui.shown("b"), M:isWidgetShown(b))
    M:show(window("toast", { toast = true })); M:show(window("modal", { modal = true }))
    M:show(a, "partial", require("ui/geometry"):new{ x = 1, y = 2, w = 3, h = 4 }); M:show(window("toast 2", { toast = true })); stack()
    M:show(window("full", { covers_fullscreen = true })); M:show(window("trap", { invisible = true })); stack()
    add("handled", M:broadcastEvent(require("ui/event"):new("Ping")), #ui.events)
    M:close(b); M:close(a); M:close(a); stack(); dirty()
    M:setSilentMode(true)
    M:show(window("quiet", { honor_silent_mode = true })); M:show(window("loud")); stack()
    add("silent", M:isInSilentMode()); M:setSilentMode(false); add("silent", M:isInSilentMode())
    M:show(window("quiet", { honor_silent_mode = true })); stack()

    -- Time
    local late = note("late")
    add("tick at", M:getTime() / 1000000)
    M:scheduleIn(2, note("two")); M:scheduleIn(1, note("one"), "x", nil, "y")
    M:nextTick(note("first")); M:nextTick(note("second"))
    M:nextTick(function() M:nextTick(note("nested")) end)
    M:scheduleIn(1.5, late); add(M:unschedule(late), M:unschedule(late))
    M:unschedule(M:tickAfterNext(note("after next")))
    M:tickAfterNext(note("after next, kept"))
    ui.tick(); add("waited")
    ui.advance(1); add("1 s"); ui.advance(5)
    add("clock", k.clock / 1000000, "tick at", M:getTime() / 1000000)
    ui.tick(); add("tick at", M:getTime() / 1000000)
    add("no task left", M:_checkTasks())
    M:scheduleIn(3, note("three")); add("next task", M:_checkTasks())

    -- A new case
    M:show(window("left")); M.silent_mode = true
    ui.reset(); add(#ui.windows(), #ui.refreshes, #ui.events, #M._task_queue, M:isInSilentMode())
    return log
end
