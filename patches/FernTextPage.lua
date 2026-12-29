-- Layout replaces the panel body. The panel still owns its status bar,
-- navigation stack and the reader underneath it.
local dir = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local W = package.loaded.fern_window or dofile(dir.."FernWindow.lua")
local N = package.loaded.fern_number or dofile(dir.."FernNumber.lua")
local UI = require("ui/uimanager")
local Event = require("ui/event")
local Screen = require("device").screen
local _ = require("gettext")
local floor, min, max = math.floor, math.min, math.max
local Text = {}
local presets = {5, 10, 15, 20, 30, 50, 70, 100, 140}

local function copy(v)
    if type(v) ~= "table" then return v end
    local out = {}
    for k, item in pairs(v) do out[k] = copy(item) end
    return out
end

local function same(a,b)
    if type(a) ~= "table" or type(b) ~= "table" then return a == b end
    for k,v in pairs(a) do if not same(v,b[k]) then return false end end
    for k in pairs(b) do if a[k] == nil then return false end end
    return true
end

local function countText(n)
    if n == 1 then return _("1 change") end
    return (_("%1 changes"):gsub("%%1",tostring(n)))
end

local function icon(win, name, x, y, size, color)
    win:icon(dir.."kobo-menu-icons/ink/"..name..".svg", size, x, y, color)
end

local function label(win, text, x, y, w, h, size, opts)
    local box = win:box(text, size, w, opts)
    while box:getSize().h > h and size > 20 do
        box:free()
        size = size - 2
        box = win:box(text, size, w, opts)
    end
    win:place(box, x, y+(h-box:getSize().h)/2)
end

local softMode, algorithmicMode = "hyph_soft_hyphens_only", "hyph_force_algorithmic"
local function isHyphenationMode(key)
    return key == softMode or key == algorithmicMode
end

