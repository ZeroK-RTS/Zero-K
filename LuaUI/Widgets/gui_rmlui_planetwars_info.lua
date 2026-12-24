--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:GetInfo()
  return {
    name      = "RmlUi PlanetWars Info",
    desc      = "Writes some PW stuff (RmlUi port of Chili PlanetWars Info)",
    author    = "KingRaptor (L.J. Lim)",
    date      = "Nov 2010",
    license   = "GNU GPL, v2 or later",
    layer     = 1,
    enabled   = false
  }
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

VFS.Include("LuaRules/Utilities/base64.lua")

local MODEL_NAME = "zk_planetwars"
local DOC_PATH = "LuaUI/Widgets/rmlui/planetwars_info.rml"

local rmlContext, document, dm

-- Data models are dirty-driven: re-evaluate bindings after mutating fields.
local function MarkDirty(...)
	if not dm then return end
	for i = 1, select('#', ...) do
		dm:__SetDirty((select(i, ...)))
	end
end

local imageDir = "LuaUI/Configs/Factions/"

local STRUCTURE_HEIGHT = 16
local DEBUG_MODE = false

local EVAC_STATE = {
	ACTIVE = 1,
	NO_WORMHOLE = 2,
	NOTHING_TO_EVAC = 3,
	WORMHOLE_DESTROYED = 4,
}

local NEUTRAL_FACTION = "Mercenary"

local flashState = true

local global_button_evacuation
local global_button_instructions

local strings = {
	evac_ready = "",
	evac_charging = "",
	evac_no_wormhole = "",
	evac_wormhole_destroyed = "",
	evac_nothing_to_evac = "",
	evac_broken = "",
	toggle_evacuation_name = "",
	toggle_evacuation_desc = "",
	toggle_pw_instructions_name = "",
	toggle_pw_instructions_desc = "",
	pw_battle_instructions = "",
}

local numCharges = -1

local model
model = {
	faction_visible = true,
	teleport_visible = false,
	instructions_visible = true,
	planet_text = '',
	attacker_visible = false,
	attacker_icon_visible = false,
	attacker_icon = '',
	attacker_name = '',
	attacker_color = 'rgba(255,255,255,255)',
	defender_visible = false,
	defender_icon_visible = false,
	defender_icon = '',
	defender_name = '',
	defender_color = 'rgba(255,255,255,255)',
	evac_active = true,
	evac_state_text = '',
	teleport_label = '',
	teleport_label_color = 'rgba(128,128,128,255)',
	teleport_image_visible = true,
	progress_visible = true,
	progress_pct = '0%',
	structures = {},
	instructions_title = '',
	instructions_text = '',
	toggle_teleport = function()
		model.teleport_visible = not model.teleport_visible
		if dm then dm:__SetDirty("teleport_visible") end
		MarkDirty("teleport_visible")
	end,
	toggle_instructions = function()
		model.instructions_visible = not model.instructions_visible
		if dm then dm:__SetDirty("instructions_visible") end
		MarkDirty("instructions_visible")
	end,
	close_instructions = function()
		model.instructions_visible = false
		if dm then dm:__SetDirty("instructions_visible") end
		MarkDirty("instructions_visible")
	end,
}

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
local function IsSpec()
	return (Spring.GetSpectatingState() or Spring.IsReplay())
end

