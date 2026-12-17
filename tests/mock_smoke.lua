-- Mock KOReader environment to load main.lua and exercise Frame.
package.path = "iscremote.koplugin/?.lua;" .. package.path

local function class()
    local c = {}
    c.__index = c
    function c:extend(t)
        t = t or {}
        setmetatable(t, { __index = self })
        t.__index = t
        return t
    end
    function c:new(t)
        t = t or {}
        setmetatable(t, self)
        if t.init then t:init() end
        return t
    end
    return c
end

local screen = {
    DEVICE_ROTATED_CLOCKWISE = 1,
    DEVICE_ROTATED_COUNTER_CLOCKWISE = 3,
    _rot = 0,
}
function screen:getWidth() return self._rot == 0 and 1072 or 1448 end
function screen:getHeight() return self._rot == 0 and 1448 or 1072 end
function screen:getRotationMode() return self._rot end
function screen:setRotationMode(m) self._rot = m end

local scheduled = {}
package.preload["ffi/blitbuffer"] = function()
    return { COLOR_BLACK = 0, COLOR_WHITE = 15, COLOR_GRAY = 8,
        COLOR_LIGHT_GRAY = 12, COLOR_DARK_GRAY = 5 }
end
package.preload["datastorage"] = function()
    return { getSettingsDir = function() return "/tmp" end,
        getFullDataDir = function() return "/tmp" end }
end
package.preload["device"] = function()
    return { screen = screen,
        isKindle = function() return false end,
        getPowerDevice = function()
            return { getCapacity = function() return 82 end,
                isCharging = function() return false end,
                frontlightIntensity = function() return 10 end,
                setIntensity = function() end }
        end }
end
package.preload["ui/font"] = function()
    return { getFace = function(_, _, size)
        return { size = size } end }
end
package.preload["ui/geometry"] = function()
    return { new = function(_, t) return t end }
