local BB = require("ffi/blitbuffer")
local Bottom = require("ui/widget/container/bottomcontainer")
local Button = require("ui/widget/button")
local Center = require("ui/widget/container/centercontainer")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local Group = require("ui/widget/horizontalgroup")
local Span = require("ui/widget/horizontalspan")
local Icon = require("ui/widget/iconwidget")
local Overlap = require("ui/widget/overlapgroup")
local Screen = require("device").screen
local Text = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local _ = require("gettext")
local directory = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local Theme = package.loaded.kobo_theme or dofile(directory .. "KoboThemeLoad.lua")

local Panel = {}
local Popup

-- The bar color while a colored panel paints, as given to the buffer.
local under

-- A Button frame paints white: on a colored bar it takes the bar color for
-- the paint, then goes back to white for the stock press feedback.
local function onBar(control)
    local paint = control.paintTo
    function control:paintTo(bb, x, y)
        local c, frame = under, self.frame
        if not c or not frame then return paint(self, bb, x, y) end
        local background = frame.background
        frame.background = (bb:getType() == BB.TYPE_BBRGB32 and not (c[1] == c[2] and c[2] == c[3]))
            and BB.ColorRGB32(c[1], c[2], c[3], 0xFF) or BB.Color8(c[1])
        local ok, err = pcall(paint, self, bb, x, y)
        frame.background = background
        if not ok then error(err, 0) end
    end
    return control
end

-- The approved Home sheets (2-kobo-home-sheets.lua), when that patch is installed.
local function sheets()
    return package.loaded.kobo_home_sheets
end

-- focus_id: the row to focus on reopening (Back from Folder actions).
local function showMore(chooser, status_popups, focus_id)
    local manager = chooser.ui
    local home_sheets = sheets()
    local Sheet = home_sheets and home_sheets.Sheet
    Popup = Popup or dofile(directory .. "KoboPopup.lua")
    -- The approved order leads with Select books and Folder actions. Only those two
    -- open further choices; the fallback popup keeps its previous chevrons.
    local plain, select_arrow, advanced_icon = nil, false, "arrow-right"
    -- On the sheet every row has a glyph (Screen settings already has the sun).
    if Sheet then plain, select_arrow, advanced_icon = false, true, "setting" end
    local FOLDERS = _("Folder actions")
    local more
    more = (Sheet or Popup):new{
        title = _("More"),
        kind = "more",
        focus_id = focus_id,
        -- Tracked so Home's disposal closes it (kobo_home_sheets.closeAll).
        closed = function()
            if manager._kobo_more_sheet == more then manager._kobo_more_sheet = nil end
        end,
        header_icon = Sheet and "ellipsis" or "book-action-more",
        context = { ui = manager },
        build = function(p)
            p:action(_("Select books"), Sheet and "list-checks" or "book-action-check", function()
                p:close()
                manager:onToggleSelectMode()
            end, select_arrow)
            p:action(FOLDERS, "book-action-folder", function()
                p:close()
                if home_sheets then
                    home_sheets.showPlus(manager, { back = function() showMore(chooser, status_popups, FOLDERS) end })
                else
                    manager:onShowPlusMenu()
                end
            end)
            if status_popups and status_popups.advancedScreen then
                p:action(_("Screen settings"), "sun", function()
                    p:close()
                    status_popups.open("screen", manager, function()
                        local bar = chooser.custom_title_bar._home_controls
                        if bar and bar:isShown() then bar:refresh(true) end
                    end)
                end, plain)
            end
            if status_popups and status_popups.networkSettings then
                p:action(_("Network settings"), "wifi", function()
                    status_popups.networkSettings(p)
                end, plain)
            end
            if status_popups and status_popups.advancedScreen then
                p:action(_("Advanced screen settings"), advanced_icon, function()
                    status_popups.advancedScreen(p)
                end, plain)
            end
        end,
    }
    manager._kobo_more_sheet = more
    UIManager:show(more)
end

