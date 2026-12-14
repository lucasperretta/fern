-- run-host: {patches}
-- Exercise the status bar adapter and the real Wi-Fi popup entry point.
local patches = assert(arg[1])
local home = { file_chooser = {} }
local book = { document = {} }
package.loaded.kobo_reader_chrome = { isHome = function(chooser) return chooser == home.file_chooser end }
local shown, starts, clears, refreshes = 0, 0, 0, 0
local quiet, network = { generation = 0 }, {}
local explicitly_off = false
G_reader_settings = { isTrue = function(_, key) return key == "fern_wifi_user_off" and explicitly_off end }
network.quietWifi = quiet
function network:isWifiOn() return self.powered end
function network:isConnected() return self.connected end
function network:getCurrentNetwork() return self.connected and {} end
function network:setWifiTurnedOffByUser(off)
    assert(off == false)
    explicitly_off = off
    clears = clears + 1
end
function quiet:request(success, opts)
    starts = starts + 1
    assert(clears == starts and not self.connection and not network.pending_connection)
    assert(not opts.silent and not opts.keep_choice and not opts.startup and not opts.wake)
    if self.fault then return false end
    self.connection = { success = success, failure = assert(opts.on_failure) }
    network.pending_connection = true
    return true
end
local function finish(ok)
    local job = assert(quiet.connection)
    quiet.connection = nil
    if not ok then job.failure() end -- before the worker finishes powering off
    network.powered, network.connected, network.pending_connection = ok, ok, false
    if ok then job.success() end
end
package.loaded["ui/network/manager"] = network
package.loaded["ui/uimanager"] = { show = function() shown = shown + 1 end }
package.loaded["ui/event"], package.loaded["ui/widget/infomessage"] = {}, {}
package.loaded.device, package.loaded.util, package.loaded["ffi/util"] = {}, {}, {}
package.loaded.gettext = function(text) return text end
local load = dofile
function dofile(path)
    if path:match("/KoboPopup%.lua$") then
        return { new = function(_, options)
            options.bounds = function() return {} end
            return options
        end }
    end
    return load(path)
end
local adapter = dofile(patches .. "/kobo-status-popups.lua")
dofile = load
local function refresh() refreshes = refreshes + 1 end
local function tap(host, expect_popup)
    local before, requests = shown, starts
    local popup = adapter.open("wifi", host, refresh)
    if expect_popup then
        assert(shown == before + 1 and popup.kind == "wifi" and popup.context.ui == host)
        assert(starts == requests and clears == starts)
        popup.closed()
    else
        assert(not popup and shown == before and starts == requests + 1 and clears == starts)
    end
end

tap(book, true)
tap({ file_chooser = {} }, true)
tap(home, true) -- a temporary loss or sleep is not an explicit Off
explicitly_off = true
tap(home, false)
assert(refreshes == 1)
tap(home, true) -- pending
tap(home, true) -- still pending, no duplicate
finish(false)
assert(refreshes == 2)
tap(home, true) -- a failed On is not an explicit Off
explicitly_off = true
tap(home, false)
finish(false)
tap(book, true) -- the book doesn't consume the next Home tap
tap(home, true)
explicitly_off = true
quiet.fault = true
tap(home, false) -- refused immediately, with the usual radio fault handling
tap(home, true)
quiet.fault = nil
explicitly_off = true
local before = refreshes
tap(home, false)
finish(true)
assert(refreshes == before + 2)
tap(home, true) -- connected
network.connected = false
tap(home, true) -- powered but offline
explicitly_off = true
network.powered = false
network.pending_connection = true
tap(home, true)
network.pending_connection = false
quiet.cleanup = {}
tap(home, true)
quiet.cleanup = nil
tap(home, false)
-- Off from the panel cancels the worker without a completion callback.
explicitly_off = true
quiet.generation = quiet.generation + 1
quiet.connection, network.pending_connection = nil, false
tap(home, false)
finish(false)
tap(home, true)
network.quietWifi = nil
tap(home, true) -- stock fallback
print("OK Home Wi-Fi taps")
