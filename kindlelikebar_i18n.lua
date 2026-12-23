-- kindlelikebar_i18n.lua
-- Chinese fallback for the plugin's own strings (KOReader's gettext catalog
-- only covers core strings, so third-party msgids stay English otherwise).
-- Returns a callable table: a plain function would break `_.pgettext` users.

local GetText = require("gettext")

local FALLBACK = {
    ["Kindle-style header & footer"] = "仿 Kindle 页眉页脚",
    ["Kindle-like clock, position and progress on the reading page."] =
        "在阅读页上显示仿 Kindle 的时钟、位置和进度。",

    ["Enable Kindle-style header & footer"] = "启用仿 Kindle 页眉页脚",
    ["Hide letter prefixes before numbers"] = "隐藏数字前的字母前缀",
    ["Removes prefixes such as R: and B: from all slots."] = "移除所有分栏中类似 R:、B: 的字母前缀。",
    ["Plugin is enabled"] = "插件已启用",
    ["Plugin is disabled"] = "插件已禁用",

    ["Top center"] = "顶部中间",
    ["Bottom left"] = "底部左侧",
    ["Bottom right"] = "底部右侧",

    ["Displayed item"] = "显示项目",
    ["Item font"] = "项目字体",
    ["Font size"] = "字号",
    ["Bold"] = "粗体",
    ["Horizontal offset"] = "水平偏移",
    ["Vertical offset"] = "垂直偏移",
    ["Negative shifts left / up, positive shifts right / down."] =
        "负值向左 / 向上，正值向右 / 向下。",
    ["Bottom slots are linked: horizontal offsets mirror, vertical offsets stay in sync."] =
        "底部两栏联动：水平偏移左右镜像，垂直偏移保持同步。",
    ["Hide this slot"] = "隐藏此栏",
    ["Restore this slot's defaults"] = "恢复此栏默认设置",
    ["Reset all slots to Kindle defaults"] = "全部恢复为 Kindle 默认",
    ["Settings have been reset"] = "设置已恢复默认",

    ["Hide the original KOReader status bar"] = "隐藏 KOReader 原生状态栏",
    ["The original status bar may overlap the bottom slots. Hide it here for a pure Kindle look."] =
        "原生状态栏可能与底部两栏重叠。开启此项可获得纯 Kindle 效果。",
    ["Original status bar hidden"] = "原生状态栏已隐藏",
    ["Original status bar restored"] = "原生状态栏已恢复",
    ["The status bar is not available for this document."] = "当前文档没有状态栏。",

    -- Status bar item labels (English msgids are KOReader's own wording where possible)
    ["Hidden"] = "隐藏",
    ["Current time"] = "当前时间",
    ["Current page / position"] = "当前页码 / 位置",
    ["Pages left in book"] = "本书剩余页数",
    ["Pages left in chapter"] = "本章剩余页数",
    ["Current page in chapter"] = "章节内页码",
    ["Progress percentage"] = "阅读进度百分比",
    ["Time left to finish book"] = "读完本书剩余时间",
    ["Time left to finish chapter"] = "读完本章剩余时间",
    ["Battery percentage"] = "电池电量",
    ["Brightness level"] = "亮度",
    ["Warmth level"] = "色温",
    ["Bookmark count"] = "书签数量",
    ["KOReader memory usage"] = "内存占用",
    ["Wi-Fi status"] = "Wi-Fi 状态",
    ["Page turning inverted"] = "翻页方向反转",
    ["Book author"] = "书名作者",
    ["Book title"] = "书名",
    ["Chapter title"] = "章节标题",
    ["Custom text"] = "自定义文字",

    ["Apply"] = "应用",
    ["Default font"] = "默认字体",
}

local zh = nil
local function isChinese()
    if zh ~= nil then return zh end
    local settings = G_reader_settings
    local lang = settings and settings:readSetting("language")
    if type(lang) == "string" and lang:match("^zh") then
        zh = true
    else
        local probe = GetText("Cancel")
        zh = (probe == "取消")
    end
    return zh
end

local function fallback(msgid)
    if isChinese() then return FALLBACK[msgid] or msgid end
    return msgid
end

local M = setmetatable({}, {
    __index = GetText,
    __call = function(_, msgid)
        local s = GetText(msgid)
        if s == msgid then s = fallback(msgid) end
        return s
    end,
})

function M.pgettext(msgctxt, msgid)
    local s = GetText.pgettext(msgctxt, msgid)
    if s == msgid then s = fallback(msgid) end
    return s
end

function M.ngettext(msgid, msgid_plural, n)
    local s = GetText.ngettext(msgid, msgid_plural, n)
    if s == msgid or s == msgid_plural then
        s = (FALLBACK[msgid] or FALLBACK[msgid_plural]) or (n == 1 and msgid or msgid_plural)
    end
    return s
end

function M.npgettext(msgctxt, msgid, msgid_plural, n)
    local s = GetText.npgettext(msgctxt, msgid, msgid_plural, n)
    if s == msgid or s == msgid_plural then
        s = (FALLBACK[msgid] or FALLBACK[msgid_plural]) or (n == 1 and msgid or msgid_plural)
    end
    return s
end

return M