local function showSort(controller)
    local home_sheets = sheets()
    if home_sheets and controller.setSortMode then return home_sheets.showSort(controller) end
    return controller:showSortMenu()
end

-- The Home badge: only a problem that needs the user (sign-in, permission, a server
-- reply, bad data, or a network failure still there after the quiet retry). A first
-- network failure ("unreachable") shows only in the Sync popup.
local function isSyncFailure(status)
    return status == "login" or status == "error"
end

local function showSync(controller)
    Popup = Popup or dofile(directory .. "KoboPopup.lua")
    if controller.sync_popup then return end
    local status, message, receipt = controller:catalogStatus()
    local watched = status == "refreshing" and receipt or nil
    local popup, close_due
    local function cancelClose()
        if close_due then UIManager:unschedule(close_due); close_due = nil end
    end
    local function requestSync(reconnect)
        cancelClose()
        watched = nil
        controller:refresh(true, reconnect, function(request) watched = request end)
    end
    popup = Popup:new{
        title = _("Storyteller Sync"),
        before_rebuild = function(p)
            local current, message, completed = controller:catalogStatus()
            if current == "ready" and watched and watched == completed then
                if not close_due then
                    close_due = function()
                        close_due = nil
                        local latest, message, request = controller:catalogStatus()
                        if controller.sync_popup == p and latest == "ready" and request == completed then
                            -- A timed close: "ui", never a flash.
                            p:closeTimed()
                        end
                    end
                    UIManager:scheduleIn(0.7, close_due)
                end
            else
                cancelClose()
            end
            p.header_icon = (isSyncFailure(current) or current == "unreachable") and "book-action-warning"
                or "book-action-sync"
        end,
        build = function(p)
            local current, message = controller:catalogStatus()
            if current == "refreshing" then
                p:row(_("Syncing the Storyteller catalog…"))
            elseif current == "login" or current == "signed_out" then
                if current == "login" then
                    p:row(_("Sign-in required"), message)
                else
                    p:row(_("Sign in to sync the Storyteller catalog."))
                end
                p:action(_("How to sign in"), "book-action-info", function()
                    p.build = function(dialog)
                        dialog:row(_("Open a book, then choose More › Storyteller › Account in the top panel. Return to Home to sync the catalog."))
                    end
                    p:refresh()
                end)
            else
                local label, action = _("Catalog status unknown"), _("Sync now")
                if current == "offline" then
                    label = _("Storyteller Sync unavailable")
                elseif current == "error" then
                    label, action = _("Catalog sync failed"), _("Retry catalog sync")
                elseif current == "unreachable" then
                    label, action = _("Couldn’t reach Storyteller"), _("Retry catalog sync")
                elseif current == "setup" then
                    label, action = _("Couldn’t start catalog sync"), _("Retry catalog sync")
                elseif current == "ready" then
                    label, action = _("Catalog up to date"), _("Sync again")
                end
                p:row(label, message)
                if current == "offline" then p:row(_("The saved catalog and downloaded books are available.")) end
                p:action(action, "book-action-sync", function() requestSync(true) end)
            end
        end,
        closed = function()
            cancelClose()
            if controller.sync_popup == popup then controller.sync_popup = nil end
        end,
    }
    controller.sync_popup = popup
    UIManager:show(popup)
    if status == "ready" then
        requestSync(false)
    end
end

local function detach(chooser, content)
    local current = chooser._kobo_bottom_panel
    if not current then return end
    local controller = current.controller
    if controller and controller.catalog_changed == current.status_changed then controller.catalog_changed = nil end
    for i, widget in ipairs(content) do
        if widget == current then
            table.remove(content, i):free()
            break
        end
    end
    chooser._kobo_bottom_panel = nil
end

