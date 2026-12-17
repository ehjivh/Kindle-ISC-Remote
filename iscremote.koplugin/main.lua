--[[--
Kindle ISC Remote -- handheld remote for Interstellar Console.
Copyright (C) 2026 Tatsuki Yonezawa
License: GNU General Public License version 3 (see LICENSE).

Landscape (D-01), dark by default. Talks to Stellarium Remote
Control (8090) and the ISC Info Server (8091) on the LAN; no
authentication (decided 2026-12-17), LAN use only. ISC files and
settings are never modified (D-02): constellation flag state is
queried with a direct script that writes a result file which is
then fetched from 8091.

@module koplugin.ISCRemote
--]]--

local Blitbuffer = require("ffi/blitbuffer")
local DataStorage = require("datastorage")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local ConfirmBox = require("ui/widget/confirmbox")
local InfoMessage = require("ui/widget/infomessage")
local InputContainer = require("ui/widget/container/inputcontainer")
local InputDialog = require("ui/widget/inputdialog")
local LuaSettings = require("luasettings")
local PluginShare = require("pluginshare")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local logger = require("logger")
local _ = require("gettext")

-- Internal modules must be required while main.lua loads: the plugin
-- folder is only on package.path during that window. Module names
-- carry the iscremote_ prefix because package.loaded is shared
-- across plugins: a plain "logic" collides with astroframe's
-- logic.lua and whichever loads first wins (seen on device
-- 2026-12-17: black screen, format_display/RATES nil).
local Logic = require("iscremote_logic")
local Commands = require("iscremote_commands")
local Client = require("isc_client")
local Data = require("iscremote_data")

local Screen = Device.screen
local VERSION = "0.3.7"
local UPDATE_REPO = "ehjivh/Kindle-ISC-Remote"

-- Communication timeouts (v0.3.7). All HTTP here is
-- synchronous, so every timeout is time the UI cannot react.
-- Probes (status, reconnect, state file) get 1s: a live LAN
-- host answers in milliseconds. Commands get 2s. Before
-- v0.3.7 every request used 3s and a disconnected poll still
-- tried status + direct in sequence (up to ~6s blocked per
-- 5s cycle), which made the whole UI crawl once the link
-- dropped.
local PROBE_TIMEOUT = 1
local OP_TIMEOUT = 2

-- Type scale (v0.3.3, astroframe-inspired): one nominal size
-- per tier, used on every screen. Buttons in the same grid
-- group share one computed size (see _assign_group_fonts), so
-- labels in a grid no longer vary button by button as they did
-- when each label was shrunk individually (device screenshots
-- 2026-12-17). Hierarchy is three steps: large switches, grid
-- buttons, headings; status/tab/bottom/setting sit alongside.
local TYPE = {
    status = 32,
    tab = 34,
    large = 36,
    grid = 30,
    heading = 30, -- same as grid buttons (v0.3.4)
    setting = 30,
    panel_head = 26, -- settings status panel (v0.3.5:
    panel = 24,      -- smaller than setting rows, more rows)
    bottom = 34,
}

local DEFAULTS = {
    hosts = {}, -- { {name=, host=, port_stel=8090, port_info=8091}, ... }
    active_host = 1,
    theme = "dark", -- "dark" or "light"
    rotation = "clockwise", -- landscape direction
    poll_interval = 5, -- seconds
    frontlight = 2, -- intensity while open; restored on close
}

--------------------------------------------------------------------------
-- Settings
--------------------------------------------------------------------------

local Settings = {}
Settings.__index = Settings

function Settings:new()
    local o = {
        store = LuaSettings:open(
            DataStorage:getSettingsDir() .. "/iscremote.lua"),
        data = {},
    }
    setmetatable(o, self)
    for k, v in pairs(DEFAULTS) do
        local saved = o.store:readSetting(k)
        o.data[k] = saved ~= nil and saved or v
    end
    if type(o.data.hosts) ~= "table" then o.data.hosts = {} end
    return o
end

function Settings:get(key)
    return self.data[key]
end

function Settings:set(key, value)
    self.data[key] = value
    self.store:saveSetting(key, value)
    self.store:flush()
end

function Settings:active()
    local hosts = self.data.hosts
    local i = self.data.active_host or 1
    if hosts[i] then return hosts[i], i end
    if hosts[1] then return hosts[1], 1 end
    return nil
end

--------------------------------------------------------------------------
-- Drawing helpers (adapted from astroframe)
--------------------------------------------------------------------------

local GRAY = Blitbuffer.COLOR_GRAY or Blitbuffer.COLOR_DARK_GRAY
    or Blitbuffer.COLOR_BLACK
local LIGHT_GRAY = Blitbuffer.COLOR_LIGHT_GRAY or GRAY
local DARK_GRAY = Blitbuffer.COLOR_DARK_GRAY or GRAY

local function draw_text(bb, text, x, y, size, bold, color)
    local face = Font:getFace(bold and "tfont" or "cfont", size)
    local w = TextWidget:new{ text = text, face = face, fgcolor = color }
    local dimen = w:getSize()
    w:paintTo(bb, x, y)
    if w.free then w:free() end
    return dimen
end

local function draw_centered_fit(bb, text, cx, cy, max_w, size, bold,
        color, max_h)
    while size > 8 do
        local face = Font:getFace(bold and "tfont" or "cfont", size)
        local w = TextWidget:new{
            text = text, face = face, fgcolor = color }
        local dimen = w:getSize()
        -- Fit height as well as width: seasonal-grid buttons are
        -- short, and width-only fitting clipped glyphs on device
        -- (v0.3.1 screenshots).
        if dimen.w <= max_w
            and (not max_h or dimen.h <= max_h) then
            -- TextWidget height includes descender padding, so
            -- glyphs sit low in the box (seen on device
            -- 2026-12-17, seasonal grid labels). Shift up by
            -- ~7% of the text height for optical centring.
            local lift = math.max(2, math.floor(dimen.h * 0.07))
            w:paintTo(bb, math.floor(cx - dimen.w / 2),
                math.floor(cy - dimen.h / 2) - lift)
            if w.free then w:free() end
            return
        end
        if w.free then w:free() end
        size = math.floor(size * 0.9)
    end
end

local function measure_text(text, size, bold)
    local face = Font:getFace(bold and "tfont" or "cfont", size)
    local w = TextWidget:new{ text = text, face = face }
    local dimen = w:getSize()
    if w.free then w:free() end
    return dimen
end

local function battery_info()
    local ok, capacity, charging = pcall(function()
        local powerd = Device:getPowerDevice()
        return powerd:getCapacity(), powerd:isCharging()
    end)
    if not ok or capacity == nil then return nil, false end
    return capacity, charging
end

local function shell_output(cmd)
    local ok, out = pcall(function()
        local pipe = io.popen(cmd .. " 2>/dev/null")
        if not pipe then return nil end
        local text = pipe:read("*a")
        pipe:close()
        return text
    end)
    if not ok or not out then return nil end
    out = out:gsub("%s+$", "")
    if out == "" then return nil end
    return out
end

-- Kindle's own IPv4 (first non-loopback), astroframe方式.
-- Cached briefly; nil when it cannot be determined, and the
-- settings panel then shows 不明 rather than guessing.
local kindle_ip_cache, kindle_ip_at = nil, 0
local function kindle_ip()
    local now = os.time()
    if now - kindle_ip_at < 10 then return kindle_ip_cache end
    kindle_ip_at = now
    kindle_ip_cache = nil
    local out = shell_output("ip -4 addr show")
        or shell_output("ifconfig")
    if out then
        for addr in out:gmatch("inet%s+addr:(%d+%.%d+%.%d+%.%d+)") do
            if addr ~= "127.0.0.1" then
                kindle_ip_cache = addr
                break
            end
        end
        if not kindle_ip_cache then
            for addr in out:gmatch("inet%s+(%d+%.%d+%.%d+%.%d+)") do
                if addr ~= "127.0.0.1" then
                    kindle_ip_cache = addr
                    break
                end
            end
        end
    end
    return kindle_ip_cache
end

--------------------------------------------------------------------------
-- Frame
--------------------------------------------------------------------------

local Frame = InputContainer:extend{
    name = "iscremote_frame",
    settings = nil,
    on_close = nil,
}

function Frame:init()
    self.dimen = Geom:new{
        x = 0, y = 0,
        w = Screen:getWidth(), h = Screen:getHeight(),
    }
    self.tab = "general"
    self.show_help = false
    self.general_page = 1
    self.closed = false
    self.timers = {}
    self.pressed = nil
    self.remote_id = nil
    self.connected = false
    self.conn_msg = "未接続"
    -- Consecutive communication failures; drives the
    -- reconnect backoff (Logic.poll_delay). Reset on any
    -- successful cycle.
    self.fail_streak = 0
    self.poll_timer = nil
    self.datetime = nil -- Stellarium local datetime table
    self.timerate = nil
    self.prev_rate = 1
    self.seq = 0
    self.poll_count = 0
    -- Assumed constellation state; measured values override these
    -- when the getters work. state_measured tracks which items are
    -- currently backed by a real readback.
    self.assumed = { lines = false, labels = false,
        boundaries = false, art = 0 }
    self.measured = {}
    self.state_source = "想定"
    -- Extended display flags (general/objects tabs). Values are
    -- assumed until a state readback confirms them; the readback
    -- only covers the items in _apply_state_file.
    self.ext = {
        atmosphere = false, fog = false, landscape = false,
        cardinal = false, star_labels = false,
        star_labels_amount = 1.0, milkyway = 0,
        grid_az = false, grid_ecl = false, grid_eq = false,
        aster_labels = false,
        solar_show = false, solar_labels = false, orbits = false,
        planet_scale = 1, dso_show = false, dso_catalog = 0,
        dso_hints = 0, dso_labels = 0,
        light_pollution = false,
    }
    -- Diagnostics shown only on the settings tab (v0.3.0): the
    -- top bar keeps just datetime, rate and battery.
    self.sky_culture = nil
    self.isolate_selected = nil
    -- Japanese defaults auto-apply state (v0.3.1): sent at most
    -- once per connection, then verified by later readbacks.
    self.sky_apply_sent = false
    self.sky_verify_readbacks = 0
    self.sky_missing_suspected = false
    -- Star label ids from 8091 _tmp_starLabels.isc.txt, fetched
    -- on connect; assumed selection per star name.
    self.star_label_ids = nil
    self.star_selected = {}
    -- Assumed individual selection (no readback known).
    self.selected = {} -- native name -> true
    self.aster_selected = {} -- asterism name -> true

    self:registerTouchZones({
        {
            id = "iscremote_tap",
            ges = "tap",
            screen_zone = { ratio_x = 0, ratio_y = 0,
                ratio_w = 1, ratio_h = 1 },
            handler = function(ges) return self:onTap(ges) end,
        },
    })

    self:_start_keep_awake()
    self:_dim_frontlight()
    if not self.settings:active() then
        self.tab = "settings"
        self.conn_msg = "ホスト未登録"
    else
        UIManager:scheduleIn(0.3, function()
            if not self.closed then self:_connect() end
        end)
    end
    self:_schedule_poll()
