-- The UI manager that ui.lua uses by default: it takes plain tables as widgets, keeps windows and tasks in
-- stock's order and paints nothing. selftest/steps.lua runs the same steps on it and on stock's own.
return function()
    return function(k)
        local M = { _window_stack = {}, _task_queue = {}, _now = k.now() }
        -- A plain table gets the event as a call to its on<Event>, a widget through handleEvent.
        local function tell(widget, event)
            if widget.handleEvent then return widget:handleEvent(event) end
            if widget[event.handler] then return widget[event.handler](widget, unpack(event.args, 1, event.args.n)) end
        end
        local function event(name) return require("ui/event"):new(name) end
        function M:show(widget, mode, region, x, y)
            if not widget or self.silent_mode and widget.honor_silent_mode then return end
            local at = #self._window_stack -- toasts stay on top, then modal windows, as stock keeps them
            while at > 0 do
                local below = self._window_stack[at].widget
                if below.toast then if widget.toast then break end
                elseif widget.modal or not below.modal then break end
                at = at - 1
            end
            table.insert(self._window_stack, at + 1, { widget = widget, x = x or 0, y = y or 0 })
            self:setDirty(widget, mode, region)
            tell(widget, event("Show"))
        end
        function M:close(widget)
            if not widget then return end
            tell(widget, event("FlushSettings"))
            tell(widget, event("CloseWidget"))
            local shown, first = self:isWidgetShown(widget), 1
            for i = #self._window_stack, 1, -1 do
                local other = self._window_stack[i].widget
                if other == widget then table.remove(self._window_stack, i)
                elseif other.covers_fullscreen and first == 1 then first = i end
            end
            if not shown or widget.invisible then return end
            for i = first, #self._window_stack do self:setDirty(self._window_stack[i].widget) end
        end
        function M:schedule(time, action, ...)
            -- Match the argument checks in stock UIManager's debug guards.
            assert(time >= 0, "Only positive time allowed")
            assert(action ~= nil, "No action")
            local at = 1 -- latest first, and first come first served, as stock keeps it
            while self._task_queue[at] and self._task_queue[at].time > time do at = at + 1 end
            table.insert(self._task_queue, at, { time = time, action = action, args = table.pack(...) })
        end
        function M:scheduleIn(seconds, action, ...)
            assert(seconds >= 0, "Only positive seconds allowed")
            self:schedule(k.now() + math.floor(seconds * 1000000), action, ...)
        end
        function M:nextTick(action, ...) self:scheduleIn(0, action, ...) end
        function M:tickAfterNext(action, ...)
            local function wrapper(...) self:nextTick(action, ...) end
            self:nextTick(wrapper, ...)
            return wrapper
        end
        function M:unschedule(action)
            assert(action ~= nil, "No action to unschedule")
            local removed = false
            for i = #self._task_queue, 1, -1 do
                if self._task_queue[i].action == action then table.remove(self._task_queue, i); removed = true end
            end
            return removed
        end
        function M:_checkTasks()
            self._now = k.now()
            while self._task_queue[1] and self._task_queue[#self._task_queue].time <= self._now do
                local task = table.remove(self._task_queue)
                task.action(unpack(task.args, 1, task.args.n))
            end
            local next_task = self._task_queue[#self._task_queue]
            return next_task and next_task.time, self._now
        end
        function M:getTime() return self._now end -- of the last tick, as in stock
        function M:setSilentMode(toggle) self.silent_mode = toggle or nil end
        function M:isInSilentMode() return self.silent_mode or false end
        function M:topdown_widgets_iter()
            local i = #self._window_stack + 1
            return function() i = i - 1; return i > 0 and self._window_stack[i].widget or nil end
        end
        function M:isWidgetShown(widget)
            for other in self:topdown_widgets_iter() do if other == widget then return true end end
            return false
        end
        function M:getTopmostVisibleWidget()
            for widget in self:topdown_widgets_iter() do if not widget.invisible then return widget end end
        end
        function M:getNthTopWidget(n)
            local window = self._window_stack[#self._window_stack - (n or 1) + 1]
            return window and window.widget
        end
        function M:broadcastEvent(sent)
            local seen, handled, i = {}, false, #self._window_stack
            while i > 0 do -- from the top again after each one: a handler may show or close windows
                local widget = self._window_stack[i].widget
                if seen[widget] then i = i - 1
                else
                    seen[widget] = true
                    handled = tell(widget, sent) and true or handled
                    i = #self._window_stack
                end
            end
            return handled
        end
        function M:setDirty() end
        function M:forceRePaint() end
        return k.strict(M, "UI manager", "frontend/ui/uimanager.lua", "UIManager")
    end
end