local function markSync(button, scale, controller)
    local size = math.floor(13 * scale + 0.5)
    local warning = Icon:new{file = directory .. "kobo-popup-icons/book-action-warning.svg", width = size, height = size, alpha = true}
    local paint, free = button.paintTo, button.free
    function button:paintTo(bb, x, y)
        paint(self, bb, x, y)
        if self.warning then
            local left = x + self.padding_left + self.width - math.floor(size * 0.6)
            local top = y + self.padding_top - math.floor(size * 0.3)
            bb:paintCircle(left + math.floor(size / 2), top + math.floor(size / 2), math.ceil(size / 2), BB.COLOR_WHITE)
            warning:paintTo(bb, left, top)
        end
    end
    function button:free()
        warning:free()
        return free(self)
    end
    button.warning = false
    return function()
        local marked = isSyncFailure(controller:catalogStatus())
        if button.warning ~= marked then
            button.warning = marked
            if button.dimen.x and button.dimen.y then UIManager:setDirty(button.show_parent, "ui", button.dimen) end
        end
    end
end

function Panel.attach(chooser, options)
    local frame = chooser[1]
    local content = frame and frame[1]
    if not content then return false end
    -- Folders above Home (options.browser) keep Home's footer: Up in its place,
    -- the page count in the middle, and the selection footer while selecting.
    -- More, Sort, Cloud and Sync stay Home's own.
    if not options.at_home and not options.browser then
        detach(chooser, content)
        return false
    end

    local manager, selected = chooser.ui, chooser.ui.selected_files
    local at_home = options.at_home and true or false
    local selection_up = selected ~= nil and not at_home and chooser.path ~= "/"
        and G_reader_settings:isFalse("show_parent_folder")
    local controller = at_home and chooser._storyteller_home or nil
    local height, width = options.height, options.width
    local scale = math.min(Screen:getWidth(), Screen:getHeight()) / 420
    local function u(n) return math.floor(n * scale + 0.5) end
    local count = 0
    for _ in pairs(selected or {}) do count = count + 1 end
    -- Above Home one page shows no count (the one pager's rule: no "1 / 1");
    -- Home keeps its approved footer count.
    local single = not options.at_home and (chooser.page_num or 1) <= 1
    local text = selected and (tostring(count) .. " " .. _("selected"))
        or (single and "" or string.format("%d / %d", chooser.page or 1, math.max(1, chooser.page_num or 1)))

    -- Above Home, Up names where it goes: the parent folder, or "Home".
    local up_label
    if not at_home and not selected then
        local path = (chooser.path or "/"):gsub("/+$", "")
        local parent = path:match("^(.*)/[^/]+$")
        if parent then
            local chrome = package.loaded.kobo_reader_chrome
            local home = chrome and chrome.homePath and chrome.homePath()
            if home and parent == home:gsub("/+$", "") then
                up_label = _("Home")
            else
                up_label = parent == "" and "/" or parent:match("([^/]+)$")
            end
        end
    end

    local current = chooser._kobo_bottom_panel
    if current and current.content == content and current.width == width and current.height == height
            and current.selecting == (selected ~= nil) and current.controller == controller
            and current.label == text and current.at_home == at_home and current.up_label == up_label
            and current.selection_up == selection_up then
        if current.sync_cloud then current.sync_cloud() end
        if current.update_warning then current.update_warning() end
        return true
    end
    detach(chooser, content)

    local face = Font:getFace("cfont", 17)
    local function caption(label, align, action, primary)
        local control = Button:new{
            text = label, text_font_face = "cfont", text_font_size = 17, text_font_bold = selected ~= nil,
            width = u(97), height = height, padding = 0, margin = 0, bordersize = 0,
            show_parent = manager, callback = action,
        }
        onBar(control)
        if primary then
            local paint = control.paintTo
            function control:paintTo(bb, x, y)
                paint(self, bb, x, y)
                bb:invertRect(x + u(3), y + u(4), u(91), height - u(8))
            end
        end
        return Center:new{
            overlap_align = align,
            dimen = Geom:new{w = u(97), h = height},
            control,
        }
    end
    local middle = Center:new{
        overlap_align = "center", dimen = Geom:new{w = u(104), h = height},
        -- "N selected" is bold, as Cancel and Actions beside it.
        Text:new{text = text, face = face, padding = 0, bold = selected ~= nil},
    }
    local left, right, sync, update_warning, sync_cloud
    if selected then
        left = caption(_("Cancel"), "left", function() manager:onToggleSelectMode(true) end)
        if selection_up then
            left = Group:new{
                overlap_align = "left",
                left,
                options.button("arrow_upward", function() chooser:onFolderUp() end, u(29)),
            }
        end
        right = caption("✓ " .. _("Actions"), "right", function() manager:onShowPlusMenu() end, true)
    else
        -- Icon ink widths differ. Size the hit areas for even visible gaps,
        -- with outer spans keeping the marks inset from the screen edges.
        left = Group:new{
            overlap_align = "left",
            Span:new{width = u(8)},
            options.button("arrow_upward", function() chooser:onFolderUp() end, u(29)),
        }
        if up_label then
            -- The parent's name beside Up, in the footer's caption face; a tap
            -- on it goes up too. It stops short of the page count.
            local room = math.floor(width / 2) - u(52) - u(8) - u(29) - u(6)
            if room > u(40) then
                local name = Button:new{
                    text = up_label, text_font_face = "cfont", text_font_size = 17, text_font_bold = false,
                    max_width = room, height = height, padding = 0, margin = 0, bordersize = 0,
                    show_parent = manager, callback = function() chooser:onFolderUp() end,
                }
                onBar(name)
                left[#left + 1] = name
            end
        end
        -- Above Home the title bar's + holds Folder actions, so More stays Home's.
        if at_home then
            left[#left + 1] = options.button("more", function() showMore(chooser, options.status_popups) end, u(29))
        end
        if chooser.page_num > 1 and chooser.page_info_text then
            middle = caption(text, "center", function()
                local page = chooser.page_info_text
                if page and chooser.page_num > 1 then page:onInput(page.hold_input) end
            end)
        end
        right = Group:new{overlap_align = "right"}
        if controller then
            right[#right + 1] = options.button("arrow-down-wide-narrow", function() showSort(controller) end, u(30))
            local function cloudName()
                return controller:serverBooksVisible() and "cloud" or "cloud-off"
            end
            local cloud = options.button(cloudName(), function() controller:toggleServerBooks() end, u(34))
            sync_cloud = function()
                local name = options.icon(cloudName())
                if cloud.icon ~= name then cloud:setIcon(name) end
            end
            right[#right + 1] = cloud
            sync = options.button("refresh-cw", function() showSync(controller) end, u(30))
            update_warning = markSync(sync, scale, controller)
            right[#right + 1] = sync
            right[#right + 1] = Span:new{width = u(7)}
        end
    end

    local panel = Overlap:new{dimen = Geom:new{w = width, h = height}, left, middle, right}
    function panel:paintTo(bb, x, y)
        -- The palette color when Theme & colors asks for colored bars.
        local c = Theme.paintBar(bb, x, y, width, height)
        if not c then bb:paintRect(x, y, width, height, BB.COLOR_WHITE) end
        under = c or nil -- false when the bars are plain
        local ok, err = pcall(Overlap.paintTo, self, bb, x, y)
        under = nil
        if not ok then error(err, 0) end
        if not (c and Theme.paintBarLine(bb, x, y, width, math.max(1, u(1)))) then
            bb:paintRect(x, y, width, math.max(1, u(1)), BB.COLOR_GRAY)
        end
    end
    current = Bottom:new{dimen = chooser.inner_dimen:copy(), panel}
    current.content, current.width, current.height, current.label = content, width, height, text
    current.at_home, current.up_label, current.selection_up = at_home, up_label, selection_up
    current.selecting, current.controller, current.sync_cloud = selected ~= nil, controller, sync_cloud
    if update_warning then
        current.status_changed = function()
            update_warning()
            if controller.sync_popup then controller.sync_popup:refreshSoon() end
        end
        current.update_warning = update_warning
        controller.catalog_changed = current.status_changed
        update_warning()
    end
    chooser._kobo_bottom_panel = current
    table.insert(content, current)
    return true
end

return Panel
