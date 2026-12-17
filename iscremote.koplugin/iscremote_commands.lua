--[[--
Kindle ISC Remote -- Stellarium command whitelist.

Every code string sent to POST /api/scripts/direct is built here
from fixed templates and validated parameters. User input is never
interpolated into a script.
--]]--

local Logic = require("iscremote_logic")

local Commands = {}

local function bool_str(v)
    return v and "true" or "false"
end

function Commands.lines(on)
    return "ConstellationMgr.setFlagLines(" .. bool_str(on) .. ");"
end

function Commands.labels(on)
    return "ConstellationMgr.setFlagLabels(" .. bool_str(on) .. ");"
end

function Commands.boundaries(on)
    return "ConstellationMgr.setFlagBoundaries(" .. bool_str(on) .. ");"
end

-- level 0 = Off, 1..5 = ISC GUI intensities 0.1..0.5 (D-03).
function Commands.art(level)
    level = tonumber(level)
    if not level or level <= 0 then
        return "ConstellationMgr.setFlagArt(false);"
    end
    level = math.min(5, math.max(1, math.floor(level)))
    return string.format(
        "ConstellationMgr.setFlagArt(true);"
            .. " ConstellationMgr.setArtIntensity(%.1f);",
        Logic.ART_INTENSITIES[level])
end

function Commands.timerate(rate)
    rate = tonumber(rate) or 0
    return string.format("core.setTimeRate(%.3f);", rate)
end

-- iso must come from Logic.format_iso (fixed shape, re-validated).
function Commands.set_date(iso)
    if type(iso) ~= "string"
        or not iso:match("^%d%d%d%d%-%d%d%-%d%dT%d%d:%d%d:%d%d$") then
        return nil
    end
    return 'core.setDate("' .. iso .. '", "local");'
end

-- Relative shift, used only when the current Stellarium datetime is
-- unknown. The relative syntax is unverified (SPEC V-06); the
-- absolute path in main.lua is the primary route.
function Commands.shift_relative(delta_min)
    delta_min = math.floor(tonumber(delta_min) or 0)
    local sign = delta_min < 0 and "-" or "+"
    return string.format('core.setDate("%s%d minutes", "local");',
        sign, math.abs(delta_min))
end

function Commands.state_filename(remote_id)
    return string.format("_tmp_iscremote_%d.isc.txt",
        math.floor(tonumber(remote_id) or 0))
end

-- Kindle-side state query (D-02: ISC files are never modified).
-- Each getter is wrapped so a missing getter yields "unknown" for
-- that item instead of aborting the whole script; the caller then
-- falls back to the assumed state for that item. The Seq value
-- lets the caller reject a stale file from an earlier query.
function Commands.state_query(remote_id, seq)
    local fname = Commands.state_filename(remote_id)
    seq = math.floor(tonumber(seq) or 0)
    return table.concat({
        "function _isc_g(f){try{return f();}"
            .. "catch(e){return \"unknown\";}}",
        "core.output(\"Seq," .. seq .. "\");",
        "core.output(\"FlagLines,\" + _isc_g(function(){"
            .. "return ConstellationMgr.getFlagLines();}));",
        "core.output(\"FlagArt,\" + _isc_g(function(){"
            .. "return ConstellationMgr.getFlagArt();}));",
        "core.output(\"ArtIntensity,\" + _isc_g(function(){"
            .. "return ConstellationMgr.getArtIntensity();}));",
        "core.output(\"FlagLabels,\" + _isc_g(function(){"
            .. "return ConstellationMgr.getFlagLabels();}));",
        "core.output(\"FlagBoundaries,\" + _isc_g(function(){"
            .. "return ConstellationMgr.getFlagBoundaries();}));",
        "core.output(\"TimeRate,\" + _isc_g(function(){"
            .. "return core.getTimeRate();}));",
        "core.saveOutputAs(\"" .. fname .. "\");",
    }, "\n")
end

return Commands
