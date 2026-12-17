-- Host-side unit tests for the pure logic modules.
-- Run from the repository root:  lua5.1 tests/run_tests.lua
-- (luajit also works; KOReader itself is not required.)

package.path = "iscremote.koplugin/?.lua;" .. package.path

local Logic = require("iscremote_logic")
local Commands = require("iscremote_commands")
local Data = require("iscremote_data")

local failures = 0
local function check(name, cond)
    if cond then
        print("ok   " .. name)
    else
        failures = failures + 1
        print("FAIL " .. name)
    end
end
local function eq(name, got, want)
    check(string.format("%s (got %s, want %s)",
        name, tostring(got), tostring(want)), got == want)
end

-- All public functions must exist at load time (astroframe lesson:
-- a nested definition once broke update check on device).
for _, fn in ipairs({ "compare_versions", "parse_release",
    "parse_state_file", "to_bool", "art_level", "parse_iso",
    "format_iso", "add_minutes", "tonight20", "parse_status",
    "format_rate", "valid_host", "strip_za", "battery_fill",
    "parse_star_labels",
    "japanese_defaults_needed",
    "sky_culture_missing_suspected", "poll_delay" }) do
    check("Logic." .. fn .. " defined", type(Logic[fn]) == "function")
end
for _, fn in ipairs({ "lines", "labels", "boundaries", "art",
    "timerate", "set_date", "shift_relative", "state_query",
    "state_filename", "apply_japanese_defaults",
    "light_pollution_steps", "star_label_steps",
    "solar_off_steps" }) do
    check("Commands." .. fn .. " defined",
        type(Commands[fn]) == "function")
end

-- Versions
eq("compare newer", Logic.compare_versions("0.2.0", "0.1.0"), 1)
eq("compare older", Logic.compare_versions("v0.1.0", "0.2"), -1)
eq("compare equal", Logic.compare_versions("1.0", "1.0.0"), 0)

-- Release parsing prefers the plugin zip asset
local rel = Logic.parse_release(
    '{"tag_name":"v0.2.0","zipball_url":"https://example/zip",'
    .. '"assets":[{"name":"iscremote.koplugin.zip",'
    .. '"browser_download_url":"https://example/a.zip"}]}')
check("parse_release tag", rel and rel.tag == "v0.2.0")
check("parse_release url", rel and rel.url == "https://example/a.zip")
eq("parse_release garbage", Logic.parse_release("nope"), nil)

-- State file parsing
local st = Logic.parse_state_file(
    "Seq,7\r\nFlagLines,true\nFlagArt,false\n"
    .. "ArtIntensity,0.300000\nFlagLabels,unknown\n")
eq("state Seq", st.Seq, "7")
eq("state FlagLines", Logic.to_bool(st.FlagLines), true)
eq("state FlagArt", Logic.to_bool(st.FlagArt), false)
eq("state unknown is nil", Logic.to_bool(st.FlagLabels), nil)
eq("art_level 0.3", Logic.art_level(st.ArtIntensity), 3)
eq("art_level 0", Logic.art_level(0), 0)
eq("art_level near 0.5", Logic.art_level("0.48"), 5)
eq("art_level garbage", Logic.art_level("unknown"), nil)

-- Date arithmetic
local t = Logic.parse_iso("2026-12-17T20:04:05")
eq("parse_iso hour", t.hour, 20)
eq("format_iso roundtrip", Logic.format_iso(t), "2026-12-17T20:04:05")
eq("add +60m", Logic.format_iso(Logic.add_minutes(t, 60)),
    "2026-12-17T21:04:05")
eq("add across midnight",
    Logic.format_iso(Logic.add_minutes(
        Logic.parse_iso("2026-12-31T23:50:00"), 20)),
    "2027-01-01T00:10:00")
eq("add negative across year",
    Logic.format_iso(Logic.add_minutes(
        Logic.parse_iso("2027-01-01T00:10:00"), -20)),
    "2026-12-31T23:50:00")
eq("add leap day",
    Logic.format_iso(Logic.add_minutes(
        Logic.parse_iso("2028-02-28T23:00:00"), 120)),
    "2028-02-29T01:00:00")
eq("tonight20", Logic.format_iso(Logic.tonight20(t)),
    "2026-12-17T20:00:00")
