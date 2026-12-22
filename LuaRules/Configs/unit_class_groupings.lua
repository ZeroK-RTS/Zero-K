-- units grouped and defined for the compositionbuilder,
-- bundled in a config file for ease of access and cross gadget sharing


-- What a handy thing to find! only thing here thats iffy is the air movetype for atkbot3... but it fits I spose!
local staticUnits, movetypeDefID, movetypes = VFS.Include("LuaRules/Configs/CAI/unitMovetype.lua")

local spTableMerge = Spring.Utilities.MergeTable

--Googlesearch vibed stringToTable func! I didnt know we had loadstring :O would be good to have as a util func?
local function stringToTable(str)
    -- Wrap the string in a return statement
    local code = "return " .. str
    local chunk, err

    if setfenv then
        -- Lua 5.1 / LuaJIT
        chunk, err = loadstring(code)
        if chunk then setfenv(chunk, {}) end
    else
        -- Lua 5.2, 5.3, 5.4
        chunk, err = load(code, "deserialize", "t", {})
    end

    if not chunk then
        return nil, err
    end

    -- Use pcall to safely catch any runtime errors during evaluation
    local success, result = pcall(chunk)
    if not success or type(result) ~= "table" then
        return nil, result or "Result was not a table"
    end

    return result
end

local unitClassTagByName = { -- stand in for custom params, we could copy this to make the right thingy but for now this is fine
    amphaa = { sectiontags = "baseGame", classtags = "antiAir" },
    amphassault = { sectiontags = "baseGame", classtags = "striderDemi" },
    amphbomb = { sectiontags = "baseGame", classtags = "bomb" },
    amphcon = { sectiontags = "baseGame", classtags = "constructor" },
    amphfloater = { sectiontags = "baseGame", classtags = "skirm" },
    amphimpulse = { sectiontags = "baseGame", classtags = { "raider", "riot" } },
    amphlaunch = { sectiontags = "baseGame", classtags = "support" },
    amphraid = { sectiontags = "baseGame", classtags = "raider" },
    amphriot = { sectiontags = "baseGame", classtags = "riot" },
    amphsupport = { sectiontags = "baseGame", classtags = "skirm" },
    amphtele = { sectiontags = "baseGame", classtags = "support" },
    athena = { sectiontags = "baseGame", classtags = { "support", "constructor" } },
    bomberassault = { sectiontags = "baseGame", classtags = "bomberHeavy" },
    bomberdisarm = { sectiontags = "baseGame", classtags = { "bomberLight", "support" } },
    bomberheavy = { sectiontags = "baseGame", classtags = "bomberHeavy" },
    bomberprec = { sectiontags = "baseGame", classtags = "bomberLight" },
    bomberriot = { sectiontags = "baseGame", classtags = "bomberLight" },
    chicken = { sectiontags = "chickens", classtags = { "scout", "raider" } },
    chickena = { sectiontags = "chickens", classtags = { "assault", "antiHeavy" } },
    chickenblobber = { sectiontags = "chickens", classtags = { "artillery", "striderMedium" } },
    chickenbroodqueen = { sectiontags = "extraChickens", classtags = { "constructor", "assault" } },
    chickenc = { sectiontags = "chickens", classtags = { "riot", "skirm", "antiSub" } },
    chickend = { sectiontags = "chickens", classtags = { "turretLight", "turretAntiSub", "ecoLight" } },
    chickenf = { sectiontags = "chickens", classtags = { "bomberLight", "aerialAA" } },
    chickenflyerqueen = { sectiontags = "chickens", classtags = "striderHeavy" },
    chickenlandqueen = { sectiontags = "chickens", classtags = "striderHeavy" },
    chickenr = { sectiontags = "chickens", classtags = "artillery" },
    chickens = { sectiontags = "chickens", classtags = "skirm" },
    chickenspire = { sectiontags = "extraChickens", classtags = { "turretHeavy", "staticStrategic" } },
    chickenwurm = { sectiontags = "chickens", classtags = { "riot", "assault", "antiSub" } },
    chicken_blimpy = { sectiontags = "chickens", classtags = "bomberLight" },
    chicken_dodo = { sectiontags = "chickens", classtags = "bomb" },
    -- chicken_digger = {sectiontags = "chickens", classtags = "raider"}, --Maybe if updated with some extra functionality it would be good
    chicken_dragon = { sectiontags = "chickens", classtags = { "striderMedium", "striderHeavy" } },
    chicken_drone = { sectiontags = "extraChickens", classtags = "constructor" },
    chicken_leaper = { sectiontags = "extraChickens", classtags = "raider" },
    -- chicken_listener = {sectiontags = "chickens", classtags = "support"}, --Needs work to well, work.
    chicken_pigeon = { sectiontags = "chickens", classtags = { "scout", "bomberLight" } },
    chicken_rafflesia = { sectiontags = "extraChickens", classtags = "staticSupport" },
    chicken_roc = { sectiontags = "chickens", classtags = { "bomberHeavy", "gunship" } },
    chicken_shield = { sectiontags = "chickens", classtags = { "support", "shield" } },
    chicken_spidermonkey = { sectiontags = "chickens", classtags = { "support", "antiHeavy" } },
    chicken_sporeshooter = { sectiontags = "chickens", classtags = { "skimrishers", "antiAir", "antiSub" } },
    chicken_tiamat = { sectiontags = "extraChickens", classtags = { "striderDemi", "striderMedium", "shield" } },
    cloakaa = { sectiontags = "baseGame", classtags = "antiAir" },
    cloakarty = { sectiontags = "baseGame", classtags = "artillery" },
    cloakassault = { sectiontags = "baseGame", classtags = "assault" },
    cloakbomb = { sectiontags = "baseGame", classtags = { "bomb", "mine" } },
    cloakcon = { sectiontags = "baseGame", classtags = "constructor" },
    cloakheavyraid = { sectiontags = "baseGame", classtags = "raider" },
    cloakjammer = { sectiontags = "baseGame", classtags = { "support", "jammer" } },
    cloakraid = { sectiontags = "baseGame", classtags = "raider" },
    cloakriot = { sectiontags = "baseGame", classtags = "riot" },
    cloakskirm = { sectiontags = "baseGame", classtags = "skirm" },
    cloaksnipe = { sectiontags = "baseGame", classtags = "artillery" },
    commander_egg = { sectiontags = "baseGame", classtags = "bomb" },
    dronecarry = { sectiontags = "baseGame", classtags = "drone" },
    dronefighter = { sectiontags = "baseGame", classtags = "drone" },
    droneheavyslow = { sectiontags = "baseGame", classtags = "drone" },
    dronelight = { sectiontags = "baseGame", classtags = "drone" },
    empmissile = { sectiontags = "baseGame", classtags = "siloMissile" },
    energyfusion = { sectiontags = "baseGame", classtags = "ecoHeavy" },
    energypylon = { sectiontags = "baseGame", classtags = "ecoSupport" },
    energysingu = { sectiontags = "baseGame", classtags = "ecoHeavy" },
    energysolar = { sectiontags = "baseGame", classtags = "ecoLight" },
    energywind = { sectiontags = "baseGame", classtags = "ecoLight" },
    factoryamph = { sectiontags = "baseGame", classtags = "factory" },
    factorycloak = { sectiontags = "baseGame", classtags = "factory" },
    factorygunship = { sectiontags = "baseGame", classtags = "factory" },
    factoryhover = { sectiontags = "baseGame", classtags = "factory" },
    factoryjump = { sectiontags = "baseGame", classtags = "factory" },
    factoryplane = { sectiontags = "baseGame", classtags = "factory" },
    factoryshield = { sectiontags = "baseGame", classtags = "factory" },
    factoryship = { sectiontags = "baseGame", classtags = "factory" },
    factoryspider = { sectiontags = "baseGame", classtags = "factory" },
    factorytank = { sectiontags = "baseGame", classtags = "factory" },
    factoryveh = { sectiontags = "baseGame", classtags = "factory" },
    gunshipaa = { sectiontags = "baseGame", classtags = "aerialAA" },
    gunshipassault = { sectiontags = "baseGame", classtags = "gunship" },
    gunshipbomb = { sectiontags = "baseGame", classtags = "bomb" },
    gunshipcon = { sectiontags = "baseGame", classtags = "constructor" },
    gunshipemp = { sectiontags = "baseGame", classtags = "antiHeavy" },
    gunshipheavyskirm = { sectiontags = "baseGame", classtags = "gunship" },
    gunshipheavytrans = { sectiontags = "baseGame", classtags = "transport" },
    gunshipkrow = { sectiontags = "baseGame", classtags = "striderMedium" },
    gunshipraid = { sectiontags = "baseGame", classtags = "raider" },
    gunshipskirm = { sectiontags = "baseGame", classtags = "gunship" },
    gunshiptrans = { sectiontags = "baseGame", classtags = "transport" },
    hoveraa = { sectiontags = "baseGame", classtags = "antiAir" },
    hoverarty = { sectiontags = "baseGame", classtags = "artillery" },
    hoverassault = { sectiontags = "baseGame", classtags = "assault" },
    hovercon = { sectiontags = "baseGame", classtags = "constructor" },
    hoverdepthcharge = { sectiontags = "baseGame", classtags = { "riot", "antiSub" } },
    hoverheavyraid = { sectiontags = "baseGame", classtags = "raider" },
    hoverraid = { sectiontags = "baseGame", classtags = { "raider", "antiSub" } },
    hoverriot = { sectiontags = "baseGame", classtags = "riot" },
    hoverskirm = { sectiontags = "baseGame", classtags = "skirm" },
    jumpaa = { sectiontags = "baseGame", classtags = "antiAir" },
    jumparty = { sectiontags = "baseGame", classtags = "artillery" },
    jumpassault = { sectiontags = "baseGame", classtags = "assault" },
    jumpblackhole = { sectiontags = "baseGame", classtags = { "riot", "support" } },
    jumpbomb = { sectiontags = "baseGame", classtags = "antiHeavy" },
    jumpcon = { sectiontags = "baseGame", classtags = "constructor" },
    jumpraid = { sectiontags = "baseGame", classtags = "raider" },
    jumpscout = { sectiontags = "baseGame", classtags = "scout" },
    jumpskirm = { sectiontags = "baseGame", classtags = "skirm" },
    jumpsumo = { sectiontags = "baseGame", classtags = "striderDemi" },
    mahlazer = { sectiontags = "baseGame", classtags = "super" },
    missileslow = { sectiontags = "baseGame", classtags = "siloMissile" },
    napalmmissile = { sectiontags = "baseGame", classtags = "siloMissile" },
    planecon = { sectiontags = "baseGame", classtags = "constructor" },
    planefighter = { sectiontags = "baseGame", classtags = { "aerialAA", "scout" } },
    planeheavyfighter = { sectiontags = "baseGame", classtags = "aerialAA" },
    planelightscout = { sectiontags = "baseGame", classtags = { "scout", "jammer", "support" } },
    planescout = { sectiontags = "baseGame", classtags = { "scout", "support", "radar" } },
    planesupport = { sectiontags = "baseGame", classtags = "bomberLight" },
    plateamph = { sectiontags = "baseGame", classtags = "factoryPlate" },
    platecloak = { sectiontags = "baseGame", classtags = "factoryPlate" },
    plategunship = { sectiontags = "baseGame", classtags = "factoryPlate" },
    platehover = { sectiontags = "baseGame", classtags = "factoryPlate" },
    platejump = { sectiontags = "baseGame", classtags = "factoryPlate" },
    plateplane = { sectiontags = "baseGame", classtags = "factoryPlate" },
    plateshield = { sectiontags = "baseGame", classtags = "factoryPlate" },
    plateship = { sectiontags = "baseGame", classtags = "factoryPlate" },
    platespider = { sectiontags = "baseGame", classtags = "factoryPlate" },
    platetank = { sectiontags = "baseGame", classtags = "factoryPlate" },
    plateveh = { sectiontags = "baseGame", classtags = "factoryPlate" },
    raveparty = { sectiontags = "baseGame", classtags = "super" },
    roost = { sectiontags = "chickens", classtags = { "turretAALight", "ecoLight" } },
    seismic = { sectiontags = "baseGame", classtags = "siloMissile" },
    shieldaa = { sectiontags = "baseGame", classtags = "antiAir" },
    shieldarty = { sectiontags = "baseGame", classtags = "artillery" },
    shieldassault = { sectiontags = "baseGame", classtags = "assault" },
    shieldbomb = { sectiontags = "baseGame", classtags = { "bomb", "mine" } },
    shieldcon = { sectiontags = "baseGame", classtags = "constructor" },
    shieldfelon = { sectiontags = "baseGame", classtags = "skirm" },
    shieldraid = { sectiontags = "baseGame", classtags = "raider" },
    shieldriot = { sectiontags = "baseGame", classtags = "riot" },
    shieldscout = { sectiontags = "baseGame", classtags = "scout" },
    shieldshield = { sectiontags = "baseGame", classtags = "support" },
    shieldskirm = { sectiontags = "baseGame", classtags = "skirm" },
    shipaa = { sectiontags = "baseGame", classtags = "antiAir" },
    shiparty = { sectiontags = "baseGame", classtags = "artillery" },
    shipassault = { sectiontags = "baseGame", classtags = { "assault", "riot", "antiSub" } },
    shipcarrier = { sectiontags = "baseGame", classtags = "striderMedium" },
    shipcon = { sectiontags = "baseGame", classtags = "constructor" },
    shipheavyarty = { sectiontags = "baseGame", classtags = "striderMedium" },
    shipriot = { sectiontags = "baseGame", classtags = { "raider", "riot" } },
    shipscout = { sectiontags = "baseGame", classtags = "scout" },
    shipskirm = { sectiontags = "baseGame", classtags = "skirm" },
    shiptorpraider = { sectiontags = "baseGame", classtags = { "raider", "antiSub" } },
    spideraa = { sectiontags = "baseGame", classtags = "antiAir" },
    spiderantiheavy = { sectiontags = "baseGame", classtags = "antiHeavy" },
    spiderassault = { sectiontags = "baseGame", classtags = "assault" },
    spidercon = { sectiontags = "baseGame", classtags = "constructor" },
    spidercrabe = { sectiontags = "baseGame", classtags = "striderDemi" },
    spideremp = { sectiontags = "baseGame", classtags = { "raider", "riot" } },
    spiderriot = { sectiontags = "baseGame", classtags = "riot" },
    spiderscout = { sectiontags = "baseGame", classtags = "scout" },
    spiderskirm = { sectiontags = "baseGame", classtags = "skirm" },
    staticantinuke = { sectiontags = "baseGame", classtags = "staticStrategic" },
    staticarty = { sectiontags = "baseGame", classtags = "staticArti" },
    staticcon = { sectiontags = "baseGame", classtags = "ecoSupport" },
    staticheavyarty = { sectiontags = "baseGame", classtags = { "staticArti", "super" } },
    staticheavyradar = { sectiontags = "baseGame", classtags = { "radar", "staticSupport" } },
    staticjammer = { sectiontags = "baseGame", classtags = { "staticSupport", "jammer" } },
    staticmissilesilo = { sectiontags = "baseGame", classtags = "staticStrategic" },
    staticnuke = { sectiontags = "baseGame", classtags = { "staticStrategic", "super" } },
    staticradar = { sectiontags = "baseGame", classtags = { "radar" } },
    staticrearm = { sectiontags = "baseGame", classtags = "ecoSupport" },
    staticshield = { sectiontags = "baseGame", classtags = "staticSupport" },
    staticstorage = { sectiontags = "baseGame", classtags = "ecoSupport" },
    striderantiheavy = { sectiontags = "baseGame", classtags = { "antiHeavy", "striderDemi" } },
    striderarty = { sectiontags = "baseGame", classtags = { "artillery", "striderMedium" } },
    striderbantha = { sectiontags = "baseGame", classtags = "striderHeavy" },
    striderdante = { sectiontags = "baseGame", classtags = { "striderMedium" } },
    striderdetriment = { sectiontags = "baseGame", classtags = "striderHeavy" },
    striderfunnelweb = { sectiontags = "baseGame", classtags = "striderMedium" },
    striderhub = { sectiontags = "baseGame", classtags = "" },
    striderscorpion = { sectiontags = "baseGame", classtags = "striderMedium" },
    subraider = { sectiontags = "baseGame", classtags = { "raider", "antiSub" } },
    subtacmissile = { sectiontags = "baseGame", classtags = "striderMedium" },
    tacnuke = { sectiontags = "baseGame", classtags = "siloMissile" },
    tankaa = { sectiontags = "baseGame", classtags = "antiAir" },
    tankarty = { sectiontags = "baseGame", classtags = "artillery" },
    tankassault = { sectiontags = "baseGame", classtags = "assault" },
    tankcon = { sectiontags = "baseGame", classtags = "constructor" },
    tankheavyarty = { sectiontags = "baseGame", classtags = { "artillery", "support" } },
    tankheavyassault = { sectiontags = "baseGame", classtags = "striderDemi" },
    tankheavyraid = { sectiontags = "baseGame", classtags = "raider" },
    tankraid = { sectiontags = "baseGame", classtags = "raider" },
    tankriot = { sectiontags = "baseGame", classtags = "riot" },
    turretaaclose = { sectiontags = "baseGame", classtags = "turretAALight" },
    turretaafar = { sectiontags = "baseGame", classtags = "turretAAHeavy" },
    turretaaflak = { sectiontags = "baseGame", classtags = "turretAAHeavy" },
    turretaaheavy = { sectiontags = "baseGame", classtags = "staticStrategic" },
    turretaalaser = { sectiontags = "baseGame", classtags = "turretAALight" },
    turretantiheavy = { sectiontags = "baseGame", classtags = "turretHeavy" },
    turretemp = { sectiontags = "baseGame", classtags = "turretRiot" },
    turretgauss = { sectiontags = "baseGame", classtags = { "turretSkirm", "turretAntiSub" } },
    turretheavy = { sectiontags = "baseGame", classtags = "turretHeavy" },
    turretheavylaser = { sectiontags = "baseGame", classtags = "turretSkirm" },
    turretimpulse = { sectiontags = "baseGame", classtags = "turretRiot" },
    turretlaser = { sectiontags = "baseGame", classtags = "turretLight" },
    turretmissile = { sectiontags = "baseGame", classtags = "turretLight" },
    turretriot = { sectiontags = "baseGame", classtags = "turretRiot" },
    turretsunlance = { sectiontags = "baseGame", classtags = { "turretHeavy", "turretSkirm" } },
    turrettorp = { sectiontags = "baseGame", classtags = { "turretLight", "turretAntiSub" }, movementtags = { "sea" } },
    vehaa = { sectiontags = "baseGame", classtags = "antiAir" },
    veharty = { sectiontags = "baseGame", classtags = "artillery" },
    vehassault = { sectiontags = "baseGame", classtags = "assault" },
    vehcapture = { sectiontags = "baseGame", classtags = "skirm" },
    vehcon = { sectiontags = "baseGame", classtags = "constructor" },
    vehheavyarty = { sectiontags = "baseGame", classtags = "artillery" },
    vehraid = { sectiontags = "baseGame", classtags = "raider" },
    vehriot = { sectiontags = "baseGame", classtags = "riot" },
    vehscout = { sectiontags = "baseGame", classtags = "scout" },
    vehsupport = { sectiontags = "baseGame", classtags = "skirm" },
    wolverine_mine = { sectiontags = "baseGame", classtags = "mine" },
    zenith = { sectiontags = "baseGame", classtags = { "super", "rockThrower" } },

    -- Extras
    assaultcruiser = { sectiontags = "extraUnits", classtags = { "assault", "antiSub", "striderDemi" } },
    bomberheavyold = { sectiontags = "extraUnits", classtags = "bomberHeavy" },
    bomberstrike = { sectiontags = "extraUnits", classtags = "bomberLight" },
    -- extrahauler = { sectiontags = "extraUnits", classtags = { "assault", "riot" } }, TEST for custom params
    grebe = { sectiontags = "extraUnits", classtags = "raider" },
    hoverminer = { sectiontags = "extraUnits", classtags = { "riot", "skirm", "support" } },
    hoverminer_mine = { sectiontags = "extraUnits", classtags = "mine" },
    hovershotgun = { sectiontags = "extraUnits", classtags = { "assault", "riot" } },
    hoverskirm2 = { sectiontags = "extraUnits", classtags = { "assault", "riot" } },
    hoversonic = { sectiontags = "extraUnits", classtags = { "assault", "riot", "antiSub" } },
    nebula = { sectiontags = "extraUnits", classtags = "striderHeavy" },
    spideranarchid = { sectiontags = "extraUnits", classtags = { "raider", "riot" } },
    staticsonar = { sectiontags = "extraUnits", classtags = "staticSupport" },
    subscout = { sectiontags = "extraUnits", classtags = { "scout", "bomb", "antiSub" } },

    --PW stuff!
    pw_artefact = { sectiontags = "planetWars", classtags = "greeble" },
    pw_bomberfac = { sectiontags = "planetWars", classtags = "factory" },
    pw_dropfac = { sectiontags = "planetWars", classtags = "factory" },
    pw_garrison = { sectiontags = "planetWars", classtags = { "staticSupport", "turretSkirm" } }, -- unsure if this is a fitting category
    pw_guerilla = { sectiontags = "planetWars", classtags = "greeble" },
    pw_grid = { sectiontags = "planetWars", classtags = { "staticStrategic", "turretHeavy" } },
    pw_interception = { sectiontags = "planetWars", classtags = { "staticStrategic", "staticSupport", "radar" } },
    pw_inhibitor = { sectiontags = "planetWars", classtags = "greeble" },
    pw_metal = { sectiontags = "planetWars", classtags = { "ecoHeavy" } },
    pw_mine = { sectiontags = "planetWars", classtags = "ecoSupport" },
    pw_mine2 = { sectiontags = "planetWars", classtags = "ecoSupport" },
    -- pw_mine3 = { sectiontags = "planetWars", classtags = "ecoSupport" }, -- Looks the same as Ancient fab, which is a more fitting thing
    pw_storage = { sectiontags = "planetWars", classtags = { "ecoSupport", "greeble" } },
    pw_techlab = { sectiontags = "planetWars", classtags = "greeble" }, -- still unsure
    pw_warpjammer = { sectiontags = "planetWars", classtags = { "staticStrategic", "staticSupport" } },
    pw_wormhole = { sectiontags = "planetWars", classtags = { "greeble" } },
    pw_wormhole2 = { sectiontags = "planetWars", classtags = { "greeble" } },
}

