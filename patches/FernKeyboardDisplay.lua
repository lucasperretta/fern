-- Keep MTK's AUTO waveform for text and slides. Only the top English
-- keyboard can skip the submission wait, while typing or moving the cursor.
local Device = require("device")
local UI = require("ui/uimanager")
local time = require("ui/time")
local screen = Device.screen
local Display = {}
local active
local interval = time.ms(80)
local ffi = require("ffi")
ffi.cdef[[int memcmp(const void *, const void *, size_t);]]

-- The stock queue merges touching regions, including requests made during
-- paint. Identify the final board request by frame and bounds. A stronger
-- refresh (e.g. returning to the book) keeps its own dispatch method.
local methods = type(UI._repaint) == "function" and require("userpatch").getUpValue(UI._repaint, "refresh_methods")
local frames = setmetatable({}, { __mode = "k" })
local outstanding
local function remember(x, y, w, h)
    outstanding[table.concat({x, y, w, h}, ",")] = screen.marker
end
if type(methods) == "table" and type(methods.ui) == "function" and Device.model == "Kobo_monza" then
    local stock = methods.ui
    local function cleanup(fb, d, popup)
        -- Use the stock reading waveform on hide. It waits for completion
        -- on MTK. Never promote a color hint from the window underneath.
        if not popup and not G_reader_settings:isTrue("avoid_flashing_ui") then
            return fb:refreshPartial(d.x, d.y, d.w, d.h)
        end
        fb:mech_refresh(false, ffi.C.HWTCON_WAVEFORM_MODE_GL16, d.x, d.y, d.w, d.h)
        UI:waitForVSync()
    end
    function methods.ui(fb, x, y, w, h, dither)
        local frame = frames[UI._refresh_stack]
        local d = frame and frame.area
        if d and x <= d.x and y <= d.y and x+w >= d.x+d.w and y+h >= d.y+d.h then
            frames[UI._refresh_stack] = nil
            -- Only a keyboard fills the whole bottom edge. Split off any
            -- unrelated region above it, except when opening both together.
            if y < d.y and not frame.popup and not frame.opening and not frame.with_popup then
                local alignment = fb.alignment_constraint or 1
                local top = math.floor(d.y / alignment) * alignment
                if top > y then stock(fb, x, y, w, top-y, dither) end
                y, h = d.y, d.h
            end
            if frame.closing and x == d.x and y == d.y and w == d.w and h == d.h then
                return cleanup(fb, d, frame.popup)
            end
            -- A Shift consumed by an accent may also replace the page.
            -- Send the whole union once, without flashing a larger region.
            fb:mech_refresh(false, ffi.C.HWTCON_WAVEFORM_MODE_GL16, x, y, w, h, dither)
            if frame.closing or frame.with_popup then UI:waitForVSync()
            else outstanding.board = fb.marker end
            return
        end
        -- Keep the latest request per key or popup area through intervening
        -- field edits. Typing needs no extra driver calls.
        local session = active and active.board._fern_session
        local popup = session and session.popup
        if outstanding and active and y+h > (popup or active.board).dimen.y then
            local previous = fb.marker
            stock(fb, x, y, w, h, dither)
            if previous ~= fb.marker then remember(x, y, w, h) end
            return
        end
        return stock(fb, x, y, w, h, dither)
    end
    local function prepare(area)
        if not rawget(screen, "wait_for_submission_after") or not rawget(screen, "mech_refresh")
            or not screen.mech_wait_update_complete or screen.viewport or screen:getMxcWaitForBypass() then return end
        -- Finish any previous board, popup or slide before painting over
        -- those pixels, even if a field update has taken the latest marker.
        outstanding = outstanding or {}
        local data = rawget(screen, "update_data")
        if data and screen.marker ~= 0 then
            local a = data.update_region
            local bb = screen.bb
            local x, y, w, h = bb:getPhysicalRect(bb:getBoundedRect(
                area.x, area.y, area.w, area.h, screen.alignment_constraint))
            if x < a.left+a.width and x+w > a.left and y < a.top+a.height and y+h > a.top then
                UI:waitForVSync()
            end
        end
        for key, id in pairs(outstanding) do
            outstanding[key] = nil
            if id ~= screen.dont_wait_for_marker then
                screen:mech_wait_update_complete(id)
                if id == screen.marker then screen.dont_wait_for_marker = id end
            end
        end
        return true
    end
    function Display.popup(popup, phase)
        local area = popup.dimen:copy()
        if not prepare(area) or phase == "move" then return end
        -- The stock popup already queues this rectangle on show and close.
        frames[UI._refresh_stack] = { area = area, popup = true, closing = phase == "close" }
    end
    function Display.transition(board, closing)
        -- A new board gets its origin only on paint.
        local area = board.dimen:copy()
        area.y = screen:getHeight() - area.h
        if not prepare(area) then return end
        local opening = not board.visible
        UI:setDirty(board, function()
            local previous = frames[UI._refresh_stack]
            frames[UI._refresh_stack] = { area = area, opening = opening, closing = closing,
                with_popup = previous and previous.popup }
            return "ui", area
        end)
        return true
    end
