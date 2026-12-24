--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:GetInfo()
  return {
    name      = "RmlUi PlanetWars Info",
    desc      = "Writes some PW stuff (RmlUi version of PlanetWars Info)",
    author    = "KingRaptor (L.J. Lim), Sparkezel",
    date      = "Nov 2010",
    license   = "GNU GPL, v2 or later",
    layer     = 1,
    enabled   = false,
    replaces  = "PlanetWars Info",
  }
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

VFS.Include("LuaRules/Utilities/base64.lua")

local RmlWindow = VFS.Include("LuaUI/Headers/rmlui/window.lua")

local factionDisplayWindow, instructionWindow, teleportWindow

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
--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
local function IsSpec()
	return (Spring.GetSpectatingState() or Spring.IsReplay())
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Structure List

local function CreateStructureButton(holderWindow, index)
	local unitName = Spring.GetGameRulesParam("pw_structureList_" .. index)
	local humanName = UnitDefNames[unitName].humanName
	
	-- TODO: This should have a button which zooms the camera to the structure, when pressed,
	-- if the structure is visible and alive.
	
	local id = "structure" .. index
	holderWindow:AddElement("structures", id, "structure")
	holderWindow:SetText(id, humanName)
	
	local externalFunctions = {}
	
	function externalFunctions.Destroy()
		holderWindow:SetText(id, "\255\255\0\0x " .. humanName)
	end
	function externalFunctions.Evacuate()
		holderWindow:SetText(id, "\255\0\255\255~ " .. humanName)
	end
	function externalFunctions.Teleporting()
		flashState = not flashState
		if flashState then
			holderWindow:SetText(id, "\255\0\205\255- " .. humanName)
		else
			holderWindow:SetText(id, "\255\0\255\205- " .. humanName)
		end
	end
	
	return externalFunctions, unitName
end

local function CreateStructureList(holderWindow)
	local structureCount = Spring.GetGameRulesParam("pw_structureList_count")
	if not structureCount then
		return
	end
	
	local destroyedCount, evacCount = 0, 0
	local structures = {}
	local structuresByName = {}
	for i = 1, structureCount do
		local unitName
		structures[i], unitName = CreateStructureButton(holderWindow, i)
		structuresByName[unitName] = structures[i]
	end
	
	local externalFunctions = {}
	
	function externalFunctions.Update()
		local newDestroyed = Spring.GetGameRulesParam("pw_structureDestroyed_" .. (destroyedCount + 1))
		while newDestroyed do
			structuresByName[newDestroyed].Destroy()
			destroyedCount = destroyedCount + 1
			newDestroyed = Spring.GetGameRulesParam("pw_structureDestroyed_" .. (destroyedCount + 1))
		end
		
		local newEvac = Spring.GetGameRulesParam("pw_structureEvacuated_" .. (evacCount + 1))
		while newEvac do
			structuresByName[newEvac].Evacuate()
			evacCount = evacCount + 1
			newEvac = Spring.GetGameRulesParam("pw_structureEvacuated_" .. (evacCount + 1))
		end
		
		local teleportUnitName = Spring.GetGameRulesParam("pw_teleport_unitname")
		if teleportUnitName then
			structuresByName[teleportUnitName].Teleporting()
		end
		
	end
	
	return externalFunctions
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Teleport Window

