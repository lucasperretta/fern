-- The file browser: the folders above Home as stock draws and holds them, with 2-fern-library-browser.lua between
-- the cover grid and Home's sheets. Books as in bars.lua: five in /library/Sea and a folder, Deep, with forty.
--   local B = T.use("browser")    after T.koreader({ ui = "stock" }); B.H is bars.lua, B.S is sheets.lua
--   B.chooser(), B.manager()      stock's FileChooser and FileManager
--   B.open(path)                  goes to a folder and draws it; returns the file chooser
--   B.rows()                      the rows drawn, as stock's MenuItem widgets; B.row(text) one by its name
--   B.hold(text)                  a hold on a row; returns the sheet it opens
--   B.shape(row)                  what a row shows: { glyph, name, detail (text widgets), line (its underline) }
return function(T)
    local k, H = T.k, T.use("bars")
    k.device.canExecuteScript = function() return false end
    H.home.start()
    package.loaded["apps/filemanager/filemanagerconverter"].isSupported = function() return false end
    T.patch("2-fern-library-browser")
    H.start()
    local B = { H = H, S = T.use("sheets"), chooser = H.home.chooser }
    function B.manager() return H.home.manager.instance end
    function B.open(path)
        H.home.show(path)
        H.home.paint()
        return B.chooser()
    end
    function B.rows()
        local rows = {}
        for _, widget in ipairs(B.chooser().item_group) do if widget.entry then rows[#rows + 1] = widget end end
        return rows
    end
    function B.row(text)
        for _, row in ipairs(B.rows()) do if row.entry.text == text then return row end end
        error("no row " .. text, 2)
    end
    function B.hold(text)
        H.home.paint() -- stock holds only a row that was drawn
        B.row(text):onHoldSelect(nil, { pos = { x = 0, y = 0 } })
        k.ui.tick()
        return B.S.top()
    end
    function B.shape(row)
        local line = row._underline_container
        local parts = line[1]
        local overlap = parts[#parts]
        local label = overlap[2] and overlap[2][1]
        return { line = line, parts = parts, glyph = #parts > 1 and parts[1][1] or nil,
            name = label and label[2], detail = overlap[3] and overlap[3][1] }
    end
    return B
end
