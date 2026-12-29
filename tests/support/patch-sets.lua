-- The one list of Fern's source patches and their order, for build.lua. release/build-release.py has the
-- release's, and tests/support-library.lua compares the two.
--   base()    the folder with the files the patches change
--   source    the source is pinned: its files and their SHA-256, one a line (tests/setup-host.sh reads these lines
--             too). Such a set is always built whole, from exactly these files, whatever a test asks for
--   all       every patch in patches/ whose name starts so belongs to the set: one left out stops a build
--   patches   in order
--   offsets   hunks that fit, in the pinned sources, some lines away from the line they state: how many, for
--             each hunk of a file in order, as many as the patch has. Any other offset stops a build: the source is not the pinned one,
--             or a patch before it changed. A patch made anew against its source needs no entry.
return function(T)
    local open = io.open
    return {
        ["storyteller-sync"] = {
            base = function() -- STORYTELLERSYNC_SRC, else the copy tests/setup-host.sh fetched, as T.stock() finds its tree
                local tree = os.getenv("STORYTELLERSYNC_SRC")
                if not tree or tree == "" then
                    local file = open((os.getenv("FERN_TEST_CACHE") or (os.getenv("HOME") .. "/.cache/fern-test")) .. "/host-env")
                    tree = file and file:read("*a"):match("STORYTELLERSYNC_SRC=([^\n]+)")
                    if file then file:close() end
                end
                return T.absolute(assert(tree, "no pinned Storyteller Sync source: run tests/setup-host.sh once, or set STORYTELLERSYNC_SRC"))
            end,
            source = {
                ["CacheManager.lua"] = "ee64ec25091b47fd1b3016e0aee75ce99ea0407f62b7ff26d9b98e22fb939508",
                ["LocatorHelper.lua"] = "1601215954f9fcf04ce0f0dde579d5d622226669353667ad9e79f83a2fe8ba08",
                ["StorytellerApi.lua"] = "ecf1d13615dd3ecb3d10b1a74a488044e8147116e5b53c247688db2eb7f1f22f",
                ["StorytellerAuth.lua"] = "6795d231bbc43686d9b449ca6ba127001cfaa5cf8f7aa3830778c35c33b54e1e",
                ["StorytellerBookLink.lua"] = "5e7287aac6090798cd03a3ab07271e7142fe57d8a5d81fd8d3be630872930628",
                ["StorytellerQueue.lua"] = "b79649399430bb965f2f6afe3136fc3d95e6dee88743fdd82ca03be9ebb540fc",
                ["StorytellerSyncEngine.lua"] = "537f26a47aac7e8f3f2fa36eb8278c9700a904f7497b63f770adc7d56cc3c367",
                ["_meta.lua"] = "7fc7fb8b8418c60ab7a667815408b5904a7b7e92d67075afd2107ee2b55bdd40",
                ["main.lua"] = "6a6b0bba124605de654e5bdc66675013c80f532a4ce2ba73c3cef3d3a1b70706",
            },
            all = "storyteller-",
            patches = { "storyteller-book-sync", "storyteller-keep-kobo-responsive-v2", "storyteller-suspend-sync",
                "storyteller-session-fixes", "storyteller-auto-sync-default", "storyteller-sign-in-landscape",
                "storyteller-home-sync", "storyteller-continuous-sync" },
            offsets = {
                ["storyteller-suspend-sync"] = { ["StorytellerBookSync.lua"] = { 116 } },
            },
        },
        koreader = {
            base = T.stock,
            patches = { "koreader-v2026.07.1-fern-brand", "koreader-v2026.07.1-monza-entry",
                "koreader-v2026.07.1-monza-exit", "koreader-v2026.07.1-monza-manual-wifi",
                "koreader-v2026.07.1-daytime-narration", "koreader-v2026.07.1-wifi-launch-trace",
                "koreader-v2026.07.1-quiet-wake", "koreader-v2026.07.1-wifi-radio-fault",
                "koreader-v2026.07.1-wifi-auto-restart", "koreader-v2026.07.1-radio-log-autosave",
                "koreader-v2026.07.1-wifi-fixes", "koreader-v2026.07.1-wifi-address-renewal",
                "koreader-v2026.07.1-monza-bt-handoff",
                "koreader-v2026.07.1-reading-timer",
                "koreader-v2026.07.1-home-rotation", "koreader-v2026.07.1-radio-recovery",
                "koreader-v2026.07.1-extend-highlight" },
            offsets = {
                ["koreader-v2026.07.1-quiet-wake"] = {
                    ["frontend/device/kobo/device.lua"] = { 0, 0, 0, 7, 7 },
                    ["frontend/ui/network/manager.lua"] = { 0, 0, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7 },
                },
            },
        },
    }
end
