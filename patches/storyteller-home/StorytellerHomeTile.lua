local Blitbuffer = require("ffi/blitbuffer")
local CenterContainer = require("ui/widget/container/centercontainer")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local IconWidget = require("ui/widget/iconwidget")
local ImageWidget = require("ui/widget/imagewidget")
local TextWidget = require("ui/widget/textwidget")
local Screen = require("device").screen

local Tile = {}
local icons = {}

function Tile.update(item, controller, FakeCover)
    local book = item.entry.storyteller_cover_book or item.entry.storyteller_book
    if not book then return false end
    local target_w = math.max(1, math.min(item.width, math.floor(item.height * 2 / 3)))
    local size = Geom:new{w = item.width, h = item.height}
    local cover_file = controller:watchCover(book)
    local artwork
    if cover_file then
        artwork = ImageWidget:new{
            file = cover_file, width = target_w, height = item.height,
            scale_factor = 0, file_do_cache = false,
        }
        if pcall(artwork._render, artwork) then
            -- Use the artwork's actual dimensions rather than the fit box.
            artwork.width, artwork.height = artwork:getCurrentWidth(), artwork:getCurrentHeight()
            artwork._offset_x, artwork._offset_y = 0, 0
        else
            artwork:free()
            artwork = nil
        end
    end
    if not artwork and (item.entry.storyteller_cover_book or item.entry.storyteller_local) then return false end
    artwork = artwork or FakeCover:new{
        width = target_w, height = item.height, bordersize = 0,
        filename = book.title, filename_add = book.author ~= "" and ("\n" .. book.author) or "",
        initial_sizedec = 4,
    }
    local cover = artwork:getSize()
    local frame = FrameContainer:new{
        width = cover.w, height = cover.h, padding = 0, margin = 0, bordersize = 0,
        dim = item.entry.dim, artwork,
    }
    local container = CenterContainer:new{dimen = size, frame}
    local underline = item._underline_container
    if underline[1] then underline[1]:free() end
    underline[1] = container
    item._storyteller_frame = frame
    item.bookinfo_found = true
    item.is_directory = false
    item.menu._has_cover_images = artwork.file ~= nil or item.menu._has_cover_images
    return true
end

function Tile.paintBadge(item, controller, bb)
    local frame = item._storyteller_frame
    if not frame or not item.entry.storyteller_book or item.entry.storyteller_local then return end
    local bounds = frame.dimen
    if not bounds or not bounds.x or not bounds.y then return end
    local limit = math.min(bounds.w, bounds.h)
    if limit < 20 then return end
    local radius = math.min(Screen:scaleBySize(15), math.floor(limit * 0.19))
    local padding = math.max(2, Screen:scaleBySize(4))
    local x = bounds.x + bounds.w - padding - radius - 1
    local y = bounds.y + padding + radius
    bb:paintCircle(x, y, radius, Blitbuffer.COLOR_WHITE)
    local uuid = item.entry.storyteller_uuid
    local progress = controller:downloadBadge(uuid)
    local ring_color = progress and Blitbuffer.ColorRGB32(32, 128, 64, 255)
    local dot_radius = radius >= 9 and 2 or 1
    if progress then
        bb:paintCircle(x, y, radius, Blitbuffer.COLOR_LIGHT_GRAY, dot_radius * 2 + 1)
    end
    if type(progress) == "string" then
        local percent = tonumber(progress:match("^(%d+)%%$"))
        if percent and percent > 0 then
            local arc_radius = radius - dot_radius
            local steps = math.ceil(2 * math.pi * arc_radius)
            for n = 0, math.floor(percent * steps / 100) do
                local angle = n * (2 * math.pi / steps) - math.pi / 2
                local rx = math.floor(x + math.cos(angle) * arc_radius + 0.5)
                local ry = math.floor(y + math.sin(angle) * arc_radius + 0.5)
                bb:paintCircle(rx, ry, dot_radius, ring_color)
            end
        end
        local label = TextWidget:new{
            text = progress, face = Font:getFace("cfont", math.min(12, math.max(7, math.floor(radius / 2.1)))),
            bold = true, padding = 0,
        }
        local size = label:getSize()
        label:paintTo(bb, x - math.floor(size.w / 2), y - math.floor(size.h / 2))
        label:free()
    else
        local name = progress and "hourglass" or "circle-arrow-down"
        local icon_size = math.floor(radius * (progress and 1.1 or 1.72))
        local key = name .. icon_size
        local icon = icons[key]
        if not icon then
            icon = IconWidget:new{icon = "lucide-fine/" .. name, width = icon_size, height = icon_size, alpha = true}
            icons[key] = icon
        end
        icon:paintTo(bb, x - math.floor(icon_size / 2), y - math.floor(icon_size / 2))
    end
    controller:recordBadge(uuid, Geom:new{x = x - radius, y = y - radius, w = 2 * radius + 1, h = 2 * radius + 1})
end

function Tile.paintSelection(item, bb)
    local container = item._underline_container[1]
    local frame = item._storyteller_frame or (container and container[1])
    local bounds = frame and frame.dimen or item.dimen
    if not bounds or not bounds.x or not bounds.y then return end
    local size = math.max(1, math.floor(math.min(Screen:scaleBySize(22), bounds.w / 3, bounds.h / 3)))
    local padding = math.max(2, Screen:scaleBySize(3))
    local x, y = bounds.x + bounds.w - size - padding, bounds.y + bounds.h - size - padding
    bb:paintRoundedRect(x, y, size, size, Blitbuffer.COLOR_WHITE, math.floor(size / 4))
    bb:paintBorder(x, y, size, size, 1, Blitbuffer.COLOR_BLACK, math.floor(size / 4))
    local key = "selection" .. size
    if not icons[key] then
        icons[key] = IconWidget:new{icon = "lucide-fine/check", width = size, height = size, alpha = true}
    end
    icons[key]:paintTo(bb, x, y)
end

return Tile