end
local function widget_stub()
    local c = class()
    function c:getSize()
        -- Approximate the device font: nominal points render
        -- about 1.7x in pixels; full-width glyphs (3 UTF-8
        -- bytes) are one em wide, ASCII about a third.
        local size = (self.face and self.face.size) or 20
        local text = self.text or ""
        return { w = math.floor(#text * size * 0.57),
            h = math.floor(size * 1.9) }
    end
    function c:paintTo() end
    function c:free() end
    function c:onShowKeyboard() end
    function c:getInputText() return "" end
    return c
end
package.preload["ui/widget/confirmbox"] = widget_stub
package.preload["ui/widget/infomessage"] = widget_stub
package.preload["ui/widget/inputdialog"] = widget_stub
package.preload["ui/widget/textwidget"] = widget_stub
package.preload["ui/widget/container/inputcontainer"] = function()
    local c = class()
    function c:registerTouchZones() end
    return c
end
package.preload["ui/widget/container/widgetcontainer"] = function()
    return class()
end
local store_data = {}
package.preload["luasettings"] = function()
    return { open = function()
        return {
            readSetting = function(_, k) return store_data[k] end,
            saveSetting = function(_, k, v) store_data[k] = v end,
            flush = function() end,
        }
    end }
end
package.preload["pluginshare"] = function() return {} end
package.preload["ui/uimanager"] = function()
    return {
        show = function() end,
        close = function() end,
        setDirty = function() end,
        scheduleIn = function(_, delay, fn)
            scheduled[#scheduled + 1] =
                { delay = delay, fn = fn }
        end,
        unschedule = function(_, fn)
            for i = #scheduled, 1, -1 do
                if scheduled[i].fn == fn then
                    table.remove(scheduled, i)
                end
            end
        end,
    }
end
package.preload["logger"] = function()
    return { warn = function(...) print("log:", ...) end }
end
package.preload["gettext"] = function()
    return function(s) return s end
end

local ISCRemote = dofile("iscremote.koplugin/main.lua")
local plugin = ISCRemote:new{}
plugin.settings:set("hosts", { { name = "test", host = "192.168.0.10",
    port_stel = 8090, port_info = 8091 } })
plugin.settings:set("active_host", 1)
plugin:open_frame()
local frame = plugin.frame
assert(frame, "frame created")
print("rotation after open:", screen:getRotationMode(),
    screen:getWidth(), screen:getHeight())

local bb = { paintRect = function() end, paintBorder = function() end }
frame:paintTo(bb, 0, 0)
print("main buttons:", #frame._buttons_cache)
for _, b in ipairs(frame._buttons_cache) do
    assert(b.x >= 0 and b.y >= 0 and b.x + b.w <= 1448
        and b.y + b.h <= 1072, "button in bounds: " .. b.id)
end
-- Every tab: buttons must fit the landscape screen.
for _, tab in ipairs({ "general", "spring", "summer", "autumn",
        "winter", "objects", "settings" }) do
    frame.tab = tab
    frame:paintTo(bb, 0, 0)
    print(tab, "buttons:", #frame._buttons_cache)
    assert(#frame._buttons_cache > 10, tab .. " has buttons")
    for _, b in ipairs(frame._buttons_cache) do
        assert(b.x >= 0 and b.y >= 0 and b.x + b.w <= 1448
            and b.y + b.h <= 1072,
            tab .. " button in bounds: " .. b.id)
        assert(b.w >= 60 and b.h >= 50,
            tab .. " button big enough: " .. b.id)
    end
end
frame.tab = "general"
frame.general_page = 2
frame:paintTo(bb, 0, 0)
print("general page2 buttons:", #frame._buttons_cache)
for _, b in ipairs(frame._buttons_cache) do
    assert(b.x + b.w <= 1448 and b.y + b.h <= 1072,
        "general2 button in bounds: " .. b.id)
end
frame.general_page = 1

-- State file application incl. fallback and stale rejection
frame.tab = "general"
frame.seq = 5
frame:_apply_state_file(
    "Seq,5\nFlagLines,true\nFlagArt,true\nArtIntensity,0.3\n"
    .. "FlagLabels,unknown\nFlagBoundaries,false\nTimeRate,60\n")
print("source:", frame.state_source, "lines:", frame.assumed.lines,
    "art:", frame.assumed.art, "rate:", frame.timerate)
assert(frame.assumed.lines == true and frame.assumed.art == 3)
assert(frame.state_source == "一部実測")
frame:_apply_state_file("Seq,4\nFlagLines,false\n")
assert(frame.assumed.lines == true, "stale file rejected")

-- Tap on the lines button while connected (network will
-- fail fast to a dead host only when scheduled callbacks
-- run; we do not run them here). Since v0.3.7 a tap while
-- disconnected is rejected without changing assumed state,
-- which is exercised at the end of this file.
frame.connected = true
frame.remote_id = 1
frame:paintTo(bb, 0, 0)
local target
for _, b in ipairs(frame._buttons_cache) do
    if b.id == "lines" then target = b end
end
frame:onTap({ pos = { x = target.x + 5, y = target.y + 5 } })
print("after tap assumed lines:", frame.assumed.lines)
assert(frame.assumed.lines == false)

-- v0.3.0 diagnostics + v0.3.1 Japanese-defaults auto-apply
frame.remote_id = 1
frame.seq = 6
frame:_apply_state_file("Seq,6\nSkyCulture,modern\n"
    .. "FlagIsolateSelected,true\n")
assert(frame.sky_culture == "modern")
assert(frame.isolate_selected == true)
assert(frame.sky_apply_sent == true,
    "japanese defaults auto-applied once")
assert(frame.sky_missing_suspected == false)
-- Still modern on the next two readbacks: missing suspected,
-- and never resent.
frame.seq = 7
frame:_apply_state_file("Seq,7\nSkyCulture,modern\n"
    .. "FlagIsolateSelected,false\n")
assert(frame.sky_missing_suspected == false,
    "one readback is not enough")
frame.seq = 8
frame:_apply_state_file("Seq,8\nSkyCulture,modern\n"
    .. "FlagIsolateSelected,false\n")
assert(frame.sky_missing_suspected == true,
    "missing culture suspected after two readbacks")
for _, tab in ipairs({ "spring", "summer", "autumn",
        "winter" }) do
    frame.tab = tab
    frame:paintTo(bb, 0, 0)
    local seen = {}
    for _, b in ipairs(frame._buttons_cache) do
        seen[b.id] = b
        if b.id:match("^const_%a+_%d+$")
            or b.id:match("^ast_%a+_%d+$") then
            assert(not b.label:find("座", 1, true),
                tab .. " label without za: " .. b.label)
        end
    end
    assert(seen["lines"] and seen["labels"] and seen["art_0"]
        and seen["art_5"], tab .. " left switches")
    assert(seen["lines"].x < 100, tab .. " lines on left")
    assert(seen["const_" .. tab .. "_1"].x > 350,
        tab .. " constellations on right")
    assert(seen["star_" .. tab .. "_1"], tab .. " stars")
    -- v0.3.1: group kinds + markers distinguish the three
    assert(seen["const_" .. tab .. "_1"].kind
        == "constellation", tab .. " constellation kind")
    -- v0.3.2: no ＊/★ marks; groups separated by headings
    assert(seen["ast_" .. tab .. "_1"].kind == "asterism"
        and not seen["ast_" .. tab .. "_1"].label:find("＊", 1, true),
        tab .. " asterism without mark")
    assert(seen["star_" .. tab .. "_1"].kind == "star"
        and not seen["star_" .. tab .. "_1"].label:find("★", 1, true),
        tab .. " star without mark")
    -- Heading rows: height at least 1.4x font, and no overlap
    -- with the buttons below (v0.3.1 overlapped on device).
    local heads = frame._headings_cache
    assert(heads and #heads == 3, tab .. " three headings")
    for _, hd in ipairs(heads) do
        assert(hd.h >= hd.font * 1.4,
            tab .. " heading height " .. hd.h
                .. " vs font " .. hd.font)
        for _, b in ipairs(frame._buttons_cache) do
            local overlap = b.x < hd.x + hd.w
                and hd.x < b.x + b.w
                and b.y < hd.y + hd.h and hd.y < b.y + b.h
            assert(not overlap, tab .. " heading " .. hd.text
                .. " overlaps " .. b.id)
        end
        print(tab, "heading", hd.text, "h", hd.h,
            "font", hd.font, "ratio",
            string.format("%.2f", hd.h / hd.font))
    end
    -- v0.3.5: no refresh/close icons on seasonal tabs; the
    -- content extends into the freed bottom strip instead.
    assert(not seen["refresh"] and not seen["close"],
        tab .. " no refresh/close icons")
    local max_bottom = 0
    for _, b in ipairs(frame._buttons_cache) do
        max_bottom = math.max(max_bottom, b.y + b.h)
    end
    assert(max_bottom > 1000,
        tab .. " content uses bottom strip: " .. max_bottom)
    assert(seen["stars_" .. tab .. "_all"], tab .. " stars all")
    -- v0.3.3: one font size per grid group, tiers present
    local group_font = {}
    for _, b in ipairs(frame._buttons_cache) do
        if b.group then
            assert(b.font and b.font >= 12,
                tab .. " font assigned: " .. b.id)
            if group_font[b.group] then
                assert(group_font[b.group] == b.font,
                    tab .. " group " .. b.group
                        .. " font unified")
            else
                group_font[b.group] = b.font
            end
        end
    end
    assert(group_font.grid_const and group_font.grid_aster
        and group_font.grid_star and group_font.large
        and group_font.tab,
        tab .. " all groups present")
    print(tab, "fonts const/aster/star/large/tab:",
        group_font.grid_const, group_font.grid_aster,
        group_font.grid_star, group_font.large,
        group_font.tab)
    -- (close icon: general/settings only since v0.3.5)
    -- v0.3.4: heading font equals its grid group font, and
    -- the star heading is plain 恒星
    for _, hd in ipairs(heads) do
        assert(hd.font == group_font[hd.group],
            tab .. " heading font = group font: " .. hd.text)
    end
    assert(heads[3].text == "恒星", tab .. " star heading")
    print(tab, "seasonal layout ok")
end
frame.tab = "general"
frame.general_page = 1
frame:paintTo(bb, 0, 0)
local gseen = {}
for _, b in ipairs(frame._buttons_cache) do gseen[b.id] = b end
assert(gseen["light_pollution"] and gseen["tg_solar_show"]
    and gseen["solar_off"] and gseen["light_pollution_off"],
    "general light/solar buttons incl. light-pollution OFF")
assert(gseen["close"].kind == "close_icon"
    and gseen["close"].w < 200, "general close icon")
do
    local gf = {}
    for _, b in ipairs(frame._buttons_cache) do
        if b.group then
            if gf[b.group] then
                assert(gf[b.group] == b.font,
                    "general group font unified: " .. b.group)
            else gf[b.group] = b.font end
        end
    end
    print("general fonts large/grid/bottom/tab:",
        gf.large, gf.grid_general, gf.bottom, gf.tab)
    assert(gf.large > gf.grid_general,
        "large tier above grid tier")
end
frame.tab = "objects"
frame:paintTo(bb, 0, 0)
local oseen = {}
for _, b in ipairs(frame._buttons_cache) do oseen[b.id] = b end
assert(not oseen["refresh"] and not oseen["close"],
    "objects no refresh/close icons")
-- v0.3.5: top-line vertical centres coincide numerically
local m = frame._status_metrics
assert(m, "status metrics exposed")
for _, k in ipairs({ "left_centre", "clock_centre",
        "icon_centre", "pct_centre" }) do
    assert(math.abs(m[k] - m.centre_y) <= 1,
        k .. " aligned: " .. m[k] .. " vs " .. m.centre_y)
end
assert(m.left_y == m.clock_y, "left/clock baseline aligned")
print("status centres left/clock/icon/pct:",
    m.left_centre, m.clock_centre, m.icon_centre,
    m.pct_centre, "centre", m.centre_y)
frame.tab = "settings"
frame:paintTo(bb, 0, 0)
local sseen = {}
for _, b in ipairs(frame._buttons_cache) do sseen[b.id] = b end
assert(not sseen["update_url"],
    "update URL setting removed")
assert(not sseen["sky_culture_jp"],
    "manual sky-culture switch button removed")
-- v0.3.4: settings left, status panel right
local sp = frame._status_panel_cache
assert(sp and sp.x > 800 and #sp.rows >= 9,
    "settings status panel on right")
assert(sseen["refresh"].kind == "icon"
    and sseen["close"].kind == "close_icon",
    "settings keeps refresh/close icons")
-- v0.3.5: smaller panel text + IP rows
assert(sp.row_font < 30 and sp.head_font < 30,
    "status panel text smaller")
local rowmap = {}
for _, row in ipairs(sp.rows) do rowmap[row[1]] = row[2] end
assert(rowmap["ホストIP"] == "192.168.0.10", "host IP row")
assert(rowmap["Kindle IP"] ~= nil, "kindle IP row")
print("panel fonts head/row:", sp.head_font, sp.row_font,
    "hostIP", rowmap["ホストIP"],
    "kindleIP", rowmap["Kindle IP"])
assert(sp.warning, "status panel warning present")
for _, b in ipairs(frame._buttons_cache) do
    if b.id:sub(1, 4) ~= "tab_" and b.id ~= "refresh"
        and b.id ~= "close" then
        assert(b.x + b.w <= sp.divider_x,
            "settings button on left: " .. b.id)
    end
end
-- v0.3.6: help button on settings, full-screen help
assert(sseen["help"], "help button on settings")
frame.show_help = true
frame:paintTo(bb, 0, 0)
local hseen = {}
for _, b in ipairs(frame._buttons_cache) do hseen[b.id] = b end
assert(hseen["help_back"], "help back button")
assert(#frame._buttons_cache == 1, "help is full-screen")
frame.show_help = false
frame:paintTo(bb, 0, 0)
print("warning:", sp.warning)
print("status rows:", #sp.rows, sp.rows[6][1], sp.rows[6][2])
frame.tab = "general"

-- v0.3.7: disconnect -> single short probe -> exponential
-- backoff -> reconnect; taps while disconnected send
-- nothing and do not change assumed state.
local Client = require("isc_client")
local calls = {}
Client.new_remote_id = function(_, _, timeout)
    calls[#calls + 1] = { "id", timeout }
    return nil, "timeout"
end
Client.status = function(_, _, timeout)
    calls[#calls + 1] = { "status", timeout }
    return nil, "timeout"
end
Client.direct = function()
    calls[#calls + 1] = { "direct" }
    return nil, "timeout"
end
Client.state_file = function()
    calls[#calls + 1] = { "file" }
    return nil, "timeout"
end
frame.connected = false
frame.remote_id = 1
frame.fail_streak = 0
frame:_refresh_state()
assert(#calls == 1 and calls[1][1] == "id"
    and calls[1][2] == 1,
    "disconnected poll is one 1s probe only")
assert(not frame.connected and frame.fail_streak == 1,
    "probe failure counted")
assert(frame:_poll_delay() == 5, "backoff streak1 = 5s")
frame:_refresh_state()
assert(frame.fail_streak == 2
    and frame:_poll_delay() == 10, "backoff streak2 = 10s")
frame:_refresh_state()
assert(frame:_poll_delay() == 20, "backoff streak3 = 20s")
frame:_refresh_state()
assert(frame:_poll_delay() == 30, "backoff capped at 30s")
local ncalls = #calls
local lines_before = frame.assumed.lines
frame:_action("lines")
assert(#calls == ncalls,
    "tap while disconnected sends nothing")
assert(frame.assumed.lines == lines_before,
    "tap while disconnected keeps assumed state")
-- Reconnect: probe succeeds, connect-time work runs once,
-- full refresh restores measured state and normal polling.
Client.new_remote_id = function() return 1 end
Client.status = function()
    return '{"local":"2026-12-17T20:00:00","timerate":0}'
end
Client.direct = function() return "ok" end
Client.state_file = function(_, _, name)
    if name:find("starLabels") then
        return "Vega.ja,11\n"
    end
    return "Seq," .. frame.seq
        .. "\nFlagLines,true\nFlagLabels,false"
        .. "\nFlagBoundaries,false\nFlagArt,false"
        .. "\nSkyCulture,japanese_misato-art"
        .. "\nFlagIsolateSelected,false\n"
end
frame:_refresh_state()
assert(frame.connected and frame.fail_streak == 0,
    "reconnect restores connected state")
assert(frame:_poll_delay() == 5,
    "reconnect restores normal poll interval")
assert(frame.assumed.lines == true,
    "reconnect refresh applies measured state")
assert(frame.star_label_ids
    and frame.star_label_ids["Vega.ja"] == 11,
    "reconnect refetches star labels")
-- Disconnect during a connected poll: status failure must
-- abort the cycle (no direct/state-file attempts).
local direct_calls = 0
Client.direct = function()
    direct_calls = direct_calls + 1
    return "ok"
end
Client.status = function() return nil, "timeout" end
frame:_refresh_state()
assert(not frame.connected and direct_calls == 0,
    "status failure aborts poll cycle")
assert(frame.fail_streak == 1, "disconnect starts backoff")
frame.fail_streak = 3
frame:_restart_poll()
assert(scheduled[#scheduled].delay == 20,
    "poll timer armed with backoff delay")
frame.tab = "settings"
frame:paintTo(bb, 0, 0)
local rmap = {}
for _, row in ipairs(frame._status_panel_cache.rows) do
    rmap[row[1]] = row[2]
end
assert(rmap["再接続"] and rmap["再接続"]:find("20"),
    "settings panel shows reconnect interval")
print("disconnect/backoff/reconnect transition ok")

frame:close()
print("rotation after close:", screen:getRotationMode())
assert(screen:getRotationMode() == 0)
print("mock smoke passed")