-- Options whose effective values live on a reader module instead of in
-- Configurable. Keep their storage keys and native update paths together.
local function extraOptions(m)
    local ui, doc = m.ui, m.ui.document
    local extra, order = {}, {}
    local function add(key, page, name, setting, get, default, apply)
        extra[key] = {page=page, name=name, setting=setting, get=get, default=default, apply=apply}
        order[#order+1] = key
    end
    if not m.pdf then
        local t = ui.typography
        if t then
            if t.text_lang_tag then
                add("text_lang","language",_("Language"),"text_lang_default",
                    function() return t.text_lang_tag end,
                    function() return G_reader_settings:readSetting("text_lang_default") or t.book_lang_tag
                        or G_reader_settings:readSetting("text_lang_fallback") or t.DEFAULT_LANG_TAG end,
                    function(v) t:onSetTypographyLanguage(v) end)
            end
            local function flag(key, label, initial, method)
                if t[key] == nil then return end
                add(key,"language",label,key,
                    function()
                        if key == "floating_punctuation" then return t[key] == 1 end
                        return t[key]
                    end,
                    function()
                        if key == algorithmicMode and G_reader_settings:isTrue(softMode) then return false end
                        local v = G_reader_settings:readSetting(key)
                        if v == nil then return initial end
                        return v == true
                    end,
                    function(v)
                        if key == "floating_punctuation" then return t:onToggleFloatingPunctuation(v) end
                        t[key] = v
                        doc[method](doc,v)
                        ui:handleEvent(Event:new("UpdatePos"))
                    end)
            end
            flag("text_lang_embedded_langs",_("Embedded languages"),true,"setTextEmbeddedLangs")
            flag("hyphenation",_("Hyphenation"),true,"setTextHyphenation")
            flag("hyph_trust_soft_hyphens",_("Trust soft hyphens"),false,"setTrustSoftHyphens")
            flag(softMode,_("Soft hyphens only"),false,"setTextHyphenationSoftHyphensOnly")
            flag(algorithmicMode,_("Algorithmic hyphenation"),false,"setTextHyphenationForceAlgorithmic")
            flag("floating_punctuation",_("Hanging punctuation"),false)
        end
        if ui.typeset and ui.typeset.css ~= nil then
            local key = doc.is_fb2 and "copt_fb2_css" or "copt_css"
            add("css","style",_("Style sheet"),key,function() return ui.typeset.css end,
                function() return G_reader_settings:readSetting(key) or doc.default_css end,
                function(v) ui.typeset:setStyleSheet(v) end)
        end
        -- Only explicit overrides can differ. A false family value selects
        -- the main font even if a global face exists.
        local function overrides(map, group, setting, prefix, getDefaults, update)
            local ids = {}
            for id in pairs(map) do ids[#ids+1] = id end
            table.sort(ids)
            for _i, id in ipairs(ids) do
                local key = prefix..id
                local function default() return getDefaults()[id] or false end
                local function effective()
                    if map[id] == nil then return default() end
                    return map[id]
                end
                local tweak = group == "style" and ui.styletweak.tweaks_by_id
                local item = tweak and tweak[id]
                local label = item and item.title or id:gsub("_"," "):gsub("^%l",string.upper)
                add(key,group,label,setting,effective,default,function(v)
                    if v == default() then map[id] = nil else map[id] = v end
                    update()
                end)
                extra[key].id, extra[key].defaults = id, getDefaults
            end
        end
        overrides(ui.font.font_family_fonts or {},"family","cre_font_family_fonts","family.",
            function() return G_reader_settings:readSetting("cre_font_family_fonts") or {} end,
            function() ui.font:updateFontFamilyFonts() end)
        local st = ui.styletweak
        if st then
            overrides(st.doc_tweaks or {},"style","style_tweaks","tweak.",
                function() return st.global_tweaks end,function() st:updateCssText(true) end)
            -- The master switch and a book's own CSS have no global key.
            if st.enabled ~= nil then
                add("style_tweaks_enabled","style",_("Use style tweaks"),nil,function() return st.enabled end,
                    function() return true end,function(v) st.enabled=v; st:updateCssText(true) end)
            end
            if st.book_style_tweak then
                add("book_style_tweak_enabled","style",_("Book-specific tweak"),nil,
                    function() return st.book_style_tweak_enabled == true end,
                    function() return false end,function(v) st.book_style_tweak_enabled=v; st:updateCssText(true) end)
            end
        end
    end
    m.extra, m.order = extra, order
end

local function model(ctx)
    local ui = ctx.ui
    local doc = ui and ui.document
    local options = ui and ui.config and ui.config.options
    local pdf = ctx.kind == "kopt"
    if not (doc and doc.configurable and options and options.prefix == (pdf and "kopt" or "copt")) then return end
    local c, opts = doc.configurable, {}
    for _i, tab in ipairs(options) do
        for _i, opt in ipairs(tab.options) do opts[opt.name] = opt end
    end
    if not pdf and not (ui.font and ui.font.face_table and opts.font_size and opts.line_spacing
            and opts.h_page_margins and type(c.h_page_margins) == "table") then return end
    if pdf then
        for _i, key in ipairs({"text_wrap","trim_page","zoom_mode_type","zoom_range_number","rotation_mode",
                "contrast","line_spacing","max_columns","font_size"}) do
            if not opts[key] or type(c[key]) ~= "number" then return end
        end
    elseif type(c.font_size) ~= "number" or type(c.line_spacing) ~= "number"
            or type(c.h_page_margins[1]) ~= "number" or type(c.h_page_margins[2]) ~= "number" then return end
    local m = { ctx = ctx, ui = ui, c = c, opts = opts, pdf = pdf }
    extraOptions(m)
    function m.live()
        return (not ctx.panel or not ctx.panel.closed) and ui.document == doc and doc.configurable == c and not ui.closed
            and (not ctx.owner or not ctx.owner.closed)
    end
    function m.enabled(key)
        if m.extra[key] or key == "font" then return m.live() end
        if key == "vertical" then return m.enabled("t_page_margin") and m.enabled("b_page_margin") end
        local o = opts[key]
        return m.live() and o and o.show ~= false and o.enabled ~= false
            and (not o.show_func or o.show_func(c, doc))
            and (not o.enabled_func or o.enabled_func(c, doc) ~= false)
    end
    function m.current(key)
        if m.extra[key] then return m.extra[key].get() end
        if key == "vertical" then return {c.t_page_margin,c.b_page_margin} end
        if key == "font" then return ui.font.font_face end
        local o = opts[key]
        if not o then return nil end
        return o.current_func and o.current_func() or c[key]
    end
    function m.setting(key)
        if m.extra[key] then return m.extra[key].setting end
        return key == "font" and "cre_font" or options.prefix.."_"..key
    end
    function m.default(key)
        if m.extra[key] then return m.extra[key].default() end
        if key == "vertical" then return {m.default("t_page_margin"),m.default("b_page_margin")} end
        if key == "rotation_mode" and G_reader_settings:isTrue("lock_rotation") then return Screen:getRotationMode() end
        local value = G_reader_settings:readSetting(m.setting(key))
        if pdf and key == "doc_language" and opts[key].values and #opts[key].values>0 then
            local lang = value or opts[key].default_value
            for _i,code in ipairs(opts[key].values) do if code==lang then return lang end end
            return opts[key].values[1]
        end
        if pdf and key=="word_spacing" and (value or opts[key].default_value)==-1 then return -0.2 end
        if value ~= nil then return value end
        if key == "font" then return doc.default_font end
        if key == "block_rendering_mode" then return 3 end
        return opts[key].default_value
    end
    -- ConfigDialog's two events, in order. No hide-on-apply callback:
    -- ReaderTypeset would cover the book with a second margins window.
    function m.apply(key, value, arg, confirmed)
        if not m.live() or (not confirmed and not m.enabled(key)) or same(m.current(key), value) then return end
        ui:handleEvent(Event:new("ConfigChange", key, value))
        if opts[key].event and m.live() then ui:handleEvent(Event:new(opts[key].event, arg)) end
        if not confirmed and m.live() and m.refresh then m.refresh() end
    end
    return m
end

local names = {
    font = _("Font"), font_size = _("Size"), line_spacing = _("Line spacing"),
    sync_t_b_page_margins = _("Link top and bottom margins"),
    h_page_margins = _("Margins"), t_page_margin = _("Top margin"), b_page_margin = _("Bottom margin"),
    text_wrap = _("Reflow the text"), trim_page = _("Cropping"), max_columns = _("Columns"),
    rotation_mode = _("Rotation"), zoom_mode_type = _("Zoom"), zoom_range_number = _("Columns"),
    contrast = _("Contrast"), vertical = _("Top & bottom margins"), zoom_mode_genus = _("Zoom mode"),
    zoom_direction = _("Reading order"), writing_direction = _("Writing Direction"),
}
local function title(m, key)
    if m.extra[key] then return m.extra[key].name end
    if key=="zoom_range_number" and m.c.zoom_mode_genus==1 then return _("Rows") end
    return names[key] or m.opts[key].name_text or m.opts[key].alt_name_text
end
local function display(m, key, value)
    if type(value) == "table" then
        if value[1] == value[2] then return tostring(value[1]) end
        return value[1].." / "..value[2]
    end
    if key:match("^family%.") then return value or _("Main font") end
    if type(value) == "boolean" then return value and _("On") or _("Off") end
    if key == "css" then return value == "" and _("None") or value:match("[^/]+$") or value end
    if m.extra[key] or key == "font" then return value end
    if key == "line_spacing" and not m.pdf then return value.."%" end
    if key == "font_size" then return m.pdf and string.format("%.2f×", value) or tostring(value) end
    local opt = m.opts[key]
    local labels = opt.toggle or opt.labels or opt.item_text
    if key == "rotation_mode" then
        return ({[0]=_("Upright"), _("Turned right"), _("Upside down"), _("Turned left")})[value] or tostring(value)
    elseif key == "writing_direction" then
        return ({[0]=_("Left to right"),_("Right to left"),_("Top to bottom, right to left")})[value]
    elseif key == "zoom_mode_type" then
        return ({[0]=_("Fit the height"), _("Fit the width"), _("Whole page")})[value] or tostring(value)
    elseif key == "max_columns" then
        return ({_("One"),_("Up to two"),_("Up to three")})[value] or tostring(value)
    elseif key == "trim_page" then
        return ({[0]=_("Manual"),_("Auto"),_("Semi-auto"),_("None")})[value] or tostring(value)
    elseif key == "line_spacing" and m.pdf then
        return ({[1]=_("Small"),[1.2]=_("Medium"),[1.4]=_("Large")})[value] or tostring(value)
    elseif key == "text_wrap" then return value == 1 and _("On") or _("Off") end
    for i, v in ipairs(opt.values or {}) do
        if labels and labels[i] and same(v, value) then return tostring(labels[i]) end
    end
    return tostring(value)
end

local function changes(m, first)
    extraOptions(m)
    local list, later = {}, {}
    local function here(key)
        if not first then return true end
        if type(first) == "table" then return first[key] or m.extra[key] and first.area==m.extra[key].page end
        return key == first or m.extra[key] and m.extra[key].page == first
    end
    local function add(key)
        local v, d = m.current(key), m.default(key)
        if v ~= nil and d ~= nil and not same(v, d) and (key == "font" or m.enabled(key)) and title(m, key) then
            local bucket = here(key) and list or later
            bucket[#bucket+1] = { key = key, value = copy(v), default = copy(d), extra=m.extra[key] }
        end
    end
    if not m.pdf then add("font") end
    for _i, tab in ipairs(m.ui.config.options) do
        for _i, opt in ipairs(tab.options) do
            local key = opt.name
            if key == "t_page_margin" and m.opts.b_page_margin then add("vertical")
            -- New books too… can save the link itself. Reset and Undo already
            -- handle it with the vertical pair, never as a second operation.
            elseif key == "sync_t_b_page_margins" then
                if first then add(key) end
            elseif key ~= "font_fine_tune" and key ~= "b_page_margin" then add(key) end
        end
    end
    for _i,key in ipairs(m.order) do add(key) end
    for _i,e in ipairs(later) do list[#list+1]=e end
    return list
end

local function pager(win, x, y, width, page, pages, go)
    for _i, dirn in ipairs({-1,1}) do
        local left = x+floor(width/2)-72+(dirn == 1 and 160 or -160)
        local active = page+dirn >= 1 and page+dirn <= pages
        icon(win, dirn == 1 and "arrow" or "chevron-left", left+52, y+22, 40, active and "ink" or "disabled")
        win:target(dirn == 1 and "next" or "prev", left, y, 144, 84, function() go(page+dirn) end, active)
    end
    label(win, page.." / "..pages, x+floor(width/2)-72, y, 144, 84, 32, {align="center"})
end

-- The shared Undo bar consumes only its own button. CloseDocument is
-- delivered to the reader's modules, not to an unrelated toast.
local function offer(m, text, undo)
    local Undo = package.loaded.kobo_undo
    if not Undo or not m.live() then return end
    local ui = m.ui
    if not ui.fern_text_undo and ui.registerModule then
        local listener = require("ui/widget/eventlistener"):new{}
        function listener:onCloseDocument()
            if self.bar and Undo.current() == self.bar then Undo.dismiss() end
            self.bar = nil
        end
        ui:registerModule("fern_text_undo",listener)
    end
    local listener = ui.fern_text_undo
    local function clear() if listener then listener.bar = nil end end
    local bar = Undo.show{ text=text,timeout=7,expire=clear,undo=function()
        clear()
        if m.live() then undo() end
    end }
    if listener then listener.bar = bar end
end

-- Tables in reader settings can be edited in place. Compare with a private
-- snapshot of the write, restoring only entries still owned by this action.
local function undoValue(before, written, live)
    if same(live,written) then return copy(before) end
    if type(written) ~= "table" or type(live) ~= "table" then return live end
    local result = copy(live)
    before = before or {}
    for key,v in pairs(written) do
        if same(live[key],v) then result[key]=before[key] end
    end
    for key,v in pairs(before) do
        if written[key]==nil and live[key]==nil then result[key]=v end
    end
    return result
end

-- Use the reader's global rule on staged defaults only. Its resolver
-- also clears doc_tweaks, which must stay intact for this book.
local function enableDefault(st,map,id)
    local item = st.tweaks_by_id and st.tweaks_by_id[id]
    if item and item.conflicts_with and item.global_conflicts_with ~= false then
        local rule = item.global_conflicts_with
        if rule==nil or rule==true then rule=item.conflicts_with end
        st.resolveConflictsBeforeMakingDefault({global_tweaks=map,doc_tweaks={}},id,rule)
    end
    map[id]=true
end

local function saveDefaults(m, entries, refresh)
    local pending, previous = {}, {}
    local st, effective = m.ui.styletweak, {}
    local function set(key,v)
        pending[key]=v
    end
    for _i,e in ipairs(entries) do
        if not e.off then
            if e.key == "vertical" then
                set(m.setting("t_page_margin"),e.value[1])
                set(m.setting("b_page_margin"),e.value[2])
            elseif e.extra and e.extra.id then
                local key = e.extra.setting
                local map = pending[key] or copy(e.extra.defaults())
                if not pending[key] then effective[key]=copy(map) end
                local id = e.extra.id
                if key=="style_tweaks" and e.value then enableDefault(st,map,id)
                else map[id]=e.value or nil end
                set(key,map)
            else
                local key=m.setting(e.key)
                if type(e.value)=="table" then effective[key]=copy(e.default) end
                set(key,copy(e.value))
            end
        end
    end
    -- The effective default is one mode. Selecting a mode also clears
    -- its counterpart, even if only one of the two rows was chosen.
    if pending[softMode] ~= nil or pending[algorithmicMode] ~= nil then
        local soft, algorithmic = pending[softMode], pending[algorithmicMode]
        if soft == nil then soft = algorithmic ~= true and G_reader_settings:isTrue(softMode) end
        if algorithmic == nil then
            algorithmic = not soft and G_reader_settings:isTrue(algorithmicMode)
                and not G_reader_settings:isTrue(softMode)
        end
        pending[softMode], pending[algorithmicMode] = soft, not soft and algorithmic
    end
    for key,value in pairs(pending) do
        previous[key] = copy(G_reader_settings:readSetting(key))
        local saved=copy(value)
        if key=="style_tweaks" then st.global_tweaks=saved end
        G_reader_settings:saveSetting(key,saved)
    end
    refresh()
    offer(m,_("Settings saved for new books"),function()
        local restoreMode = G_reader_settings:readSetting(softMode) == pending[softMode]
            and G_reader_settings:readSetting(algorithmicMode) == pending[algorithmicMode]
        for key,value in pairs(pending) do
            local live=G_reader_settings:readSetting(key)
            local before=previous[key]
            -- Partial Undo needs the original effective values, even if
            -- there was no saved table before the action.
            if effective[key] and not same(live,value) then before=effective[key] end
            local restored=undoValue(before,value,live)
            if key=="style_tweaks" and restored and live then
                for id,enabled in pairs(live) do
                    if enabled and not value[id] then enableDefault(st,restored,id) end
                end
            end
            if (not isHyphenationMode(key) or restoreMode) and not same(restored,live) then
                if restored==nil then G_reader_settings:delSetting(key)
                else G_reader_settings:saveSetting(key,restored) end
                if key=="style_tweaks" then st.global_tweaks=restored or effective[key] end
            end
        end
        refresh()
    end)
end

local function scope(m, owner, list)
    local page = 1
    local function selected()
        local count = 0
        for _i, entry in ipairs(list) do if not entry.off then count = count+1 end end
        return count
    end
    local function valid()
        if owner.closed or not m.live() or selected() == 0 then return false end
        for _i, e in ipairs(list) do
            if not e.off and (not same(m.current(e.key), e.value) or not same(m.default(e.key), e.default)
                    or (e.key ~= "font" and not m.enabled(e.key))) then return false end
        end
        return true
    end
    local function save()
        if not valid() then return end
        saveDefaults(m,list,function()
            if m.ctx.panel and not m.ctx.panel.closed then m.ctx.panel:configChanged()
            elseif not owner.closed then owner:refresh() end
        end)
    end
    local function body(win, x, y, width)
        local top = y
        local per = Screen:getWidth() > Screen:getHeight() and 5 or 6
        local pages = math.ceil(#list/per)
        page = min(page, pages)
        if #list > 1 then
            local summary = _("%1 of %2 checked"):gsub("%%1",tostring(selected())):gsub("%%2",tostring(#list))
            label(win,summary,x,y,width/2,86,34)
            label(win,selected() == #list and _("Uncheck all") or _("Check all"),x+width/2,y,width/2,86,34,{align="right"})
            win:target("all", x, y, width, 86, function()
                local off = selected() == #list
                for _i, e in ipairs(list) do e.off = off end
                win:refresh()
            end)
            y = y+86
        end
        for i = (page-1)*per+1, min(page*per,#list) do
            local e = list[i]
            win:rect(x,y,width,2,"rule")
            label(win, title(m,e.key).." · "..display(m,e.key,e.value), x,y+4,width-74,56,36)
            label(win, _("New books")..": "..display(m,e.key,e.default), x,y+60,width-74,46,30,{fg="muted"})
            icon(win,e.off and "box" or "boxcheck",x+width-54,y+29,50,"selection")
            win:target(e.key,x,y,width,109,function() e.off = not e.off; win:refresh() end)
            y = y+109
        end
        if pages > 1 then
            pager(win,x,y,width,page,pages,function(n) page=n; win:refresh() end)
            y = y+84
        end
        return y-top
    end
    local dialog = W.frame{ title = _("Use for new books too?"), width = 980, buildBody = body,
        actions = { { label = _("This book only"), cancel = true }, W.primary(_("New books too"), save, valid) } }
    UI:show(dialog)
end

local function strip(win, m, x, y, width)
    local here = m.ctx.page or (m.ctx.panel and m.ctx.panel.item_table and m.ctx.panel.item_table.text_scope)
    if m.fonts then here="font" end
    local list = changes(m,here or (m.pdf and {
        zoom_mode_genus=true,zoom_mode_type=true,zoom_range_number=true,trim_page=true,rotation_mode=true,contrast=true,
        text_wrap=true,line_spacing=true,max_columns=true,font_size=true,
    } or {font=true,font_size=true,h_page_margins=true,line_spacing=true}))
    local publish = {}
    for _i,e in ipairs(list) do
        if not e.extra or e.extra.setting then publish[#publish+1]=e end
    end
    local bg = #list > 0 and "warning" or "paper"
    win:rect(x,y,width,122,bg)
    win:rect(x,y,width,3,"line")
    local room = width-100
    if #publish > 0 then
        local bx = x+width-476
        win:rect(bx,y+16,426,86,"edge",16,3)
        label(win,_("New books too…"),bx+12,y+16,402,86,32,{align="center",bg=bg})
        win:target("scope",bx,y+12,426,94,function() if m.live() then scope(m,win,publish) end end)
        room = room-466
    end
    if #list > 0 then
        local first = list[1]
        local summary = #list == 1 and title(m,first.key).." "..display(m,first.key,first.value) or countText(#list)
        local prefix = _("This book only")..":"
        local size = 30
        local font = require("ui/font"):getFace("tfont",floor(size*100/Screen:scaleBySize(100)+0.5))
        local probe = require("ui/widget/textwidget"):new{text=prefix,face=font}
        local used = min(floor(room*0.46),probe:getSize().w+12)
        probe:free()
        label(win,prefix,x+50,y+3,used,114,size,{bold=true,bg=bg})
        label(win,summary,x+50+used,y+3,room-used,114,size,{bg=bg})
    else
        label(win,_("Same as new books"),x+50,y+3,room,114,30,{fg="muted"})
    end
    win:rect(x,y+118,width,4,"edge")
    return y+122
end

local function note(m, key)
    local d = m.default(key)
    if d ~= nil and not same(m.current(key),d) then return _("New books")..": "..display(m,key,d) end
end

-- The preset nearest in the requested direction is for the first side.
-- Limit the delta once for the pair, even with a custom value on either side.
local function marginSteps(pair)
    local a, b = pair[1], pair[2]
    local low, high = a-min(a,b), a+140-max(a,b)
    local values = {}
    for _i, v in ipairs(presets) do
        if v < a then
            local to = max(low,v)
            if values[#values] ~= to and to < a then values[#values+1] = to end
        end
    end
    values[#values+1] = a
    for _i, v in ipairs(presets) do
        local to = min(high,v)
        if to > a and values[#values] ~= to then values[#values+1] = to end
    end
    return values
end

local function pairSpec(m, vertical, owner)
    local key = vertical and "t_page_margin" or "h_page_margins"
    local function read(get)
        if vertical then return {get(key),get("b_page_margin")} end
        return copy(get(key))
    end
    local defaults = read(m.default)
    local function field(name, i) return { label=name, min=0, max=140, step=1, default=defaults[i] } end
    return {
        label = vertical and _("Top & bottom margins") or names[key],
        fields = { field(vertical and _("Top") or _("Left"),1), field(vertical and _("Bottom") or _("Right"),2) },
        get = function() return read(m.current) end,
        enabled = function()
            return not owner.closed and m.enabled(key) and (not vertical or m.enabled("b_page_margin"))
        end,
        set = function(v)
            if not vertical then return m.apply(key,v,v) end
            m.ui:handleEvent(Event:new("ConfigChange",key,v[1]))
            m.ui:handleEvent(Event:new("ConfigChange","b_page_margin",v[2]))
            m.ui:handleEvent(Event:new("SetPageTopAndBottomMargin",v))
            if m.live() and m.refresh then m.refresh() end
        end,
    }
end

local function editorStep(m, key, step)
    if key == "line_spacing" then return 1 end
    -- EPUB Size takes half points in the editor and whole points on the row.
    local fine = key == "font_size" and m.opts.font_fine_tune
    local params = fine and fine.more_options_param
    return params and params.value_step or step
end

local function stepper(win, m, key, x, y, width)
    local metrics = W.metrics("row")
    local controls = 2*(metrics.button+metrics.gap)
    local s = { owner = m.ctx.owner or win, width = width, label = "", valueWidth = width-controls-18,
        get = function() return m.current(key) end, default = m.default(key),
        format = function(v) return display(m,key,v) end,
        enabled = function() return not win.closed and m.enabled(key) end,
        set = function(v) m.apply(key,v,v) end }
    local edit
    if key == "h_page_margins" then
        edit = pairSpec(m,false,win)
        local pair = edit.get()
        s.get = function() return m.c[key][1] end
        s.enabled = function() return edit.enabled() and same(pair,edit.get()) end
        s.values = marginSteps(pair)
        s.format = function() return display(m,key,pair) end
        s.set = function(v) edit.set({v,pair[2]+v-pair[1]}) end
    elseif key == "line_spacing" then
        s.min, s.max, s.step = 50, 200, 5
    elseif m.pdf then
        s.min, s.max, s.step = 0.1, 3, 0.05
    else
        s.min, s.max, s.step = 12, 255, 1
    end
    local row = N.row(s)
    win:place(row,x,y)
    for _i, target in ipairs(row.controls) do
        local id = target.id
        local function run(held)
            if row.closed then return end
            if id == "value" then
                if not held and s.enabled() then
                    local editor = edit or setmetatable({
                        label=names[key], step=editorStep(m,key,s.step),
                    }, {__index=s})
                    N.edit(editor,row)
                end
            else row:activate(id,held) end
        end
        win:target(key.."."..id,x+target.x,y+target.y,target.w,target.h,
            function() run(false) end,target.enabled,function() run(true) end)
    end
end

local function grid(win, m, x, y, width)
    local font = m.ui.font.font_face
    local hint = note(m,"font")
    icon(win,"type",x,y+32,47)
    label(win,names.font,x+70,y,400,hint and 60 or 112,36)
    if hint then label(win,hint,x+70,y+60,440,48,30,{fg="muted"}) end
    local face
    for _i,row in ipairs(m.ui.font.face_table) do
        if row.menu_item_id==font and row.font_func then face=row.font_func(17); break end
    end
    local name = face and require("ui/widget/textboxwidget"):new{
        text=font,face=face,width=width-580,alignment="right",fgcolor=win:color("ink"),bgcolor=win:color("paper")}
    if name and name:getSize().h<=112 then win:place(name,x+520,y+(112-name:getSize().h)/2)
    else
        if name then name:free() end
        label(win,font,x+520,y,width-580,112,38,{align="right"})
    end
    icon(win,"arrow",x+width-34,y+40,31)
    win:target("font",x,y,width,112,function() m.fonts=true; m.refresh() end)
    y = y+112
    win:rect(x,y,width,2,"rule")
    local cell = floor((width-80)/3)
    for i, key in ipairs({"font_size","line_spacing","h_page_margins"}) do
        local left = x+(i-1)*(cell+40)
        if i > 1 then win:rect(left-21,y+16,2,186,"rule") end
        icon(win,({"type","spacing","margin"})[i],left,y+16,40)
        label(win,names[key],left+52,y+12,cell-52,50,31)
        stepper(win,m,key,left,y+58,cell)
        local sub = note(m,key)
        if sub then label(win,sub,left,y+166,cell,44,30,{fg="muted",align="center"}) end
    end
    return y+214
end

local function fonts(win, m, x, y, width)
    local face = m.ui.font
    if face.face_table.needs_refresh and face.face_table.refresh_func then face.face_table.refresh_func() end
    local columns = Screen:getWidth() > Screen:getHeight() and 3 or 2
    local per = columns == 2 and 8 or 9
    local list, selected, default = {}, nil, nil
    for _i, row in ipairs(face.face_table) do
        if row.radio and row.menu_item_id and row.callback then
            list[#list+1] = row
            if row.menu_item_id == face.font_face then selected = #list end
            if row.menu_item_id == m.default("font") then default = #list end
        end
    end
    local pages = max(1,math.ceil(#list/per))
    local page = min(m.page or math.ceil((selected or 1)/per),pages)
    local function go(n) m.page = n; m.refresh() end
    local cell = floor((width-52*(columns-1))/columns)
    for i = (page-1)*per+1, min(page*per,#list) do
        local row = list[i]
        local left = x+((i-1)%columns)*(cell+52)
        local top = y+floor(((i-1)%per)/columns)*112
        local current = i == selected
        local new = not current and i == default
        local name = row.menu_item_id
        local w = cell-(current and 62 or 8)
        local h = new and 72 or 108
        local bg = current and "tint" or "paper"
        if current then win:rect(left-16,top,cell+32,110,bg) end
        local faceFont = row.font_func and row.font_func(#name > 24 and 14 or 16)
        local box = faceFont and require("ui/widget/textboxwidget"):new{
            text=name,width=w,face=faceFont,fgcolor=win:color("ink"),bgcolor=win:color(bg) }
        if box and box:getSize().h <= h then win:place(box,left,top+(h-box:getSize().h)/2)
        else
            if box then box:free() end
            label(win,name,left,top,w,h,36,{bg=bg})
        end
        if current then icon(win,"check",left+cell-50,top+33,46,"selection") end
        if new then label(win,_("New books"),left,top+70,w,40,29,{fg="muted"}) end
        win:rect(left,top+110,cell,2,"rule")
        win:target("face."..i,left,top,cell,112,function()
            if not m.live() then return end
            if not current then row.callback() end
            m.page=nil
            m.refresh()
        end)
    end
    y = y+per/columns*112
    pager(win,x,y,width,page,pages,go)
    if default and default ~= selected and math.ceil(default/per) ~= page then
        local jump = math.ceil(default/per)
        local w = floor(width/2)-250
        label(win,_("New books")..": "..m.default("font"),x+width-w,y,w-42,84,28,{align="right"})
        icon(win,"arrow",x+width-34,y+26,31)
        win:target("default",x+width-w,y,w,84,function() go(jump) end)
    end
    return y+84
end

-- Fixed pages use the live option rows. Zoom and Columns group related
-- controls so that switching fit modes exposes their dependent options.
local group, namedChoices
local function zoomChoices(m)
    local c=m.c
    return group(names.zoom_mode_type,"search",function()
        local list={text_scope={zoom_mode_type=true,zoom_mode_genus=true,zoom_factor=true}}
        local split = c.zoom_mode_genus==1 or c.zoom_mode_genus==2
        local function choice(label,genus,kind,arg)
            list[#list+1]={text=label,radio=true,checked_func=function()
                return c.zoom_mode_genus==genus and (genus<3 or c.zoom_mode_type==kind)
            end,callback=function()
                if not m.live() or c.text_wrap==1 then return end
                if c.zoom_mode_genus~=genus then m.ui:handleEvent(Event:new("ConfigChange","zoom_mode_genus",genus)) end
                if genus>=3 then m.ui:handleEvent(Event:new("ConfigChange","zoom_mode_type",kind)) end
                m.ui:handleEvent(Event:new("DefineZoom",arg))
            end}
        end
        local page = c.zoom_mode_genus==3 and 3 or 4
        -- In native split modes, fitting a column uses its width and
        -- fitting a row uses its height. Keep the number of divisions.
        choice(_("Fit the width"),split and 2 or page,1,"width")
        choice(_("Fit the height"),split and 1 or page,0,"height")
        if not split or c.zoom_range_number<=1 then choice(_("Whole page"),page,2,"full") end
        choice(_("By hand"),0,nil,"manual")
        if c.zoom_mode_genus==0 and m.enabled("zoom_factor") then
            list[#list+1]=m.ctx.native("zoom_factor",_("Zoom factor"))
        end
        return list
    end)
end

local function pdfGrid(win, m, x, y, width)
    local flow = m.c.text_wrap == 1
    if flow and m.enabled("font_size") then
        icon(win,"type",x,y+32,47)
        label(win,names.font_size,x+70,y,width-570,112,36)
        stepper(win,m,"font_size",x+width-430,y+2,430)
        y = y+112
    end
    local cols = m.c.zoom_mode_genus == 2 or m.c.zoom_mode_genus == 1
    local keys = {flow and "line_spacing" or "zoom_mode_type","trim_page",
        flow and "max_columns" or "zoom_range_number","rotation_mode","contrast","text_wrap"}
    local cell = floor((width-52)/2)
    for i,key in ipairs(keys) do
        local left, top = x+((i-1)%2)*(cell+52), y+floor((i-1)/2)*149
        local value = display(m,key,m.current(key))
        local items
        local caption=names[key]
        if key == "zoom_mode_type" then
            if m.c.zoom_mode_genus==0 then value = _("By hand")
            elseif cols then value=m.c.zoom_mode_genus==1 and _("Fit the height") or _("Fit the width") end
        elseif key == "zoom_range_number" then
            items = {"zoom_mode_genus","zoom_range_number","zoom_direction","zoom_overlap_h","zoom_overlap_v"}
            if not cols then value = _("One")
            elseif m.c.zoom_mode_genus==1 then caption=_("Rows") end
        elseif key == "trim_page" then items = {"trim_page","page_margin","auto_straighten"} end
        local active = key=="zoom_mode_type" or key=="zoom_range_number" or m.enabled(key)
        icon(win,({flow and "spacing" or "search","crop","columns","refresh","contrast","type"})[i],left,top+50,47)
        win:rect(left,top,cell,2,"rule")
        local hint = note(m,key)
        if key=="zoom_range_number" and not cols then hint=nil end
        local toggle = key == "text_wrap"
        label(win,caption,left+64,top+6,cell-130,toggle and not hint and 132 or 58,34)
        if not toggle then label(win,value,left+64,top+62,cell-130,48,31,{fg=active and "muted" or "disabled"}) end
        if hint then label(win,hint,left+64,top+106,cell-130,41,27,{fg="muted"}) end
        icon(win,toggle and (flow and "boxcheck" or "box") or "arrow",left+cell-50,top+50,46)
        win:target(key,left,top,cell,149,function()
            if not m.live() then return end
            if toggle then m.apply(key,flow and 0 or 1)
            elseif key=="zoom_mode_type" then m.push(zoomChoices(m))
            elseif key=="rotation_mode" then m.push(namedChoices(m,key,{0,3,1,2}))
            elseif items then m.push(m.group(caption,"pages",items))
            else m.push(m.ctx.native(key,names[key])) end
        end,active)
    end
    return y+447
end

group = function(name, glyph, build)
    local function rows()
        local list = build()
        list.refresh_func, list.kobo_title = rows, name
        return list
    end
    return {text=name, kobo_icon=glyph, menu_item_id="text:"..name, sub_item_table_func=rows}
end

local function fontSettings(m)
    local face = m.ui.font.face_table
    local rows = {}
    local function special(mono)
        local key = mono and "monospace_font" or "fallback_font"
        local function active()
            local doc = m.ui.document
            if not doc then return end
            return G_reader_settings:readSetting(key) or (mono and doc.monospace_font or doc.fallback_fonts[1])
        end
        local item = group(mono and _("Monospace font") or _("Font for missing characters"),"type",function()
            local choices = {}
            local cre = require("document/credocument"):engineInit()
            for _i, row in ipairs(face) do
                local name = row.menu_item_id
                if row.radio and name then
                    local file, _index, fixed = cre.getFontFaceFilenameAndFaceIndex(name)
                    if not file then file, _index, fixed = cre.getFontFaceFilenameAndFaceIndex(name,nil,true) end
                    if file and mono == (not not fixed) then
                        choices[#choices+1] = { text=name, radio=true, font_func=row.font_func,
                            checked_func=function() return active() == name end,
                            callback=function()
                                if not m.live() or active() == name then return end
                                G_reader_settings:saveSetting(key,name)
                                if mono then
                                    -- Use ReaderFont's bias reset for a changed monospace face.
                                    local font = m.ui.font
                                    local current = font.font_face
                                    font.font_face = nil
                                    font:onSetFont(current)
                                    font.font_face = font.font_face or current
                                else
                                    m.ui.document:setupFallbackFontFaces()
                                    m.ui:handleEvent(Event:new("UpdatePos"))
                                end
                            end }
                    end
                end
            end
            return choices
        end)
        item.mandatory_func = function() return _("All books").." · "..active() end
        return item
    end
    if not (face[1] and face[1].sub_item_table and face[2]) then return rows end
    for i, row in ipairs(face[1].sub_item_table) do
        if i == 3 then
            rows[#rows+1] = face[2]
            rows[#rows+1] = special(false)
        elseif i == 5 then rows[#rows+1] = special(true) end
        if row.text ~= _("Generate font test document") then
            local original=row
            row=setmetatable({mandatory_func=function()
                local v=original.mandatory_func and original.mandatory_func() or original.mandatory
                return v and _("All books").." · "..v or _("All books")
            end},{__index=original})
        end
        rows[#rows+1] = row
    end
    rows.text_scope="family"
    return rows
end

local function language(m, include_disabled)
    local row = m.ctx.native("typography")
    local list = {}
    for _i, child in ipairs(row and row.sub_item_table or {}) do
        local sub = child.sub_item_table
        if sub and sub[1] and sub[1].checked_func and sub[1].text == _("Enable hyphenation") then
            for i, action in ipairs(sub) do
                if i == 1 or include_disabled or sub[1].checked_func() then list[#list+1] = action end
            end
        else list[#list+1] = child end
    end
    if #list == 0 then list[1] = row end
    return list
end

local function groupFor(m, name, glyph, ids)
    return group(name,glyph,function()
        local rows = {}
        for _i, key in ipairs(ids) do
            if m.enabled(key) then
                rows.text_scope=rows.text_scope or {}
                rows.text_scope[key]=true
                local row=m.ctx.native(key,key=="zoom_range_number" and m.c.zoom_mode_genus==1 and _("Rows") or names[key])
                if row then rows[#rows+1]=row end
            end
        end
        return rows
    end)
end

local function update(m, panel)
    panel=panel or m.ctx.panel
    if panel and not panel.closed then panel:configChanged()
    elseif m.refresh then m.refresh() end
end

local function marginRow(m, vertical)
    local key = vertical and "vertical" or "h_page_margins"
    local function value() return display(m,key,m.current(key)) end
    local function edit(panel)
        local editor = model(m.ctx)
        editor.refresh = function() update(m,panel) end
        return pairSpec(editor,vertical,panel or m.ctx.owner or {})
    end
    return { text=names[key],kobo_icon="margin",keep_menu_open=true,menu_item_id="text:"..key,
        kobo_stepper={value=value,widest="140 / 140",step=function(direction)
            if not m.enabled(key) then return end
            local spec=edit()
            local pair=spec.get()
            local values=marginSteps(pair)
            for i,v in ipairs(values) do
                if v == pair[1] then
                    local to=values[i+(direction=="+" and 1 or -1)]
                    if to then spec.set({to,pair[2]+to-v}) end
                    break
                end
            end
        end},
        callback=function(panel)
            if m.enabled(key) then N.edit(edit(panel)) end
        end }
end

local function numberRow(m,key)
    local pdf=m.pdf
    local size=key=="font_size"
    local function spec(panel)
        return {label=names[key],get=function() return m.current(key) end,default=m.default(key),
            min=pdf and 0.1 or size and 12 or 50,max=pdf and 3 or size and 255 or 200,
            step=pdf and 0.05 or 1, enabled=function() return m.enabled(key) and not (panel and panel.closed) end,
            set=function(v) m.apply(key,v,v); update(m,panel) end}
    end
    return {text=names[key],menu_item_id="text:"..key,keep_menu_open=true,
        kobo_stepper={value=function() return display(m,key,m.current(key)) end,step=function(direction)
            local s=spec()
            if not s.enabled() then return end
            local delta = (direction=="+" and 1 or -1)*(size and s.step or 5)
            local nextValue = min(s.max,max(s.min,s.get()+delta))
            if s.get()~=nextValue then s.set(nextValue) end
        end},callback=function(panel)
            if not m.enabled(key) then return end
            local s=spec(panel)
            if size and not pdf then s.step=editorStep(m,key,s.step) end
            N.edit(s)
        end}
end

namedChoices = function(m,key,values)
    local item=group(names[key],"type",function()
        local rows={text_scope={[key]=true}}
        for i,value in ipairs(values) do
            rows[i]={text=display(m,key,value),radio=true,
                checked_func=function() return m.current(key)==value end,
                callback=function() if m.enabled(key) then m.apply(key,value,value) end end}
        end
        return rows
    end)
    item.menu_item_id="text:"..key
    item.mandatory_func=function() return display(m,key,m.current(key)) end
    return item
end

-- A reset touches only the listed layout choices. In particular, the
-- reader's document-wide reset would also discard the book's typeface.
local function resetRow(m, entries)
    local function current()
        if not m.live() then return false end
        for _i, e in ipairs(entries) do
            if not m.enabled(e.key) or not same(m.current(e.key),e.value)
                    or not same(m.default(e.key),e.default) then return false end
        end
        return true
    end
    return {text=_("Reset the rest…"),keep_menu_open=true,kobo_icon="refresh",
        callback=function(panel)
            if not current() then return end
            local labels = {}
            for i,e in ipairs(entries) do labels[i]=title(m,e.key) end
            local function reset()
                if panel.closed or not current() then return end
                local sync = m.c.sync_t_b_page_margins
                local batch = {}
                for _,e in ipairs(entries) do
                    batch[#batch+1]=e
                    -- A split PDF stores Whole page in the hidden Fit field.
                    -- Set the new book's Fit before switching back to a page.
                    if e.key=="zoom_mode_genus" and e.default>2 and m.opts.zoom_mode_type
                            and not m.enabled("zoom_mode_type") then
                        batch[#batch+1]={key="zoom_mode_type",value=m.current("zoom_mode_type"),
                            default=m.default("zoom_mode_type")}
                    end
                end
                local function read(e)
                    if e.extra then return e.extra.get() end
                    return m.current(e.key)
                end
                local function apply(selection,field)
                    local zoom, rotation, spacing
                    local modes = {}
                    -- DefineZoom reads all zoom settings together and can itself
                    -- rewrite the active mode. Deliver it once, with the final values.
                    -- Validate the whole selection before applying it. A parent
                    -- may hide its dependent row during the same operation.
                    for _i,e in ipairs(selection) do
                        if not m.live() then return end
                        local key,v = e.key,copy(e[field])
                        if isHyphenationMode(key) then modes[key] = v
                        elseif e.extra then e.extra.apply(v)
                        elseif key == "vertical" then pairSpec(m,true,panel).set(v)
                        else
                            local opt = m.opts[key]
                            local arg = (opt.args or opt.more_options) and v or nil
                            for i,choice in ipairs(opt.values or {}) do
                                if same(v,choice) and opt.args then arg=opt.args[i]; break end
                            end
                            if opt.event=="DefineZoom" then
                                m.ui:handleEvent(Event:new("ConfigChange",key,v))
                                zoom=true
                            elseif m.pdf and key=="word_spacing" then spacing=v
                            elseif key=="rotation_mode" then rotation=v
                            else m.apply(key,v,arg,true) end
                        end
                    end
                    if next(modes) and m.live() then
                        local t, doc = m.ui.typography, m.ui.document
                        local soft, algorithmic = modes[softMode], modes[algorithmicMode]
                        if soft == nil then soft = t[softMode] end
                        if algorithmic == nil then algorithmic = t[algorithmicMode] end
                        t[softMode], t[algorithmicMode] = soft, not soft and algorithmic
                        doc:setTextHyphenationSoftHyphensOnly(t[softMode])
                        doc:setTextHyphenationForceAlgorithmic(t[algorithmicMode])
                        m.ui:handleEvent(Event:new("UpdatePos"))
                    end
                    if zoom and m.live() then m.ui:handleEvent(Event:new("DefineZoom")) end
                    -- DocLangUpdate sets its own word spacing.
                    if spacing then m.apply("word_spacing",spacing,nil,true) end
                    if rotation then m.apply("rotation_mode",rotation,rotation,true) end
                    if not panel.closed then panel:configChanged() end
                end
                apply(batch,"default")
                if not m.live() then return end
                local written, synced = {}, m.c.sync_t_b_page_margins
                local mode, fit = m.c.zoom_mode_genus, m.c.zoom_mode_type
                local soft, algorithmic = m.current(softMode), m.current(algorithmicMode)
                for i,e in ipairs(batch) do written[i]=copy(read(e)) end
                offer(m,_("Book settings reset"),function()
                    local restore={}
                    local restoreSync=m.c.sync_t_b_page_margins==synced
                    -- The zoom handler rewrites both parts of a single mode.
                    local restoreMode=m.c.zoom_mode_genus==mode and m.c.zoom_mode_type==fit
                    local restoreHyphenation = m.current(softMode) == soft and m.current(algorithmicMode) == algorithmic
                    for i,e in ipairs(batch) do
                        local live=read(e)
                        local v=undoValue(e.value,written[i],live)
                        local zoomMode=e.key=="zoom_mode_genus" or e.key=="zoom_mode_type"
                        if (not zoomMode or restoreMode) and (not isHyphenationMode(e.key) or restoreHyphenation)
                                and not same(v,live) then
                            restore[#restore+1]={key=e.key,extra=e.extra,value=v}
                        end
                        if e.key=="vertical" and not same(live,written[i]) then restoreSync=false end
                    end
                    apply(restore,"value")
                    if restoreSync and sync ~= nil and m.c.sync_t_b_page_margins ~= sync then
                        m.apply("sync_t_b_page_margins",sync,sync == 1,true)
                    end
                end)
            end
            W.question{title=_("Reset the rest of this book?"),
                consequence=_("Use the values for new books for these settings")..": "..table.concat(labels,", ")
                    ..". ".._("Your font, size, place, highlights, notes and bookmarks stay."),
                primary=W.primary(_("Reset the rest"),reset,current)}
        end }
end

local function ownItem(m,e)
    local key = e.key
    if key == "font" then
        return group(names.font,"type",function()
            local rows={}
            for _i,f in ipairs(m.ui.font.face_table) do
                if f.radio and f.menu_item_id then
                    rows[#rows+1]={text=f.menu_item_id,radio=true,font_func=f.font_func,
                        checked_func=function() return m.current("font")==f.menu_item_id end,
                        callback=function() if m.live() then f.callback() end end}
                end
            end
            return rows
        end)
    end
    if key=="vertical" or key=="h_page_margins" then return marginRow(m,key=="vertical") end
    if key=="font_size" or (key=="line_spacing" and not m.pdf) then return numberRow(m,key) end
    if key=="zoom_mode_type" then return zoomChoices(m) end
    if key=="writing_direction" then return namedChoices(m,key,{0,1,2}) end
    if key=="rotation_mode" then return namedChoices(m,key,{0,3,1,2}) end
    if key=="css" then return m.ctx.native("set_render_style",title(m,key)) end
    if key=="text_lang" then
        return group(title(m,key),"language",function() return m.ui.typography.language_submenu or {} end)
    end
    local x=e.extra
    if x and x.page=="family" then
        return group(x.name,"type",function()
            for _i,row in ipairs(m.ui.font:getFontFamiliesTable()) do
                if row.menu_item_id==x.id then
                    return row.sub_item_table_func and row.sub_item_table_func() or row.sub_item_table or {}
                end
            end
            return {}
        end)
    end
    if isHyphenationMode(key) then
        for _, action in ipairs(language(m, true)) do
            if action.text == x.name and action.radio and type(action.callback) == "function" then
                return {text=x.name,checked_func=x.get,callback=function()
                    if m.live() then action.callback() end
                end}
            end
        end
        return
    end
    if x then
        return {text=x.name,checked_func=x.get,callback=function()
            if not m.live() then return end
            if x.id then m.ui.styletweak:onToggleStyleTweak(x.id,nil,true)
            else x.apply(not x.get()) end
        end}
    end
    return m.ctx.native(key,title(m,key))
end

local function own(m)
    local rows, rest = {}, {}
    for _i,e in ipairs(changes(m)) do
        local row=ownItem(m,e)
        if row then
            if not row.kobo_stepper and not row.checked_func then
                row=setmetatable({mandatory_func=function() return display(m,e.key,m.current(e.key)) end},{__index=row})
            end
            rows[#rows+1]=row
            if e.key ~= "font" and e.key ~= "font_size" then rest[#rest+1]=e end
        end
    end
    if #rest > 0 then rows[#rows+1] = resetRow(m,rest) end
    if #rows == 0 then rows[1] = {text=_("This book has no settings of its own."),enabled=false} end
    return rows
end

local function counted(m,item,keys,area)
    local build=item.sub_item_table_func
    local mask={}
    for _i,key in ipairs(keys) do mask[key]=true end
    local function belongs(e)
        return not area and not next(mask) or mask[e.key] or e.extra and e.extra.page==area
    end
    item.sub_item_table_func=function()
        local list=build()
        list.refresh_func=item.sub_item_table_func
        list.text_scope=copy(mask)
        list.text_scope.area=area
        return list
    end
    item.mandatory_func=function()
        local total=0
        for _i,e in ipairs(changes(m)) do if belongs(e) then total=total+1 end end
        return total>0 and countText(total) or ""
    end
    return item
end

-- The host builds these groups with its own native item factory. Nothing
-- here copies or removes a plugin registration in the main menu.
function Text.rows(ctx)
    local m = model(ctx)
    if not m then return end
    local function make(name,glyph,ids,area)
        local item=group(name,glyph,function()
            local rows={}
            for _i,key in ipairs(ids) do
                local row
                if key=="vertical" then
                    if m.opts.t_page_margin and m.opts.b_page_margin then row=marginRow(m,true) end
                elseif key=="writing_direction" then
                    if m.enabled(key) then row=namedChoices(m,key,{0,1,2}) end
                elseif key=="rotation_mode" then row=namedChoices(m,key,{0,3,1,2})
                elseif not m.opts[key] or m.enabled(key) then row=m.ctx.native(key,names[key]) end
                if row then rows[#rows+1]=row end
            end
            return rows
        end)
        return counted(m,item,ids,area)
    end
    local book = counted(m,group(_("This book’s settings"),"book",function() return own(m) end),{})
    if m.pdf then
        local rows = {
            make(_("Moving through pages"),"pages",{"page_scroll","page_gap_height","page_overlap","panel_zoom_options"}),
            make(_("Image quality"),"contrast",{"saturation","white_threshold","page_opt","background_cleanup",
                "hw_dithering","sw_dithering","quality","nightmode_document","djvu_render_mode"}),
            make(_("Text & language"),"language",{"justification","word_spacing","writing_direction","doc_language",
                "forced_ocr","defect_size","detect_indent"}),
        }
        rows[#rows+1] = ctx.native("doc_setting_tweak")
        rows[#rows+1] = book
        return rows
    end
    return {
        make(_("Letters & words"),"spacing",{"word_spacing","word_expansion","cjk_width_scaling","font_gamma",
            "font_base_weight","font_hinting","font_kerning"}),
        make(_("Page"),"pages",{"vertical","sync_t_b_page_margins","rotation_mode","view_mode","visible_pages","page_overlap","status_line"}),
        make(_("Book style"),"brush",{"set_render_style","style_tweaks","embedded_css","embedded_fonts",
            "block_rendering_mode","doc_setting_tweak","typesetfootnotes"},"style"),
        make(_("Images"),"layers",{"render_dpi","smooth_scaling","nightmode_images"}),
        counted(m,group(_("Language & hyphenation"),"language",function() return language(m) end),{},"language"), book,
    }
end

local function moreRow(ctx, m)
    return group(m.pdf and _("More page options") or _("More text options"),"ellipsis",
        function() return Text.rows(ctx) end)
end
local function fontRow(m)
    local row = group(_("Font settings"),"type",function() return fontSettings(m) end)
    row.fern_font_settings = true
    return row
end

-- What Menu search lists for this page: the settings drawn on it, which
-- open there, and the pages behind them.
function Text.list(ctx)
    local m = model(ctx)
    if not m then return end
    local flow = m.pdf and m.c.text_wrap == 1
    local keys = not m.pdf and {"font","font_size","line_spacing","h_page_margins"}
        or flow and {"font_size","line_spacing","trim_page","max_columns","rotation_mode","contrast","text_wrap"}
        or {"zoom_mode_type","trim_page","zoom_range_number","rotation_mode","contrast","text_wrap"}
    local icons = {font="type",font_size="type",line_spacing="spacing",h_page_margins="margin",zoom_mode_type="search",
        trim_page="crop",zoom_range_number="columns",max_columns="columns",rotation_mode="refresh",
        contrast="contrast",text_wrap="type"}
    local rows = {}
    for i,key in ipairs(keys) do
        rows[i] = {text=title(m,key),kobo_icon=icons[key],menu_item_id="text:"..key,keep_menu_open=true,
            callback=function(panel) if panel and panel.openTextSetting then panel:openTextSetting(key) end end}
    end
    if not m.pdf then rows[#rows+1] = fontRow(m) end
    rows[#rows+1] = moreRow(ctx,m)
    return rows
end

-- Cover only a line crossing the bottom edge. Query the existing layout,
-- never reflow a book for the panel or run recognition on a scanned page.
function Text.cutLine(ui,edge,width,paint)
    local doc=ui.document
    local bottom=edge
    local function consider(box,x,span)
        if box and box.y<edge and box.y+box.h>edge and box.y+2*box.h<=Screen:getHeight() then
            local finish=math.ceil(box.y+box.h)
            if paint and x then paint(x,span,finish-edge) end
            bottom=max(bottom,finish)
        end
    end
    if doc.getNearestWordAndBoxFromPosition then
        local cols=doc.getVisiblePageCount and doc:getVisiblePageCount() or 1
        for i=1,cols do
            local pos={x=floor(width*(i-0.5)/cols),y=edge}
            local word=doc:getNearestWordAndBoxFromPosition(pos,0)
            local x=floor(width*(i-1)/cols)
            consider(word and word.sbox,x,floor(width*i/cols)-x)
        end
    elseif ui.paging and ui.view and doc.getPageTextBoxes then
        local pos=ui.view:screenToPageTransform({x=floor(width/2),y=edge})
        if pos and pos.page then
            local lines
            if doc.configurable.text_wrap==1 then
                local kopt=doc.koptinterface
                if kopt and kopt.getReflowedTextBoxes then lines=kopt:getReflowedTextBoxes(doc,pos.page) end
            else lines=doc:getPageTextBoxes(pos.page) end
            for _i,line in ipairs(lines or {}) do
                for _j,box in ipairs(line) do
                    if box.y0 and box.y1 and box.y0<pos.y and box.y1>pos.y then
                        consider(ui.view:pageToScreenTransform(pos.page,require("ui/geometry"):new{
                            x=box.x0,y=box.y0,w=box.x1-box.x0,h=box.y1-box.y0}))
                    end
                end
            end
        end
        if paint and bottom>edge then paint(0,width,bottom-edge) end
    end
    return bottom-edge
end

-- Return an embedded widget. The owner mounts it at (0, panel.top) in
-- place of the ordinary panel body, and frees it on navigation.
function Text.open(ctx, onReturn)
    local m = model(ctx)
    if not m then return end
    local widget
    m.push = function(row)
        if row and m.live() and not widget.closed then ctx.push(row) end
    end
    m.group = function(name,glyph,ids) return groupFor(m,name,glyph,ids) end
    m.refresh = function()
        if widget.closed or not m.live() then return end
        local old = widget.dimen.h
        widget:refresh()
        if old > widget.dimen.h then
            local exposed=widget.dimen:copy()
            exposed.h=old
            UI:setDirty("all","ui",exposed)
        end
    end
    local function back()
        if widget.closed then return true end
        if m.fonts then m.fonts,m.page=false,nil; m.refresh()
        else onReturn("back") end
        return true
    end
    local edge, extra
    local function build(win)
        local w = Screen:getWidth()
        local x, width = 50, w-100
        local height = m.fonts and ((w > Screen:getHeight() and 3 or 4)*112+84)
            or m.pdf and (447+(m.c.text_wrap == 1 and m.enabled("font_size") and 112 or 0)) or 326
        win:rect(0,0,w,104+height+122,"paper")
        icon(win,"back",x+12,30,42,"ink")
        win:target("back",x,0,74,101,back)
        label(win,m.fonts and _("Font") or _("Layout"),x+74,0,width-644,102,56,{serif=true})
        local more = m.fonts and _("Font settings") or m.pdf and _("More page options") or _("More text options")
        label(win,more,w-612,0,430,101,32,{align="right"})
        icon(win,"arrow",w-176,35,31)
        win:target("more",w-612,0,472,101,function()
            m.push(m.fonts and fontRow(m) or moreRow(ctx,m))
        end)
        icon(win,"x",w-108,29,44,"ink")
        win:target("close",w-140,0,100,101,function() onReturn("close") end)
        win:rect(x,101,width,3,"line")
        local body = m.fonts and fonts or m.pdf and pdfGrid or grid
        local y = body(win,m,x,104,width)
        local bottom=strip(win,m,0,y,w)
        edge=(ctx.panel and ctx.panel.top or ctx.top or 117)+bottom
        extra=Text.cutLine(m.ui,edge,w,function(left,span,h)
            win:rect(left,bottom,span,h,"white")
        end)
        if ctx.resize then ctx.resize(bottom+extra) end
        return w,bottom+extra
    end
    widget = W._row(build,ctx.owner)
    widget.update = m.refresh
    -- The narration can turn the page under the panel.
    widget.changed = function()
        return m.live() and Text.cutLine(m.ui,edge,Screen:getWidth()) ~= extra
    end
    widget.onBack = back
    local keys = require("device").input.group
    widget.key_events.Back = {{keys.Back}}
    widget.key_events.Next = {{"Tab"},{"Right"},{"Down"}}
    widget.key_events.Previous = {{"Shift","Tab"},{"Left"},{"Up"}}
    widget.key_events.Activate = {{"Enter"},{"Press"}}
    if keys.PgFwd then widget.key_events.PageForward = {{keys.PgFwd}} end
    if keys.PgBack then widget.key_events.PageBack = {{keys.PgBack}} end
    function widget:openSetting(key)
        if self.closed or not m.live() then return end
        if key == "font" then self:activate("font")
        elseif self:control(key..".value") then self:activate(key..".value")
        elseif self:control(key) then self:activate(key) end
    end
    return widget
end

-- Called just after Panel:freeWidgets(). Attach only to the root tab.
-- Other pages still use Panel:onMenuSelect, including its Back stack.
function Text.mount(panel, native, kind)
    if panel.closed or #panel.item_table_stack > 0 or panel.item_table.kobo_key ~= "text" then return end
    local ctx = {ui=panel.ui,panel=panel,owner=panel.show_parent,native=native,kind=kind}
    local old = panel.dimen:copy()
    old.h = old.h+(panel.cut_h or 0)
    ctx.resize = function(height)
        panel.dimen.h = height
        panel.ges_events.Swipe[1].range = panel.dimen
        panel.ges_events.Pan[1].range = panel.dimen
    end
    ctx.push = function(row)
        if panel.closed then return end
        panel.return_to_fonts = panel.parts.text:control("prev") ~= nil
        panel:onMenuSelect(row)
    end
    local page = Text.open(ctx,function(reason)
        if reason == "back" then panel:switchMenuTab(1) else panel:closeMenu() end
    end)
    if not page then return end
    panel.widgets[1] = page
    panel.parts = {text=page,rail={},head={},rows={}}
    panel.page,panel.page_num=1,1
    panel.is_fresh,panel.layout_key,panel.signatures,panel.cut_h=false,nil,nil,0
    page.dimen.y = panel.top
    if panel.return_to_fonts then
        panel.return_to_fonts = nil
        page:openSetting("font")
    end
    UI:setDirty(old.h > panel.dimen.h and "all" or panel.show_parent,"ui",old:combine(panel.dimen))
    return true
end

-- The same scope strip can sit under a panel page. The panel owns its
-- lifetime and dispatches gestures to the returned widget.
function Text.scopeRow(ctx, width)
    local m = model(ctx)
    if not m then return end
    return W._row(function(win) return width,strip(win,m,0,0,width) end,ctx.owner)
end

-- Adapt a live reader dialog for the shared text field. Its input, undo
-- history, unsaved-change handling and callbacks all stay with the reader.
function Text.editor(dialog, userhyph, word)
    if dialog.old_hyph_lowercase and type(dialog.input) == "string" then
        userhyph = userhyph or require("apps/reader/modules/readeruserhyph")
        word = word or dialog.input:gsub("-","")
    end
    local byId, rest = {}, {}
    for _i, line in ipairs(dialog.buttons or {}) do
        for _i, action in ipairs(line) do
            if action.id == "close" or action.id == "css_suggestions_button_id" or action.id == "save" then
                byId[action.id] = action
            elseif action.text == _("Find") then byId.find = action
            elseif userhyph and action.text == _("Remove") then byId.remove = action
            elseif userhyph and action.text == _("Save") then byId.save = action
            else rest[#rest+1] = action end
        end
    end
    if not (byId.close and byId.save) then return end
    local function action(a, text)
        local button = {}
        for key, value in pairs(a) do button[key] = value end
        button.text = text
        return button
    end
    if userhyph and word and userhyph.checkHyphenation and byId.remove and dialog.old_hyph_lowercase then
        local function validate(value)
            local suggestion = value:gsub(" ","-"):gsub("^-",""):gsub("-$","")
            if not userhyph:checkHyphenation(suggestion,word) then return _("Invalid hyphenation!") end
        end
        return { title=_("Hyphenate"), buttons={byId.remove,byId.close,byId.save}, validate=validate }
    end
    if (dialog._fern_style or dialog.title == _("Edit book-specific style tweak")) and byId.css_suggestions_button_id and byId.find then
        return { title=_("Book style tweak"), close=byId.close, more=rest,
            buttons={action(byId.css_suggestions_button_id,_("Suggestions")),byId.find,action(byId.save,byId.save.text or _("Apply"))} }
    end
end

-- Called for the two stock footnote spin widgets only. Changing mode still
-- goes through ReaderLink so that it can build the other mode's value.
function Text.footnote(spin, live, constructor)
    if spin.title_text ~= _("Set footnote popup font size") or not spin.callback or not spin.extra_callback then return end
    local relative = spin.value_min == -10 and spin.value_max == 5
    if not relative and not (spin.value_min == 12 and spin.value_max == 255) then return end
    local original = spin.value
    local value = original
    local absolute = G_reader_settings:readSetting("footnote_popup_absolute_font_size")
    local offset = G_reader_settings:readSetting("footnote_popup_relative_font_size")
    local function valid()
        return live() and spin.value == original
            and G_reader_settings:readSetting("footnote_popup_absolute_font_size") == absolute
            and G_reader_settings:readSetting("footnote_popup_relative_font_size") == offset
    end
    local function body(win,x,y,width)
        local row = N.row{label=relative and _("Relative to the book.") or _("Fixed size"),
            owner=win, width=width, min=spin.value_min, max=spin.value_max, step=1,
            get=function() return value end, set=function(v) value=v; win:refresh() end,
            enabled=function() return not win.closed and valid() end}
        local h = row.dimen.h
        win:place(row,x,y)
        for _i, c in ipairs(row.controls) do
            win:target(c.id,x+c.x,y+c.y,c.w,c.h,function() row:activate(c.id) end,c.enabled,
                function() row:activate(c.id,true) end)
        end
        label(win,spin.extra_text,x,y+h,width,100,34,{align="center"})
        win:target("switch",x,y+h,width,100,function()
            -- ReaderLink closes its own window before switching modes.
            if not constructor then win:close() end
            if valid() then spin.extra_callback() end
        end,valid)
        return h+100
    end
    local window = W.frame{title=_("Footnote size"),buildBody=body,actions={
        {label=_("Cancel"),cancel=true},
        W.primary(_("Set"),function()
            if valid() then spin.value=value; spin.callback(spin) end
        end,function() return valid() and value >= spin.value_min and value <= spin.value_max end),
    }}
    if not constructor then UI:show(window) end
    return window
end

package.loaded.fern_text_page = Text
return Text