else
    function Display.transition() end
    function Display.popup() end
end

-- Compare the text widget's own rendered lines, including its caret.
-- A moved scrollbar can change pixels along the full height.
local function changed(old, before, box, bounds)
    local after, step = box._bb, box.line_height_px
    if not after or not step or step <= 0 or not old.dimen or not old.dimen.y
        or old.virtual_line_num ~= box.virtual_line_num or old.line_height_px ~= step
        or before.stride ~= after.stride or before.h ~= after.h or before.w ~= after.w
        or before:getType() ~= after:getType() then return bounds end
    local first, last
    for y = 0, before.h-1, step do
        local h = math.min(step, before.h-y)
        if ffi.C.memcmp(before:getPixelP(0,y), after:getPixelP(0,y), h*before.stride) ~= 0 then
            first, last = first or y, y + h
        end
    end
    if first then
        local band = bounds:copy()
        band.y, band.h = old.dimen.y + first, last - first
        if bounds:contains(band) then return band end
    end
    return bounds
end

local function include(hook, r)
    if not hook.lines then hook.lines = r:copy()
    elseif not hook.lines:contains(r) then hook.lines = hook.lines:combine(r) end
end

-- InputText frees the previous text buffer just before drawing its
-- replacement. Defer that free until the comparison, without copying it.
function Display.edit(init, field, text, ...)
    local hook = active
    if not hook or hook.board.inputbox ~= field then return init(field, text, ...) end
    -- setText (including Show password) and layout rebuilds are not typing.
    if text ~= nil or not field.dimen or not field.text_widget or UI:getNthTopWidget() ~= hook.board then
        -- A due timer must not claim the next paint of the replacement.
        hook.editing, hook.pending = nil, nil
        return init(field, text, ...)
    end
    local widget, previous = field.text_widget, field.text
    local old = field.scroll and widget.text_widget or widget
    local before = old and rawget(old, "_bb")
    local bounds = hook.rect or field.dimen:copy()
    -- With immediate caret updates, a move can already be in the queue.
    if not hook.editing then
        for _, update in ipairs(UI._refresh_stack) do
            if bounds:contains(update.region) then include(hook, update.region) end
        end
    end
    hook.rect, hook.editing = bounds, true
    if before then old._bb = nil end
    -- An edit callback can paint before we can compare the new lines.
    local comparing = hook.comparing
    hook.comparing = true
    local result = init(field, text, ...)
    hook.comparing = comparing
    if previous == field.text then hook.editing, hook.pending = nil, nil end
    if hook == active and hook.editing then
        local next_widget = field.text_widget
        local box = field.scroll and next_widget.text_widget or next_widget
        local area = bounds
        if before and old.dimen and box.dimen then
            -- Two edits can precede one paint. Give the intermediate caret
            -- and scrollbar their last painted origin until paint sets it.
            box.dimen.x, box.dimen.y = old.dimen.x, old.dimen.y
            if field.scroll then next_widget.dimen.x, next_widget.dimen.y = widget.dimen.x, widget.dimen.y end
            if not field.scroll or widget.v_scroll_bar.low == next_widget.v_scroll_bar.low
                and widget.v_scroll_bar.high == next_widget.v_scroll_bar.high then
                area = changed(old, before, box, bounds)
            end
        end
        include(hook, area)
    end
    if before then before:free() end
    return result
end

local function clear(hook)
    UI:unschedule(hook.flush)
    UI:unschedule(hook.idle)
    hook.burst, hook.lines, hook.editing = nil, nil, nil
    hook.rect, hook.dither, hook.next_send, hook.pending = nil, nil, nil, nil
end

-- The fast path has no acknowledgement. Finish with an ordinary UI update
-- while these pixels and their coordinates still belong to this field.
local function finishField(hook)
    if not hook.burst then return end
    local r, hint = hook.burst, hook.dither
    clear(hook)
    screen:refreshUI(r.x, r.y, r.w, r.h, hint)
end

function Display.finish(board)
    local hook = active
    if not hook or hook.board ~= board then return end
    finishField(hook)
end

function Display.close(board)
    local hook = active
    if not hook or hook.board ~= board then return end
    Display.finish(board)
    active, hook.board = nil, nil
    if screen.refreshUIImp == hook.send then screen.refreshUIImp = hook.previous end
    if UI._refresh == hook.queue then UI._refresh = hook.original end
