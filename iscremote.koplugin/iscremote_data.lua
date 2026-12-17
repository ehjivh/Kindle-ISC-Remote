--[[--
Kindle ISC Remote -- constellation / asterism data.

Extracted 2026-12-17 from ISC misato-gui.tcl (seasonal frames,
update_constellations / update_asterisms buttons,
asarr_native_to_english) and transl.ja.tcl (Japanese names).
Season order follows the GUI pack order; winter Puppis/Carina
single frames are not packed in the GUI (only the Argo composite
is shown), so they are omitted here too.
--]]

local Data = {}

-- 学名 (native) -> 通称 (Stellarium v25.1+ English name), 88 entries.
Data.NATIVE_TO_ENGLISH = {
    ["Aquila"] = "Eagle",
    ["Andromeda"] = "Andromeda",
    ["Sculptor"] = "Sculptor",
    ["Ara"] = "Altar",
    ["Libra"] = "Scales",
    ["Cetus"] = "Whale",
    ["Aries"] = "Ram",
    ["Scutum"] = "Shield",
    ["Pyxis"] = "Mariner Compass",
    ["Bootes"] = "Bootes",
    ["Caelum"] = "Engraving Tool",
    ["Chamaeleon"] = "Chameleon",
    ["Cancer"] = "Crab",
    ["Capricornus"] = "Capricornus",
    ["Carina"] = "Keel",
    ["Cassiopeia"] = "Cassiopeia",
    ["Centaurus"] = "Centaur",
    ["Cepheus"] = "Cepheus",
    ["Coma Berenices"] = "Bernice's Hair",
    ["Canes Venatici"] = "Hunting Dogs",
    ["Auriga"] = "Charioteer",
    ["Columba"] = "Dove",
    ["Circinus"] = "Drawing Compass",
    ["Crater"] = "Cup",
    ["Corona Australis"] = "Southern Crown",
    ["Corona Borealis"] = "Northern Crown",
    ["Corvus"] = "Crow",
    ["Crux"] = "Southern Cross",
    ["Cygnus"] = "Swan",
    ["Delphinus"] = "Dolphin",
    ["Dorado"] = "Swordfish",
    ["Draco"] = "Dragon",
    ["Norma"] = "Carpenter's Square",
    ["Eridanus"] = "Eridanus",
    ["Sagitta"] = "Arrow",
    ["Fornax"] = "Furnace",
    ["Gemini"] = "Twins",
    ["Camelopardalis"] = "Giraffe",
    ["Canis Major"] = "Greater Dog",
    ["Ursa Major"] = "Great Bear",
    ["Grus"] = "Crane",
    ["Hercules"] = "Hercules",
    ["Horologium"] = "Clock",
    ["Hydra"] = "Water Snake",
    ["Hydrus"] = "Lesser Water Snake",
    ["Indus"] = "Indian",
    ["Lacerta"] = "Lizard",
    ["Monoceros"] = "Unicorn",
    ["Lepus"] = "Hare",
    ["Leo"] = "Lion",
    ["Lupus"] = "Wolf",
    ["Lynx"] = "Lynx",
    ["Lyra"] = "Lyre",
    ["Antlia"] = "Air Pump",
    ["Microscopium"] = "Microscope",
    ["Musca"] = "Fly",
    ["Octans"] = "Octant",
    ["Apus"] = "Bird of Paradise",
    ["Ophiuchus"] = "Serpent Bearer",
    ["Orion"] = "Orion",
    ["Pavo"] = "Peacock",
    ["Pegasus"] = "Pegasus",
    ["Pictor"] = "Painter's Easel",
    ["Perseus"] = "Perseus",
    ["Equuleus"] = "Little Horse",
    ["Canis Minor"] = "Lesser Dog",
    ["Leo Minor"] = "Lesser Lion",
    ["Vulpecula"] = "Fox",
    ["Ursa Minor"] = "Lesser Bear",
    ["Phoenix"] = "Phoenix",
    ["Pisces"] = "Fishes",
    ["Piscis Austrinus"] = "Southern Fish",
    ["Volans"] = "Flying Fish",
    ["Puppis"] = "Stern",
    ["Reticulum"] = "Reticle",
    ["Sagittarius"] = "Archer",
    ["Scorpius"] = "Scorpion",
    ["Serpens"] = "Serpent",
    ["Sextans"] = "Sextant",
    ["Mensa"] = "Table Mountain",
    ["Taurus"] = "Bull",
    ["Telescopium"] = "Telescope",
    ["Tucana"] = "Toucan",
    ["Triangulum"] = "Triangle",
    ["Triangulum Australe"] = "Southern Triangle",
    ["Aquarius"] = "Water Bearer",
    ["Virgo"] = "Maiden",
    ["Vela"] = "Sails",
}