local function CreateTeleportWindow()
	local structureCount = Spring.GetGameRulesParam("pw_structureList_count") or 0
	
	local evacuable = true
	local holderHeight = 78 + structureCount*STRUCTURE_HEIGHT
	
	local holderWindow = RmlWindow.New(widget, {
		name = 'pw_teleport_meter_1',
		document = "LuaUI/Widgets/rmlui/planetwars_structures.rml",
		y = 48,
		right = 2,
		width = 240,
		height = holderHeight,
		minWidth = 50,
		minHeight = 50,
		dockable = true,
		dockableSavePositionOnly = true,
		tweakDraggable = true,
	})
	if not holderWindow then
		widgetHandler:RemoveWidget()
		return
	end
	holderWindow:SetClass("window", ((holderHeight > 130) and "zk-main-window-small") or "zk-main-window-small-flat", true)
	
	local structureList = CreateStructureList(holderWindow)
	
	local function CheckEvacuationState(forceUpdate)
		if not evacuable and not forceUpdate then
			return false
		end
		local evacuateState = Spring.GetGameRulesParam("pw_evacuable_state")
		if evacuateState == EVAC_STATE.ACTIVE then
			return true
		end
		evacuable = false
		
		holderWindow:SetStyle("beacon", "display", "none")
		holderWindow:SetStyle("progress", "display", "none")
		holderWindow:SetStyle("structures", "top", "26dp")
		holderWindow:SetPos(nil, nil, nil, holderHeight - 32)
		
		if evacuateState == EVAC_STATE.NO_WORMHOLE then
			holderWindow:SetText("header", "\255\128\128\128" .. strings.evac_no_wormhole .. "\008")
		elseif evacuateState == EVAC_STATE.NOTHING_TO_EVAC then
			holderWindow:SetText("header", "\255\128\128\128" .. strings.evac_nothing_to_evac .. "\008")
		elseif evacuateState == EVAC_STATE.WORMHOLE_DESTROYED then
			holderWindow:SetText("header", "\255\128\128\128" .. strings.evac_wormhole_destroyed .. "\008")
		else
			holderWindow:SetText("header", "\255\128\128\128" .. strings.evac_broken .. "\008")
		end
	end
	
	local function UpdateBar()
		local current = Spring.GetGameRulesParam("pw_teleport_charge") or 0
		local needed = Spring.GetGameRulesParam("pw_teleport_charge_needed") or 1
		local currentRemainder = current%needed
		local numChargesNew = math.floor(current/needed)
		
		holderWindow:SetStyle("progress-fill", "width", (100*math.min(1, current/needed)) .. "%")
		local percent = math.floor(current/needed * 100 + 0.5)
		holderWindow:SetText("progress-caption", percent .. "%")
		
		if numChargesNew ~= numCharges then
			local text
			if (numChargesNew > 0) then
				text = "\255\0\255\32 " .. strings.evac_ready .. "\008"
				holderWindow:SetStyle("beacon", "image-color", "white")
			else
				text = "\255\128\128\128" .. strings.evac_charging .. "\008"
				holderWindow:SetStyle("beacon", "image-color", RmlWindow.ToColor({0.3, 0.3, 0.3, 1}))
			end
			holderWindow:SetText("header", text)
			
			numCharges = numChargesNew
		end
	end
	
	local externalFunctions = {}
	
	function externalFunctions.Update(force)
		if CheckEvacuationState(force) then
			UpdateBar()
		end
		if structureList then
			structureList.Update()
		end
	end
	
	externalFunctions.Update()
	holderWindow:Show()
	
	if WG.GlobalCommandBar then
		local function ToggleWindow()
			if holderWindow.document then
				holderWindow:SetVisibility(not holderWindow.visible)
			end
		end
		global_button_evacuation = WG.GlobalCommandBar.AddCommand("LuaUI/Images/commands/Bold/drop_beacon.png", strings.toggle_evacuation_name .. "\n\n" .. strings.toggle_evacuation_desc, ToggleWindow)
	end
	
	return externalFunctions
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Info Window

local function HexToColorTable(hexcode)
	local ret = {true, true, true, 1.0}
	for i = 1, 3 do
		ret[i] = tonumber(hexcode:sub(2*i, 2*i+1), 16) / 255
	end
	return ret
end

local function SetFaction(id, faction, name, color, missingText)
	if not faction then
		factionDisplayWindow:SetText(id .. "-name", missingText)
		return
	end
	local icon = imageDir .. faction .. ".png"
	if VFS.FileExists(icon) then
		factionDisplayWindow:SetImage(id .. "-icon", icon)
	end
	factionDisplayWindow:SetText(id .. "-name", name)
	factionDisplayWindow:SetStyle(id .. "-name", "color", RmlWindow.ToColor(HexToColorTable(color)))
end

local function CreateFactionDisplayWindow()
	local modoptions = Spring.GetModOptions()
	
	factionDisplayWindow = RmlWindow.New(widget, {
		name = 'pwinfo_1',
		document = "LuaUI/Widgets/rmlui/planetwars_factions.rml",
		width = 220,
		height = 116,
		x = 2,
		y = 48,
		dockable = true,
		dockableSavePositionOnly = true,
		tweakDraggable = true,
	})
	if not factionDisplayWindow then
		return false
	end
	
	factionDisplayWindow:SetText("planet", WG.Translate("interface", "planet", {planet = modoptions.planet}))
	SetFaction("attacker", modoptions.attackingfaction, modoptions.attackingfactionname, modoptions.attackingfactioncolor, "No attacker")
	SetFaction("defender", modoptions.defendingfaction, modoptions.defendingfactionname, modoptions.defendingfactioncolor, "No defender")
	factionDisplayWindow:Show()
	return true
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Info Window

local function PrettyNum(str_num)
	return string.format("%.1f", str_num)
end