end

function Frame:_theme()
    if self.settings:get("theme") == "light" then
        return { bg = Blitbuffer.COLOR_WHITE,
            fg = Blitbuffer.COLOR_BLACK,
            sub = Blitbuffer.COLOR_BLACK,
            line = GRAY, active_bg = Blitbuffer.COLOR_BLACK,
            active_fg = Blitbuffer.COLOR_WHITE }
    end
    return { bg = Blitbuffer.COLOR_BLACK,
        fg = Blitbuffer.COLOR_WHITE, sub = LIGHT_GRAY,
        line = DARK_GRAY, active_bg = Blitbuffer.COLOR_WHITE,
        active_fg = Blitbuffer.COLOR_BLACK }
end

--------------------------------------------------------------------------
-- Keep-awake and frontlight (balanced: restored on close)
--------------------------------------------------------------------------

function Frame:_start_keep_awake()
    self._prev_pause_auto_suspend = PluginShare.pause_auto_suspend
    self._prev_keepalive = PluginShare.keepalive
    PluginShare.pause_auto_suspend = true
    PluginShare.keepalive = true
    if Device:isKindle() then
        os.execute(
            "lipc-set-prop com.lab126.powerd preventScreenSaver 1")
    end
    self._keep_awake = true
end

function Frame:_stop_keep_awake()
    if not self._keep_awake then return end
    self._keep_awake = false
    PluginShare.pause_auto_suspend = self._prev_pause_auto_suspend
    PluginShare.keepalive = self._prev_keepalive
    if Device:isKindle() then
        os.execute(
            "lipc-set-prop com.lab126.powerd preventScreenSaver 0")
    end
end

function Frame:_dim_frontlight()
    local ok, powerd = pcall(function()
        return Device:getPowerDevice()
    end)
    if not ok or not powerd or not powerd.setIntensity then return end
    local ok2, cur = pcall(function()
        if powerd.frontlightIntensity then
            return powerd:frontlightIntensity()
        end
        return powerd.fl_intensity
    end)
    local target = self.settings:get("frontlight") or 2
    if ok2 and cur and cur > target then
        self._saved_intensity = cur
        pcall(function() powerd:setIntensity(target) end)
    end
end

function Frame:_restore_frontlight()
    if self._saved_intensity == nil then return end
    local saved = self._saved_intensity
    self._saved_intensity = nil
    pcall(function()
        Device:getPowerDevice():setIntensity(saved)
    end)
end

function Frame:_schedule(delay, fn)
    local task
    task = function()
        self.timers[task] = nil
        if not self.closed then fn() end
    end
    self.timers[task] = true
    UIManager:scheduleIn(delay, task)
    return task
end

function Frame:_cancel_timers()
    for task in pairs(self.timers) do
        UIManager:unschedule(task)
    end
    self.timers = {}
end

function Frame:_poll_delay()
    return Logic.poll_delay(
        self.settings:get("poll_interval") or 5,
        self.fail_streak)
end

function Frame:_schedule_poll()
    if self.poll_timer then return end
    self.poll_timer = self:_schedule(self:_poll_delay(),
        function()
            self.poll_timer = nil
            if self.settings:active() then
                self:_refresh_state()
            end
            self:_schedule_poll()
        end)
end

-- Re-arm the poll timer so a changed fail_streak (disconnect
-- detected by a send, manual refresh, host switch) takes
-- effect immediately instead of after the old interval.
function Frame:_restart_poll()
    if self.poll_timer then
        UIManager:unschedule(self.poll_timer)
        self.timers[self.poll_timer] = nil
        self.poll_timer = nil
    end
    if not self.closed then self:_schedule_poll() end
end

function Frame:close()
    if self.closed then return end
    self.closed = true
    self.poll_timer = nil
    self:_cancel_timers()
    self:_restore_frontlight()
    self:_stop_keep_awake()
    UIManager:close(self)
    if self.on_close then self.on_close() end
end

function Frame:onCloseWidget()
    self.closed = true
    self.poll_timer = nil
    self:_cancel_timers()
    self:_restore_frontlight()
    self:_stop_keep_awake()
end

--------------------------------------------------------------------------
-- Connection and state
--------------------------------------------------------------------------

function Frame:_host()
    return self.settings:active()
end

-- An HTTP error status means the host answered; only a
-- transport failure (timeout, refused, unreachable) counts
-- as a disconnect. In particular a 404 for the state file
-- just means Stellarium has not written it yet.
local function is_transport_error(err)
    if err == nil then return false end
    return tostring(err):match("^HTTP %d") == nil
end

function Frame:_mark_disconnected(msg)
    self.connected = false
    self.conn_msg = msg
    self.fail_streak = self.fail_streak + 1
    if not self.closed then
        UIManager:setDirty(self, "ui")
    end
end

function Frame:_reset_sky_diagnostics()
    -- A new connection may apply the Japanese defaults once
    -- again; stale diagnostics from another host must not
    -- trigger or mask that.
    self.sky_culture = nil
    self.isolate_selected = nil
    self.sky_apply_sent = false
    self.sky_verify_readbacks = 0
    self.sky_missing_suspected = false
end

-- One lightweight reconnect probe (v0.3.7): a single
-- new_remote_id request with the short probe timeout. This
-- also re-registers after an iscserv restart (registrations
-- are cleared then; the same IP gets the same ID back).
-- On failure nothing else is attempted this cycle and the
-- caller backs off. On success the connect-time work runs
-- once: diagnostics reset, star label fetch, full state
-- refresh (which may still find 8090 down and disconnect
-- again, with backoff).
function Frame:_try_reconnect()
    local host = self:_host()
    if not host then
        self.connected = false
        self.conn_msg = "ホスト未登録"
        UIManager:setDirty(self, "ui")
        return false
    end
    local id, err = Client.new_remote_id(host.host,
        host.port_info, PROBE_TIMEOUT)
    if not id then
        if err == "exceeded" then
            self.remote_id = nil
            self:_mark_disconnected("リモート9台超過")
        else
            self:_mark_disconnected("未接続（8091不通）")
            logger.warn("iscremote reconnect probe failed:",
                err)
        end
        return false
    end
    self.remote_id = id
    self.connected = true
    self.conn_msg = "接続中"
    self.fail_streak = 0
    self:_reset_sky_diagnostics()
    UIManager:setDirty(self, "ui")
    self:_fetch_star_labels()
    self:_refresh_connected()
    return self.connected
end

-- Explicit connect (startup, host switch/add, manual
-- refresh, back from settings): probe immediately,
-- ignoring the current backoff, then re-arm polling with
-- whatever interval the result implies.
function Frame:_connect()
    self.fail_streak = 0
    self:_try_reconnect()
    self:_restart_poll()
end

-- Star label ids are generated on the host at startup / mode
-- switch (ISC initialize_star_labels); the Kindle only reads
-- them, never recreates labels.
function Frame:_fetch_star_labels()
    local host = self:_host()
    if not host then return false end
    local text = Client.state_file(host.host, host.port_info,
        "_tmp_starLabels.isc.txt", PROBE_TIMEOUT)
    if not text then
        logger.warn("iscremote star labels fetch failed")
        return false
    end
    local ids = Logic.parse_star_labels(text)
    if next(ids) == nil then
        logger.warn("iscremote star labels empty")
        return false
    end
    self.star_label_ids = ids
    return true
end

-- Poll entry point. While disconnected this is only the
-- single reconnect probe above; the backoff interval is
-- applied by _schedule_poll from fail_streak. While
-- connected it is the full state refresh.
function Frame:_refresh_state()
    if not self:_host() then return end
    if not self.connected or not self.remote_id then
        local ok, err = pcall(self._try_reconnect, self)
        if not ok then
            logger.warn("iscremote reconnect failed:", err)
            self:_mark_disconnected("未接続")
        end
        return
    end
    self:_refresh_connected()
end

-- Fetch status (8090) and constellation flags (direct +
-- 8091). The first transport failure aborts the cycle:
-- before v0.3.7 the remaining requests were still attempted
-- with 3s timeouts each, so a dropped link blocked the UI
-- for most of every poll cycle. Nothing here may raise.
function Frame:_refresh_connected()
    local host = self:_host()
    if not host then return end
    local ok, err = pcall(function()
        local body, serr = Client.status(host.host,
            host.port_stel, PROBE_TIMEOUT)
        if not body then
            if is_transport_error(serr) then
                self:_mark_disconnected("未接続（8090不通）")
            end
            return
        end
        local st = Logic.parse_status(body)
        if st.datetime then self.datetime = st.datetime end
        if st.timerate ~= nil then
            self.timerate = st.timerate
            if st.timerate ~= 0 then
                self.prev_rate = st.timerate
            end
        end
        self.connected = true
        self.conn_msg = "接続中"
        self.fail_streak = 0
        if self.remote_id then
            self.seq = self.seq + 1
            local sent, derr = Client.direct(host.host,
                host.port_stel,
                Commands.state_query(self.remote_id, self.seq),
                OP_TIMEOUT)
            if not sent then
                if is_transport_error(derr) then
                    self:_mark_disconnected(
                        "未接続（8090不通）")
                end
                return
            end
            local text, ferr = Client.state_file(host.host,
                host.port_info,
                Commands.state_filename(self.remote_id),
                PROBE_TIMEOUT)
            if text then
                self:_apply_state_file(text)
            elseif is_transport_error(ferr) then
                -- 8090 answered but 8091 did not: treat as
                -- disconnected so the probe/backoff path
                -- takes over instead of paying this timeout
                -- every cycle. An HTTP error (file not
                -- written yet) is not a disconnect.
                self:_mark_disconnected("未接続（8091不通）")
                return
            end
        end
    end)
    if not ok then
        logger.warn("iscremote refresh failed:", err)
    end
    if not self.closed then
        -- Periodic full refresh clears e-ink ghosting from
        -- partial updates and dialogs (seen on device
        -- 2026-12-17); every 12th refresh is about a minute.
        self.poll_count = self.poll_count + 1
        if self.poll_count % 12 == 0 then
            UIManager:setDirty(self, "full")
        else
            UIManager:setDirty(self, "ui")
        end
    end
end