local function StripColorEscapes(str)
	if not str then
		return ''
	end
	local out = {}
	local i = 1
	local len = string.len(str)
	while i <= len do
		local b = string.byte(str, i)
		if b == 255 then
			i = i + 4
		elseif b == 8 then
			i = i + 1
		else
			out[#out + 1] = string.sub(str, i, i)
			i = i + 1
		end
	end
	return table.concat(out)
end

local function HexToRgba(hexcode)
	local r = tonumber(hexcode:sub(1, 2), 16) or 255
	local g = tonumber(hexcode:sub(3, 4), 16) or 255
	local b = tonumber(hexcode:sub(5, 6), 16) or 255
	return "rgba(" .. r .. "," .. g .. "," .. b .. ",255)"
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Structure List

local structureEntries = {}
local structuresByName = {}
local destroyedCount, evacCount = 0, 0
local teleportInitialized = false

local function RebuildStructures()
	local t = dm:__GetTable()
	t.structures = {}
	for i = 1, #structureEntries do
		t.structures[i] = structureEntries[i]
	end
	dm:__SetDirty("structures")
end

local function InitStructureList()
	structureEntries = {}
	structuresByName = {}
	destroyedCount, evacCount = 0, 0
	local structureCount = Spring.GetGameRulesParam("pw_structureList_count")
	if not structureCount then
		return
	end

	for i = 1, structureCount do
		local unitName = Spring.GetGameRulesParam("pw_structureList_" .. i)
		local humanName = UnitDefNames[unitName] and UnitDefNames[unitName].humanName or unitName
		structureEntries[i] = {text = humanName, color = 'rgba(255,255,255,255)'}
		structuresByName[unitName] = structureEntries[i]
	end
end

local function UpdateStructureList()
	local newDestroyed = Spring.GetGameRulesParam("pw_structureDestroyed_" .. (destroyedCount + 1))
	while newDestroyed do
		if structuresByName[newDestroyed] then
			structuresByName[newDestroyed].text = "x " .. structuresByName[newDestroyed].text
			structuresByName[newDestroyed].color = 'rgba(255,0,0,255)'
		end
		destroyedCount = destroyedCount + 1
		newDestroyed = Spring.GetGameRulesParam("pw_structureDestroyed_" .. (destroyedCount + 1))
	end

	local newEvac = Spring.GetGameRulesParam("pw_structureEvacuated_" .. (evacCount + 1))
	while newEvac do
		if structuresByName[newEvac] then
			structuresByName[newEvac].text = "~ " .. structuresByName[newEvac].text
			structuresByName[newEvac].color = 'rgba(0,255,255,255)'
		end
		evacCount = evacCount + 1
		newEvac = Spring.GetGameRulesParam("pw_structureEvacuated_" .. (evacCount + 1))
	end

	local teleportUnitName = Spring.GetGameRulesParam("pw_teleport_unitname")
	if teleportUnitName and structuresByName[teleportUnitName] then
		flashState = not flashState
		if flashState then
			structuresByName[teleportUnitName].color = 'rgba(0,205,255,255)'
		else
			structuresByName[teleportUnitName].color = 'rgba(0,255,205,255)'
		end
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Teleport Window

local evacuable = true

local function CheckEvacuationState(forceUpdate)
	if not evacuable and not forceUpdate then
		return false
	end
	local evacuateState = Spring.GetGameRulesParam("pw_evacuable_state")
	if evacuateState == EVAC_STATE.ACTIVE then
		return true
	end
	evacuable = false

	model.teleport_image_visible = false
	if dm then dm:__SetDirty("teleport_image_visible") end
	model.progress_visible = false
	if dm then dm:__SetDirty("progress_visible") end

	if evacuateState == EVAC_STATE.NO_WORMHOLE then
		model.evac_state_text = strings.evac_no_wormhole
		if dm then dm:__SetDirty("evac_state_text") end
	elseif evacuateState == EVAC_STATE.NOTHING_TO_EVAC then
		model.evac_state_text = strings.evac_nothing_to_evac
		if dm then dm:__SetDirty("evac_state_text") end
	elseif evacuateState == EVAC_STATE.WORMHOLE_DESTROYED then
		model.evac_state_text = strings.evac_wormhole_destroyed
		if dm then dm:__SetDirty("evac_state_text") end
	else
		model.evac_state_text = strings.evac_broken
		if dm then dm:__SetDirty("evac_state_text") end
	end
	model.teleport_label = model.evac_state_text
	if dm then dm:__SetDirty("teleport_label") end
	model.teleport_label_color = 'rgba(128,128,128,255)'
	if dm then dm:__SetDirty("teleport_label_color") end
	MarkDirty("teleport_image_visible", "evac_state_text", "teleport_label", "teleport_label_color", "progress_visible")
	return false
end

local function UpdateBar()
	local current = Spring.GetGameRulesParam("pw_teleport_charge") or 0
	local needed = Spring.GetGameRulesParam("pw_teleport_charge_needed") or 1
	local numChargesNew = math.floor(current/needed)

	model.progress_pct = math.floor(current/needed * 100 + 0.5) .. "%"
	if dm then dm:__SetDirty("progress_pct") end
	MarkDirty("progress_pct", "teleport_label", "teleport_label_color")

	if numChargesNew ~= numCharges then
		if (numChargesNew > 0) then
			model.teleport_label = strings.evac_ready
			if dm then dm:__SetDirty("teleport_label") end
			model.teleport_label_color = 'rgba(0,255,32,255)'
			if dm then dm:__SetDirty("teleport_label_color") end
		else
			model.teleport_label = strings.evac_charging
			if dm then dm:__SetDirty("teleport_label") end
			model.teleport_label_color = 'rgba(128,128,128,255)'
			if dm then dm:__SetDirty("teleport_label_color") end
		end

		numCharges = numChargesNew
	end
end

local function InitTeleportWindow()
	local structureCount = Spring.GetGameRulesParam("pw_structureList_count") or 0

	InitStructureList()
	RebuildStructures()

	model.teleport_visible = true
	if dm then dm:__SetDirty("teleport_visible") end
	teleportInitialized = true
end

local function UpdateTeleportWindow(force)
	if not teleportInitialized then
		InitTeleportWindow()
		if not teleportInitialized then
			return
		end
	end
	if CheckEvacuationState(force) then
		UpdateBar()
	end
	UpdateStructureList()
	RebuildStructures()
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Info Window

local function CreateFactionDisplay()
	local modoptions = Spring.GetModOptions()
	local planet = modoptions.planet
	local attacker = modoptions.attackingfaction
	local defender = modoptions.defendingfaction

	model.planet_text = WG.Translate("interface", "planet", {planet = planet})
	if dm then dm:__SetDirty("planet_text") end
	MarkDirty("planet_text", "attacker_visible", "attacker_icon", "attacker_icon_visible", "attacker_name", "attacker_color", "defender_visible", "defender_icon", "defender_icon_visible", "defender_name", "defender_color")

	if not attacker then
		model.attacker_visible = true
		if dm then dm:__SetDirty("attacker_visible") end
		model.attacker_name = "No attacker"
		if dm then dm:__SetDirty("attacker_name") end
		model.attacker_color = 'rgba(255,255,255,255)'
		if dm then dm:__SetDirty("attacker_color") end
	else
		local attackerIcon = imageDir .. attacker .. ".png"
		if VFS.FileExists(attackerIcon) then
			model.attacker_icon = attackerIcon
			if dm then dm:__SetDirty("attacker_icon") end
			model.attacker_icon_visible = true
			if dm then dm:__SetDirty("attacker_icon_visible") end
		end
		model.attacker_visible = true
		if dm then dm:__SetDirty("attacker_visible") end
		model.attacker_name = modoptions.attackingfactionname
		if dm then dm:__SetDirty("attacker_name") end
		model.attacker_color = HexToRgba(modoptions.attackingfactioncolor)
		if dm then dm:__SetDirty("attacker_color") end
	end

	if not defender then
		model.defender_visible = true
		if dm then dm:__SetDirty("defender_visible") end
		model.defender_name = "No defender"
		if dm then dm:__SetDirty("defender_name") end
		model.defender_color = 'rgba(255,255,255,255)'
		if dm then dm:__SetDirty("defender_color") end
	else
		local defenderIcon = imageDir .. defender .. ".png"
		if VFS.FileExists(defenderIcon) then
			model.defender_icon = defenderIcon
			if dm then dm:__SetDirty("defender_icon") end
			model.defender_icon_visible = true
			if dm then dm:__SetDirty("defender_icon_visible") end
		end
		model.defender_visible = true
		if dm then dm:__SetDirty("defender_visible") end
		model.defender_name = modoptions.defendingfactionname
		if dm then dm:__SetDirty("defender_name") end
		model.defender_color = HexToRgba(modoptions.defendingfactioncolor)
		if dm then dm:__SetDirty("defender_color") end
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Instructions Window

local function PrettyNum(str_num)
	return string.format("%.1f", str_num)
end

local function GetInstructions()
	local modOpts = Spring.GetModOptions()
	local customKeys = select(10, Spring.GetPlayerInfo(Spring.GetMyPlayerID()))

	local myRole = "defender"
	if Spring.GetSpectatingState() or not customKeys then
		myRole = "spec"
	elseif customKeys.faction == modOpts.attackingfaction then
		myRole = "attacker"
	end

	local isNeutral = (modOpts.defendingfaction == NEUTRAL_FACTION)
	local battleType = isNeutral and "neutral" or "pvp"

	local baseTotalIP = math.max(0, tonumber(modOpts.pw_dropshipip) + tonumber(modOpts.pw_baseip) - tonumber(modOpts.pw_defenseip))
	local attLostCC = PrettyNum(baseTotalIP * tonumber(modOpts.pw_attackerwinlosecc))
	local defLostCC = PrettyNum(baseTotalIP * tonumber(modOpts.pw_defenderwinkillcc))
	baseTotalIP = PrettyNum(baseTotalIP)

	local defender = modOpts.defendingfactionname
	local attacker = modOpts.attackingfactionname

	return StripColorEscapes(WG.Translate("interface", "pw_instruction_who_" .. battleType .. "_" .. myRole, {
		planet   = modOpts.planet,

		defender = defender,
		attacker = attacker,

		ip = PrettyNum(modOpts.pw_attackerip),
		needed = PrettyNum(modOpts.pw_neededip),

	})) .. "\n\n\n" .. StripColorEscapes(WG.Translate("interface", "pw_instruction_ip_" .. myRole, {
		att_kept_cc = baseTotalIP,
		att_lost_cc = attLostCC,
		def_lost_cc = defLostCC,
		def_kept_cc = 0,

		base      = PrettyNum(modOpts.pw_baseip),
		dropships = PrettyNum(modOpts.pw_dropshipip),
		defense   = PrettyNum(modOpts.pw_defenseip),

		defender = defender,
		attacker = attacker,

	})) .. ((isNeutral or myRole == "spec") and "" or ("\n\n\n" .. StripColorEscapes(WG.Translate("interface", "pw_instruction_buildings_" .. myRole, {
	}))))
end

local function CreateGoalWindow()
	model.instructions_title = strings.pw_battle_instructions
	if dm then dm:__SetDirty("instructions_title") end
	model.instructions_text = GetInstructions()
	if dm then dm:__SetDirty("instructions_text") end
	MarkDirty("instructions_title", "instructions_text")
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
function widget:GameFrame(n)
	if n%120 == 1 and (not IsSpec()) then
		if model.faction_visible and (not DEBUG_MODE) then
			model.faction_visible = false
			if dm then dm:__SetDirty("faction_visible") end
			MarkDirty("faction_visible")
		end
	end
	if n%10 == 3 then
		UpdateTeleportWindow()
	end
end

local function languageChanged ()
	for k, v in pairs(strings) do
		strings[k] = WG.Translate("interface", k)
	end

	if global_button_evacuation then
		global_button_evacuation.tooltip = strings.toggle_evacuation_name .. "\n\n" .. strings.toggle_evacuation_desc
	end
	if global_button_instructions then
		global_button_instructions.tooltip = strings.toggle_pw_instructions_name .. "\n\n" .. strings.toggle_pw_instructions_desc
	end
	if model.instructions_visible then
		model.instructions_title = strings.pw_battle_instructions
		if dm then dm:__SetDirty("instructions_title") end
	end
	model.instructions_text = GetInstructions()
	if dm then dm:__SetDirty("instructions_text") end
	model.planet_text = WG.Translate("interface", "planet", {planet = Spring.GetModOptions().planet})
	if dm then dm:__SetDirty("planet_text") end
	if teleportInitialized then
		UpdateTeleportWindow(true)
	end
end

function widget:Initialize()
	if not RmlUi then
		widgetHandler:RemoveWidget(self)
		return
	end
	if (not DEBUG_MODE) and (not Spring.GetModOptions().planet) then
		widgetHandler:RemoveWidget()
		return
	end

	rmlContext = RmlUi.GetContext("shared")
	dm = rmlContext:OpenDataModel(MODEL_NAME, model)
	if not dm then
		Spring.Log(widget:GetInfo().name, LOG.ERROR, "failed to open data model")
		widgetHandler:RemoveWidget(self)
		return
	end

	document = rmlContext:LoadDocument(DOC_PATH, widget)
	if not document then
		Spring.Log(widget:GetInfo().name, LOG.ERROR, "failed to load document")
		widgetHandler:RemoveWidget(self)
		return
	end
	document:Show()

	CreateFactionDisplay()
	CreateGoalWindow()
	WG.InitializeTranslation (languageChanged, GetInfo().name)

	if WG.GlobalCommandBar then
		global_button_evacuation = WG.GlobalCommandBar.AddCommand("LuaUI/Images/commands/Bold/drop_beacon.png", strings.toggle_evacuation_name .. "\n\n" .. strings.toggle_evacuation_desc, model.toggle_teleport)
		global_button_instructions = WG.GlobalCommandBar.AddCommand("LuaUI/Images/planetQuestion.png", strings.toggle_pw_instructions_name .. "\n\n" .. strings.toggle_pw_instructions_desc, model.toggle_instructions)
	end
end

function widget:GamePreload()
	UpdateTeleportWindow()
end

function widget:Shutdown()
	if document then
		document:Close()
		document = nil
	end
	if rmlContext and dm then
		rmlContext:RemoveDataModel(MODEL_NAME)
		dm = nil
	end
end
