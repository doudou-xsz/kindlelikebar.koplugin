--[[--
kindlelikebar.koplugin — Kindle-style clock / position / progress for KOReader.

Three independently configurable text slots are painted directly onto the
reading page (above the page content, below any dialog):

  * top center    — defaults to the clock (like Kindle's "Show clock while reading")
  * bottom left   — defaults to current page / position
  * bottom right  — defaults to reading percentage

Font, font size and bold are set once for all three slots on the plugin menu's
first level. Each slot only picks which KOReader status bar item to show and
its own X/Y offset. The two bottom slots are linked: their horizontal offsets
mirror each other and their vertical offsets stay in sync. One menu switch
enables/disables all.

HOW IT IS IMPLEMENTED
  * Drawing uses the official ReaderView:registerViewModule() hook. The widget
    is painted at the very end of ReaderView:paintTo(), i.e. on top of page
    text and the native footer, but it never intercepts touches.
    (No paintTo monkeypatch, so KOReader upgrades are safe.)
  * Item text comes from ReaderFooter's own textGeneratorMap, so the wording
    matches the built-in status bar exactly. We pass a proxy footer whose
    `settings.item_prefix` is "letters", then (by default) remove the letter
    prefixes such as R: / B: to get the clean, icon-free Kindle look. The
    removal can be turned off with the "Hide letter prefixes" menu option.
  * The native status bar is never touched by this plugin. If it overlaps,
    hide it with the existing Settings > Status bar controls.
  * The menu is registered in init() and inserted at the END of the top-level
    "Tools" menu via sorting_hint = "tools".
--]]

local Widget = require("ui/widget/widget")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local TextWidget = require("ui/widget/textwidget")
local Font = require("ui/font")
local FontChooser = require("ui/widget/fontchooser")
local UIManager = require("ui/uimanager")
local Dispatcher = require("dispatcher")
local Notification = require("ui/widget/notification")
local Device = require("device")
local Screen = Device.screen
local Blitbuffer = require("ffi/blitbuffer")
local _ = require("kindlelikebar_i18n")

local SETTINGS_KEY = "kindlelikebar"

local SLOT_KEYS = { "top", "bottom_left", "bottom_right" }
local SLOT_LABELS = {
    top         = _("Top center"),
    bottom_left = _("Bottom left"),
    bottom_right = _("Bottom right"),
}

-- Items taken from KOReader's ReaderFooter.textGeneratorMap. Internal layout
-- fillers are omitted; "empty" means "hide this slot".
local ITEM_KEYS = {
    "empty",
    "time",
    "page_progress",
    "pages_left_book",
    "pages_left",
    "chapter_progress",
    "percentage",
    "book_time_to_read",
    "chapter_time_to_read",
    "battery",
    "frontlight",
    "frontlight_warmth",
    "bookmark_count",
    "mem_usage",
    "wifi_status",
    "page_turning_inverted",
    "book_author",
    "book_title",
    "book_chapter",
    "custom_text",
}
local ITEM_LABELS = {
    empty = _("Hidden"),
    time = _("Current time"),
    page_progress = _("Current page / position"),
    pages_left_book = _("Pages left in book"),
    pages_left = _("Pages left in chapter"),
    chapter_progress = _("Current page in chapter"),
    percentage = _("Progress percentage"),
    book_time_to_read = _("Time left to finish book"),
    chapter_time_to_read = _("Time left to finish chapter"),
    battery = _("Battery percentage"),
    frontlight = _("Brightness level"),
    frontlight_warmth = _("Warmth level"),
    bookmark_count = _("Bookmark count"),
    mem_usage = _("KOReader memory usage"),
    wifi_status = _("Wi-Fi status"),
    page_turning_inverted = _("Page turning inverted"),
    book_author = _("Book author"),
    book_title = _("Book title"),
    book_chapter = _("Chapter title"),
    custom_text = _("Custom text"),
}
local DYNAMIC_ITEMS = {
    time = true, battery = true, frontlight = true,
    frontlight_warmth = true, mem_usage = true, wifi_status = true,
}
-- Items whose value is a percentage; their letter prefix (R:, B:, L:, ...)
-- is removed by the "hide letter prefixes" option.
local PERCENT_ITEMS = {
    percentage = true, battery = true,
    frontlight = true, frontlight_warmth = true,
}

local DEFAULT_FONT_SIZE = 12
local DEFAULT_SLOT_ITEM = {
    top = "time",
    bottom_left = "page_progress",
    bottom_right = "percentage",
}

local function defaults()
    local slots = {}
    for _i, key in ipairs(SLOT_KEYS) do
        slots[key] = { item = DEFAULT_SLOT_ITEM[key], x = 0, y = 0 }
    end
    return {
        enabled = true,
        hide_letter_prefix = true,
        font = nil,              -- nil = KOReader's content font
        font_index = 0,
        size = DEFAULT_FONT_SIZE,
        bold = true,
        slots = slots,
    }
end

local function readSettings()
    local cfg = defaults()
    local saved = G_reader_settings and G_reader_settings:readSetting(SETTINGS_KEY)
    if type(saved) ~= "table" then return cfg end
    if type(saved.enabled) == "boolean" then cfg.enabled = saved.enabled end
    if type(saved.hide_letter_prefix) == "boolean" then
        cfg.hide_letter_prefix = saved.hide_letter_prefix
    end
    if type(saved.font) == "string" then cfg.font = saved.font end
    if type(saved.font_index) == "number" then cfg.font_index = saved.font_index end
    if type(saved.size) == "number" then cfg.size = saved.size end
    if type(saved.bold) == "boolean" then cfg.bold = saved.bold end
    if type(saved.slots) == "table" then
        for _i, key in ipairs(SLOT_KEYS) do
            local s = saved.slots[key]
            if type(s) == "table" then
                local d = cfg.slots[key]
                if ITEM_LABELS[s.item] then d.item = s.item end
                if type(s.x) == "number" then d.x = s.x end
                if type(s.y) == "number" then d.y = s.y end
            end
        end
        -- Migrate typography from v1.0/v1.1 per-slot settings. Bold deliberately
        -- starts from the new default (on); font face/size are preserved.
        if saved.font == nil and saved.font_index == nil
                and saved.size == nil and saved.bold == nil then
            local donor
            for _i, key in ipairs({ "bottom_left", "top", "bottom_right" }) do
                local s = saved.slots[key]
                if type(s) == "table" and (type(s.font) == "string"
                        or type(s.size) == "number" or type(s.font_index) == "number") then
                    donor = s
                    break
                end
            end
            if donor then
                if type(donor.font) == "string" then cfg.font = donor.font end
                if type(donor.font_index) == "number" then
                    cfg.font_index = donor.font_index
                end
                if type(donor.size) == "number" then cfg.size = donor.size end
            end
        end
    end
    return cfg
end

-- ---------------------------------------------------------------------------
-- The paint-only widget registered on ReaderView
-- ---------------------------------------------------------------------------
local KindleBarWidget = Widget:extend{
    plugin = nil,
    -- table fields are created in init(), never in the class prototype
}

function KindleBarWidget:init()
    self.text_widgets = {}
    self.geometry = {}
    self:rebuild()
end

function KindleBarWidget:rebuild()
    local screen_w = Screen:getWidth()
    local margin = Screen:scaleBySize(10)
    local global = self.plugin.settings
    for _i, key in ipairs(SLOT_KEYS) do
        local old = self.text_widgets[key]
        if old and old.free then pcall(old.free, old) end
        local ok, face = pcall(Font.getFace, Font, global.font, global.size,
            global.font_index)
        if not ok or not face then
            face = Font:getFace(nil, DEFAULT_FONT_SIZE)
        end
        self.text_widgets[key] = TextWidget:new{
            text = "",
            face = face,
            bold = global.bold,
            padding = 0,
            fgcolor = Blitbuffer.COLOR_BLACK,
            max_width = screen_w - 2 * margin,
            truncate_with_ellipsis = true,
        }
    end
end

function KindleBarWidget:paintTo(bb, x, y)
    local plugin = self.plugin
    if not plugin or not plugin:isEnabled() then return end

    local screen_w = Screen:getWidth()
    local screen_h = Screen:getHeight()
    local h_margin = Screen:scaleBySize(10)
    local v_top = Screen:scaleBySize(6)
    local v_bottom = Screen:scaleBySize(8)

    for _i, key in ipairs(SLOT_KEYS) do
        local cfg = plugin.settings.slots[key]
        local tw = self.text_widgets[key]
        if cfg and tw and cfg.item ~= "empty" then
            local ok, text = pcall(plugin.getSlotText, plugin, key)
            if not ok or type(text) ~= "string" then text = "" end
            if text == "" then
                self.geometry[key] = nil
            else
                pcall(tw.setText, tw, text)
                local size = tw:getSize()
                local tw_w, tw_h = size.w, size.h
                local px, py
                if key == "top" then
                    px = (screen_w - tw_w) / 2 + Screen:scaleBySize(cfg.x)
                    py = v_top + Screen:scaleBySize(cfg.y)
                elseif key == "bottom_left" then
                    px = h_margin + Screen:scaleBySize(cfg.x)
                    py = screen_h - v_bottom - tw_h + Screen:scaleBySize(cfg.y)
                else
                    px = screen_w - h_margin - tw_w + Screen:scaleBySize(cfg.x)
                    py = screen_h - v_bottom - tw_h + Screen:scaleBySize(cfg.y)
                end
                px = math.max(0, math.min(px, screen_w - tw_w))
                py = math.max(0, math.min(py, screen_h - tw_h))
                pcall(tw.paintTo, tw, bb, px + x, py + y)
                self.geometry[key] = { x = px, y = py, w = tw_w, h = tw_h }
            end
        else
            self.geometry[key] = nil
        end
    end
end

-- ---------------------------------------------------------------------------
-- Plugin
-- ---------------------------------------------------------------------------
local KindleLikeBar = WidgetContainer:extend{
    name = "kindlelikebar",
    is_doc_only = true,
}

function KindleLikeBar:init()
    self.settings = readSettings()
    if self.ui and self.ui.menu then
        self.ui.menu:registerToMainMenu(self)
    end
    local view = self:getView()
    if view and type(view.registerViewModule) == "function" then
        self.bar_widget = KindleBarWidget:new{ plugin = self }
        view:registerViewModule("kindlelikebar", self.bar_widget)
    end
    self:startAutoRefresh()
end

function KindleLikeBar:getView()
    return self.view or (self.ui and self.ui.view)
end

function KindleLikeBar:getFooter()
    local view = self:getView()
    local footer = view and view.footer
    if footer and type(footer.textGeneratorMap) == "table"
            and type(footer.pageno) == "number" then
        return footer
    end
    return nil
end

function KindleLikeBar:isEnabled()
    return self.settings and self.settings.enabled == true
end

function KindleLikeBar:save()
    if G_reader_settings then
        G_reader_settings:saveSetting(SETTINGS_KEY, self.settings)
    end
end

function KindleLikeBar:notify(text)
    pcall(function()
        Notification:notify(text, Notification.SOURCE_ALWAYS_SHOW)
    end)
end

function KindleLikeBar:repaint()
    local view = self:getView()
    if view and view.dialog then
        UIManager:setDirty(view.dialog, "ui")
    else
        UIManager:setDirty("all", "ui")
    end
end

-- Prefixes used by KOReader's "letters" mode, stripped for a clean Kindle look.
local function stripPrefix(text)
    text = text:gsub("^%s*[-=]>%s*", "")
    -- ASCII letters (R:, B:, TB:) and translated/UTF-8 prefixes (e.g. "R：",
    -- "已读:"); allow both ASCII and full-width colons.
    text = text:gsub("^%s*[%a\128-\255]+[%:：]%s*", "")
    return text
end

-- Percentage gets a translated letter prefix (KOReader uses "R:") and may be
-- wrapped in [] for hidden flows. Keep just the number, like Kindle does.
local function stripPercentagePrefix(text)
    local s = text:gsub("^%s*%[", ""):gsub("%]%s*$", "")
    local from = s:find("%d")
    if from then
        s = s:sub(from):gsub("%]%s*$", "")
    end
    return s
end

--- Resolve one slot's text using KOReader's own status bar generator.
function KindleLikeBar:getSlotText(key)
    local cfg = self.settings.slots[key]
    if not cfg or cfg.item == "empty" then return "" end
    local footer = self:getFooter()
    if not footer then return "" end
    local gen = footer.textGeneratorMap[cfg.item]
    if type(gen) ~= "function" then return "" end

    -- Proxy: same footer fields, but with prefix-free "letters" settings.
    local plain = {}
    for k, v in pairs(footer.settings or {}) do plain[k] = v end
    plain.item_prefix = "letters"
    plain.all_at_once = false
    plain.hide_empty_generators = false
    local proxy = setmetatable({ settings = plain }, { __index = footer })

    local ok, text = pcall(gen, proxy)
    if not ok or type(text) ~= "string" then return "" end
    if not self.settings.hide_letter_prefix then return text end
    if PERCENT_ITEMS[cfg.item] then return stripPercentagePrefix(text) end
    return stripPrefix(text)
end

function KindleLikeBar:rebuildWidget()
    if self.bar_widget and self.bar_widget.rebuild then
        pcall(self.bar_widget.rebuild, self.bar_widget)
    end
    self:repaint()
end

-- Bottom slots move as a pair: X mirrors, Y stays in sync.
function KindleLikeBar:setSlotOffset(key, axis, value)
    self.settings.slots[key][axis] = value
    if key ~= "top" then
        local other = key == "bottom_left" and "bottom_right" or "bottom_left"
        self.settings.slots[other][axis] = axis == "x" and -value or value
    end
end

-- A minute-aligned timer keeps the clock/battery fresh, like ReaderFooter.
function KindleLikeBar:startAutoRefresh()
    self:stopAutoRefresh()
    if not self:isEnabled() then return end
    local has_dynamic = false
    for _i, key in ipairs(SLOT_KEYS) do
        if DYNAMIC_ITEMS[self.settings.slots[key].item] then
            has_dynamic = true
            break
        end
    end
    if not has_dynamic then return end
    if not self._refresh_action then
        self._refresh_action = function()
            if not self:isEnabled() then return end
            self:repaint()
            self:startAutoRefresh()
        end
    end
    local sec = tonumber(os.date("%S")) or 0
    UIManager:scheduleIn(61 - sec, self._refresh_action)
end

function KindleLikeBar:stopAutoRefresh()
    if self._refresh_action then
        UIManager:unschedule(self._refresh_action)
    end
end

function KindleLikeBar:onCloseWidget()
    self:stopAutoRefresh()
end

function KindleLikeBar:onCloseDocument()
    self:stopAutoRefresh()
end

function KindleLikeBar:toggle()
    self.settings.enabled = not self.settings.enabled
    self:save()
    if self.settings.enabled then
        self:startAutoRefresh()
        self:notify(_("Plugin is enabled"))
    else
        self:stopAutoRefresh()
        self:notify(_("Plugin is disabled"))
    end
    self:repaint()
end

-- Dispatcher action, so the plugin can be bound to a gesture or key.
function KindleLikeBar:onToggleKindleLikeBar()
    self:toggle()
end

function KindleLikeBar:onDispatcherRegisterActions()
    Dispatcher:registerAction("toggle_kindle_like_bar", {
        category = "none",
        event = "ToggleKindleLikeBar",
        title = _("Enable Kindle-style header & footer"),
        reader = true,
    })
end

function KindleLikeBar:_showSpin(opts)
    local SpinWidget = require("ui/widget/spinwidget")
    UIManager:show(SpinWidget:new{
        title = opts.title,
        value = opts.value,
        value_min = opts.value_min,
        value_max = opts.value_max,
        value_step = opts.value_step or 1,
        value_hold_step = opts.value_hold_step or 5,
        default_value = opts.default_value,
        ok_text = _("Apply"),
        callback = function(spin)
            opts.on_apply(spin.value)
        end,
    })
end

-- Typography is shared by all three slots, so these three entries live
-- directly on the plugin menu instead of inside each slot submenu.
function KindleLikeBar:_buildGlobalMenu()
    local plugin = self
    local sub = {}

    table.insert(sub, {
        text_func = function()
            local name = plugin.settings.font
                and FontChooser.getFontNameText(plugin.settings.font,
                    plugin.settings.font_index)
                or _("Default font")
            return _("Item font") .. ": " .. (name or plugin.settings.font
                or _("Default font"))
        end,
        keep_menu_open = true,
        callback = function(touchmenu_instance)
            UIManager:show(FontChooser:new{
                title = _("Item font"),
                font_file = plugin.settings.font,
                font_file_index = plugin.settings.font_index,
                keep_shown_on_apply = true,
                callback = function(file, file_index)
                    if plugin.settings.font ~= file
                            or plugin.settings.font_index ~= file_index then
                        plugin.settings.font = file
                        plugin.settings.font_index = file_index
                        plugin:save()
                        plugin:rebuildWidget()
                        if touchmenu_instance then
                            touchmenu_instance:updateItems()
                        end
                    end
                end,
            })
        end,
    })

    table.insert(sub, {
        text_func = function()
            return _("Font size") .. ": " .. tostring(plugin.settings.size)
        end,
        keep_menu_open = true,
        callback = function(touchmenu_instance)
            plugin:_showSpin{
                title = _("Font size"),
                value = plugin.settings.size,
                value_min = 6, value_max = 36,
                default_value = DEFAULT_FONT_SIZE,
                on_apply = function(v)
                    plugin.settings.size = v
                    plugin:save()
                    plugin:rebuildWidget()
                    if touchmenu_instance then touchmenu_instance:updateItems() end
                end,
            }
        end,
    })

    table.insert(sub, {
        text = _("Bold"),
        checked_func = function() return plugin.settings.bold end,
        callback = function()
            plugin.settings.bold = not plugin.settings.bold
            plugin:save()
            plugin:rebuildWidget()
        end,
    })

    return sub
end

function KindleLikeBar:_buildSlotMenu(key)
    local plugin = self
    local sub = {}

    table.insert(sub, {
        text = _("Displayed item"),
        sub_item_table_func = function()
            local items = {}
            for _i, item in ipairs(ITEM_KEYS) do
                table.insert(items, {
                    text = ITEM_LABELS[item] or item,
                    checked_func = function()
                        return plugin.settings.slots[key].item == item
                    end,
                    callback = function()
                        plugin.settings.slots[key].item = item
                        plugin:save()
                        plugin:startAutoRefresh()
                        plugin:repaint()
                    end,
                })
            end
            return items
        end,
    })

    local bottom_link_hint = _("Bottom slots are linked: horizontal offsets mirror, vertical offsets stay in sync.")
    table.insert(sub, {
        text_func = function()
            return _("Horizontal offset") .. ": " .. tostring(plugin.settings.slots[key].x)
        end,
        help_text = key == "top" and _("Negative shifts left / up, positive shifts right / down.")
            or bottom_link_hint,
        keep_menu_open = true,
        callback = function(touchmenu_instance)
            plugin:_showSpin{
                title = _("Horizontal offset"),
                value = plugin.settings.slots[key].x,
                value_min = -200, value_max = 200,
                on_apply = function(v)
                    plugin:setSlotOffset(key, "x", v)
                    plugin:save()
                    plugin:repaint()
                    if touchmenu_instance then touchmenu_instance:updateItems() end
                end,
            }
        end,
    })

    table.insert(sub, {
        text_func = function()
            return _("Vertical offset") .. ": " .. tostring(plugin.settings.slots[key].y)
        end,
        help_text = key == "top" and _("Negative shifts left / up, positive shifts right / down.")
            or bottom_link_hint,
        keep_menu_open = true,
        callback = function(touchmenu_instance)
            plugin:_showSpin{
                title = _("Vertical offset"),
                value = plugin.settings.slots[key].y,
                value_min = -200, value_max = 200,
                on_apply = function(v)
                    plugin:setSlotOffset(key, "y", v)
                    plugin:save()
                    plugin:repaint()
                    if touchmenu_instance then touchmenu_instance:updateItems() end
                end,
            }
        end,
    })

    table.insert(sub, {
        text = _("Restore this slot's defaults"),
        callback = function()
            local d = defaults().slots[key]
            plugin.settings.slots[key] = d
            if key ~= "top" then
                local other = key == "bottom_left" and "bottom_right" or "bottom_left"
                plugin.settings.slots[other].x = -d.x
                plugin.settings.slots[other].y = d.y
            end
            plugin:save()
            plugin:rebuildWidget()
            plugin:startAutoRefresh()
        end,
    })

    return sub
end

function KindleLikeBar:addToMainMenu(menu_items)
    local sub = {
        {
            text = _("Enable Kindle-style header & footer"),
            checked_func = function() return self:isEnabled() end,
            callback = function() self:toggle() end,
        },
        {
            text = _("Hide letter prefixes before numbers"),
            help_text = _("Removes prefixes such as R: and B: from all slots."),
            checked_func = function() return self.settings.hide_letter_prefix end,
            callback = function()
                self.settings.hide_letter_prefix = not self.settings.hide_letter_prefix
                self:save()
                self:repaint()
            end,
        },
    }
    -- Font / size / bold apply to all slots and live on the first level.
    for _i, item in ipairs(self:_buildGlobalMenu()) do
        table.insert(sub, item)
    end
    table.insert(sub, {
        text = _("Top center"),
        sub_item_table = self:_buildSlotMenu("top"),
    })
    table.insert(sub, {
        text = _("Bottom left"),
        sub_item_table = self:_buildSlotMenu("bottom_left"),
    })
    table.insert(sub, {
        text = _("Bottom right"),
        sub_item_table = self:_buildSlotMenu("bottom_right"),
    })
    table.insert(sub, {
        text = _("Reset all slots to Kindle defaults"),
        callback = function()
            local enabled = self.settings.enabled
            self.settings = defaults()
            self.settings.enabled = enabled
            self:save()
            self:rebuildWidget()
            self:startAutoRefresh()
            self:notify(_("Settings have been reset"))
        end,
    })
    menu_items.kindlelikebar = {
        text = _("Kindle-style header & footer"),
        sorting_hint = "tools",
        sub_item_table = sub,
    }
end

return KindleLikeBar
