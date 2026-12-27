-- run-host:
-- covers: tests/support/stock-plugin.lua
-- covers: patches/2-fern-cloud.lua patches/FernCloudTransfer.lua
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local k = T.koreader{ ui = "stock", width = 1264, height = 1680, color = true }
local widgets = T.use("widgets")
T.patch("KoboTheme").tintedIcon = function(file, size)
    return widgets.IconWidget:new{ file = file, width = size, height = size }
end
T.patch("FernWindow")
local C = T.patch("FernCloudTransfer")
local eq = T.eq
local sent, killed, events, workers = {}, {}, {}, {}
local ops = {
    schedule = function(fn) events[#events+1] = fn end,
    fork = function(fn)
        workers[#workers+1] = { run = fn }
        return #workers, #workers
    end,
    kill = function(pid) killed[pid] = true end,
    done = function(pid) return workers[pid].done end,
    send = function(fd, status) sent[fd] = status or "ok" end,
    read = function(fd) return sent[fd] end,
}
local function step() table.remove(events, 1)() end
local function write(path, data)
    local f = assert(io.open(path, "wb"))
    assert(f:write(data))
    assert(f:close())
end
local function read(path)
    local f = io.open(path, "rb")
    if not f then return end
    local s = f:read("*a")
    f:close()
    return s
end
local lfs = require("libs/libkoreader-lfs")
local ffi = require("ffi")
ffi.cdef[[int mkdir(const char *, unsigned short); int rmdir(const char *);]]
lfs.mkdir = function(path) return ffi.C.mkdir(path, 448) == 0 end
lfs.rmdir = function(path) return ffi.C.rmdir(path) == 0 end
lfs.attributes = function(path, key)
    local s = read(path)
    return s and (key == "size" and #s or { size = #s, mode = "file" })
end
local folder = T.folder()
local a, b = folder .. "/first", folder .. "/second"
write(a, "old")
os.remove(b)
local function job(path, size)
    local result = {}
    local j = C.start({ path = path, size = size, download = function(temp)
        write(temp, "test")
        return 200
    end, finish = function(state) result[#result+1] = state end }, ops)
    return j, result
end
local first, x = job(a, 4)
local second, y = job(b)
write(first.temp, "te")
step()
eq(first.bytes, 2)
first:cancel()
eq(killed[1], true)
eq(killed[2], nil)
eq(#x, 0)
workers[1].run(1,1)
workers[2].run(2,2)
workers[1].done, workers[2].done = true, true
step()
step()
eq(x[1], "canceled")
eq(y[1], "complete")
eq(read(a), "old")
eq(read(b), "test")
eq(read(first.temp), nil)
first:cancel()
eq(#x, 1)
local short, z = job(a, 5)
local late = events[1]
workers[3].run(3,3)
workers[3].done = true
step()
eq(z[1], "failed")
eq(read(a), "old")
local retry, r = job(a, 4)
late()
eq(#z, 1)
workers[4].run(4,4)
workers[4].done = true
step()
eq(r[1], "complete")
eq(read(a), "test")
os.remove(a)
os.remove(b)
-- A server may advertise a size only on the GET, or return an empty success.
local http = T.module("socket.http", {})
local function answer(data, code, headers, options)
    options = options or {}
    write(b, "saved")
    http.request = function() return 1, code, headers end
    local outcome, reason
    C.start({path = b, size = options.listed, allowEmpty = options.plus, download = function(path)
        write(path, data)
        local _, status = http.request{url="https://example.invalid"}
        return status
    end, finish = function(state, why) outcome, reason = state, why end}, ops)
    local id = #workers
    workers[id].run(id,id)
    workers[id].done = true
    step()
    eq(outcome, options.accept and "complete" or "failed")
    eq(read(b), options.accept and data or "saved")
    return reason
end
answer("", 200, {}, {plus=true})
answer("", 200, {}, {plus=true, listed=0, accept=true})
answer("", 200, {["Content-Length"]="0"}, {plus=true, accept=true})
answer("", 200, {["content-length"]="0"}, {plus=true, listed=4})
answer("", 200, {["content-length"]="4"}, {plus=true, listed=0})
answer("", 200, {["content-length"]="0.0"}, {plus=true})
answer("", 200, {["content-length"]="0"}) -- OPDS still requires a nonempty book.
answer("cut", 200, {["content-length"]="0"}, {plus=true, listed=0})
answer("cut", 200, {["content-length"]="9"}, {plus=true})
answer("cut", 200, {["content-length"]="9"})
eq(answer("redirect", 302, {location="http://user:password@example.invalid"}), "redirect")
eq(C.amount and C.amount(50000,114000), "50.0 / 114.0 kB")
eq(C.amount and C.amount(500000,2000000), "0.5 / 2.0 MB")
eq(C.amount and C.amount(500,900), "500 / 900 B")
-- An unknown-length response may end with buffered data still unwritten.
-- Exercise the shipped sink even when the provider ignores its return value.
do
    local sink = dofile(T.stock() .. "/common/ltn12.lua").sink.file
    local open = io.open
    for _, fault in ipairs{"write", "flush", "close", "none"} do
        write(b, "saved")
        local outcome
        C.start({path=b, download=function(path)
            local receive = sink(io.open(path, "w"))
            receive("first")
            receive("last")
            receive(nil)
            return 200
        end, finish=function(state) outcome=state end}, ops)
        io.open = function(path, mode)
            local f = open(path, mode)
            if not path:match("/partial$") or mode ~= "w" then return f end
            return {
                write = function(_, data)
                    if fault == "write" and data == "last" then return nil, "full" end
                    return f:write(data)
                end,
                flush = function()
                    if fault == "flush" then return nil, "full" end
                    return f:flush()
                end,
                close = function()
                    f:close()
                    if fault == "close" then return nil, "full" end
                    return true
                end,
            }
        end
        local id = #workers
        workers[id].run(id,id)
        workers[id].done = true
        io.open = open
        step()
        eq(outcome, fault == "none" and "complete" or "failed", fault)
        eq(read(b), fault == "none" and "firstlast" or "saved", fault)
    end
end
do
    local result, reason
    C.start({path=b, canSave=C.unchanged(b), download=function(path)
        write(path,"book")
        return 200
    end, finish=function(state, why) result, reason=state, why end}, ops)
    local id = #workers
    workers[id].run(id,id)
    workers[id].done = true
    write(b,"newer copy")
    step()
    eq(result,"failed")
    eq(reason,"changed")
    eq(read(b),"newer copy")
end
-- A second transfer in the same folder must skip an active one, lookalikes,
-- links and unrelated files. The directory listings and modes are synthetic.
do
    local running = job(a)
    write(running.temp, "busy")
    local active = running.temp:match("([^/]+)/partial$")
    local stale, extra, other, link = ".fern-1700000000-1", ".fern-1700000000-2", ".fern-1700000000-3.old", ".fern-1700000000-4"
    local function path(name) return folder .. "/" .. name end
    for _, name in ipairs{stale, extra, other, link} do
        assert(lfs.mkdir(path(name)))
        write(path(name).."/partial","keep")
    end
    write(path(extra).."/mine", "mine")
    local dir, attrs = lfs.dir, lfs.symlinkattributes
    lfs.dir = function(root)
        local names = root == folder.."/" and {active,stale,extra,other,link}
            or root == path(extra) and {"partial","mine"} or {"partial"}
        local i = 0
        return function() i=i+1; return names[i] end
    end
    lfs.symlinkattributes = function(file)
        if file == path(link) then return "link" end
        return file:match("/partial$") and "file" or "directory"
    end
    local otherJob = job(b)
    lfs.dir, lfs.symlinkattributes = dir, attrs
    eq(ffi.C.access(path(stale),0), -1)
    eq(read(running.temp),"busy")
    for _, name in ipairs{extra, other, link} do eq(read(path(name).."/partial"),"keep") end
    eq(read(path(extra).."/mine"), "mine")
    os.remove(path(extra).."/mine")
    for _, name in ipairs{stale, extra, other, link} do
        os.remove(path(name).."/partial")
        lfs.rmdir(path(name))
    end
    running:cancel()
    otherJob:cancel()
    workers[#workers-1].done, workers[#workers].done = true,true
    step()
    step()
end
local n = 0
local ui = k.ui.manager
local w = C.progress({name = "File.pdf", bytes = 777}, function() n = n + 1 end)
ui:show(w)
w:onBack()
w:activate("cancel")
eq(n, 1)
w = C.result("File.pdf", "failed", function() n = n+1 end)
ui:show(w)
w:activate("primary")
eq(n, 2)
local remote = { url = "/sample" }
local plus = { provider = { downloadFile = function(url, path)
    eq(url, "/sample")
    eq(path, "stage")
    return 200
end } }
eq(C.provider(plus, remote, true), nil)
plus.provider.base = plus
eq(C.provider(plus, remote, true)("stage"), 200)
local old = { type = "webdav", address = "origin", username = "name", password = "key" }
T.module("apps/cloudstorage/webdavapi", {
    getJoinedPath = function(_, prefix, path) return prefix .. path end,
    downloadFile = function(_, url, user, secret, path)
        eq(url, "origin/sample")
        eq(user, "name")
        eq(secret, "key")
        eq(path, "stage")
        return 200
    end,
})
eq(C.provider(old, remote, false)("stage"), 200)
old.type = "dropbox"
T.module("apps/cloudstorage/dropboxapi", {downloadFile = function(_, url, token, path)
    eq(url, "/sample")
    eq(token, "key")
    eq(path, "stage")
    return 401
end})
eq(C.provider(old, remote, false)("stage"), 401)
old.type = "ftp"
T.module("ltn12", {sink = {file = function(f) f:close(); return "sink" end}})
T.module("apps/cloudstorage/ftpapi", {
    generateUrl = function() return "prefix" end,
    ftpGet = function(_, url, command, sink)
        eq(url, "prefix/sample")
        eq(command, "retr")
        eq(sink, "sink")
        return true
    end,
})
eq(C.provider(old, remote, false)(a), 200)
-- The original browser still owns its servers and editor callbacks.
local function noop() end
local W = package.loaded.fern_window
local opened = {}
local plugins = T.use("stock-plugin")
T.module("fern_file_actions", { rule = noop, installRules = noop, page = noop,
    opening = function(class, name, fn) opened[name] = fn end,
    cancelAction = function() return {label = "Cancel", cancel = true} end,
    window = function(spec)
        local win = W.frame{title = spec.title, actions = spec.actions}
        win.rows = spec.blocks()
        return win
    end,
})
for _, name in ipairs{ "ui/widget/checkbutton", "ui/widget/confirmbox", "apps/cloudstorage/dropbox",
        "apps/cloudstorage/webdav", "apps/cloudstorage/ftp", "ui/widget/infomessage", "ui/widget/inputdialog",
        "ui/network/manager", "ui/widget/pathchooser", "ui/widget/progressbardialog", "ui/trapper" } do
    T.module(name, {})
end
T.module("ui/widget/menu", { extend = function(self, spec) return spec end })
local Multi = T.module("ui/widget/multiinputdialog", { init = noop })
local buttons = T.module("ui/widget/buttondialog", {})
local legacy = require("apps/cloudstorage/cloudstorage")
local saved = require("luasettings"):wrap{download_dir = folder, cs_servers = {
    {name = "Test", type = "ftp", password = "fixture", url = "/"}}}
legacy.cs_settings, legacy.type = saved, "ftp"
legacy.readSettings = function() return saved end
local item = { text = "Maps.epub", url = "/Maps.epub", filesize = 42 }
function buttons:new(spec) return opened.downloadFile(spec, legacy, item) end
local cloud = T.patch("2-fern-cloud")
local server = legacy:genItemTableFromRoot()[1]
local row = cloud.view.row(server, legacy)
eq(row.label, "Test")
eq(row.sub, "FTP")
eq(row.value, nil)
legacy:downloadFile(item)
eq(legacy.download_dialog.rows[2].row.value, "Maps.epub")
legacy.download_dialog:onBack()
eq(legacy:genItemTableFromRoot()[1].password, "fixture")
local form = {title="Dropbox server settings", fields={{},{text="example"},{text="example"}}}
Multi.init(form)
eq(form.fields[2].text_type, "password")
eq(form.fields[3].text_type, "password")
local pause = cloud.paused(function() n=n+1 end, function() n=n+2 end)
ui:show(pause)
pause:onBack()
eq(n, 4)
T.module("cloudstorage", true)
eq(pcall(plugins.changed, "cloudstorage"), true)
local partial = {showFileDownloadDialog = legacy.downloadFile}
T.module("cloudstorage", partial)
plugins.changed("cloudstorage")
eq(partial.init, nil)
-- Exercise the selected files and both folder-sync paths with a provider
-- that writes an error page before returning a failure.
for _, module in ipairs{"ui/widget/booklist","ui/widget/buttonselector","ui/widget/multiconfirmbox",
        "ui/widget/sortwidget","apps/filemanager/filemanagerutil","document/documentregistry"} do
    T.module(module, { extend=function(self, value) return value end })
end
local base = dofile(T.stock().."/plugins/cloudstorage.koplugin/cloudstorage.lua")
T.module("cloudstorage", base)
T.module("dispatcher", { registerAction = noop })
T.module("ui/widget/notification", {})
local Cloud = plugins.load("cloudstorage")
Cloud.providers, Cloud.settings = {}, saved
plugins.new(Cloud, { menu = { registerToMainMenu = noop }, folder_shortcuts = { registerShortcut = noop } })
local dest = folder .. "/Maps.epub"
local function failed(url, path)
    write(path, "error")
    return 503
end
local provider = {base=base, run=function(fn) fn() end, downloadFile=failed, listFolder=function() return {item} end}
base.paths, base.provider = {{url="/"}}, provider
base.providers = { webdav = provider }
base.servers = { {type="webdav",sync_source_folder="/",sync_dest_folder=folder} }
base.settings, base.remote_selected_files = saved, {[item.url]=true}
local visible = ui.isWidgetShown
ui.isWidgetShown = function(self, w) return w==base or w==legacy or visible(self,w) end
ui.forceRePaint = noop
local holds = 0
ui.preventStandby = function() holds = holds + 1 end
ui.allowStandby = function() holds = holds - 1 end
local function complete()
    local id = #workers
    workers[id].run(id,id)
    workers[id].done = true
    step()
end
T.upvalue(cloud.start, "ops", ops)
local function selected()
    local spec = { choice2_text="Download", choice2_callback=function() failed(item.url,dest) end }
    if opened.showSelectedFilesDownloadDialog then opened.showSelectedFilesDownloadDialog(spec, base) end
    spec.choice2_callback()
end
write(dest, "good")
local before = #workers
selected()
eq(#workers, before+1)
complete()
eq(read(dest), "good")
do
    base:syncCloud({server_idx=1})
    complete()
    eq(read(dest), "good")
    local drop = package.loaded["apps/cloudstorage/dropbox"]
    drop.showFiles = function() return {item} end
    package.loaded["apps/cloudstorage/dropboxapi"].downloadFile = function(_, url, key, path) return failed(url, path) end
    package.loaded["ui/network/manager"].willRerunWhenOnline = function() return false end
    legacy.generateDropBoxAccessToken = function() return true end
    legacy.paths = {}
    legacy:synchronizeCloud(base.servers[1])
    complete()
    eq(read(dest), "good")
    local count = #ui._window_stack
    selected()
    local window = ui._window_stack[#ui._window_stack].widget
    window:onSuspend()
    eq(killed[#workers], true)
    complete()
    eq(#ui._window_stack,count)
    eq(base.remote_selected_files[item.url],true)
    eq(read(dest),"good")
    eq(holds,0)
    provider.downloadFile = function(_,path) write(path,"new"); return 200 end
    base.openCloudServer, base.toggleSelectMode = noop, noop
    selected()
    ui:close(ui._window_stack[#ui._window_stack].widget)
    eq(killed[#workers],true,"closed progress window")
    complete()
    eq(read(dest),"good")
    eq(base.remote_selected_files[item.url],true)
    eq(#ui._window_stack,count)
    legacy.type = "dropbox"
    legacy:downloadFile(item)
    legacy.download_dialog:activate("primary")
    ui._window_stack[#ui._window_stack].widget:activate("primary")
    eq(holds,0)
    ui._window_stack[#ui._window_stack].widget:onSuspend()
    eq(killed[#workers],true)
    complete()
    eq(read(dest),"good")
    eq(#ui._window_stack,count)
end
-- The size on a selected Cloud storage+ file reaches the worker even without HTTP.
item.is_file, item.filesize, base.item_table = true, 0, {item}
provider.downloadFile = function(_, path) write(path, ""); return 200 end
selected()
complete()
eq(read(dest), "")
eq(base.remote_selected_files[item.url], nil)
T.finish()
