-- Stand-ins for the windows the Bluetooth code opens.
--   local D = T.use("dialogs")   after T.koreader()
--   D.plain()                    notices, menus and button dialogs are the tables the plugin gave them. The
--                                recorder closes a notice as stock does: its dismiss_callback runs.
--   D.chooser([log])             in place of headphonedialog.lua, the Choose a device window: it counts how often
--                                it draws (renders) and answers onMenuSelect; log(state) hears each drawing
--   D.real()                     headphonedialog.lua and headphonepicker.lua themselves, on the library's sized
--                                widgets; make(), tap() and part() below use them
return function(T)
    local k = assert(T.k, 'call T.koreader() before T.use("dialogs")')
    local D = {}
    T.module("audiobook_gettext", function(text) return text end)

    function D.plain()
        local function plain(_, options) return options end
        T.module("ui/widget/menu", { new = plain })
        T.module("ui/widget/buttondialog", { new = plain })
        T.module("ui/widget/infomessage", { new = function(_, options)
            options.onCloseWidget = options.dismiss_callback
            return options
        end })
    end

    function D.chooser(log)
        local Chooser = {}
        function Chooser:new(o)
            o.renders = 0
            function o:update()
                self.renders = self.renders + 1
                if log then log(self.picker.state) end
            end
            function o:dismiss()
                if self.closed then return end
                self.closed = true
                k.ui.manager:close(self)
            end
            function o:onMenuSelect(item) return self.picker:onMenuSelect(item) end
            return o
        end
        return Chooser
    end

    function D.real()
        T.use("widgets")
        D.Dialog = dofile(T.plugin() .. "/headphonedialog.lua")
        D.Picker = dofile(T.plugin() .. "/headphonepicker.lua")
    end
    -- An open picker over a list of devices and its window. log: what the picker asked for, in order
    -- (connects, scans, closes). The fourth result replaces the list of devices.
    function D.make(list, queued)
        local log, dialog = { connects = {}, scans = {}, closes = {} }, nil
        local picker = D.Picker.new{
            queued = queued ~= false,
            list = function() return list end,
            connect = function(device, report, progress)
                log.connects[#log.connects + 1] = { dev = device, report = report, progress = progress }
            end,
            scan = function(report) log.scans[#log.scans + 1] = report end,
            on_close = function(reason)
                log.closes[#log.closes + 1] = reason
                if dialog then dialog:dismiss() end
            end,
            render = function() if dialog then dialog:update() end end,
        }
        picker:open()
        dialog = D.Dialog:new{ picker = picker }
        return picker, dialog, log, function(new) list = new end
    end
    -- A tap at a point of the window, counted from its own corner.
    function D.tap(dialog, x, y)
        return dialog:onTapDialog(nil, { pos = { x = dialog.dimen.x + x, y = dialog.dimen.y + y } })
    end
    -- The first part of the window with this text, or with this icon file.
    function D.part(dialog, text)
        for _, part in ipairs(dialog.parts) do
            local widget = part.widget
            if (widget.text and widget.text:find(text, 1, true)) or (widget.file and widget.file:find(text, 1, true)) then
                return part
            end
        end
    end
    return D
end