function Frame:_apply_state_file(text)
    local st = Logic.parse_state_file(text)
    if tonumber(st.Seq) ~= self.seq then
        -- Stale file from an earlier query; do not trust it.
        logger.warn("iscremote state file seq mismatch",
            st.Seq, self.seq)
        return
    end
    local measured_any = false
    local function apply(key, field)
        local v = Logic.to_bool(st[key])
        if v ~= nil then
            self.assumed[field] = v
            self.measured[field] = true
            measured_any = true
        else
            self.measured[field] = false
        end
    end
    apply("FlagLines", "lines")
    apply("FlagLabels", "labels")
    apply("FlagBoundaries", "boundaries")
    local art_on = Logic.to_bool(st.FlagArt)
    if art_on == false then
        self.assumed.art = 0
        self.measured.art = true
        measured_any = true
    elseif art_on == true then
        local level = Logic.art_level(st.ArtIntensity)
        if level and level > 0 then
            self.assumed.art = level
            self.measured.art = true
            measured_any = true
        else
            self.measured.art = false
        end
    else
        self.measured.art = false
    end
    local land = Logic.to_bool(st.FlagLandscape)
    if land ~= nil then self.ext.landscape = land end
    local mw = tonumber(st.MilkyWayIntensity)
    if mw ~= nil then self.ext.milkyway = mw end
    local sla = tonumber(st.StarLabelsAmount)
    if sla ~= nil then
        self.ext.star_labels = sla > 0
        if sla > 0 then self.ext.star_labels_amount = sla end
    end
    local sola = tonumber(st.SolarLabelsAmount)
    if sola ~= nil then self.ext.solar_labels = sola > 0 end
    local ps = tonumber(st.PlanetScale)
    if ps ~= nil then self.ext.planet_scale = ps end
    local dh = tonumber(st.DsoHintsAmount)
    if dh ~= nil then self.ext.dso_hints = dh end
    local dl = tonumber(st.DsoLabelsAmount)
    if dl ~= nil then self.ext.dso_labels = dl end
    if st.SkyCulture and st.SkyCulture ~= "unknown"
        and st.SkyCulture ~= "" then
        self.sky_culture = st.SkyCulture
    end
    local iso = Logic.to_bool(st.FlagIsolateSelected)
    if iso ~= nil then self.isolate_selected = iso end
    local rate = tonumber(st.TimeRate)
    if rate ~= nil then
        self.timerate = rate
        if rate ~= 0 then self.prev_rate = rate end
    end
    -- "実測" only when every constellation item was read back.
    if measured_any and self.measured.lines and self.measured.labels
        and self.measured.boundaries and self.measured.art then
        self.state_source = "実測"
    elseif measured_any then
        self.state_source = "一部実測"
    else
        self.state_source = "想定"
    end
    self:_maybe_apply_japanese_defaults()
end

-- Japanese sky culture is the default (v0.3.1): when the first
-- readback of a connection shows another sky culture or
-- isolate-selected on, apply the ISC initialization defaults
-- once. Never resent on later polls (setSkyCulture is costly);
-- if repeated readbacks still show another culture, the
-- settings tab reports that japanese_misato-art may not be
-- installed on the host.
function Frame:_maybe_apply_japanese_defaults()
    if not self.remote_id or not self:_host() then return end
    if self.sky_apply_sent then
        if self.sky_culture == Logic.JAPANESE_SKY_CULTURE then
            self.sky_missing_suspected = false
        elseif self.sky_culture ~= nil then
            self.sky_verify_readbacks =
                self.sky_verify_readbacks + 1
            self.sky_missing_suspected =
                Logic.sky_culture_missing_suspected(
                    self.sky_culture, true,
                    self.sky_verify_readbacks)
        end
        return
    end
    if Logic.japanese_defaults_needed(self.sky_culture,
            self.isolate_selected, false) then
        self.sky_apply_sent = true
        self.sky_verify_readbacks = 0
        logger.warn("iscremote applying Japanese defaults,",
            "sky culture was", self.sky_culture,
            "isolate", self.isolate_selected)
        self:_send(Commands.apply_japanese_defaults())
    end
end

-- Send one whitelisted command, then re-read the state. The tapped
-- button is inverted first and the blocking request runs after a
-- short delay so the inversion actually paints.
-- While disconnected a tap must not queue a long connection
-- wait (v0.3.7): reject immediately as not sent, without
-- applying the assumed-state update, so the display keeps
-- showing the last known state. Returns true when rejected.
function Frame:_reject_if_disconnected()
    if self.connected and self.remote_id then
        return false
    end
    self.pressed = nil
    UIManager:show(InfoMessage:new{
        text = "未接続のため送信していません。\n"
            .. "再接続後に操作してください。",
        timeout = 2,
    })
    UIManager:setDirty(self, "ui")
    return true
end

function Frame:_send(code, assumed_update)
    local host = self:_host()
    if not host then
        UIManager:show(InfoMessage:new{
            text = "ホストが登録されていません。設定から追加してください。",
        })
        return
    end
    if self:_reject_if_disconnected() then return end
    if assumed_update then
        assumed_update()
    end
    UIManager:setDirty(self, "ui")
    self:_schedule(0.15, function()
        local body, err = Client.direct(host.host,
            host.port_stel, code, OP_TIMEOUT)
        self.pressed = nil
        if not body then
            self:_mark_disconnected("送信失敗（未接続）")
            self:_restart_poll()
            logger.warn("iscremote direct failed:", err)
            UIManager:show(InfoMessage:new{
                text = "送信に失敗しました\n" .. tostring(err),
                timeout = 3,
            })
            UIManager:setDirty(self, "ui")
            return
        end
        self:_schedule(0.3, function() self:_refresh_state() end)
        UIManager:setDirty(self, "ui")
    end)
end

-- Send a list of steps ({direct=code} / {run=filename})
-- sequentially in one blocking batch, then re-read the state.
function Frame:_send_steps(steps, assumed_update)
    local host = self:_host()
    if not host then
        UIManager:show(InfoMessage:new{
            text = "ホストが登録されていません。設定から追加してください。",
        })
        return
    end
    if not steps or #steps == 0 then return end
    if self:_reject_if_disconnected() then return end
    if assumed_update then assumed_update() end
    UIManager:setDirty(self, "ui")
    self:_schedule(0.15, function()
        local failed = nil
        for _, step in ipairs(steps) do
            local body, err
            if step.run then
                body, err = Client.run_script(
                    host.host, host.port_stel, step.run,
                    OP_TIMEOUT)
            else
                body, err = Client.direct(
                    host.host, host.port_stel, step.direct,
                    OP_TIMEOUT)
            end
            if not body then
                failed = err
                break
            end
        end
        self.pressed = nil
        if failed then
            self:_mark_disconnected("送信失敗（未接続）")
            self:_restart_poll()
            logger.warn("iscremote step failed:", failed)
            UIManager:show(InfoMessage:new{
                text = "送信に失敗しました\n"
                    .. tostring(failed),
                timeout = 3,
            })
            UIManager:setDirty(self, "ui")
            return
        end
        self:_schedule(0.3, function()
            self:_refresh_state()
        end)
        UIManager:setDirty(self, "ui")
    end)
end

function Frame:_const_selected(c)
    for _, name in ipairs(c.names) do
        if not self.selected[name] then return false end
    end
    return true
end

--------------------------------------------------------------------------
-- Actions
--------------------------------------------------------------------------

function Frame:_action(id)
    local a = self.assumed
    if id == "lines" then
        local target = not a.lines
        self:_send(Commands.lines(target),
            function() a.lines = target end)
    elseif id == "labels" then
        local target = not a.labels
        self:_send(Commands.labels(target),
            function() a.labels = target end)
    elseif id == "boundaries" then
        local target = not a.boundaries
        self:_send(Commands.boundaries(target),
            function() a.boundaries = target end)
    elseif id:sub(1, 4) == "art_" then
        local level = tonumber(id:sub(5)) or 0
        self:_send(Commands.art(level),
            function() a.art = level end)
    elseif id == "stop_resume" then
        if self.timerate == 0 then
            local rate = self.prev_rate ~= 0 and self.prev_rate or 1
            self:_send(Commands.timerate(rate), function()
                self.timerate = rate
            end)
        else
            if self.timerate then self.prev_rate = self.timerate end
            self:_send(Commands.timerate(0), function()
                self.timerate = 0
            end)
        end
    elseif id:sub(1, 5) == "rate_" then
        local rate = tonumber(id:sub(6))
        if rate then
            self:_send(Commands.timerate(rate), function()
                self.timerate = rate
                self.prev_rate = rate
            end)
        end
    elseif id:sub(1, 6) == "shift_" then
        local delta = tonumber(id:sub(7))
        if delta then
            self:_shift(delta)
        end
    elseif id == "tonight20" then
        -- That day's 20:00; the rate is left unchanged (D-05).
        local base = self.datetime or os.date("*t")
        local target = Logic.tonight20(base)
        self:_send(Commands.set_date(Logic.format_iso(target)),
            function() self.datetime = target end)
    elseif id == "now" then
        -- Kindle clock as "now"; the rate is left unchanged (D-05).
        local target = os.date("*t")
        self:_send(Commands.set_date(Logic.format_iso(target)),
            function() self.datetime = target end)
    elseif id:sub(1, 4) == "tab_" then
        self.tab = id:sub(5)
        UIManager:setDirty(self, "full")
        if not self.remote_id and self:_host() then
            self:_connect()
        end
    elseif id == "general_page" then
        self.general_page = self.general_page == 1 and 2 or 1
        UIManager:setDirty(self, "full")
    elseif id == "light_pollution" then
        local target = not self.ext.light_pollution
        self:_send_steps(
            Commands.light_pollution_steps(target), function()
                self.ext.light_pollution = target
                self.ext.landscape = true
            end)
    elseif id == "light_pollution_off" then
        -- Explicit light-pollution OFF (v0.3.4), separate from
        -- the 光害・太陽系 toggle whose assumed state may not
        -- match the host. GUI: unsetLightPollution.ssc +
        -- setLandscape.ssc.
        self:_send_steps(
            Commands.light_pollution_steps(false), function()
                self.ext.light_pollution = false
                self.ext.landscape = true
            end)
    elseif id == "solar_off" then
        self:_send_solar_off()
    elseif id:match("^star_%a+_%d+$") then
        local season, idx = id:match("^star_(%a+)_(%d+)$")
        local star = Data.SEASONS[season]
            and Data.SEASONS[season].stars[tonumber(idx)]
        if star then
            self:_send_star(star.name,
                not self.star_selected[star.name])
        end
    elseif id:match("^stars_%a+_all$") then
        local season = id:match("^stars_(%a+)_all$")
        if Data.SEASONS[season] then
            self:_send_star_group(season)
        end
    elseif id:sub(1, 3) == "tg_" then
        self:_toggle_action(id:sub(4))
    elseif id == "milky_up" or id == "milky_down"
        or id == "milky_value" then
        local delta = id == "milky_up" and 0.1
            or id == "milky_down" and -0.1 or 0
        local v = math.max(0,
            math.floor((self.ext.milkyway + delta) * 10
                + 0.5) / 10)
        self:_send_steps(Commands.milkyway(v), function()
            self.ext.milkyway = v
        end)
    elseif id:sub(1, 7) == "pscale_" then
        local v = tonumber(id:sub(8)) or 1
        self:_send_steps(Commands.planet_scale(v), function()
            self.ext.planet_scale = v
        end)
    elseif id:sub(1, 8) == "dso_cat_" then
        local n = tonumber(id:sub(9))
        self:_send_steps(Commands.dso_catalog(n), function()
            self.ext.dso_catalog = n
        end)
    elseif id:sub(1, 4) == "dso_" then
        local e = self.ext
        local hints, labels = e.dso_hints, e.dso_labels
        if id == "dso_hints_up" then hints = hints + 0.5
        elseif id == "dso_hints_down" then
            hints = math.max(0, hints - 0.5)
        elseif id == "dso_labels_up" then labels = labels + 0.5
        elseif id == "dso_labels_down" then
            labels = math.max(0, labels - 0.5)
        end
        self:_send_steps(
            Commands.dso_amounts(hints, labels), function()
                e.dso_hints, e.dso_labels = hints, labels
            end)
    elseif id == "const_all" or id == "const_zodiac"
        or id == "const_none" then
        local kind = id == "const_all" and "all"
            or id == "const_zodiac" and "zodiac" or "none"
        self:_send_steps(
            Commands.constellation_all_steps(kind), function()
                if kind == "none" then
                    self.selected = {}
                elseif kind == "all" then
                    for native in pairs(
                        Data.NATIVE_TO_ENGLISH) do
                        self.selected[native] = true
                    end
                else
                    for _, native in ipairs(Data.ZODIAC) do
                        self.selected[native] = true
                    end
                end
            end)
    elseif id:match("^const_%a+_%d+$") then
        local season, idx = id:match("^const_(%a+)_(%d+)$")
        local c = Data.SEASONS[season]
            and Data.SEASONS[season]
                .constellations[tonumber(idx)]
        if c then
            local target = not self:_const_selected(c)
            self:_send_steps(
                Commands.constellation_steps(c.names, target),
                function()
                    for _, name in ipairs(c.names) do
                        self.selected[name] = target or nil
                    end
                end)
        end
    elseif id:match("^ast_%a+_%d+$") then
        local season, idx = id:match("^ast_(%a+)_(%d+)$")
        local ast = Data.SEASONS[season]
            and Data.SEASONS[season]
                .asterisms[tonumber(idx)]
        if ast then
            local target = not self.aster_selected[ast.name]
            self:_send_steps(
                Commands.asterism_steps(ast.name, target),
                function()
                    self.aster_selected[ast.name] =
                        target or nil
                end)
        end
    elseif id == "refresh" then
        if not self.connected or not self.remote_id then
            -- Manual refresh probes immediately, ignoring
            -- the reconnect backoff.
            self:_connect()
        else
            self:_refresh_state()
            self:_restart_poll()
        end
    elseif id == "settings" then
        self.tab = "settings"
        UIManager:setDirty(self, "full")
    elseif id == "back" then
        self.tab = "general"
        UIManager:setDirty(self, "full")
        if not self.connected and self:_host() then
            self:_connect()
        end
    elseif id == "close" then
        -- Confirm before closing: an accidental tap during a
        -- show would lose the remote (2026-12-17 instruction).
        self.pressed = nil
        UIManager:show(ConfirmBox:new{
            text = "ISCリモコンを閉じますか？",
            ok_text = "閉じる",
            cancel_text = "やめる",
            ok_callback = function() self:close() end,
            cancel_callback = function()
                self.pressed = nil
                UIManager:setDirty(self, "full")
            end,
        })
        UIManager:setDirty(self, "ui")
    end
