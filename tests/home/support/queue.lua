-- The world of the download queue tests: Fern, its library of 12 books, the taps, the server and the
-- automatic sleep timer, on top of support/controller.lua (files, workers, events, storage faults).
--   Q.startFern()     Fern starts, as after a restart; Q.openHome()  Home is created: Q.home, Q.view, Q.state
--   Q.freshFern()     an empty Kobo and a fresh Fern: signed in, Wi-Fi connected, a server that answers
--   Q.tap(n), Q.finish(pid), Q.killedByKernel(), Q.wifiConnects(), Q.wifiDrops(), Q.runTicks(), Q.poll()
--                     what the reader, the worker (the last one started, or this one), Wi-Fi and the clock do
--   Q.answers[uuid]   the server's answer to a download: { message, kind }, else an EPUB. With bytes, a body
--                     that broke off after that many: they are added to the partial, under a resume
--                     checkpoint; replace: the server ignored the resume request and sent the start again
--   Q.served          the titles asked for; Q.found  the bytes each request found under a resume checkpoint
--   Q.received        bytes a request reports before it ends; Q.on_data()  runs when its first data has arrived
--   Q.catalog_failure { message, kind } of the catalog request, else the list of books
--   Q.accounts[token] whose sign-in it is; nothing when the server names no account. Q.identity_asked: tokens
--   Q.saved()         the account's saved queue, as book numbers in order
--   Q.useUpTries(n, tried)   book n's download ends, then its three tries do; tried: the first try is already due
--   Q.refusedQueue(account, ...)  these books wait, stopped by a sign-in the server refused; Q.signIn(token)
--   Q.sleepHeld(), Q.tryIn(), Q.tryDue(), Q.most_tries, Q.partial(n), Q.partialFiles(...), Q.score, Q.watched
return function(T)
    local H = T.use("controller")
    local files, sizes, workers = H.files, H.sizes, H.workers
    local MB = 1024 * 1024
    local Q = { MB = MB, served = {}, answers = {}, found = {}, accounts = {}, identity_asked = {}, most_tries = 0, parent_checks = 0,
        LOST = "Couldn’t download the book.", EXPIRED = "Storyteller sign-in expired or this account lacks access." }

    -- The worker's out-of-memory score file, as the kernel would show it.
    local score = { value = "-1000", writable = true, writes = {} }
    Q.score = score
    function H.open(path, mode)
        if path ~= "/proc/self/oom_score_adj" then return end
        if mode ~= "w" then return { read = function() return score.value end, close = function() return true end }, true end
        if not score.writable then return nil, true end
        local text
        return {
            write = function(_, value) text = value; return true end,
            close = function() score.value, score.writes[#score.writes + 1] = text, text; return true end,
        }, true
    end
    function H.prctl() Q.parent_checks = Q.parent_checks + 1; return 0 end
    -- A partial under watch { partial, worker }: live when one of its files was removed while its worker still ran.
    function H.removing(path)
        local watched = Q.watched
        if watched and files[path] and path:sub(1, #watched.partial) == watched.partial and not watched.worker.ended then
            watched.live = true
        end
    end

    -- KOReader's automatic sleep timer: its stock check records whether it found the pause that postpones sleep.
    local PluginShare = T.module("pluginshare", { pause_auto_suspend = false })
    Q.PluginShare, Q.plugins = PluginShare, T.use("registry")
    local timer, stock_checks
    T.module("pluginloader", { getPluginInstance = function(_, name) return name == "autosuspend" and timer or nil end })
    local function newSleepTimer()
        local AutoSuspend = {}
        Q.AutoSuspend, stock_checks = AutoSuspend, {}
        AutoSuspend.__index = AutoSuspend
        function AutoSuspend:_schedule() stock_checks[#stock_checks + 1] = PluginShare.pause_auto_suspend end -- luacheck: ignore
        timer = setmetatable({}, AutoSuspend)
    end
    -- The timer fires: is automatic sleep held off? The flag is back afterwards.
    function Q.sleepHeld()
        local before, count = PluginShare.pause_auto_suspend, #stock_checks
        timer:_schedule()
        T.eq(#stock_checks, count + 1, "the stock sleep check runs exactly once")
        T.eq(PluginShare.pause_auto_suspend, before, "the pause is put back after the check")
        return stock_checks[#stock_checks]
    end

    -- ── The server and its library ──────────────────────────────────────
    -- A request is made when the test lets its worker come to its end (Q.finish).
    local books = {}
    for n = 1, 12 do
        books[n] = { uuid = ("%08x-0000-0000-0000-000000000000"):format(n), title = "Book " .. n,
            file_size = 10 * MB, format = "readaloud" }
    end
    Q.books = books
    H.model.normalize = function(list) return list end -- the books above are as the real model makes them
    local Transport = {
        redact = function(text) return tostring(text) end,
        identity = function(settings)
            Q.identity_asked[#Q.identity_asked + 1] = settings.auth_token
            local account = Q.accounts[settings.auth_token]
            if account then return account end
            return nil, "Storyteller network request failed.", "offline"
        end,
        catalog = function()
            if Q.catalog_failure then return nil, Q.catalog_failure[1], Q.catalog_failure[2] end
            return books
        end,
        download = function(_, book, partial, progress, accepted)
            if Q.received then progress(Q.received, book.file_size) end
            Q.served[#Q.served + 1] = book.title
            Q.found[#Q.found + 1] = files[partial .. ".resume"] and sizes[partial] or 0
            local answer = Q.answers[book.uuid]
            if accepted and (not answer or answer.bytes) then
                accepted()
                if Q.on_data then Q.on_data() end
            end
            if answer then
                if answer.bytes then
                    files[partial], files[partial .. ".resume"] = "part of the book", "checkpoint"
                    sizes[partial] = answer.replace and answer.bytes or (sizes[partial] or 0) + answer.bytes
                end
                return nil, answer[1], answer[2]
            end
            files[partial], sizes[partial] = "EPUB", nil
            return true, "epub"
        end,
    }
    -- The server closes a download after this many bytes, with Wi-Fi connected.
    function Q.cut(bytes) return { Q.LOST, "offline", bytes = bytes } end
    -- The server refuses the sign-in for every book.
    function Q.expire() for _, book in ipairs(books) do Q.answers[book.uuid] = { Q.EXPIRED, "login" } end end

    -- ── Fern, its library and the taps ──────────────────────────────────
    local chooser = { path = "/Books", ui = {}, path_items = {}, refreshPath = function() end }
    Q.chooser = chooser
    -- A fresh copy of Home, as after a restart. Earlier workers are gone.
    function Q.startFern()
        newSleepTimer()
        Q.home = H.start(Transport)
        Q.view, Q.state = nil, nil
    end
    function Q.openHome()
        local view = Q.home.new(chooser, function() return true end, function() end)
        -- The catalog refresh on a connection event has its own test; no worker for it here.
        view.refresh = function() end
        Q.view, Q.state, Q.boxes, Q.sheet_updates = view, view.state, {}, {}
        if not Q.state then return end
        Q.state.books = books
        for n, entry in ipairs(books) do
            Q.boxes[n] = { name = "badge " .. n }
            view:recordBadge(entry.uuid, Q.boxes[n])
        end
        view.book_changed = function(uuid) Q.sheet_updates[uuid] = (Q.sheet_updates[uuid] or 0) + 1 end
    end
    function Q.runTicks() H.run(0) end
    function Q.poll() H.run(1) end
    function Q.freshFern()
        for path in pairs(files) do files[path], sizes[path] = nil, nil end
        H.settings.storyteller_verified_accounts = nil -- only a fresh reader forgets verified sign-ins
        H.settings.storyteller_sync, H.connected = H.sign_in, true
        Q.answers, Q.served, Q.found = {}, {}, {}
        Q.startFern()
        Q.openHome()
        Q.runTicks()
    end
    function Q.finish(pid)
        local worker = workers[pid or #workers]
        assert(not worker.ended, "a worker is running")
        worker.task()
        worker.ended = true
        Q.poll()
    end
    Q.killedByKernel = H.killedByKernel
    function Q.clearNotices() for i = #H.notices, 1, -1 do H.notices[i] = nil end end

    -- The try that is pending: a task with a longer pause than a worker's poll.
    local scheduleIn = H.manager.scheduleIn
    local function tries()
        local found, count = nil, 0
        for _, task in ipairs(H.tasks) do if task.delay > 1 then found, count = task, count + 1 end end
        return found, count
    end
    function H.manager.scheduleIn(...)
        scheduleIn(...)
        Q.most_tries = math.max(Q.most_tries, (select(2, tries())))
    end
    function Q.pendingTry()
        local task, count = tries()
        T.check(count <= 1, "one try is pending at most (" .. count .. ")")
        return task
    end
    -- The pause before the pending try, in seconds; nothing when no try is pending.
    function Q.tryIn() local task = Q.pendingTry(); return task and task.delay end
    -- The pause is over: the pending try is due.
    function Q.tryDue() H.run(assert(Q.tryIn(), "a try is pending")) end

    -- Wi-Fi connects, as KOReader reports it.
    function Q.wifiConnects()
        H.connected = true
        H.listener.onNetworkConnecting({})
        H.listener.onNetworkConnected({})
        Q.runTicks()
    end
    function Q.wifiDrops()
        H.connected = false
        H.listener.onNetworkDisconnected({})
        Q.runTicks()
    end
    function Q.wake()
        H.listener.onResume({})
        Q.runTicks()
    end
    function Q.tap(n) return Q.view:startDownload(books[n].uuid, Q.state) end
    function Q.badge(n) return Q.view:downloadBadge(books[n].uuid) end
    function Q.handle(n) return Q.state and (select(3, Q.view:resolveBook(books[n].uuid, Q.state))) end
    function Q.failure(n) return (select(4, Q.view:resolveBook(books[n].uuid, Q.state))) end
    function Q.localPath(n) return (select(2, Q.view:resolveBook(books[n].uuid, Q.state))) end
    function Q.running(n) local job = Q.handle(n); return job ~= nil and not job.waiting end
    function Q.waiting(n) local job = Q.handle(n); return job ~= nil and job.waiting == true end
    function Q.partial(n) return "/Books/.storyteller-" .. books[n].uuid .. "-5ec2e7000000.part" end
    -- How many partial and resume checkpoint files these books have in Home.
    function Q.partialFiles(...)
        local count = 0
        for _, n in ipairs({ ... }) do
            for path in pairs(files) do
                if path:sub(1, #Q.partial(n)) == Q.partial(n) then count = count + 1 end
            end
        end
        return count
    end
    function Q.saved()
        local content = H.value(H.dir .. "queue.json")
        local numbers = {}
        for _, item in ipairs(content and content.books or {}) do
            numbers[#numbers + 1] = tostring(tonumber(item.uuid:sub(1, 8), 16))
        end
        return table.concat(numbers, ",")
    end
    function Q.useUpTries(n, tried)
        if not tried then Q.finish() end
        for number, pause in ipairs({ 5, 20, 60 }) do
            T.eq(Q.tryIn(), pause, "book " .. n .. ", try " .. number .. " comes after " .. pause .. " s")
            T.check(Q.waiting(n), "book " .. n .. " waits first for it")
            T.check(not Q.sleepHeld(), "with automatic sleep as stock")
            Q.tryDue()
            T.check(Q.running(n), "try " .. number .. " of book " .. n .. " runs")
            Q.finish()
        end
    end
    function Q.signIn(token)
        H.settings.storyteller_sync = token and { server_url = H.sign_in.server_url, auth_token = token } or nil
    end
    -- Home on screen: the reader comes back from a book, or Fern shows Home.
    function Q.showHome()
        Q.openHome()
        Q.view.refresh = nil
        Q.view:refresh(false)
    end
    -- Fern with these books in the queue and this account, then the server refuses the sign-in: the first
    -- book has a checkpoint of 1 MB.
    function Q.refusedQueue(account, ...)
        Q.freshFern()
        Q.accounts, Q.identity_asked = { [H.sign_in.auth_token] = account }, {}
        Q.clearNotices()
        for _, n in ipairs({ ... }) do Q.tap(n) end
        Q.answers[books[(...)].uuid] = Q.cut(MB)
        Q.finish()
        Q.expire()
        Q.tryDue()
        Q.finish()
    end
    return Q
end
