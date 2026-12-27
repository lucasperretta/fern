-- Home's sheets as real widgets, read and used row by row. Ask for it after T.koreader({ ui = "stock" }), and
-- after T.use("grid") and home.start() in a test that has them.
--   local S = T.use("sheets")     S.Sheets is what 2-kobo-home-sheets.lua returns
--   S.top()                       the window on top; S.close() closes it
--   S.labels()                    the rows of the sheet built last: "Open book | Book details"
--   S.row(label)                  one row { label, icon, arrow, enabled, checked, hold, button }; an error when it is missing
--   S.tap(label); S.hold(label)   what a tap or a hold on that row runs; a tap on a row that is off is an error
--   S.back()                      the sheet's Back arrow; S.focused()  the row focus is on, by its label
--   S.spec(text, enabled, more)   a button as stock and plugins describe theirs; S.calls lists those that ran
--   S.selection(count)            stock's buttons for so many selected books
--   S.changes()                   how many refreshes were asked for since the last call
--   S.delays                      the seconds of every task planned for later, one that was taken back included
return function(T)
    local k = T.k
    T.use("widgets")
    local S = { calls = {}, delays = {} }

    -- The icon files Fern ships are there; everything else as the test has it.
    local lfs = require("libs/libkoreader-lfs")
    local attributes = lfs.attributes
    function lfs.attributes(path, field)
        if path:sub(1, #T.repo + 1) ~= T.repo .. "/" then return attributes(path, field) end
        local file = io.open(path, "rb")
        if not file then return nil end
        file:close()
        return field == "mode" and "file" or { mode = "file" }
    end
    local Sheets = package.loaded.kobo_home_sheets or T.patch("2-kobo-home-sheets")
    S.Sheets = Sheets

    -- A page can be built twice in one go, to line up its glyphs: the last one counts.
    local Sheet, rows, body = Sheets.Sheet, {}, nil
    local action = Sheet.action
    function Sheet:action(label, icon, callback, arrow, options)
        if self.body ~= body then rows, body = {}, self.body end
        local button = action(self, label, icon, callback, arrow, options)
        rows[#rows + 1] = { label = label, icon = icon, arrow = arrow ~= false and not button.disabled, button = button,
            enabled = not button.disabled, checked = options and options.checked, hold = button.ges_events.HoldActivate ~= nil }
        return button
    end
    local rebuild = Sheet.rebuild
    function Sheet:rebuild() rows = {}; return rebuild(self) end
    function S.rows() return rows end
    function S.labels()
        local names = {}
        for i, row in ipairs(rows) do names[i] = row.label end
        return table.concat(names, " | ")
    end
    function S.has(label)
        for _, row in ipairs(rows) do if row.label == label then return row end end
    end
    function S.row(label) return S.has(label) or error("no row " .. label .. " in " .. S.labels(), 2) end
    function S.tap(label)
        local row = S.row(label)
        if not row.enabled then error("the row " .. label .. " is off", 2) end
        row.button:onActivate()
    end
    function S.hold(label) S.row(label).button:onHoldActivate() end
    function S.top() return k.ui.windows()[#k.ui.windows()] end
    function S.close() S.top():close() end
    function S.back() S.top().back() end
    function S.focused()
        local sheet = S.top()
        local at = sheet.selected
        local control = at and sheet.layout[at.y] and sheet.layout[at.y][at.x]
        return control and control.id == sheet.focus_id and control.id
    end

    local scheduleIn = k.ui.manager.scheduleIn
    function k.ui.manager.scheduleIn(self, seconds, ...)
        if seconds > 0 then S.delays[#S.delays + 1] = seconds end
        return scheduleIn(self, seconds, ...)
    end

    local seen = 0
    function S.changes()
        local new = #k.ui.refreshes - seen
        seen = #k.ui.refreshes
        return new
    end
    function S.spec(text, enabled, more)
        local spec = { text = text, enabled = enabled ~= false, callback = function() S.calls[#S.calls + 1] = text end }
        for name, value in pairs(more or {}) do spec[name] = value end
        return spec
    end
    function S.selection(count)
        local on, spec = count > 0, S.spec
        return "title", {
            { spec("Delete", on), spec("Move", on), spec("Copy", on) }, {},
            { spec("Reading", on), spec("On hold", on), spec("Finished", on) }, {},
            { spec("Reset", on), spec("Collections…", on) },
            { spec("Export highlights", on), spec("Bookmarks", on) }, {},
            { spec("Refresh cached book information", on) },
            { spec("Deselect all", on), spec("Select all files in folder") },
            { spec("Exit select mode"), spec("Show selected files list", on) }, {},
            { spec("New folder"), spec("Folder shortcuts") },
            { spec("Plugin bulk action") },
        }
    end
    return S
end