local function HexToColorCode(hexcode)
	local str = string.char(255)
	for i = 1, 3 do
		str = str .. string.char(tonumber(hexcode:sub(2*i, 2*i+1), 16))
	end
	return str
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

	local defender = HexToColorCode(modOpts.defendingfactioncolor) .. modOpts.defendingfactionname .. "\255\255\255\255"
	local attacker = HexToColorCode(modOpts.attackingfactioncolor) .. modOpts.attackingfactionname .. "\255\255\255\255"

	return WG.Translate("interface", "pw_instruction_who_" .. battleType .. "_" .. myRole, {
		planet   = modOpts.planet,

		defender = defender,
		attacker = attacker,

		ip = PrettyNum(modOpts.pw_attackerip),
		needed = PrettyNum(modOpts.pw_neededip),

	}) .. "\n\n\n" .. WG.Translate("interface", "pw_instruction_ip_" .. myRole, {
		att_kept_cc = baseTotalIP,
		att_lost_cc = attLostCC,
		def_lost_cc = defLostCC,
		def_kept_cc = 0,

		base      = PrettyNum(modOpts.pw_baseip),
		dropships = PrettyNum(modOpts.pw_dropshipip),
		defense   = PrettyNum(modOpts.pw_defenseip),

		defender = defender,
		attacker = attacker,

	}) .. ((isNeutral or myRole == "spec") and "" or ("\n\n\n" .. WG.Translate("interface", "pw_instruction_buildings_" .. myRole, {
	})))
end

local function CreateGoalWindow()
	instructionWindow = RmlWindow.New(widget, {
		name = 'pw_instructions_1',
		document = "LuaUI/Widgets/rmlui/planetwars_instructions.rml",
		x = 2,
		y = 178,
		width = 480,
		height = 380,
		minWidth = 50,
		minHeight = 50,
		dockable = true,
		dockableSavePositionOnly = true,
		draggable = true,
		resizable = true,
		tweakDraggable = true,
		tweakResizable = true,
	})
	if not instructionWindow then
		return false
	end
	
	instructionWindow:SetText("title", strings.pw_battle_instructions)
	instructionWindow:SetText("instructions", GetInstructions(), true)
	instructionWindow:SetText("close", WG.Translate("interface", "close"))
	
	local function ToggleWindow()
		if instructionWindow.document then
			instructionWindow:SetVisibility(not instructionWindow.visible)
		end
	end
	instructionWindow:OnClick("close", ToggleWindow)
	instructionWindow:Show()
	
	if WG.GlobalCommandBar then
		global_button_instructions = WG.GlobalCommandBar.AddCommand("LuaUI/Images/planetQuestion.png", strings.toggle_pw_instructions_name .. "\n\n" .. strings.toggle_pw_instructions_desc, ToggleWindow)
	end
	return true
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
function widget:GameFrame(n)
	if n%120 == 1 and (not IsSpec()) then
		if factionDisplayWindow and (not DEBUG_MODE) then
			factionDisplayWindow:Dispose()
			factionDisplayWindow = nil
		end
	end
	if n%10 == 3 then
		if teleportWindow then
			teleportWindow.Update()
		else
			teleportWindow = CreateTeleportWindow()
		end
	end
end

local function languageChanged ()
	for k, v in pairs(strings) do
		strings[k] = WG.Translate("interface", k)
	end

	if global_button_evacuation then
		global_button_evacuation.tooltip = strings.toggle_evacuation_name .. "\n\n" .. strings.toggle_evacuation_desc
		global_button_evacuation:Invalidate()
	end
	if global_button_instructions then
		global_button_instructions.tooltip = strings.toggle_pw_instructions_name .. "\n\n" .. strings.toggle_pw_instructions_desc
		global_button_instructions:Invalidate()
	end
	instructionWindow:SetText("title", strings.pw_battle_instructions)
	instructionWindow:SetText("instructions", GetInstructions(), true)
	if factionDisplayWindow then
		factionDisplayWindow:SetText("planet", WG.Translate("interface", "planet", {planet = Spring.GetModOptions().planet}))
	end
	if teleportWindow then
		teleportWindow.Update(true)
	end
end

function widget:Initialize()
	if (not DEBUG_MODE) and (not Spring.GetModOptions().planet) then
		widgetHandler:RemoveWidget()
		return
	end

	if not (CreateFactionDisplayWindow() and CreateGoalWindow()) then
		widgetHandler:RemoveWidget()
		return
	end
	WG.InitializeTranslation (languageChanged, GetInfo().name)
end

function widget:GamePreload()
	teleportWindow = CreateTeleportWindow()
end

function widget:Shutdown()
	WG.ShutdownTranslation(GetInfo().name)
	if global_button_evacuation then
		global_button_evacuation:Hide()
	end
	if global_button_instructions then
		global_button_instructions:Hide()
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