end

function Frame:_toggle_action(key)
    local e = self.ext
    if e[key] == nil then return end
    local target = not e[key]
    local amount
    if key == "star_labels" then
        amount = e.star_labels_amount
    elseif key == "solar_labels" then
        amount = 1.0
    end
    self:_send_steps(Commands.toggle(key, target, amount),
        function()
            e[key] = target
            if key == "fog" and target then
                e.atmosphere = true
            end
            if key == "atmosphere" and not target then
                e.fog = false
            end
        end)
end

-- Star labels need the host label ids; fetch lazily if the
-- connect-time fetch missed, and say so honestly if unavailable.
function Frame:_send_star(name, target)
    if self:_reject_if_disconnected() then return end
    if not self.star_label_ids then self:_fetch_star_labels() end
    local steps = Commands.star_label_steps(
        self.star_label_ids, name, target)
    if #steps == 0 then
        self.pressed = nil
        UIManager:show(InfoMessage:new{
            text = "星ラベルIDを取得できませんでした。\n"
                .. "ホスト側でISCが起動しているか確認してください。",
            timeout = 3,
        })
        UIManager:setDirty(self, "ui")
        return
    end
    self:_send_steps(steps, function()
        self.star_selected[name] = target or nil
    end)
end

function Frame:_send_star_group(season)
    if self:_reject_if_disconnected() then return end
    local stars = Data.SEASONS[season].stars
    local all_on = true
    for _, star in ipairs(stars) do
        if not self.star_selected[star.name] then
            all_on = false
        end
    end
    local target = not all_on
    if not self.star_label_ids then self:_fetch_star_labels() end
    local steps = {}
    for _, star in ipairs(stars) do
        for _, step in ipairs(Commands.star_label_steps(
                self.star_label_ids, star.name, target)) do
            steps[#steps + 1] = step
        end
    end
    if #steps == 0 then
        self.pressed = nil
        UIManager:show(InfoMessage:new{
            text = "星ラベルIDを取得できませんでした。",
            timeout = 3,
        })
        UIManager:setDirty(self, "ui")
        return
    end
    self:_send_steps(steps, function()
        for _, star in ipairs(stars) do
            self.star_selected[star.name] = target or nil
        end
    end)
end

function Frame:_send_solar_off()
    if self:_reject_if_disconnected() then return end
    if not self.star_label_ids then self:_fetch_star_labels() end
    self:_send_steps(
        Commands.solar_off_steps(self.star_label_ids), function()
            self.ext.solar_show = false
            self.ext.landscape = true
        end)
end

function Frame:_shift(delta_min)
    if self.datetime then
        -- Primary route: absolute target from the known datetime.
        local target = Logic.add_minutes(self.datetime, delta_min)
        self:_send(Commands.set_date(Logic.format_iso(target)),
            function() self.datetime = target end)
    else
        -- Fallback: relative syntax is unverified (SPEC V-06).
        logger.warn("iscremote shift without known datetime")
        self:_send(Commands.shift_relative(delta_min))
    end
end

--------------------------------------------------------------------------
-- Layout and painting. Buttons are computed once per paint and the
-- same list is used for hit testing, so they cannot drift apart.
--------------------------------------------------------------------------

local TABS = {
    { id = "general", label = "一般" },
    { id = "spring", label = "春" },
    { id = "summer", label = "夏" },
    { id = "autumn", label = "秋" },
    { id = "winter", label = "冬" },
    { id = "objects", label = "天体" },
    { id = "settings", label = "設定" },
}

function Frame:_buttons()
    local w, h = Screen:getWidth(), Screen:getHeight()
    local s = math.min(w / 1448, h / 1072)
    local margin = math.floor(24 * s)
    local gap = math.floor(12 * s)
    local status_h = math.floor(94 * s) -- one line; divider
    -- sits below the glyphs (v0.3.1, was overlapping)
    local tab_h = math.floor(84 * s)
    local bottom_h = math.floor(96 * s)
    local buttons = {}
    local headings = {}
    local status_panel = nil
    local function add(id, label, x, y, bw, bh, active, kind)
        buttons[#buttons + 1] = {
            id = id, label = label, x = x, y = y, w = bw, h = bh,
            active = active or false, kind = kind,
        }
    end
    if self.show_help then
        -- Full-screen help (v0.3.6): painted text plus one
        -- clear back button at the bottom.
        local by = h - bottom_h - margin
        add("help_back", "設定へ戻る", margin, by,
            w - margin * 2, bottom_h)
        local groups = self:_assign_group_fonts(buttons, s)
        return buttons, { w = w, h = h, s = s,
            status_h = status_h, headings = {},
            help = true, margin = margin }
    end
    -- Tab bar under the status bar.
    local tab_y = status_h + gap
    local tab_w = math.floor(
        (w - margin * 2 - gap * (#TABS - 1)) / #TABS)
    for i, tab in ipairs(TABS) do
        add("tab_" .. tab.id, tab.label,
            margin + (tab_w + gap) * (i - 1), tab_y,
            tab_w, tab_h, self.tab == tab.id)
    end
    local content_y = tab_y + tab_h + gap
    -- Refresh/close icons live only on the general and
    -- settings tabs (v0.3.5); seasonal/objects tabs use the
    -- freed bottom strip for taller buttons instead.
    local has_bottom = self.tab == "general"
        or self.tab == "settings"
    local content_h = h - content_y - margin
        - (has_bottom and bottom_h + gap or 0)
    local content_w = w - margin * 2
    local function grid(items, cols, y0, area_h, x0, area_w)
        x0 = x0 or margin
        area_w = area_w or content_w
        local rows = math.ceil(#items / cols)
        local bw = math.floor((area_w - gap * (cols - 1)) / cols)
        local bh = math.floor((area_h - gap * (rows - 1)) / rows)
        for i, it in ipairs(items) do
            local col = (i - 1) % cols
            local row = math.floor((i - 1) / cols)
            add(it.id, it.label,
                x0 + (bw + gap) * col,
                y0 + (bh + gap) * row, bw, bh, it.active,
                it.kind)
        end
        return y0 + area_h
    end
    local a = self.assumed
    local e = self.ext

    if self.tab == "settings" then
        -- astroframe-style split (v0.3.4): settings on the
        -- left, current status panel on the right.
        local left_w = math.floor(content_w * 0.52)
        local panel_x = margin + left_w + math.floor(56 * s)
        local panel_w = w - margin - panel_x
        local hosts = self.settings:get("hosts")
        local nrows = #hosts + 4
        local row_h = math.min(math.floor(92 * s),
            math.floor((content_h - gap * (nrows - 1)) / nrows))
        local y = content_y
        local _, active_i = self.settings:active()
        for i, host in ipairs(hosts) do
            add("host_" .. i,
                (i == active_i and "● " or "○ ")
                    .. host.name .. "  ("
                    .. host.host .. ")",
                margin, y, left_w, row_h, i == active_i)
            y = y + row_h + gap
        end
        local col_w = math.floor((left_w - gap) / 2)
        add("host_add", "ホスト追加", margin, y, col_w, row_h)
        add("host_delete", "選択中ホストを削除",
            margin + col_w + gap, y, col_w, row_h)
        y = y + row_h + gap
        add("conn_test", "接続テスト", margin, y, col_w, row_h)
        add("update", "アップデート確認（v" .. VERSION .. "）",
            margin + col_w + gap, y, col_w, row_h)
        y = y + row_h + gap
        add("theme", "テーマ: "
            .. (self.settings:get("theme") == "light"
                and "ライト" or "ダーク"),
            margin, y, col_w, row_h)
        add("rotation", "横持ちの向き: "
            .. (self.settings:get("rotation") == "counter"
                and "反時計回り" or "時計回り"),
            margin + col_w + gap, y, col_w, row_h)
        y = y + row_h + gap
        add("help", "ヘルプ（機能の概要）", margin, y,
            left_w, row_h)
        -- Status panel (painted, not buttons): label/value
        -- rows like astroframe's device information.
        local host = self:_host()
        local rows = {
            { "ホスト", host and host.name or "未登録" },
            { "ホストIP", host and host.host or "未登録" },
            { "Kindle IP", kindle_ip() or "不明" },
            { "接続", self.conn_msg },
            { "再接続", self.connected and "--"
                or string.format("約%d秒間隔で試行",
                    self:_poll_delay()) },
            { "リモートID", self.remote_id
                and tostring(self.remote_id) or "--" },
            { "スカイカルチャー",
                self.sky_culture or "不明" },
            { "星座表示", self.state_source },
            { "isolate", self.isolate_selected == nil
                and "不明"
                or (self.isolate_selected and "ON" or "OFF") },
            { "iscremote", "v" .. VERSION },
        }
        status_panel = {
            x = panel_x, y = content_y, w = panel_w,
            divider_x = margin + left_w
                + math.floor(28 * s),
            rows = rows,
            head_font = math.floor(TYPE.panel_head * s),
            row_font = math.floor(TYPE.panel * s),
            row_h = math.floor(56 * s),
            warning = self.sky_missing_suspected
                and "日本式スカイカルチャーがホストに"
                    .. "未導入の可能性"
                    .. "（ISCのセットアップが必要）"
                or nil,
        }
    elseif self.tab == "general" and self.general_page == 1 then
        local left_w = math.floor((content_w - gap) * 0.52)
        local right_x = margin + left_w + gap
        local right_w = w - margin - right_x
        local row_h = math.floor((content_h - gap * 4) / 5)
        local y = content_y
        add("lines", "星座線  " .. (a.lines and "ON" or "OFF"),
            margin, y, left_w, row_h, a.lines)
        y = y + row_h + gap
        local art_w = math.floor((left_w - gap * 5) / 6)
        add("art_0", "Off", margin, y, art_w, row_h, a.art == 0)
        for level = 1, 5 do
            add("art_" .. level, "絵" .. level,
                margin + (art_w + gap) * level, y, art_w, row_h,
                a.art == level)
        end
        y = y + row_h + gap
        add("labels", "星座名  " .. (a.labels and "ON" or "OFF"),
            margin, y, left_w, row_h, a.labels)
        y = y + row_h + gap
        local lp_w = math.floor((left_w - gap) * 0.62)
        add("light_pollution", "光害・太陽系  "
            .. (e.light_pollution and "ON" or "OFF"),
            margin, y, lp_w, row_h, e.light_pollution)
        add("light_pollution_off", "光害OFF",
            margin + lp_w + gap, y, left_w - lp_w - gap, row_h)
        y = y + row_h + gap
        add("tg_solar_show", "太陽系  "
            .. (e.solar_show and "ON" or "OFF"),
            margin, y, left_w, row_h, e.solar_show)
        y = content_y
        add("stop_resume",
            self.timerate == 0 and "再開" or "停止",
            right_x, y, right_w, row_h, self.timerate == 0)
        y = y + row_h + gap
        local rate_w = math.floor((right_w - gap * 3) / 4)
        for i, rate in ipairs(Logic.RATES) do
            add("rate_" .. rate, "×" .. rate,
                right_x + (rate_w + gap) * (i - 1), y,
                rate_w, row_h, self.timerate == rate)
        end
        y = y + row_h + gap
        local shift_w = math.floor((right_w - gap * 3) / 4)
        local shifts = {
            { -60, "−1時間" }, { -10, "−10分" },
            { 10, "+10分" }, { 60, "+1時間" },
        }
        for i, sh in ipairs(shifts) do
            add("shift_" .. sh[1], sh[2],
                right_x + (shift_w + gap) * (i - 1), y,
                shift_w, row_h)
        end
        y = y + row_h + gap
        local half_w = math.floor((right_w - gap) / 2)
        add("tonight20", "今夜20時", right_x, y, half_w, row_h)
        add("now", "今へ戻す",
            right_x + half_w + gap, y, half_w, row_h)
        y = y + row_h + gap
        add("solar_off", "太陽系OFF", right_x, y, half_w, row_h)
        add("boundaries",
            "境界線  " .. (a.boundaries and "ON" or "OFF"),
            right_x + half_w + gap, y, half_w, row_h,
            a.boundaries)
    elseif self.tab == "general" then
        local function tog(id, label, on)
            return { id = id,
                label = label .. "  " .. (on and "ON" or "OFF"),
                active = on }
        end
        grid({
            tog("tg_atmosphere", "大気", e.atmosphere),
            tog("tg_fog", "霧", e.fog),
            tog("tg_landscape", "風景", e.landscape),
            tog("tg_cardinal", "方角", e.cardinal),
            tog("tg_star_labels", "恒星名称", e.star_labels),
            { id = "milky_down",
              label = "天の川 −" },
            { id = "milky_value",
              label = string.format("天の川 %.1f", e.milkyway),
              active = e.milkyway > 0 },
            { id = "milky_up", label = "天の川 ＋" },
            tog("tg_grid_az", "高度方位線", e.grid_az),
            tog("tg_grid_ecl", "黄道線", e.grid_ecl),
            tog("tg_grid_eq", "赤道線", e.grid_eq),
            tog("tg_aster_labels", "アステリズム名",
                e.aster_labels),
        }, 3, content_y, content_h)
    elseif self.tab == "objects" then
        local function tog(id, label, on)
            return { id = id,
                label = label .. "  " .. (on and "ON" or "OFF"),
                active = on }
        end
        grid({
            tog("tg_solar_labels", "太陽系名称",
                e.solar_labels),
            tog("tg_orbits", "惑星軌道", e.orbits),
            { id = "pscale_1", label = "惑星サイズ 1x",
              active = e.planet_scale <= 1 },
            { id = "pscale_10", label = "惑星サイズ 10x",
              active = e.planet_scale == 10 },
            { id = "pscale_100", label = "惑星サイズ 100x",
              active = e.planet_scale == 100 },
            { id = "pscale_400", label = "惑星サイズ 400x",
              active = e.planet_scale == 400 },
            tog("tg_dso_show", "DSO表示", e.dso_show),
            { id = "dso_cat_1", label = "DSO NGC",
              active = e.dso_catalog == 1 },
            { id = "dso_cat_2", label = "DSO IC",
              active = e.dso_catalog == 2 },
            { id = "dso_cat_4", label = "DSO M",
              active = e.dso_catalog == 4 },
            { id = "dso_hints_down", label = "DSOヒント量 −" },
            { id = "dso_hints_value",
              label = string.format("ヒント量 %.1f",
                  e.dso_hints) },
            { id = "dso_hints_up", label = "DSOヒント量 ＋" },
            { id = "dso_labels_down", label = "DSO名称量 −" },
            { id = "dso_labels_value",
              label = string.format("名称量 %.1f",
                  e.dso_labels) },
            { id = "dso_labels_up", label = "DSO名称量 ＋" },
        }, 4, content_y, content_h)
    else
        -- Seasonal tabs (v0.3.0): left column holds the
        -- constellation line/label/art switches like the ISC
        -- GUI seasonal frames; right side holds the individual
        -- constellations, asterisms and seasonal stars.
        local season = Data.SEASONS[self.tab]
        local left_w = math.floor((content_w - gap) * 0.25)
        local right_x = margin + left_w + gap
        local right_w = w - margin - right_x
        local lrow_h = math.floor((content_h - gap * 6) / 7)
        local y = content_y
        add("lines", "星座線  " .. (a.lines and "ON" or "OFF"),
            margin, y, left_w, lrow_h, a.lines)
        y = y + lrow_h + gap
        add("labels", "星座名  " .. (a.labels and "ON" or "OFF"),
            margin, y, left_w, lrow_h, a.labels)
        y = y + lrow_h + gap
        local art_w = math.floor((left_w - gap * 2) / 3)
        add("art_0", "絵Off", margin, y, art_w, lrow_h,
            a.art == 0)
        for level = 1, 2 do
            add("art_" .. level, "絵" .. level,
                margin + (art_w + gap) * level, y, art_w,
                lrow_h, a.art == level)
        end
        y = y + lrow_h + gap
        for level = 3, 5 do
            add("art_" .. level, "絵" .. level,
                margin + (art_w + gap) * (level - 3), y, art_w,
                lrow_h, a.art == level)
        end
        y = y + lrow_h + gap
        add("boundaries",
            "境界線  " .. (a.boundaries and "ON" or "OFF"),
            margin, y, left_w, lrow_h, a.boundaries)
        y = y + lrow_h + gap
        local stars_all_on = true
        for _, star in ipairs(season.stars) do
            if not self.star_selected[star.name] then
                stars_all_on = false
            end
        end
        add("stars_" .. self.tab .. "_all",
            "一等星 全" .. (stars_all_on and "OFF" or "ON"),
            margin, y, left_w, lrow_h, stars_all_on)
        y = y + lrow_h + gap
        add("const_none", "星座 全解除", margin, y, left_w,
            lrow_h)
        -- Right side: whole-set buttons, then three headed
        -- groups (constellations / asterisms / stars). The
        -- groups are separated by placement and headings only;
        -- marks and double borders were removed in v0.3.2 as
        -- harder to read. Selection shows as inversion.
        local top_h = math.floor(52 * s)
        local top_w = math.floor((right_w - gap) / 2)
        add("const_all", "全88", right_x, content_y,
            top_w, top_h)
        add("const_zodiac", "黄道12",
            right_x + top_w + gap, content_y, top_w, top_h)
        local g2 = math.floor(6 * s)
        local head_font = math.floor(TYPE.heading * s)
        -- Heading row must clear the glyph height with room
        -- for the rule below: at least 1.4x the font size
        -- (32*s for a 26*s font overlapped on device, v0.3.1).
        local head_h = math.floor(head_font * 1.6)
        local const_items, aster_items, star_items = {}, {}, {}
        for i, c in ipairs(season.constellations) do
            const_items[#const_items + 1] = {
                id = "const_" .. self.tab .. "_" .. i,
                label = Logic.strip_za(c.ja),
                active = self:_const_selected(c),
                kind = "constellation",
            }
        end
        for i, ast in ipairs(season.asterisms) do
            aster_items[#aster_items + 1] = {
                id = "ast_" .. self.tab .. "_" .. i,
                label = Logic.strip_za(ast.ja),
                active = self.aster_selected[ast.name]
                    or false,
                kind = "asterism",
            }
        end
        for i, star in ipairs(season.stars) do
            star_items[#star_items + 1] = {
                id = "star_" .. self.tab .. "_" .. i,
                label = star.ja,
                active = self.star_selected[star.name]
                    or false,
                kind = "star",
            }
        end
        -- Column count per group: fewer, wider buttons when
        -- a long name (リギル・ケンタウルス等) would drag the
        -- unified group font down. One extra row costs less
        -- legibility on a dark control panel than a much
        -- smaller font. Width estimate: ~10.5px per UTF-8
        -- byte at an 18pt nominal size.
        local function group_cols(items, max_cols)
            local longest = 0
            for _, it in ipairs(items) do
                longest = math.max(longest, #it.label)
            end
            local need = longest * 10.5 * s + 16 * s
            local cols = math.floor(
                (right_w + g2) / (need + g2))
            return math.max(3, math.min(max_cols, cols))
        end
        local groups = {
            { head = "星座", items = const_items,
              cols = group_cols(const_items, 4) },
            { head = "アステリズム", items = aster_items,
              cols = group_cols(aster_items, 4) },
            { head = "恒星", items = star_items,
              cols = group_cols(star_items, 5) },
        }
        local total_rows = 0
        for _, g in ipairs(groups) do
            g.rows = math.ceil(#g.items / g.cols)
            total_rows = total_rows + g.rows
        end
        local rest_y = content_y + top_h + gap
        local rest_h = content_h - top_h - gap
        -- headings + gaps between every row/block
        local fixed = #groups * head_h
            + g2 * (total_rows + #groups)
        local unit_h = math.floor(
            (rest_h - fixed) / total_rows)
        local y2 = rest_y
        for _, g in ipairs(groups) do
            headings[#headings + 1] = {
                text = g.head, x = right_x, y = y2,
                w = right_w, h = head_h, font = head_font,
                group = g.items[1] and g.items[1].kind
                    == "constellation" and "grid_const"
                    or g.items[1] and g.items[1].kind
                        == "asterism" and "grid_aster"
                    or "grid_star",
            }
            y2 = y2 + head_h + g2
            local gh = unit_h * g.rows + g2 * (g.rows - 1)
            -- grid() uses the outer gap; emulate g2 by passing
            -- a taller area is wrong, so place items directly.
            local bw = math.floor(
                (right_w - g2 * (g.cols - 1)) / g.cols)
            for i, it in ipairs(g.items) do
                local col = (i - 1) % g.cols
                local row = math.floor((i - 1) / g.cols)
                add(it.id, it.label,
                    right_x + (bw + g2) * col,
                    y2 + (unit_h + g2) * row,
                    bw, unit_h, it.active, it.kind)
            end
            y2 = y2 + gh + g2
        end
    end

    -- Bottom bar. Refresh and close are small icon buttons
    -- (close iconised in v0.3.4: a wide 閉じる button was too
    -- easy to hit by mistake during a show; the confirmation
    -- dialog stays). Freed width goes to the page button.
    local by = h - bottom_h - margin
    local icon_w = math.floor(112 * s)
    if self.tab == "general" then
        local page_w = content_w - icon_w * 2 - gap * 2
        add("general_page",
            self.general_page == 1
                and "一般 2ページ目へ" or "一般 1ページ目へ",
            margin, by, page_w, bottom_h)
        add("refresh", "", margin + page_w + gap, by,
            icon_w, bottom_h, false, "icon")
        add("close", "", w - margin - icon_w, by,
            icon_w, bottom_h, false, "close_icon")
    elseif self.tab == "settings" then
        add("refresh", "", margin, by, icon_w, bottom_h,
            false, "icon")
        add("close", "", w - margin - icon_w, by,
            icon_w, bottom_h, false, "close_icon")
    end
    -- Seasonal/objects tabs: no refresh/close icons; the
    -- content area already extends into the bottom strip.
    local groups = self:_assign_group_fonts(buttons, s)
    -- Heading text is the same size as its group's buttons
    -- (v0.3.4 instruction).
    for _, hd in ipairs(headings) do
        if groups[hd.group] then
            hd.font = groups[hd.group].font
        end
    end
    return buttons, { w = w, h = h, s = s,
        status_h = status_h, headings = headings,
        status_panel = status_panel }
end

-- Classify a button into a type tier + grid group. Buttons in
-- one group share a single font size: the largest size at or
-- below the tier base at which every label in the group fits
-- its button (width and height). This replaces per-button
-- shrinking, which made neighbouring labels different sizes.
local function button_group(b, tab)
    local id = b.id
    if id:sub(1, 4) == "tab_" then return "tab", "tab" end
    if b.kind == "icon" or b.kind == "close_icon" then
        return nil, nil
    end
    if id == "general_page" or id == "help_back" then
        return "bottom", "bottom"
    end
    if tab == "settings" then return "setting", "setting" end
    if id:match("^const_%a+_%d+$") then
        return "grid", "grid_const"
    end
    if id:match("^ast_%a+_%d+$") then
        return "grid", "grid_aster"
    end
    if id:match("^star_%a+_%d+$") then
        return "grid", "grid_star"
    end
    if id == "const_all" or id == "const_zodiac"
        or id:match("^art_%d+$") or id:match("^rate_%d+$")
        or id:match("^shift_") then
        return "grid", "grid_general"
    end
    if id:match("^milky_") or id:match("^pscale_")
        or id:match("^dso_")
        or (id:sub(1, 3) == "tg_" and id ~= "tg_solar_show") then
        return "grid", "grid_page"
    end
    return "large", "large"
end

function Frame:_assign_group_fonts(buttons, s)
    local groups = {}
    for _, b in ipairs(buttons) do
        local tier, group = button_group(b, self.tab)
        b.tier = tier
        b.group = group
        if group then
            groups[group] = groups[group] or
                { tier = tier, items = {} }
            local items = groups[group].items
            items[#items + 1] = b
        end
    end
    self._group_font_cache = self._group_font_cache or {}
    local pad_w = math.floor(16 * s)
    local pad_h = math.floor(8 * s)
    for name, g in pairs(groups) do
        -- Cache by the exact labels and box sizes, so repeated
        -- paints (polling) do not re-measure every label.
        local sig = { name }
        for _, b in ipairs(g.items) do
            sig[#sig + 1] = b.label .. ":" .. b.w .. "x" .. b.h
        end
        local key = table.concat(sig, "|")
        local size = self._group_font_cache[key]
        if not size then
            size = math.floor(TYPE[g.tier] * s)
            local min_size = math.max(12, math.floor(14 * s))
            while size > min_size do
                local fits = true
                for _, b in ipairs(g.items) do
                    local d = measure_text(b.label, size, true)
                    if d.w > b.w - pad_w
                        or d.h > b.h - pad_h then
                        fits = false
                        break
                    end
                end
                if fits then break end
                size = size - 1
            end
            self._group_font_cache[key] = size
        end
        for _, b in ipairs(g.items) do b.font = size end
        g.font = size
    end
    return groups
end

-- Circular-arrow refresh icon, drawn (not a font glyph, so it
-- cannot go missing in the device font).
local function draw_refresh_icon(bb, cx, cy, r, color, s)
    local dot = math.max(3, math.floor(7 * s))
    for deg = -60, 240, 6 do
        local rad = math.rad(deg)
        local px = cx + math.cos(rad) * r
        local py = cy + math.sin(rad) * r
        bb:paintRect(math.floor(px - dot / 2),
            math.floor(py - dot / 2), dot, dot, color)
    end
    -- Arrowhead at the top-right end of the arc.
    local hx = cx + math.cos(math.rad(-60)) * r
    local hy = cy + math.sin(math.rad(-60)) * r
    local ah = math.floor(20 * s)
    for i = 0, ah, 2 do
        bb:paintRect(math.floor(hx - i),
            math.floor(hy - i * 0.4), dot, dot, color)
        bb:paintRect(math.floor(hx + i * 0.4),
            math.floor(hy + i), dot, dot, color)
    end
end

-- X close icon, drawn like the refresh icon.
local function draw_close_icon(bb, cx, cy, r, color, s)
    local dot = math.max(3, math.floor(8 * s))
    for i = -r, r, 3 do
        bb:paintRect(math.floor(cx + i - dot / 2),
            math.floor(cy + i - dot / 2), dot, dot, color)
        bb:paintRect(math.floor(cx + i - dot / 2),
            math.floor(cy - i - dot / 2), dot, dot, color)
    end
end

function Frame:paintTo(bb, x, y)
    local ok, err = pcall(function()
        local theme = self:_theme()
        local buttons, L = self:_buttons()
        self._buttons_cache = buttons
        self._headings_cache = L.headings
        bb:paintRect(0, 0, L.w, L.h, theme.bg)
        -- Status bar: one line (v0.3.0). Left: connection
        -- symbol, Stellarium datetime and rate. Right edge:
        -- battery icon + percent. Host name / ID / diagnostics
        -- live on the settings tab.
        local capacity, charging = battery_info()
        local font_size = math.floor(TYPE.status * L.s)
        -- One vertical centre for the whole top line (v0.3.5):
        -- left datetime, Kindle clock, battery icon and the
        -- smaller percent all share centre_y; the two
        -- same-size texts also share their baseline (same y).
        local centre_y = L.status_h / 2
        -- While disconnected say so in words instead of
        -- showing a stale datetime as if it were live.
        local left_text
        if self.connected then
            left_text = string.format("●  %s  %s",
                Logic.format_display(self.datetime),
                Logic.format_rate(self.timerate))
        else
            left_text = "○  " .. self.conn_msg
        end
        local left_d = measure_text(left_text, font_size, true)
        local line_y = math.floor(centre_y - left_d.h / 2)
        draw_text(bb, left_text, math.floor(28 * L.s), line_y,
            font_size, true, theme.fg)
        -- Right cluster: Kindle clock (HH:MM, distinct from
        -- the Stellarium datetime on the left), battery icon
        -- and a smaller percent.
        local clock = os.date("%H:%M")
        local small_font = math.floor((TYPE.status - 6) * L.s)
        local clock_d = measure_text(clock, font_size, true)
        local pct = capacity and string.format("%d%%%s",
            capacity, charging and " 充電中" or "") or ""
        local pct_d = measure_text(pct, small_font, true)
        local icon_w = math.floor(64 * L.s)
        local icon_h = math.floor(32 * L.s)
        local nub_w = math.floor(6 * L.s)
        local pct_x = L.w - math.floor(28 * L.s) - pct_d.w
        local icon_x = pct_x - math.floor(14 * L.s)
            - nub_w - icon_w
        local clock_x = icon_x - math.floor(28 * L.s)
            - clock_d.w
        local clock_y = math.floor(centre_y - clock_d.h / 2)
        draw_text(bb, clock, clock_x, clock_y, font_size,
            true, theme.fg)
        local icon_y = math.floor(centre_y - icon_h / 2)
        local pct_y = math.floor(centre_y - pct_d.h / 2)
        -- Exposed for the mock test's numeric alignment check.
        self._status_metrics = {
            centre_y = centre_y,
            left_centre = line_y + left_d.h / 2,
            clock_centre = clock_y + clock_d.h / 2,
            icon_centre = icon_y + icon_h / 2,
            pct_centre = pct_y + pct_d.h / 2,
            left_y = line_y, clock_y = clock_y,
        }
        if capacity then
            bb:paintBorder(icon_x, icon_y, icon_w, icon_h,
                math.max(2, math.floor(3 * L.s)), theme.fg)
            bb:paintRect(icon_x + icon_w,
                icon_y + math.floor(icon_h / 4), nub_w,
                math.floor(icon_h / 2), theme.fg)
            local inner_w = icon_w - math.floor(8 * L.s)
            local fill_w = Logic.battery_fill(capacity, inner_w)
            if fill_w > 0 then
                bb:paintRect(icon_x + math.floor(4 * L.s),
                    icon_y + math.floor(4 * L.s), fill_w,
                    icon_h - math.floor(8 * L.s), theme.fg)
            end
            draw_text(bb, pct, pct_x, pct_y,
                small_font, true, theme.fg)
        end
        bb:paintRect(0, L.status_h, L.w, math.max(1,
            math.floor(2 * L.s)), theme.line)
        if L.help then
            -- Help overview (v0.3.6), opened from settings.
            local lines = {
                { "ヘルプ（機能の概要）", true },
                { "一般: 星座線・絵・名前、光害、太陽系、時間の操作", false },
                { "春・夏・秋・冬: 季節別の星座・アステリズム・恒星", false },
                { "天体: 太陽系の名称・軌道、惑星サイズ、星雲・星団", false },
                { "設定: ホスト登録、接続テスト、更新、現在のステータス", false },
                { "前提: ISCが稼働するホストPCと同一LAN内で使う。", false },
                { "認証はないため、8090/8091をLAN外へ公開しない。", false },
                { "日本式スカイカルチャーを既定とし、接続時に自動適用する。", false },
                { "ホストに未導入の場合は設定のステータスに表示される。", false },
                { "自己アップデートは設定の「アップデート確認」から行う。", false },
                { "切断中は自動で再接続を試み、操作は送信されない。", false },
                { "閉じる場合は一般または設定タブの×アイコンを押す。", false },
            }
            local hx = math.floor(48 * L.s)
            local hy = L.status_h + math.floor(36 * L.s)
            for _, ln in ipairs(lines) do
                local size = math.floor(
                    (ln[2] and 36 or 28) * L.s)
                local d = draw_text(bb, ln[1], hx, hy, size,
                    ln[2], theme.fg)
                hy = hy + d.h + math.floor(
                    (ln[2] and 28 or 18) * L.s)
            end
        end
        -- Group headings (seasonal tabs, v0.3.1)
        for _, hd in ipairs(L.headings or {}) do
            local hd_dimen = measure_text(hd.text, hd.font, true)
            -- Accent bar at the left of the heading, like the
            -- section titles in astroframe.
            bb:paintRect(hd.x, hd.y + math.floor(6 * L.s),
                math.max(3, math.floor(6 * L.s)),
                hd.h - math.floor(16 * L.s), theme.fg)
            -- Text sits high in the heading row so the rule
            -- below never crosses the glyphs (v0.3.4: the
            -- line overlapped the text on device).
            draw_text(bb, hd.text, hd.x + math.floor(18 * L.s),
                hd.y + math.max(0, math.floor(
                    (hd.h - hd_dimen.h) / 2)
                    - math.floor(10 * L.s)),
                hd.font, true, theme.fg)
            bb:paintRect(hd.x, hd.y + hd.h - math.max(1,
                math.floor(2 * L.s)), hd.w, math.max(1,
                math.floor(2 * L.s)), theme.line)
        end
        -- Settings status panel (right side, v0.3.4),
        -- astroframe device-information style: heading,
        -- label left / value right rows, vertical divider.
        if L.status_panel then
            local sp = L.status_panel
            self._status_panel_cache = sp
            local head_font = sp.head_font
            local row_font = sp.row_font
            local row_h = sp.row_h
            bb:paintRect(sp.divider_x, sp.y,
                math.max(2, math.floor(2 * L.s)),
                row_h * (#sp.rows + 1), theme.line)
            local hd_d = measure_text("現在のステータス",
                head_font, true)
            draw_text(bb, "現在のステータス", sp.x,
                sp.y + math.max(0,
                    math.floor((row_h - hd_d.h) / 2)),
                head_font, true, theme.fg)
            local yy = sp.y + row_h
            for _, row in ipairs(sp.rows) do
                local ld = measure_text(row[1], row_font,
                    false)
                draw_text(bb, row[1], sp.x,
                    yy + math.max(0,
                        math.floor((row_h - ld.h) / 2)),
                    row_font, false, theme.sub)
                local vd = measure_text(row[2], row_font,
                    true)
                local vsize = row_font
                while vd.w > sp.w * 0.58 and vsize > 14 do
                    vsize = vsize - 2
                    vd = measure_text(row[2], vsize, true)
                end
                draw_text(bb, row[2], sp.x + sp.w - vd.w,
                    yy + math.max(0,
                        math.floor((row_h - vd.h) / 2)),
                    vsize, true, theme.fg)
                bb:paintRect(sp.x, yy + row_h
                    - math.max(1, math.floor(2 * L.s)),
                    sp.w, math.max(1, math.floor(2 * L.s)),
                    theme.line)
                yy = yy + row_h
            end
            if sp.warning then
                local warn_font = math.floor(20 * L.s)
                local half = math.ceil(#sp.warning / 2)
                -- split at a UTF-8 boundary near the middle
                while half < #sp.warning
                    and sp.warning:byte(half + 1) >= 128
                    and sp.warning:byte(half + 1) < 192 do
                    half = half + 1
                end
                draw_text(bb, sp.warning:sub(1, half), sp.x,
                    yy + math.floor(8 * L.s), warn_font,
                    true, theme.fg)
                draw_text(bb, sp.warning:sub(half + 1), sp.x,
                    yy + math.floor(8 * L.s)
                        + math.floor(warn_font * 1.6),
                    warn_font, true, theme.fg)
            end
        end
        -- Buttons
        for _, b in ipairs(buttons) do
            local active = b.active or self.pressed == b.id
            local bg = active and theme.active_bg or theme.bg
            local fg = active and theme.active_fg or theme.fg
            bb:paintRect(b.x, b.y, b.w, b.h, bg)
            bb:paintBorder(b.x, b.y, b.w, b.h,
                math.max(2, math.floor(2 * L.s)), theme.fg)
            if b.kind == "icon" then
                draw_refresh_icon(bb, b.x + b.w / 2,
                    b.y + b.h / 2, math.floor(26 * L.s), fg,
                    L.s)
            elseif b.kind == "close_icon" then
                draw_close_icon(bb, b.x + b.w / 2,
                    b.y + b.h / 2, math.floor(24 * L.s), fg,
                    L.s)
            else
                -- b.font is the shared group size computed in
                -- _buttons; the fit helper only shrinks further
                -- if the device font measures wider than layout
                -- time, which should not normally happen.
                draw_centered_fit(bb, b.label, b.x + b.w / 2,
                    b.y + b.h / 2, b.w - math.floor(16 * L.s),
                    b.font or math.floor(TYPE.large * L.s),
                    true, fg, b.h - math.floor(8 * L.s))
            end
        end
    end)
    if not ok then
        logger.warn("iscremote paint failed:", err)
        -- Never leave a black screen: show the error on white.
        pcall(function()
            bb:paintRect(0, 0, Screen:getWidth(),
                Screen:getHeight(), Blitbuffer.COLOR_WHITE)
            draw_text(bb, "iscremote 描画エラー", 40, 40, 36,
                true, Blitbuffer.COLOR_BLACK)
            draw_text(bb, tostring(err), 40, 110, 24,
                false, Blitbuffer.COLOR_BLACK)
            draw_text(bb, "画面タップで閉じる場合は電源ボタンでKOReaderを再起動",
                40, 170, 24, false, Blitbuffer.COLOR_BLACK)
        end)
    end
end

function Frame:onTap(ges)
    local buttons = self._buttons_cache or self:_buttons()
    local px, py = ges.pos.x, ges.pos.y
    for _, b in ipairs(buttons) do
        if px >= b.x and px < b.x + b.w
            and py >= b.y and py < b.y + b.h then
            self.pressed = b.id
            if self.tab == "settings"
                and b.id:sub(1, 4) ~= "tab_"
                and b.id ~= "refresh" and b.id ~= "close" then
                self:_settings_action(b.id)
            else
                self:_action(b.id)
            end
            if self.pressed == b.id and b.id ~= "close" then
                -- Settings actions and non-sending actions clear
                -- the inversion at once; only main-page sending
                -- actions keep it until the request finishes.
                -- Keeping it on the settings page left the button
                -- black under the dialog (seen on device
                -- 2026-12-17).
                local sending = self.tab ~= "settings"
                    and b.id:sub(1, 4) ~= "tab_"
                    and not (b.id == "settings"
                        or b.id == "back" or b.id == "refresh"
                        or b.id == "general_page")
                if not sending then
                    self.pressed = nil
                    UIManager:setDirty(self, "ui")
                end
            end
            return true
        end
    end
    return true
end

--------------------------------------------------------------------------
-- Settings actions and dialogs
--------------------------------------------------------------------------

function Frame:_settings_action(id)
    local st = self.settings
    if id:sub(1, 5) == "host_" and tonumber(id:sub(6)) then
        st:set("active_host", tonumber(id:sub(6)))
        self.remote_id = nil
        self.connected = false
        self.conn_msg = "未接続"
        self:_connect() -- resets backoff, probes at once
        UIManager:setDirty(self, "full")
    elseif id == "host_add" then
        self:_add_host_dialog()
    elseif id == "host_delete" then
        local host, i = st:active()
        if host then
            UIManager:show(ConfirmBox:new{
                text = "ホスト「" .. host.name .. "」を削除しますか？",
                ok_text = "削除する",
                cancel_text = "やめる",
                ok_callback = function()
                    local hosts = st:get("hosts")
                    table.remove(hosts, i)
                    st:set("hosts", hosts)
                    st:set("active_host", 1)
                    self.remote_id = nil
                    self.connected = false
                    self.conn_msg = "未接続"
                    self.fail_streak = 0
                    self:_restart_poll()
                    UIManager:setDirty(self, "full")
                end,
            })
        end
    elseif id == "conn_test" then
        self:_connection_test()
    elseif id == "update" then
        self:_check_update()
    elseif id == "theme" then
        st:set("theme",
            st:get("theme") == "light" and "dark" or "light")
        UIManager:setDirty(self, "full")
    elseif id == "rotation" then
        local rot = st:get("rotation") == "counter"
            and "clockwise" or "counter"
        st:set("rotation", rot)
        Screen:setRotationMode(rot == "counter"
            and Screen.DEVICE_ROTATED_COUNTER_CLOCKWISE
            or Screen.DEVICE_ROTATED_CLOCKWISE)
        self.dimen.w, self.dimen.h =
            Screen:getWidth(), Screen:getHeight()
        UIManager:setDirty(self, "full")
    elseif id == "help" then
        self.show_help = true
        UIManager:setDirty(self, "full")
    elseif id == "help_back" then
        self.show_help = false
        UIManager:setDirty(self, "full")
    elseif id == "back" or id == "close" then
        self:_action(id)
    end
end

function Frame:_add_host_dialog()
    local dialog
    dialog = InputDialog:new{
        title = "ホスト名",
        input_hint = "例: みさと天文台",
        buttons = { {
            { text = "キャンセル",
              callback = function() UIManager:close(dialog) end },
            { text = "次へ",
              callback = function()
                  local name = Logic.trim(dialog:getInputText())
                  UIManager:close(dialog)
                  if name ~= "" then
                      self:_add_host_ip_dialog(name)
                  end
              end },
        } },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function Frame:_add_host_ip_dialog(name)
    local dialog
    dialog = InputDialog:new{
        title = "ホストのIPアドレス（" .. name .. "）",
        input_hint = "例: 192.168.0.10",
        buttons = { {
            { text = "キャンセル",
              callback = function() UIManager:close(dialog) end },
            { text = "追加",
              callback = function()
                  local ip = Logic.trim(dialog:getInputText())
                  UIManager:close(dialog)
                  if not Logic.valid_host(ip) then
                      UIManager:show(InfoMessage:new{
                          text = "IPアドレスの形式が正しくありません: "
                              .. ip,
                      })
                      return
                  end
                  local hosts = self.settings:get("hosts")
                  hosts[#hosts + 1] = {
                      name = name, host = ip,
                      port_stel = 8090, port_info = 8091,
                  }
                  self.settings:set("hosts", hosts)
                  self.settings:set("active_host", #hosts)
                  self.remote_id = nil
                  self:_connect()
                  UIManager:setDirty(self, "full")
              end },
        } },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

-- Test both ports and say which one is unreachable.
function Frame:_connection_test()
    local host = self:_host()
    if not host then
        UIManager:show(InfoMessage:new{
            text = "ホストが登録されていません。" })
        return
    end
    UIManager:show(InfoMessage:new{
        text = "接続テスト中…", timeout = 2 })
    self:_schedule(0.3, function()
        local ok_info, err_info = Client.info_test(
            host.host, host.port_info, PROBE_TIMEOUT)
        local body, err_stel = Client.status(
            host.host, host.port_stel, PROBE_TIMEOUT)
        local lines = {
            "ホスト: " .. host.name .. " (" .. host.host .. ")",
            string.format("8091 Info Server: %s",
                ok_info and "OK"
                    or ("不通（" .. tostring(err_info) .. "）")),
            string.format("8090 Stellarium: %s",
                body and "OK"
                    or ("不通（" .. tostring(err_stel) .. "）")),
        }
        UIManager:show(InfoMessage:new{
            text = table.concat(lines, "\n") })
        if ok_info and body and not self.connected then
            self:_connect()
        end
    end)
end

--------------------------------------------------------------------------
-- Self-update from GitHub releases/latest (the LAN update-URL
-- override used during private verification was removed in
-- v0.3.2 ahead of publication). The extracted _meta.lua version
-- is always checked before swap. The previous version is kept
-- as iscremote.koplugin.bak and a failed update never touches
-- the running copy (astroframe方式).
--------------------------------------------------------------------------

function Frame:_check_update()
    UIManager:show(InfoMessage:new{
        text = "アップデートを確認しています…", timeout = 2 })
    self:_schedule(0.5, function()
        local ok, err = pcall(self._check_update_now, self)
        if not ok then
            logger.warn("iscremote update check failed:", err)
            UIManager:show(InfoMessage:new{
                text = "アップデート確認に失敗しました\n"
                    .. tostring(err),
            })
        end
    end)
end

function Frame:_check_update_now()
    local body, err = Client.get_follow(
        "https://api.github.com/repos/" .. UPDATE_REPO
            .. "/releases/latest")
    if not body then
        UIManager:show(InfoMessage:new{
            text = "アップデート確認に失敗しました\n"
                .. tostring(err)
                .. "\n（ネットワーク接続を確認してください）",
        })
        return
    end
    local release = Logic.parse_release(body)
    if not release then
        UIManager:show(InfoMessage:new{
            text = "リリース情報を読み取れませんでした" })
        return
    end
    if Logic.compare_versions(release.tag, VERSION) <= 0 then
        UIManager:show(InfoMessage:new{
            text = string.format("最新版です（現在 v%s、最新 %s）",
                VERSION, release.tag),
        })
        return
    end
    UIManager:show(ConfirmBox:new{
        text = string.format(
            "新しいバージョン %s があります（現在 v%s）。\n"
                .. "ダウンロードして更新しますか？\n"
                .. "更新後はKOReaderの再起動が必要です。",
            release.tag, VERSION),
        ok_text = "更新する",
        cancel_text = "やめる",
        ok_callback = function()
            self:_apply_update(release.url)
        end,
    })
end

function Frame:_apply_update(url)
    UIManager:show(InfoMessage:new{
        text = "ダウンロードしています…", timeout = 2 })
    self:_schedule(0.5, function()
        local ok, err = pcall(self._apply_update_now, self, url)
        if not ok then
            logger.warn("iscremote update failed:", err)
            UIManager:show(InfoMessage:new{
                text = "アップデートに失敗しました\n"
                    .. tostring(err)
                    .. "\n現在の版はそのままです。",
            })
        end
    end)
end

function Frame:_apply_update_now(url)
    local base = DataStorage:getFullDataDir()
    local zip_path = base .. "/iscremote_update.zip"
    local tmp_dir = base .. "/iscremote_update_tmp"
    local plugin_dir = base .. "/plugins/iscremote.koplugin"
    local backup_dir = plugin_dir .. ".bak"
    local function fail(msg)
        UIManager:show(InfoMessage:new{
            text = "アップデートに失敗しました\n" .. msg
                .. "\n現在の版はそのままです。",
        })
    end
    local body, err = Client.get_follow(url, 60)
    if not body then
        fail("ダウンロード失敗: " .. tostring(err))
        return
    end
    local file = io.open(zip_path, "wb")
    if not file then
        fail("保存先を開けません")
        return
    end
    file:write(body)
    file:close()
    os.execute(string.format(
        "rm -rf '%s' && mkdir -p '%s' && unzip -o -q '%s' -d '%s'",
        tmp_dir, tmp_dir, zip_path, tmp_dir))
    local found
    local candidates = { tmp_dir .. "/iscremote.koplugin" }
    local ls = io.popen("ls -1 '" .. tmp_dir .. "' 2>/dev/null")
    if ls then
        for name in ls:lines() do
            candidates[#candidates + 1] =
                tmp_dir .. "/" .. name .. "/iscremote.koplugin"
        end
        ls:close()
    end
    for _, cand in ipairs(candidates) do
        local f = io.open(cand .. "/main.lua", "rb")
        if f then
            f:close()
            found = cand
            break
        end
    end
    if not found then
        fail("展開できませんでした（unzip不可の可能性）")
        return
    end
    local meta = io.open(found .. "/_meta.lua", "rb")
    local meta_text = meta and meta:read("*a") or ""
    if meta then meta:close() end
    local new_version = meta_text:match('version%s*=%s*"([^"]+)"')
    if not new_version then
        fail("展開した版の版数を読み取れません")
        return
    end
    local cmp = Logic.compare_versions(new_version, VERSION)
    if cmp <= 0 then
        fail("展開した版が新しくありません（v" .. new_version .. "）")
        return
    end
    os.execute(string.format("rm -rf '%s'", backup_dir))
    if not os.rename(plugin_dir, backup_dir) then
        fail("現在のプラグインを退避できません")
        return
    end
    if not os.rename(found, plugin_dir) then
        os.rename(backup_dir, plugin_dir)
        fail("新しいプラグインを配置できません")
        return
    end
    os.execute(string.format("rm -rf '%s'", tmp_dir))
    os.remove(zip_path)
    UIManager:show(InfoMessage:new{
        text = string.format(
            "v%s へ更新しました。\n"
                .. "KOReaderを再起動すると反映されます。\n"
                .. "旧版は iscremote.koplugin.bak に残してあります。",
            new_version),
    })
end

--------------------------------------------------------------------------
-- Plugin
--------------------------------------------------------------------------

local ISCRemote = WidgetContainer:extend{
    name = "iscremote",
    is_doc_only = false,
}

function ISCRemote:init()
    self.settings = Settings:new()
    if self.ui and self.ui.menu then
        self.ui.menu:registerToMainMenu(self)
    end
end

function ISCRemote:_landscape_mode()
    if self.settings:get("rotation") == "counter" then
        return Screen.DEVICE_ROTATED_COUNTER_CLOCKWISE
    end
    return Screen.DEVICE_ROTATED_CLOCKWISE
end

function ISCRemote:open_frame()
    if self.frame and not self.frame.closed then
        return
    end
    self._orig_rotation = Screen:getRotationMode()
    local mode = self:_landscape_mode()
    if Screen:getRotationMode() ~= mode then
        Screen:setRotationMode(mode)
    end
    local frame = Frame:new{
        settings = self.settings,
        on_close = function()
            if self._orig_rotation ~= nil
                and Screen:getRotationMode() ~= self._orig_rotation then
                Screen:setRotationMode(self._orig_rotation)
            end
            self._orig_rotation = nil
            self.frame = nil
            UIManager:setDirty("all", "full")
        end,
    }
    self.frame = frame
    UIManager:show(frame, "full")
end

function ISCRemote:addToMainMenu(menu_items)
    local settings = self.settings
    menu_items.iscremote = {
        text = _("ISCリモコン"),
        sorting_hint = "more_tools",
        sub_item_table = {
            {
                text = _("開く"),
                callback = function() self:open_frame() end,
            },
            {
                text_func = function()
                    local host = settings:active()
                    return _("ホスト: ")
                        .. (host and (host.name .. " (" .. host.host
                            .. ")") or "未登録")
                end,
                callback = function() self:open_frame() end,
            },
            {
                text = _("情報"),
                callback = function()
                    UIManager:show(InfoMessage:new{
                        text = "Kindle ISC Remote v" .. VERSION
                            .. "\nInterstellar Console / Stellarium"
                            .. " の手元リモコン（LAN内・認証なし）"
                            .. "\n画面: " .. Screen:getWidth()
                            .. "x" .. Screen:getHeight(),
                    })
                end,
            },
        },
    }
end

return ISCRemote
