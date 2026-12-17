--[[--
Kindle ISC Remote -- Stellarium command whitelist.

Every code string sent to POST /api/scripts/direct is built here
from fixed templates and validated parameters. User input is never
interpolated into a script.
--]]--

local Logic = require("iscremote_logic")
local Data = require("iscremote_data")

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


--------------------------------------------------------------------------
-- Display toggles. Code strings are taken from ISC misato-gui.tcl
-- send_ssc_lines / exec_ssc_on_server call sites (2026-12-17).
-- Each entry returns a list of steps: {direct = code} or
-- {run = filename} for POST /api/scripts/run.
--------------------------------------------------------------------------

local TOGGLES = {
    atmosphere = function(on)
        if on then
            return { { direct =
                "LandscapeMgr.setFlagFog(false);"
                .. " LandscapeMgr.setFlagAtmosphere(true);" } }
        end
        return { { direct =
            "LandscapeMgr.setFlagFog(false);"
            .. " LandscapeMgr.setFlagAtmosphere(false);" } }
    end,
    fog = function(on)
        if on then
            return { { direct =
                "LandscapeMgr.setFlagAtmosphere(true);"
                .. " LandscapeMgr.setFlagFog(true);" } }
        end
        return { { direct = "LandscapeMgr.setFlagFog(false);" } }
    end,
    landscape = function(on)
        return { { direct = "LandscapeMgr.setFlagLandscape("
            .. bool_str(on) .. ");" } }
    end,
    cardinal = function(on)
        -- GUI set_cardinal may use the ruby variant depending on
        -- a host-side flag the Kindle cannot see; plain variant
        -- is used here (unverified which the host prefers).
        return { { run = on and "setCardinal.ssc"
            or "unsetCardinal.ssc" } }
    end,
    star_labels = function(on, amount)
        amount = tonumber(amount) or 0
        if not on then amount = 0 end
        return { { direct = string.format(
            "StarMgr.setFlagLabels(%s);"
                .. " StarMgr.setLabelsAmount(%.1f);",
            bool_str(on and amount > 0), amount) } }
    end,
    solar_show = function(on)
        if on then
            return { { run = "setSolarSystem.ssc" },
                { run = "updateLightMoonPollution.ssc" } }
        end
        return { { run = "unsetSolarSystem.ssc" },
            { run = "updateLightMoonPollution.ssc" } }
    end,
    solar_labels = function(on, amount)
        amount = tonumber(amount) or 0
        if not on then amount = 0 end
        return { { direct = string.format(
            "SolarSystem.setFlagLabels(%s);"
                .. " SolarSystem.setLabelsAmount(%.1f);",
            bool_str(on and amount > 0), amount) } }
    end,
    orbits = function(on)
        if on then
            -- GUI SET button (non-25 branch form).
            return { { direct =
                "SolarSystem.setOrbitColorStyle('one_color');" },
                { run = "setPlanetaryOrbits.ssc" } }
        end
        return { { direct = "SolarSystem.setFlagOrbits(false);" } }
    end,
    grid_az = function(on)
        return { { direct = "GridLinesMgr.setFlagAzimuthalGrid("
            .. bool_str(on) .. ");" } }
    end,
    grid_ecl = function(on)
        return { { direct = "GridLinesMgr.setFlagEclipticGrid("
            .. bool_str(on) .. ");" } }
    end,
    grid_eq = function(on)
        return { { direct = "GridLinesMgr.setFlagEquatorGrid("
            .. bool_str(on) .. ");" } }
    end,
    aster_labels = function(on)
        return { { direct = "AsterismMgr.setFlagLabels("
            .. bool_str(on) .. ");" } }
    end,
    dso_show = function(on)
        return { { direct = "NebulaMgr.setFlagHints("
            .. bool_str(on) .. "); NebulaMgr.setFlagShow("
            .. bool_str(on) .. ");" } }
    end,
}

function Commands.toggle(key, on, amount)
    local fn = TOGGLES[key]
    if not fn then return nil end
    return fn(on and true or false, amount)