eq("parse_iso garbage", Logic.parse_iso("hello"), nil)

-- Status parsing (defensive; field names unverified, SPEC V-02)
local s1 = Logic.parse_status(
    '{"time":{"local":"2026-12-17T20:04:05","timerate":60}}')
check("status datetime", s1.datetime and s1.datetime.hour == 20)
eq("status timerate", s1.timerate, 60)
local s2 = Logic.parse_status('{"time":{"utc":"2026-12-17 11:04:05",'
    .. '"timeRate":0}}')
check("status utc fallback", s2.datetime and s2.datetime.hour == 11)
eq("status timerate 0", s2.timerate, 0)
local s3 = Logic.parse_status("{}")
eq("status empty datetime", s3.datetime, nil)
eq("status empty rate", s3.timerate, nil)
eq("status nil input", Logic.parse_status(nil).datetime, nil)
eq("format_rate 60", Logic.format_rate(60), "×60")
eq("format_rate 0", Logic.format_rate(0), "停止")
eq("format_rate nil", Logic.format_rate(nil), "--")

-- Host validation
check("valid ipv4", Logic.valid_host("192.168.0.10"))
check("valid hostname", Logic.valid_host("misato-pc.local"))
check("invalid octet", not Logic.valid_host("192.168.0.999"))
check("invalid slash", not Logic.valid_host("192.168.0.1/admin"))
check("invalid space", not Logic.valid_host("a b"))
check("invalid empty", not Logic.valid_host("  "))
check("invalid credentials", not Logic.valid_host("user@host"))

-- Commands (whitelist shapes)
eq("cmd lines on", Commands.lines(true),
    "ConstellationMgr.setFlagLines(true);")
eq("cmd art off", Commands.art(0),
    "ConstellationMgr.setFlagArt(false);")
check("cmd art 3", Commands.art(3):find("setArtIntensity%(0%.3%)")
    ~= nil)
check("cmd art clamp", Commands.art(99):find("0%.5") ~= nil)
eq("cmd timerate", Commands.timerate(60), "core.setTimeRate(60.000);")
eq("cmd set_date", Commands.set_date("2026-12-17T20:00:00"),
    'core.setDate("2026-12-17T20:00:00", "local");')
eq("cmd set_date rejects injection",
    Commands.set_date('x"); evil();//'), nil)
eq("state filename", Commands.state_filename(3),
    "_tmp_iscremote_3.isc.txt")
local q = Commands.state_query(3, 7)
check("state query seq", q:find("Seq,7", 1, true) ~= nil)
check("state query file",
    q:find("_tmp_iscremote_3.isc.txt", 1, true) ~= nil)
check("state query guards getters",
    q:find("catch", 1, true) ~= nil)

-- Constellation data (extracted from ISC GUI)
local native_count = 0
for _ in pairs(Data.NATIVE_TO_ENGLISH) do
    native_count = native_count + 1
