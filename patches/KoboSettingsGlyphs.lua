-- Leading icons are scoped to the Settings destination and its owning rows.
-- @ identifies registered native items. # identifies Fern destinations.
-- Some native lists supply anonymous children. Use their exact gettext
-- messages or format strings within that provider's page.
local _ = require("gettext")

local pages = {
    common = {
        ["#Settings › Screen"] = {
            ["@night_mode"] = "moon",
            ["@screen_rotation"] = {
                ["Keep current rotation across views"] = "sync",
                ["Image viewer rotation"] = {
                    ["Invert default rotation in portrait mode"] = "phone",
                    ["Auto-rotate for best fit"] = "refresh",
                },
            },
            ["#Settings › Screen › Automatic lighting"] = {
                ["@autowarmth"] = {
                    ["Activate"] = "power",
                    ["Expert mode"] = "tools",
                    ["Location settings"] = "info",
                    ["Fixed schedule settings"] = "clock",
                    ["Warmth and night mode settings"] = "moon",
                    ["Enable night mode warning"] = "info",
                },
            },
            ["#Settings › Screen › Fine display settings"] = {
                ["@screen_eink_opt"] = {
                    ["Avoid mandatory black flashes in UI"] = "contrast",
                    ["Full refresh rate"] = {
                        ["Always flash on chapter boundaries"] = "refresh",
                        ["except on the second page of a new chapter"] = "skip",
                        ["Always flash on pages with images"] = "grid",
                    },
                },
                ["@screen_notification"] = {
                    ["From bottom menu icons"] = "grid",
                    ["From bottom menu toggles"] = "list-checks",
                    ["From bottom menu ± buttons"] = "plus",
                    ["From bottom menu ⋮ buttons"] = "ellipsis",
                    ["From bottom menu progress bars"] = "stats",
                    ["From all other sources"] = "info",
                    ["Show past notifications"] = "clock",
                },
            },
        },
        ["#Settings › Connections"] = {
            ["@kobo_native:choose_network"] = "search",
            ["@network_restore"] = "refresh",
            ["#Settings › Connections › Wi-Fi behavior"] = {
                glyph = "setting",
                ["@network_before_wifi_action"] = "play",
                ["@network_after_wifi_action"] = "exit",
                ["@network_powersave"] = "timer",
                ["@network_dismiss_scan"] = "x",
                ["@network_info"] = "info",
            },
        },
        ["Theme & colors"] = {
            ["Where colors apply"] = {
                ["Row and rail icons"] = "grid",
                ["Selected tab mark"] = "mark",
                ["Check marks and radios"] = "list-checks",
                ["Card labels"] = "type",
                ["Tint the selected tab and cards"] = "palette",
            },
        },
        ["#Settings › Controls"] = {
            ["@physical_buttons_setup"] = "page-button",
            ["#Settings › Controls › Gestures"] = {
                glyph = "tap",
                ["@ignore_hold_corners"] = "columns",
                ["@screen_disable_double_tap"] = "tap",
                ["@menu_activate"] = {
                    glyph = "grid",
                    ["With a swipe"] = "spacing",
                    ["Auto-show bottom menu"] = "pages",
                },
            },
            ["#Settings › Controls › Navigation"] = {
                glyph = "pages",
                ["@back_in_reader"] = "book",
            },
        },
        ["#Settings › Sleep & power"] = {
            ["@screensaver"] = {
                ["Sleep screen message"] = {
                    glyph = "note",
                    ["Add custom message to sleep screen"] = "note",
                    ["Edit sleep screen message"] = "pen",
                },
                ["Wallpaper"] = {
                    ["Ignore book cover"] = {
                        ["For books on hold"] = "pause",
                        ["For finished books"] = "book-check",
                    },
                    ["Postpone screen update after wake-up"] = {
                        ["Show 'Exit sleep screen' message"] = "note",
                        ["Edit 'Exit sleep screen' message"] = "pen",
                    },
                },
            },
            ["#Settings › Sleep & power › Sleep cover & wake"] = {
                ["@ignore_sleepcover"] = "sleep",
                ["@ignore_open_sleepcover"] = "power",
            },
        },
        ["#Settings › Language, time & units"] = {
            ["@units"] = {
                ["Also show values in pixels"] = "grid",
            },
        },
        ["#Settings › Advanced"] = {
            ["#Settings › Advanced › Optional features"] = {
                glyph = "layers",
                ["@keyboard_layout"] = {
                    ["Layout-specific keyboard settings"] = "type",
                    ["Remember last layout"] = "clock",
                    ["Swipe to input additional characters"] = "tap",
                    ["Keyboard appearance settings"] = "palette",
                },
            },
            ["#Settings › Advanced › Documents"] = {
                ["@document_auto_save"] = "clock",
                ["@document_end_action"] = {
                    ["Always mark as finished"] = "book-check",
                },
                ["@document_metadata_arc"] = {
                    ["Archive location: %1"] = "folder",
                    ["Save metadata to archive on book closing"] = "download",
                    ["Archived book list"] = "list",
                },
            },
            ["#Settings › Advanced › Device & USB"] = {
                ["@mass_storage_actions"] = "download",
            },
        },
    },
    home = {
        ["#Settings › Library"] = {
            ["@library_home_background"] = {
                glyph = "palette",
                ["Off"] = "minus",
                ["Monochrome"] = {
                    glyph = "contrast",
                    ["Paper fibers"] = "pages",
                    ["Dot matrix"] = "grid",
                    ["Contour map"] = "layers",
                    ["Woven linen"] = "spacing",
                    ["Scallop print"] = "brush",
                    ["Silver wash"] = "contrast",
                    ["Ink shoreline"] = "droplet",
                },
                ["Multicolor"] = {
                    glyph = "palette",
                    ["Sea glass"] = "droplet",
                    ["Desert dusk"] = "sun",
                    ["Terrazzo"] = "grid",
                    ["Lilac gingham"] = "spacing",
                    ["Morning haze"] = "sun",
                    ["Herbarium"] = "fern",
                    ["Orbital atlas"] = "layers",
                    ["Paper quilt"] = "grid",
                    ["Print confetti"] = "brush",
                },
                ["Solid colors & grain"] = "layers",
            },
            ["@library_show_shelves"] = "layers",
            ["@library_shelf_style"] = "brush",
            ["@library_reading_progress"] = "book-check",
            ["@library_grid_layout"] = {
                ["Crop tolerance"] = "crop",
                ["Hardcover"] = "layers",
            },
            ["#Settings › Library › File browser settings"] = {
                ["@reverse_sorting"] = "refresh",
                ["@sort_mixed"] = "layers",
                ["@start_with"] = "play",
                ["@filebrowser_settings"] = {
                    ["Show all files from subfolders"] = "layers",
                    ["Show hidden files"] = "search",
                    ["Ask to open files"] = "book",
                    ["Show parent folder"] = "back",
                    ["Classic mode settings"] = {
                        ["Shrink item font size to fit more text"] = "spacing",
                        ["Show new (not yet opened) files in bold"] = "book",
                    },
                    ["Home folder settings"] = {
                        ["Shorten home folder"] = "minus",
                    },
                },
            },
        },
        ["#Settings › Controls"] = {
            ["#Settings › Controls › Navigation"] = {
                ["@navigation"] = "pages",
            },
        },
        ["#Settings › Advanced"] = {
            ["#Settings › Advanced › Optional features"] = {
                ["@wikipedia_settings"] = {
                    glyph = "search",
                    ["Set Wikipedia 'Save as EPUB' folder"] = "folder",
                    ["Save Wikipedia EPUB in current book folder"] = "book",
                    ["Include images in EPUB: %1"] = "grid",
                    ["Images quality in EPUB: %1"] = "contrast",
                },
            },
            ["#Settings › Advanced › Developer tools"] = {
                ["@developer_options"] = {
                    ["Clear caches"] = "trash",
                    ["Enable debug logging"] = "note",
                    ["Enable verbose debug logging"] = "list",
                    ["Always abort on crash"] = "power",
                    ["Disable SW dithering"] = "grid",
                    ["Disable CFA post-processing"] = "palette",
                    ["Anti-alias rounded corners"] = "columns",
                    ["Disable enhanced UI text shaping (xtext)"] = "type",
                },
            },
        },
    },
    reader = {
        ["#Settings › Controls"] = {
            ["#Settings › Controls › Gestures"] = {
                ["@follow_links"] = {
                    ["Ignore external links on tap"] = "x",
                    ["Ignore external links on swipe"] = "x",
                },
                ["@page_turns"] = {
                    ["With taps"] = "tap",
                    ["With swipes"] = "spacing",
                    ["Swipes always active"] = "refresh",
                    ["Tap zones: %1"] = "grid",
                },
            },
        },
        ["#Settings › Sleep & power"] = {
            ["@screensaver"] = {
                ["Always crop this book"] = "crop",
            },
        },
        ["#Settings › Reading"] = {
            ["@long_press"] = {
                glyph = "tap",
                ["Highlight dialog position: %1"] = "columns",
                ["Highlight prompt: %1"] = "note",
                ["Highlight very-long-press interval: %1 s"] = "timer",
            },
            ["@status_bar"] = {
                glyph = "list",
                ["Status bar items"] = {
                    ["Pages left in book (%1)"] = "book",
                    ["Pages left in chapter (%1)"] = "book",
                    ["Warmth level (%1)"] = "droplet",
                    ["Book author"] = "account",
                    ["Book title"] = "book",
                    ["Dynamic filler"] = "spacing",
                    ["External content"] = "link",
                },
            },
            ["@highlight_options"] = {
                ["Gray highlight opacity: %1"] = "contrast",
                ["Use highlight color for selection"] = "pen",
            },
            ["#Settings › Reading › Chapters and bookmarks"] = {
                ["@toc_ticks_level_ignore"] = {
                    ["Bind chapter navigation to ticks"] = "link",
                    ["Chapter titles from ticks only"] = "list",
                },
                ["@handmade_settings"] = {
                    ["Clear inactive marked pages (%1)"] = "trash",
                },
                ["@bookmarks_settings"] = {
                    ["Sort by: %1"] = {
                        ["Reverse sorting"] = "sort",
                    },
                },
            },
            ["#Settings › Reading › Lookup & search"] = {
                ["@wikipedia_settings"] = {
                    ["Set Wikipedia 'Save as EPUB' folder"] = "folder",
                    ["Save Wikipedia EPUB in current book folder"] = "book",
                    ["Include images in EPUB: %1"] = "grid",
                    ["Images quality in EPUB: %1"] = "contrast",
                },
                ["@fulltext_search_settings"] = {
                    ["Show all results on text selection"] = "list",
                    ["Words in context: %1"] = "type",
                    ["Max lines per result: %1"] = "spacing",
                    ["Zoom fixed layout documents to full page"] = "columns",
                },
            },
        },
    },
}