Data.SEASONS = {
    spring = {
        constellations = {
            { ja = "おおぐま座", names = { "Ursa Major" } },
            { ja = "こぐま座", names = { "Ursa Minor" } },
            { ja = "しし座", names = { "Leo" } },
            { ja = "うしかい座", names = { "Bootes" } },
            { ja = "おとめ座", names = { "Virgo" } },
            { ja = "からす座", names = { "Corvus" } },
            { ja = "かに座", names = { "Cancer" } },
            { ja = "かみのけ座", names = { "Coma Berenices" } },
            { ja = "りょうけん座", names = { "Canes Venatici" } },
            { ja = "うみへび座", names = { "Hydra" } },
            { ja = "コップ座", names = { "Crater" } },
            { ja = "ケンタウルス座", names = { "Centaurus" } },
            { ja = "みなみじゅうじ座", names = { "Crux" } },
        },
        asterisms = {
            { ja = "北斗七星", name = "Big Dipper (Plough)" },
            { ja = "北斗七星5倍線", name = "Big Dipper to Polaris" },
            { ja = "春の大三角", name = "Spring Triangle" },
            { ja = "春の大曲線", name = "Spring Curve" },
            { ja = "春のDiamond", name = "Great Diamond" },
            { ja = "乙女座のＬ", name = "L of Virgo" },
            { ja = "カシオペヤ座5倍線", name = "Cassiopeia to Polaris" },
        },
    },
    summer = {
        constellations = {
            { ja = "はくちょう座", names = { "Cygnus" } },
            { ja = "こと座", names = { "Lyra" } },
            { ja = "わし座", names = { "Aquila" } },
            { ja = "さそり座", names = { "Scorpius" } },
            { ja = "いて座", names = { "Sagittarius" } },
            { ja = "てんびん座", names = { "Libra" } },
            { ja = "ヘルクレス座", names = { "Hercules" } },
            { ja = "かんむり座", names = { "Corona Borealis" } },
            { ja = "へびつかい座", names = { "Ophiuchus" } },
            { ja = "へび座", names = { "Serpens" } },
            { ja = "りゅう座", names = { "Draco" } },
            { ja = "いるか座", names = { "Delphinus" } },
            { ja = "おおかみ座", names = { "Lupus" } },
        },
        asterisms = {
            { ja = "北斗七星", name = "Big Dipper (Plough)" },
            { ja = "北斗七星5倍線", name = "Big Dipper to Polaris" },
            { ja = "夏の大三角", name = "Summer Triangle" },
            { ja = "北十字", name = "Northern Cross" },
            { ja = "ティーポット", name = "Teapot" },
            { ja = "南斗六星", name = "Milk Dipper" },
            { ja = "カシオペヤ座5倍線", name = "Cassiopeia to Polaris" },
        },
    },
    autumn = {
        constellations = {
            { ja = "カシオペヤ座", names = { "Cassiopeia" } },
            { ja = "ペガスス座", names = { "Pegasus" } },
            { ja = "アンドロメダ座", names = { "Andromeda" } },
            { ja = "ペルセウス座", names = { "Perseus" } },
            { ja = "ケフェウス座", names = { "Cepheus" } },
            { ja = "うお座", names = { "Pisces" } },
            { ja = "くじら座", names = { "Cetus" } },
            { ja = "みなみのうお座", names = { "Piscis Austrinus" } },
            { ja = "みずがめ座", names = { "Aquarius" } },
            { ja = "おひつじ座", names = { "Aries" } },
            { ja = "やぎ座", names = { "Capricornus" } },
            { ja = "つる座", names = { "Grus" } },
            { ja = "ちょうこくしつ座", names = { "Sculptor" } },
        },
        asterisms = {
            { ja = "北斗七星", name = "Big Dipper (Plough)" },
            { ja = "北斗七星5倍線", name = "Big Dipper to Polaris" },
            { ja = "秋の四辺形", name = "Great Square of Pegasus" },
            { ja = "四辺形から北極星", name = "Great Square to Polaris" },
            { ja = "メドゥーサの首", name = "Head of Medusa Gorgon" },
            { ja = "カシオペヤ座5倍線", name = "Cassiopeia to Polaris" },
        },
    },
    winter = {
        constellations = {
            { ja = "オリオン座", names = { "Orion" } },
            { ja = "おおいぬ座", names = { "Canis Major" } },
            { ja = "こいぬ座", names = { "Canis Minor" } },
            { ja = "ふたご座", names = { "Gemini" } },
            { ja = "おうし座", names = { "Taurus" } },
            { ja = "ぎょしゃ座", names = { "Auriga" } },
            { ja = "うさぎ座", names = { "Lepus" } },
            { ja = "はと座", names = { "Columba" } },
            { ja = "いっかくじゅう座", names = { "Monoceros" } },
            { ja = "きりん座", names = { "Camelopardalis" } },
            { ja = "やまねこ座", names = { "Lynx" } },
            { ja = "アルゴ船座", names = { "Carina", "Puppis", "Vela", "Pyxis" } },
        },
        asterisms = {
            { ja = "北斗七星", name = "Big Dipper (Plough)" },
            { ja = "北斗七星5倍線", name = "Big Dipper to Polaris" },
            { ja = "冬の大三角", name = "Winter Triangle" },
            { ja = "冬のダイヤモンド", name = "Winter Hexagon (Winter Circle)" },
            { ja = "カシオペヤ座5倍線", name = "Cassiopeia to Polaris" },
        },
    },
}