end

function Commands.milkyway(value)
    value = math.max(0, tonumber(value) or 0)
    return { { direct = string.format(
        "MilkyWay.setIntensity(%.1f);", value) } }
end

function Commands.dso_catalog(n)
    n = tonumber(n)
    if n ~= 1 and n ~= 2 and n ~= 4 then return nil end
    return { { direct = string.format(
        "NebulaMgr.setCatalogFilters(%d);", n) } }
end

function Commands.dso_amounts(hints, labels)
    return { { direct = string.format(
        "NebulaMgr.setHintsAmount(%.1f);"
            .. " NebulaMgr.setLabelsAmount(%.1f);",
        math.max(0, tonumber(hints) or 0),
        math.max(0, tonumber(labels) or 0)) } }
end

-- Planet scale steps; 400x is a GUI button, the rest go through
-- the same send_ssc_of_solpscale numeric path.
function Commands.planet_scale(value)
    value = tonumber(value) or 1
    if value <= 1 then
        return { { direct =
            "SolarSystem.setFlagPlanetScale(false);"
            .. " SolarSystem.setPlanetScale(1.0);" } }
    end
    return { { direct = string.format(
        "SolarSystem.setFlagPlanetScale(true);"
            .. " SolarSystem.setPlanetScale(%.1f);", value) } }
end

--------------------------------------------------------------------------
-- Individual constellations / asterisms.
--
-- The Kindle does not know the host Stellarium version, so for
-- each constellation both the native (学名) and the v25.1+ English
-- (通称) names are sent as separate direct POSTs; one of them is
-- expected to be ineffective on any given host (unverified).
-- Bootes additionally gets the Boötes spelling, as in the GUI.
--------------------------------------------------------------------------

local function quote_name(name)
    -- Names come only from iscremote_data; reject anything else.
    if type(name) ~= "string"
        or name:match("^[%w%s%-%(%)'\128-\255]+$") == nil then
        return nil
    end
    return name
end