local sectionGroupings = {}
local classGroupings = {}
local taggedUnitDefNames = {}
local taggedUnitDefIDs = {}
for unitDefID = 1, #UnitDefs do
    local ud = UnitDefs[unitDefID]
    local cp = ud.customParams
    local unitDefName = ud.name
    local unitClassTags = unitClassTagByName[unitDefName] or nil
    if cp.unit_class_tags then -- customParams  overwrite the defaults
        unitClassTags = stringToTable(cp.unit_class_tags)
    end
    if unitClassTags then
        local movementTags = { movetypeDefID[unitDefID] or "static" }
        local sectionTags = nil
        local classTags = nil
        if unitClassTags and unitClassTags.sectiontags then
            sectionTags = unitClassTags.sectiontags
            if type(sectionTags) == "string" then --lets them spell as they wish!
                sectionTags = { sectionTags }
            end
            for index, sectionTagName in ipairs(sectionTags) do
                if not sectionGroupings[sectionTagName] then
                    sectionGroupings[sectionTagName] = { unitDefName }
                else
                    table.insert(sectionGroupings[sectionTagName], unitDefName)
                end
            end
        end
        if unitClassTags and unitClassTags.classtags then
            classTags = unitClassTags.classtags
            if type(classTags) == "string" then --lets them spell as they wish!
                classTags = { classTags }
            end
            for index, tagName in ipairs(classTags) do
                if not classGroupings[tagName] then
                    classGroupings[tagName] = { unitDefName }
                else
                    table.insert(classGroupings[tagName], unitDefName)
                end
            end
        end

        -- TODO could also do this for factories they come from :o

        --TODO might be worth doing this in the unitMovetype.lua under cai?
        if unitClassTags and unitClassTags.movementtags then
            movementTags = unitClassTags.movementtags
        else
            if movementTags[1] == "static" and ud.minWaterDepth and ud.minWaterDepth > 0 then
                movementTags = { "sea" }
            end
            if movementTags[1] == "static" and (not ud.maxWaterDepth or ud.maxWaterDepth > 10) then
                movementTags = { "amph", "hover" }
            end
            if movementTags[1] == "static" then
                movementTags = { "bot" }
            end
        end

        taggedUnitDefIDs[unitDefID] = { sectionTags = sectionTags, classTags = classTags, movementTags = movementTags }
        taggedUnitDefNames[unitDefName] = { sectionTags = sectionTags, classTags = classTags, movementTags = movementTags }
    end
end

--TODO it might be useful to merge some categories in overarching ones.

return classGroupings, sectionGroupings, taggedUnitDefNames, taggedUnitDefIDs