end
eq("native table 88", native_count, 88)
eq("Leo english", Data.NATIVE_TO_ENGLISH["Leo"], "Lion")
eq("spring count", #Data.SEASONS.spring.constellations, 13)
eq("summer count", #Data.SEASONS.summer.constellations, 13)
eq("autumn count", #Data.SEASONS.autumn.constellations, 13)
eq("winter count", #Data.SEASONS.winter.constellations, 12)
eq("spring asterisms", #Data.SEASONS.spring.asterisms, 7)
eq("winter asterisms", #Data.SEASONS.winter.asterisms, 5)
for season, data in pairs(Data.SEASONS) do
    for _, c in ipairs(data.constellations) do
        check("ja name " .. season .. " " .. c.names[1],
            type(c.ja) == "string" and #c.ja > 0)
        for _, n in ipairs(c.names) do
            check("native known " .. n,
                Data.NATIVE_TO_ENGLISH[n] ~= nil)
        end
    end
end
local argo = Data.SEASONS.winter.constellations[12]
eq("argo ja", argo.ja, "アルゴ船座")
eq("argo names", #argo.names, 4)

-- Constellation steps: native + english both sent
local steps = Commands.constellation_steps({ "Leo" }, true)
eq("leo steps", #steps, 2)
check("leo native", steps[1].direct:find('"Leo"', 1, true) ~= nil)
check("leo english", steps[2].direct:find('"Lion"', 1, true) ~= nil)
local boo = Commands.constellation_steps({ "Bootes" }, false)
eq("bootes steps", #boo, 2) -- Bootes + Boötes (english == native)
check("bootes deselect",
    boo[1].direct:find("deselectConstellation", 1, true) ~= nil)
local same = Commands.constellation_steps({ "Orion" }, true)
eq("orion single step", #same, 1)
local ast = Commands.asterism_steps("Summer Triangle", true)
check("asterism select",
    ast[1].direct:find("selectAsterism('Summer Triangle')",
        1, true) ~= nil)
eq("asterism rejects injection",
    Commands.asterism_steps("x');evil();//", true), nil)
eq("const all file",
    Commands.constellation_all_steps("all")[1].run,
    "setConstellationAll.ssc")
eq("const zodiac file",
    Commands.constellation_all_steps("zodiac")[1].run,
    "setEclipticConstellationAll.ssc")
eq("const none file",
    Commands.constellation_all_steps("none")[1].run,
    "unsetConstellationAll.ssc")

-- Toggle / amount commands
check("atmosphere on", Commands.toggle("atmosphere", true)[1]
    .direct:find("setFlagAtmosphere%(true%)") ~= nil)
check("fog on sets atmosphere too",
    Commands.toggle("fog", true)[1].direct
        :find("setFlagAtmosphere%(true%)") ~= nil)
eq("cardinal run file", Commands.toggle("cardinal", true)[1].run,
    "setCardinal.ssc")
eq("solar show steps", #Commands.toggle("solar_show", true), 2)
check("grid az", Commands.toggle("grid_az", false)[1].direct
    :find("setFlagAzimuthalGrid%(false%)") ~= nil)
check("milkyway", Commands.milkyway(0.5)[1].direct
    :find("MilkyWay%.setIntensity%(0%.5%)") ~= nil)
eq("dso catalog invalid", Commands.dso_catalog(3), nil)
check("planet scale 400", Commands.planet_scale(400)[1].direct
    :find("setPlanetScale%(400%.0%)") ~= nil)
check("state query ext getters",
    q:find("FlagLandscape", 1, true) ~= nil)

-- v0.3.0: strip 座, battery icon, sky culture, star labels
eq("strip_za leo", Logic.strip_za("しし座"), "しし")
eq("strip_za argo", Logic.strip_za("アルゴ船座"), "アルゴ船")
eq("strip_za crux", Logic.strip_za("みなみじゅうじ座"),
    "みなみじゅうじ")
eq("strip_za asterism", Logic.strip_za("カシオペヤ座5倍線"),
    "カシオペヤ5倍線")
eq("strip_za none", Logic.strip_za("北斗七星"), "北斗七星")
for season, data in pairs(Data.SEASONS) do
    for _, c in ipairs(data.constellations) do
        check("no za " .. season .. " " .. c.ja,
            Logic.strip_za(c.ja):find("座", 1, true) == nil)
    end
    check("stars exist " .. season,
        type(data.stars) == "table" and #data.stars >= 5)
end
eq("spring stars", #Data.SEASONS.spring.stars, 9)
eq("summer stars", #Data.SEASONS.summer.stars, 6)
eq("autumn stars", #Data.SEASONS.autumn.stars, 5)
eq("winter stars", #Data.SEASONS.winter.stars, 11)
eq("battery full", Logic.battery_fill(100, 56), 56)
eq("battery half", Logic.battery_fill(50, 56), 28)
eq("battery empty", Logic.battery_fill(0, 56), 0)
eq("battery clamp over", Logic.battery_fill(150, 56), 56)
eq("battery clamp under", Logic.battery_fill(-5, 56), 0)
eq("battery nil", Logic.battery_fill(nil, 56), 0)
check("state query sky culture",
    q:find("SkyCulture", 1, true) ~= nil
    and q:find("core.getSkyCulture", 1, true) ~= nil)
check("state query isolate",
    q:find("getFlagIsolateSelected", 1, true) ~= nil)
local diag = Logic.parse_state_file(
    "SkyCulture,japanese_misato-art\n"
    .. "FlagIsolateSelected,false\n")
eq("diag sky culture", diag.SkyCulture, "japanese_misato-art")
eq("diag isolate", Logic.to_bool(diag.FlagIsolateSelected), false)
eq("cmd japanese defaults", Commands.apply_japanese_defaults(),
    'core.setSkyCulture("japanese_misato-art");'
    .. ' ConstellationMgr.setFlagIsolateSelected(false);')
-- v0.3.1: auto-apply decision + missing-culture suspicion
eq("defaults needed modern",
    Logic.japanese_defaults_needed("modern", true, false), true)
eq("defaults needed isolate only",
    Logic.japanese_defaults_needed(
        "japanese_misato-art", true, false), true)
eq("defaults not needed japanese",
    Logic.japanese_defaults_needed(
        "japanese_misato-art", false, false), false)
eq("defaults not resent",
    Logic.japanese_defaults_needed("modern", true, true), false)
eq("defaults wait unknown sky",
    Logic.japanese_defaults_needed(nil, true, false), false)
eq("defaults wait unknown literal",
    Logic.japanese_defaults_needed("unknown", true, false),
    false)
eq("missing suspected after 2 readbacks",
    Logic.sky_culture_missing_suspected("modern", true, 2),
    true)
eq("missing not suspected after 1 readback",
    Logic.sky_culture_missing_suspected("modern", true, 1),
    false)
eq("missing not suspected when japanese",
    Logic.sky_culture_missing_suspected(
        "japanese_misato-art", true, 5), false)
eq("missing not suspected before send",
    Logic.sky_culture_missing_suspected("modern", false, 5),
    false)
eq("light pollution on file",
    Commands.light_pollution_steps(true)[1].run,
    "setLightPollution.ssc")
eq("light pollution on landscape",
    Commands.light_pollution_steps(true)[2].run,
    "setLandscape.ssc")
eq("light pollution off file",
    Commands.light_pollution_steps(false)[1].run,
    "unsetLightPollution.ssc")
local ids = Logic.parse_star_labels(
    "Vega,10\nVega.ja,11\nVega.ja^,12\nSun,20\nSun.ja,21\n"
    .. "Bad,evil\nBad Key,30\n")
eq("star id ja", ids["Vega.ja"], 11)
eq("star id ruby", ids["Vega.ja^"], 12)
eq("star id rejects non-numeric", ids["Bad"], nil)
eq("star id rejects bad key", ids["Bad Key"], nil)
local vega_on = Commands.star_label_steps(ids, "Vega", true)
eq("vega on steps", #vega_on, 4) -- hide 3 variants + show ja
check("vega shows ja",
    vega_on[4].direct:find("setLabelShow%(11,true%)") ~= nil)
local vega_off = Commands.star_label_steps(ids, "Vega", false)
eq("vega off steps", #vega_off, 3)
eq("star unknown name", #Commands.star_label_steps(ids,
    "Nope", true), 0)
eq("star no ids", #Commands.star_label_steps(nil, "Vega",
    true), 0)
local sol_off = Commands.solar_off_steps(ids)
eq("solar off last file", sol_off[#sol_off].run,
    "setLandscape.ssc")
eq("solar off script", sol_off[#sol_off - 1].run,
    "unsetSolarSystemLightPollution.ssc")
check("solar off hides sun label",
    sol_off[1].direct:find("setLabelShow%(20,false%)") ~= nil)

-- Reconnect backoff (v0.3.7): base while connected, then
-- doubling per consecutive failure, capped at 30s.
eq("poll delay connected", Logic.poll_delay(5, 0), 5)
eq("poll delay streak1", Logic.poll_delay(5, 1), 5)
eq("poll delay streak2", Logic.poll_delay(5, 2), 10)
eq("poll delay streak3", Logic.poll_delay(5, 3), 20)
eq("poll delay capped", Logic.poll_delay(5, 4), 30)
eq("poll delay cap holds", Logic.poll_delay(5, 20), 30)
eq("poll delay bad base", Logic.poll_delay(nil, 2), 10)
eq("poll delay custom cap", Logic.poll_delay(5, 10, 60), 60)

if failures > 0 then
    print(string.format("%d failure(s)", failures))
    os.exit(1)
end
print("all tests passed")