-- Seasonal star labels, from ISC GUI update_star_labels_by_group
-- group lists and the per-season buttons; Japanese names from
-- transl.ja.tcl STAR_*. Order follows the GUI buttons.
Data.SEASONS.spring.stars = {
    { ja = "北極星", name = "Polaris" },
    { ja = "ミザール", name = "Mizar" },
    { ja = "アークトゥルス", name = "Arcturus" },
    { ja = "スピカ", name = "Spica" },
    { ja = "レグルス", name = "Regulus" },
    { ja = "デネボラ", name = "Denebola" },
    { ja = "コル・カロリ", name = "CorCaroli" },
    { ja = "リギル・ケンタウルス", name = "RigilKentaurus" },
    { ja = "アクルックス", name = "Acrux" },
}
Data.SEASONS.summer.stars = {
    { ja = "北極星", name = "Polaris" },
    { ja = "アンタレス", name = "Antares" },
    { ja = "ベガ", name = "Vega" },
    { ja = "アルタイル", name = "Altair" },
    { ja = "デネブ", name = "Deneb" },
    { ja = "アルビレオ", name = "Albireo" },
}
Data.SEASONS.autumn.stars = {
    { ja = "北極星", name = "Polaris" },
    { ja = "ミラ", name = "Mira" },
    { ja = "フォーマルハウト", name = "Fomalhaut" },
    { ja = "デネブ・カイトス", name = "Diphda" },
    { ja = "アルフェラッツ", name = "Alpheratz" },
}
Data.SEASONS.winter.stars = {
    { ja = "北極星", name = "Polaris" },
    { ja = "すばる", name = "M45" },
    { ja = "ベテルギウス", name = "Betelgeuse" },
    { ja = "リゲル", name = "Rigel" },
    { ja = "シリウス", name = "Sirius" },
    { ja = "プロキオン", name = "Procyon" },
    { ja = "ポルックス", name = "Pollux" },
    { ja = "カストル", name = "Castor" },
    { ja = "カペラ", name = "Capella" },
    { ja = "アルデバラン", name = "Aldebaran" },
    { ja = "カノープス", name = "Canopus" },
}

-- Solar-system label names (ISC GUI group_solarsystem), used by
-- the 太陽系OFF button to hide the labels like unset_solarsystem.
Data.SOLAR_LABEL_NAMES = {
    "Sun", "Moon", "Mercury", "Venus", "Earth", "Mars",
    "Jupiter", "Saturn", "Uranus", "Neptune", "Pluto",
}

-- Zodiac (ecliptic) constellations, for assumed-state marking
-- after setEclipticConstellationAll.ssc. The .ssc contents were
-- not read; this is the standard twelve.
Data.ZODIAC = {
    "Aries", "Taurus", "Gemini", "Cancer", "Leo", "Virgo",
    "Libra", "Scorpius", "Sagittarius", "Capricornus",
    "Aquarius", "Pisces",
}

return Data