local function merge(common, host)
    local result = {}
    for key, value in pairs(common) do result[key] = value end
    for key, value in pairs(host) do
        if type(value) == "table" and type(result[key]) == "table" then
            result[key] = merge(result[key], value)
        else
            result[key] = value
        end
    end
    return result
end

local function compile(spec)
    local page = { ids = {}, labels = {}, patterns = {} }
    for key, value in pairs(spec) do
        if key ~= "glyph" then
            local entry = type(value) == "string" and { glyph = value }
                or { glyph = value.glyph, page = compile(value) }
            local marker = key:sub(1, 1)
            if marker == "@" or marker == "#" then
                page.ids[key] = entry
            elseif key:find("%%%d") then
                local pattern = _(key):gsub("([^%w])", "%%%1"):gsub("%%%%%d+", ".+")
                page.patterns[#page.patterns + 1] = { "^" .. pattern .. "$", entry }
            else
                local label = _(key)
                if page.labels[label] == nil then
                    page.labels[label] = entry
                else
                    -- Two source messages may have the same translation.
                    page.labels[label] = false
                end
            end
        end
    end
    return page
end

local roots = {
    home = compile(merge(pages.common, pages.home)),
    reader = compile(merge(pages.common, pages.reader)),
}

local function find(page, item, text)
    if not page then return end
    local destination = item.kobo_destination
    if destination then return page.ids["#" .. destination] end
    local id = item.id or item.menu_item_id
    local entry = id and page.ids["@" .. id]
    if entry then return entry end
    if type(text) ~= "string" then return end

    -- Stock marks entries with a trailing star when a default is saved.
    text = text:gsub("%s+★%s*$", "")
    local match = page.labels[text]
    if match == false then return end
    for _, pattern in ipairs(page.patterns) do
        if text:match(pattern[1]) then
            if match then return end
            match = pattern[2]
        end
    end
    return match
end

local M = { roots = roots }

function M.glyph(page, item, text)
    local entry = find(page, item, text)
    return entry and entry.glyph
end

function M.open(page, item, text)
    local entry = find(page, item, text)
    return entry and entry.page
end

return M
