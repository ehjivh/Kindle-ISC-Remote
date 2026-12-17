--[[--
Kindle ISC Remote -- pure logic (no KOReader dependencies).

Command-independent helpers: version comparison, GitHub release
parsing, ISC state-file parsing, defensive Stellarium status JSON
parsing, and civil date/time arithmetic. Unit-tested on the host
in tests/run_tests.lua.
--]]--

local Logic = {}

Logic.ART_INTENSITIES = { 0.1, 0.2, 0.3, 0.4, 0.5 } -- ISC GUI levels 1-5
Logic.RATES = { 1, 10, 60, 300 }

--------------------------------------------------------------------------
-- Versions / releases (adapted from astroframe)
--------------------------------------------------------------------------

function Logic.compare_versions(a, b)
    local function parts(v)
        local out = {}
        for n in tostring(v):gsub("^v", ""):gmatch("%d+") do
            out[#out + 1] = tonumber(n)
        end
        return out
    end
    local pa, pb = parts(a), parts(b)
    for i = 1, math.max(#pa, #pb) do
        local x, y = pa[i] or 0, pb[i] or 0
        if x ~= y then
            return x > y and 1 or -1
        end
    end
    return 0
end

-- Extract tag and download URL from a GitHub releases/latest JSON
-- body without a JSON parser. Prefers iscremote.koplugin.zip.
function Logic.parse_release(json)
    if type(json) ~= "string" then
        return nil
    end
    local tag = json:match('"tag_name"%s*:%s*"([^"]+)"')
    if not tag then
        return nil
    end
    local url
    for name, u in json:gmatch(
        '"name"%s*:%s*"([^"]+)"[^}]-"browser_download_url"%s*:%s*"([^"]+)"') do
        if name == "iscremote.koplugin.zip" then
            url = u
            break
        end
    end
    if not url then
        url = json:match('"zipball_url"%s*:%s*"([^"]+)"')
    end
    if not url then
        return nil
    end
    return { tag = tag, url = url }
end

--------------------------------------------------------------------------
-- ISC state file ("key,value" lines from core.output)
--------------------------------------------------------------------------

function Logic.parse_state_file(text)
    local out = {}
    if type(text) ~= "string" then
        return out
    end
    for line in (text .. "\n"):gmatch("(.-)\r?\n") do
        local k, v = line:match("^%s*([^,]+),(.*)$")
        if k then
            out[k:gsub("%s+$", "")] = (v:gsub("^%s+", ""):gsub("%s+$", ""))
        end
    end
    return out
end

-- "true"/"false" to boolean; anything else (incl. "unknown") is nil.
function Logic.to_bool(v)
    if v == true or v == "true" or v == "1" then return true end
    if v == false or v == "false" or v == "0" then return false end
    return nil
end

-- Map an art intensity (0.1..0.5) to the nearest GUI level 1..5.
-- Returns 0 for nil/zero, nil for unparseable input.
function Logic.art_level(intensity)
    local v = tonumber(intensity)
    if v == nil then return nil end
    if v <= 0 then return 0 end
    local best, best_diff = 1, math.huge
    for i, level_v in ipairs(Logic.ART_INTENSITIES) do
        local d = math.abs(v - level_v)
        if d < best_diff then
            best, best_diff = i, d
        end
    end
    return best
end

--------------------------------------------------------------------------
-- Civil date/time arithmetic (timezone-free; tables are local time)
--------------------------------------------------------------------------

-- Howard Hinnant's days-from-civil algorithm.
local function days_from_civil(y, m, d)
    y = m <= 2 and y - 1 or y
    local era = math.floor(y / 400)
    local yoe = y - era * 400
    local mp = (m + 9) % 12
    local doy = math.floor((153 * mp + 2) / 5) + d - 1
    local doe = yoe * 365 + math.floor(yoe / 4)
        - math.floor(yoe / 100) + doy
    return era * 146097 + doe - 719468
end

local function civil_from_days(z)
    z = z + 719468
    local era = math.floor(z / 146097)
    local doe = z - era * 146097
    local yoe = math.floor((doe - math.floor(doe / 1460)
        + math.floor(doe / 36524) - math.floor(doe / 146096)) / 365)
    local y = yoe + era * 400
    local doy = doe - (365 * yoe + math.floor(yoe / 4)
        - math.floor(yoe / 100))
    local mp = math.floor((5 * doy + 2) / 153)
    local d = doy - math.floor((153 * mp + 2) / 5) + 1
    local m = mp < 10 and mp + 3 or mp - 9
    return { year = m <= 2 and y + 1 or y, month = m, day = d }
end

function Logic.parse_iso(s)
    if type(s) ~= "string" then return nil end
    local y, mo, d, h, mi, sec = s:match(
        "(%d%d%d%d)-(%d%d)-(%d%d)[T ](%d%d):(%d%d):?(%d*)")
    if not y then
        y, mo, d = s:match("(%d%d%d%d)-(%d%d)-(%d%d)")
        if not y then return nil end
        h, mi, sec = "0", "0", "0"
    end
    return {
        year = tonumber(y), month = tonumber(mo), day = tonumber(d),
        hour = tonumber(h), min = tonumber(mi),
        sec = tonumber(sec) or 0,
    }
end

function Logic.format_iso(t)
    return string.format("%04d-%02d-%02dT%02d:%02d:%02d",
        t.year, t.month, t.day, t.hour, t.min, t.sec or 0)
end

function Logic.format_display(t)
    if not t then return "--" end
    return string.format("%04d-%02d-%02d %02d:%02d",
        t.year, t.month, t.day, t.hour, t.min)
end

function Logic.add_minutes(t, delta_min)
    local days = days_from_civil(t.year, t.month, t.day)
    local total = days * 1440 + t.hour * 60 + t.min + delta_min
    local ndays = math.floor(total / 1440)
    local rem = total - ndays * 1440
    local date = civil_from_days(ndays)
    date.hour = math.floor(rem / 60)
    date.min = rem % 60
    date.sec = t.sec or 0
    return date
end

-- Same calendar day at 20:00 (D-05).
function Logic.tonight20(t)
    return {
        year = t.year, month = t.month, day = t.day,
        hour = 20, min = 0, sec = 0,
    }
end

--------------------------------------------------------------------------
-- Stellarium /api/main/status, parsed defensively.
-- The exact field names are unverified (SPEC V-02), so several
-- candidate keys are tried and missing data yields nil fields.
--------------------------------------------------------------------------

function Logic.parse_status(json)
    local out = { datetime = nil, timerate = nil }
    if type(json) ~= "string" or json == "" then
        return out
    end
    for _, key in ipairs({ "local", "utc", "date", "time" }) do
        local v = json:match('"' .. key .. '"%s*:%s*"([^"]+)"')
        local dt = v and Logic.parse_iso(v)
        if dt then
            out.datetime = dt
            break
        end
    end
    for _, key in ipairs({ "timerate", "timeRate", "rate" }) do
        local v = json:match('"' .. key .. '"%s*:%s*(-?[%d%.eE+%-]+)')
        if v and tonumber(v) then
            out.timerate = tonumber(v)
            break
        end
    end
    return out
end

function Logic.format_rate(rate)
    if rate == nil then return "--" end
    if rate == 0 then return "停止" end
    if rate == math.floor(rate) then
        return "×" .. string.format("%d", rate)
    end
    return "×" .. tostring(rate)
end

--------------------------------------------------------------------------
-- Host settings validation
--------------------------------------------------------------------------

function Logic.trim(s)
    if type(s) ~= "string" then return "" end
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

-- Accept an IPv4 address or a simple hostname; reject anything that
-- could break out of a URL (spaces, slashes, credentials, ports).
function Logic.valid_host(s)
    s = Logic.trim(s)
    if s == "" or #s > 253 then return false end
    if s:match("^%d+%.%d+%.%d+%.%d+$") then
        for octet in s:gmatch("%d+") do
            if tonumber(octet) > 255 then return false end
        end
        return true
    end
    return s:match("^[%w][%w%-%.]*[%w]$") ~= nil
        or s:match("^[%w]$") ~= nil
end

--------------------------------------------------------------------------
-- Display helpers (v0.3.0)
--------------------------------------------------------------------------

-- Constellation names are shown without the suffix 座, which is
-- self-evident on a constellation button (しし座 -> しし).
-- Asterism names containing 座 (カシオペヤ座5倍線, 乙女座のＬ)
-- lose it too.
function Logic.strip_za(name)
    if type(name) ~= "string" then return name end
    return (name:gsub("座", ""))
end

-- Filled width of the battery icon for a capacity percentage.
function Logic.battery_fill(capacity, inner_w)
    local cap = tonumber(capacity) or 0
    cap = math.max(0, math.min(100, cap))
    return math.floor(inner_w * cap / 100 + 0.5)
end

--------------------------------------------------------------------------
-- Japanese sky culture defaults (v0.3.1)
--
-- Japanese constellation lines (藤井結び) are the default: on
-- connect, if the readback sky culture is not
-- japanese_misato-art or isolate-selected is on, the defaults are
-- applied once per connection. Frequent setSkyCulture calls
-- degrade performance (localInitSettings.ssc warning), so this
-- is never repeated on every poll.
--------------------------------------------------------------------------

Logic.JAPANESE_SKY_CULTURE = "japanese_misato-art"

local function sky_culture_known(sky)
    return type(sky) == "string" and sky ~= ""
        and sky ~= "unknown"
end

-- True when the Japanese defaults should be sent now. Waits for
-- a known sky-culture readback; isolate alone does not trigger
-- before that, so the two settings are applied in one send.
function Logic.japanese_defaults_needed(sky, isolate, sent)
    if sent then return false end
    if not sky_culture_known(sky) then return false end
    return sky ~= Logic.JAPANESE_SKY_CULTURE or isolate == true
end

-- True when the defaults were sent but repeated readbacks still
-- show another sky culture: the japanese_misato-art culture is
-- probably not installed on the host (unconfirmed; the settings
-- tab says so as a possibility, not a fact). Two readbacks are
-- required so a slow apply is not misreported.
function Logic.sky_culture_missing_suspected(sky, sent,
        verify_readbacks)
    if not sent then return false end
    if (tonumber(verify_readbacks) or 0) < 2 then return false end
    return sky_culture_known(sky)
        and sky ~= Logic.JAPANESE_SKY_CULTURE
end

-- Parse _tmp_starLabels.isc.txt ("name,id" lines, as read by the
-- ISC GUI get_data_from_iscserv). Keys include language variants
-- such as "Vega.ja" and ruby variants "Vega.ja^". Only numeric
-- ids are kept; anything else is dropped so a malformed file
-- cannot inject script text.
function Logic.parse_star_labels(text)
    local out = {}
    for k, v in pairs(Logic.parse_state_file(text)) do
        local id = tonumber(v)
        if id and k:match("^[%w%.%^%-]+$") then
            out[k] = math.floor(id)
        end
    end
    return out
end

--------------------------------------------------------------------------
-- Reconnect backoff (v0.3.7)
--
-- While disconnected the poll cycle is a single short probe;
-- the interval doubles after each consecutive failure so the
-- UI is not blocked by repeated connection attempts, and is
-- capped so reconnect (and the top-bar clock) lag stays
-- bounded. fail_streak 0 (connected) polls at the base
-- interval; streak 1 -> base, 2 -> 2x, 3 -> 4x, ... capped.
--------------------------------------------------------------------------

Logic.POLL_DELAY_CAP = 30 -- seconds

function Logic.poll_delay(base, fail_streak, cap)
    base = tonumber(base) or 5
    if base <= 0 then base = 5 end
    cap = tonumber(cap) or Logic.POLL_DELAY_CAP
    local streak = tonumber(fail_streak) or 0
    if streak <= 0 then return base end
    local delay = base * 2 ^ (streak - 1)
    if delay > cap then delay = cap end
    return delay
end

return Logic