end

function Display.open(board)
    if active then Display.close(active.board) end
    if not board._fern_grid or Device.model ~= "Kobo_monza"
        or not rawget(screen, "wait_for_submission_after") then return end
    local stock, queue = screen.refreshUIImp, UI._refresh
    local hook = { board = board, top_line = board.inputbox.top_line_num,
        previous = rawget(screen, "refreshUIImp"), original = rawget(UI, "_refresh") }
    local proxy = setmetatable({ wait_for_submission_after = false }, { __index = screen, __newindex = screen })

    local function defer(now)
        return hook.board._fern_next_letter or hook.next_send and now < hook.next_send
    end
    local session = board._fern_session
    function session.paintCursor()
        hook.cursor = true
        UI:forceRePaint()
        hook.cursor = nil
    end
    function hook.idle()
        if active ~= hook or not hook.burst then return end
        local detector = hook.board._fern_session.detector
        -- A repeat tick may still be waiting for paint after the last lift.
        if hook.editing or detector and detector.contact_count > 0 then
            UI:scheduleIn(.1, hook.idle)
        else
            finishField(hook)
        end
    end
    function hook.flush()
        if active ~= hook or not hook.pending then return end
        hook.pending, hook.next_send, hook.editing = nil, nil, true
        UI:setDirty(nil, "ui", hook.rect, hook.dither)
    end
    function hook.queue(manager, mode, r, dither)
        if hook ~= active or not mode then return queue(manager, mode, r, dither) end
        local input = hook.board.inputbox
        local area, field = hook.rect, input.dimen
        -- Let stock merge the caret, scroll widget and field. A larger
        -- request or a mode change must also settle any outstanding edit.
        if area and (not r or area:intersectWith(r) or r == field) then
            local typing = hook.editing and mode == "ui" and not manager.currently_scrolling
                and area:contains(r) and area == field and UI:getNthTopWidget() == hook.board
            if typing then
                -- An edit already accounts for the whole field and its
                -- scroll widget inside the padding. Keep every smaller
                -- request before merging, and the full view if it moved.
                if input.top_line_num ~= hook.top_line then
                    hook.lines = area
                elseif r ~= area and not (input.scroll and r == input.text_widget.dimen) then
                    include(hook, r)
                end
            else
                local burst, hint = hook.burst, hook.dither
                clear(hook)
                if burst then queue(manager, "ui", burst, hint) end
            end
        end
        if not r or r == field then hook.top_line = input.top_line_num end
        return queue(manager, mode, r, dither)
    end
    local function queued(x, y, w, h)
        if hook ~= active or UI:getNthTopWidget() ~= hook.board then return end
        for _, update in ipairs(UI._refresh_stack) do
            local r = update.region
            if update.mode == "ui" and r.x == x and r.y == y and r.w == w and r.h == h then return r end
        end
    end
    function hook.send(fb, x, y, w, h, dither)
        local r = fb == screen and queued(x, y, w, h)
        -- Stock already limits a cursor move to the old and new positions.
        -- Keep the ordinary wait for scrolling and any outstanding edit.
        if r and hook.cursor and not hook.rect and r.w < board.inputbox.text_widget.dimen.w
            and board.inputbox.dimen:contains(r) then
            hook.burst = hook.burst and hook.burst:combine(r) or r:copy()
            hook.dither = dither or hook.dither
            UI:unschedule(hook.idle)
            UI:scheduleIn(.3, hook.idle)
            return stock(proxy, x, y, w, h, dither)
        end
        if not r or not hook.editing or r ~= hook.rect or r ~= hook.board.inputbox.dimen then
            return stock(fb, x, y, w, h, dither)
        end
        local now, lines = time.now(), hook.comparing and r:copy() or hook.lines
        if not lines then return stock(fb, x, y, w, h, dither) end
        hook.lines = lines
        hook.editing = nil
        hook.burst = hook.burst and hook.burst:combine(lines) or lines
        hook.dither = dither or hook.dither
        UI:unschedule(hook.idle)
        -- The shared press handler paints after each tap. If another
        -- letter is already queued, submit both on its paint. The timer
        -- still flushes this one if the next edit never happens.
        if defer(now) then
            if not hook.pending then
                hook.pending = true
                UI:schedule(hook.next_send or now, hook.flush)
            end
            return
        end
        if hook.pending then UI:unschedule(hook.flush) end
        UI:scheduleIn(.3, hook.idle)
        hook.pending, hook.next_send, hook.lines = nil, now + interval, nil
        return stock(proxy, x, lines.y, w, lines.h, hook.dither)
    end
    active, screen.refreshUIImp, UI._refresh = hook, hook.send, hook.queue
end
return Display