function Commands.constellation_steps(names, on)
    local verb = on and "selectConstellation"
        or "deselectConstellation"
    local steps = {}
    for _, native in ipairs(names or {}) do
        local variants = { native }
        local english = Data.NATIVE_TO_ENGLISH[native]
        if english and english ~= native then
            variants[#variants + 1] = english
        end
        if native == "Bootes" then
            -- Boötes with UTF-8 diaeresis, as built in the GUI.
            variants[#variants + 1] = "Bo\195\182tes"
        end
        for _, name in ipairs(variants) do
            if quote_name(name) then
                steps[#steps + 1] = { direct = string.format(
                    'ConstellationMgr.%s("%s");', verb, name) }
            end
        end
    end
    return steps
end

function Commands.asterism_steps(name, on)
    if not quote_name(name) then return nil end
    if on then
        return { { direct =
            "AsterismMgr.setFlagIsolateAsterismSelected(true);"
            .. " AsterismMgr.selectAsterism('" .. name .. "');"
            .. " AsterismMgr.setFlagLines(true);" } }
    end
    return { { direct =
        "AsterismMgr.setFlagIsolateAsterismSelected(true);"
        .. " AsterismMgr.deselectAsterism('" .. name .. "');" } }
end

-- Whole-set scripts run on the host (exec_ssc_on_server form).
function Commands.constellation_all_steps(kind)
    local file = ({
        all = "setConstellationAll.ssc",
        zodiac = "setEclipticConstellationAll.ssc",
        none = "unsetConstellationAll.ssc",
    })[kind]
    if not file then return nil end
    return { { run = file } }
end

--------------------------------------------------------------------------
-- Sky culture / light pollution / solar-system off / star labels.
-- Code strings from ISC misato-gui.tcl (2026-12-17).
--------------------------------------------------------------------------

-- Japanese defaults, applied automatically once per connection
-- when the readback differs (v0.3.1; no manual switch button).
-- Same code as ISC initialization (localInitSettings.ssc with
-- localConfig.ssc sky_culture_id="japanese_misato-art", plus
-- setFlagIsolateSelected(false)): with isolate on and nothing
-- selected, no constellation lines show at all. Frequent
-- setSkyCulture calls degrade performance, so the caller sends
-- this at most once per connection.
function Commands.apply_japanese_defaults()
    return 'core.setSkyCulture("japanese_misato-art");'
        .. ' ConstellationMgr.setFlagIsolateSelected(false);'
end

-- GUI 光害・太陽系 ON / Off buttons.
function Commands.light_pollution_steps(on)
    if on then
        return { { run = "setLightPollution.ssc" },
            { run = "setLandscape.ssc" } }
    end
    return { { run = "unsetLightPollution.ssc" },
        { run = "setLandscape.ssc" } }
end

-- Star label show/hide, following GUI update_star_labels
-- (Japanese path): first hide every variant of the name, then
-- show the .ja variant (the ruby .ja^ variant is used by the GUI
-- only when its host-side ruby flag is on, which the Kindle
-- cannot see). ids is the parsed _tmp_starLabels.isc.txt map;
-- without an id for the name, no steps are produced.
function Commands.star_label_steps(ids, name, on)
    if type(ids) ~= "table" or not quote_name(name) then
        return {}
    end
    local steps = {}
    local prefix = name .. "."
    local keys = {}
    for k in pairs(ids) do
        if k == name or k:sub(1, #prefix) == prefix then
            keys[#keys + 1] = k
        end
    end
    table.sort(keys)
    for _, k in ipairs(keys) do
        steps[#steps + 1] = { direct = string.format(
            "LabelMgr.setLabelShow(%d,false);", ids[k]) }
    end
    if on then
        local show = ids[name .. ".ja"] or ids[name]
        if show then
            steps[#steps + 1] = { direct = string.format(
                "LabelMgr.setLabelShow(%d,true);", show) }
        end
    end
    return steps
end

-- GUI 太陽系OFF button: unset_solarsystem with an argument hides
-- the solar-system labels and runs
-- unsetSolarSystemLightPollution.ssc + setLandscape.ssc.
function Commands.solar_off_steps(ids)
    local steps = {}
    for _, name in ipairs(Data.SOLAR_LABEL_NAMES) do
        for _, step in ipairs(
                Commands.star_label_steps(ids, name, false)) do
            steps[#steps + 1] = step
        end
    end
    steps[#steps + 1] = { run = "unsetSolarSystemLightPollution.ssc" }
    steps[#steps + 1] = { run = "setLandscape.ssc" }
    return steps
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
        "core.output(\"FlagLandscape,\" + _isc_g(function(){"
            .. "return LandscapeMgr.getFlagLandscape();}));",
        "core.output(\"MilkyWayIntensity,\" + _isc_g(function(){"
            .. "return MilkyWay.getIntensity();}));",
        "core.output(\"StarLabelsAmount,\" + _isc_g(function(){"
            .. "return StarMgr.getLabelsAmount();}));",
        "core.output(\"SolarLabelsAmount,\" + _isc_g(function(){"
            .. "return SolarSystem.getLabelsAmount();}));",
        "core.output(\"PlanetScale,\" + _isc_g(function(){"
            .. "return SolarSystem.getPlanetScale();}));",
        "core.output(\"DsoHintsAmount,\" + _isc_g(function(){"
            .. "return NebulaMgr.getHintsAmount();}));",
        "core.output(\"DsoLabelsAmount,\" + _isc_g(function(){"
            .. "return NebulaMgr.getLabelsAmount();}));",
        "core.output(\"TimeRate,\" + _isc_g(function(){"
            .. "return core.getTimeRate();}));",
        "core.output(\"SkyCulture,\" + _isc_g(function(){"
            .. "return core.getSkyCulture();}));",
        "core.output(\"FlagIsolateSelected,\" + _isc_g(function(){"
            .. "return ConstellationMgr"
            .. ".getFlagIsolateSelected();}));",
        "core.saveOutputAs(\"" .. fname .. "\");",
    }, "\n")
end

return Commands
