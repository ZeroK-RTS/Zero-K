function widget:GetInfo()
	return {
		name      = "RmlUi Cheat Sheet",
		desc      = "Handy hax menu (RmlUi version of Cheat Sheet).",
		author    = "GoogleFrog, Sprung, Sparkezel",
		date      = "2017-10-10",
		license   = "GNU GPL, v2 or later",
		layer     = 0,
		handler   = true,
		enabled   = false,
		replaces  = "Cheat Sheet",
	}
end

VFS.Include("LuaRules/Configs/customcmds.h.lua")

local setAiPosCommand = {
	id      = CMD_CHEAT_GIVE,
	type    = CMDTYPE.ICON_MAP,
	tooltip = 'Spawn units.',
	cursor  = 'Attack',
	action  = 'cheatgive',
	params  = {},
	texture = 'LuaUI/Images/commands/Bold/attack.png',
	pos = {125},
}

local RmlWindow = VFS.Include("LuaUI/Headers/rmlui/window.lua")

-- variables
local spawnParams = {
	unit = nil,
	count = 1,
	team = 0,
}

local window

local CHECKBOXES = {"cheat", "nocost", "globallos", "godmode", "allowfps"}
local BUTTONS = {"atm", "clear", "gk", "rez", "spawn"}
local LABELS = {"top", "ctrlteam", "spawn"}

local checked = {}
local selectedCategory = 1
local selectedUnit = {} -- by category
local controlItemToTeam = {}
local currentControlTeamItem = 1
local myPlayerID

-- misc derivative stuff
local categories = {}
local unitAlreadyProcessed = {}

local function AddCategory(transKey, unitList)
	for i = 1, #unitList do
		unitAlreadyProcessed[unitList[i]] = true
	end

	categories[#categories + 1] = {
		translation_key = transKey,
		unitList = unitList,
	}
end

local function AddMiscCategory(transKey, unitList)
	AddCategory("cheatsheet_cat_" .. transKey, unitList)
end

local function AddFacCategory(name)
	local ud = UnitDefNames[name]
	local unitList = {name}
	local offset = 1

	local plateName = ud.customParams.parent_of_plate
	if plateName then
		offset = 2
		unitList[offset] = plateName
	end

	local bo = ud.buildOptions
	for i = 1, #bo do
		unitList[i + offset] = UnitDefs[bo[i]].name
	end

	AddCategory("roster_" .. name, unitList)
end

local buildOpts = VFS.Include("gamedata/buildoptions.lua")
local factory_commands, econ_commands, defense_commands, special_commands = include("Configs/integral_menu_commands_processed.lua", nil, VFS.RAW_FIRST)
local econ_list, defense_list, special_list = {}, {}, {}
for i = 1, #buildOpts do
	local name = buildOpts[i]
	if econ_commands[-UnitDefNames[name].id] then
		econ_list[#econ_list + 1] = name
	elseif defense_commands[-UnitDefNames[name].id] then
		defense_list[#defense_list + 1] = name
	elseif special_commands[-UnitDefNames[name].id] then
		special_list[#special_list + 1] = name
	-- else fac; has its own category (though things can be in multiple cats if wanted)
	end
end


for i = 1, #econ_list do -- adv geo not directly buildable
	if econ_list[i] == "energygeo" then
		table.insert(econ_list, i + 1, "energyheavygeo")
		break
	end
end

AddFacCategory("factorycloak") -- not using the factory name to prevent category vs unit confusion
AddFacCategory("factoryshield")
AddFacCategory("factoryveh")
AddFacCategory("factorytank")
AddFacCategory("factoryhover")
AddFacCategory("factoryspider")
AddFacCategory("factoryamph")
AddFacCategory("factorygunship")
AddFacCategory("factoryplane")
AddFacCategory("factoryjump")
AddFacCategory("factoryship")
AddFacCategory("striderhub")
AddFacCategory("staticmissilesilo")
AddMiscCategory("eco", econ_list)
AddMiscCategory("defense", defense_list)
AddMiscCategory("intel_super", special_list)
AddMiscCategory("comms", {
	"dynhub_assault_base",
	"dynhub_recon_base",
	"dynhub_strike_base",
	"dynhub_support_base",
})
AddMiscCategory("chicken", { -- could probably autogenerate through 'chicken*' but here I put only those that are actually spawned
	"chicken",
	"chicken_blimpy",
	"chicken_dodo",
	"chicken_dragon",
	"chicken_pigeon",
	"chicken_roc",
	"chicken_shield",
	"chicken_spidermonkey",
	"chicken_sporeshooter",
	"chicken_tiamat",
	"chickena",
	"chickenblobber",
	"chickenc",
	"chickend",
	"chickenf",
	"chickenflyerqueen",
	"chickenr",
	"chickens",
	"chickenspire",
	"chickenwurm",
	"roost",
})
AddMiscCategory("subunits", {
	"dronecarry",
	"dronefighter",
	"droneheavyslow",
	"dronelight",
	"tele_beacon",
	"wolverine_mine",
})
AddMiscCategory("campaign", {
	"bomberassault",
	"bomberstrike",
	"dynknight0",
	"grebe",
	"hoverminer",
	"hovershotgun",
	"hoverskirm2",
	"hoversonic",
	"nebula",
	"turretsunlance",
	"spideranarchid",
	"staticsonar",
	"subscout",
})
AddMiscCategory("wacky", {
	"assaultcruiser",
	"chickenbroodqueen",
	"chicken_drone",
	"chicken_leaper",
	"chicken_rafflesia",
	"comm_campaign_isonade",
	"neebcomm",
	"rocksink",
	"starlight_satellite",
})

do
	local rejects = {}
	local planetwars = {}
	for name, ud in pairs (UnitDefNames) do
		if ud.customParams.planetwars then
			planetwars[#planetwars + 1] = name
		elseif not unitAlreadyProcessed[name] then
			rejects[#rejects + 1] = name
		end
	end
	AddMiscCategory("planetwars", planetwars)
	AddMiscCategory("rejects", rejects)
end

-- helpers

local function SayAsHost(text)
	if Spring.GetModOptions().cheatcommandprefix then -- multiplayer
		Spring.SendCommands(Spring.GetModOptions().cheatcommandprefix .. text)
	else
		Spring.SendCommands(text)
	end
end

local function GetNoCost() -- hax because there is no relevant Spring callout
	return UnitDefNames.energysingu.buildTime == 10 -- not 100% reliable but works with /reload
end

local function IsCheatingGameSetup()
	if VFS.FileExists("mission.lua") or Spring.GetModOptions().singleplayercampaignbattleid then
		return false
	end
	local teams = Spring.GetTeamList()
	local players = 0
	for i = 1, #teams do
		local teamID = teams[i]
		if teamID ~= Spring.GetGaiaTeamID() then
			local _, _, _, isAiTeam = Spring.GetTeamInfo(teamID)
			if not isAiTeam then
				players = players + 1
				if players > 1 then
					return false
				end
			else
				local _, aiName, _, aiLibrary = Spring.GetAIInfo(teamID)
				if not (string.find(aiLibrary, 'Null AI') or string.find(aiName, 'Inactive AI')) then
					return false
				end
			end
		end
	end
	return true
end

-- UI stuff

local function SetChecked(name, value)
	if not window then
		return
	end
	checked[name] = value
	local box = window:GetElement(name .. "-box")
	if value then
		box:SetAttribute("checked", "")
	else
		box:RemoveAttribute("checked")
	end
end

local onToggle = {
	cheat = function(value)
		SayAsHost("cheat " .. (value and 1 or 0))
	end,
	nocost = function(value)
		SayAsHost("nocost " .. (value and 1 or 0))
		Spring.SendCommands("luarules nocost " .. (value and 1 or 0))
	end,
	globallos = function()
		SayAsHost("globallos " .. Spring.GetLocalAllyTeamID())
	end,
	godmode = function(value)
		-- the param is a bitfield, 1 for allies and 2 for enemies, so
		-- in theory those could be separate toggles, but I don't think
		-- anybody minds the wider control
		SayAsHost("godmode " .. (value and 3 or 0))
	end,
	allowfps = function(value)
		Spring.SendCommands("luarules allowfps " .. (value and 1 or 0))
	end,
}

local function Toggle(name)
	if name ~= "cheat" and not checked.cheat then
		return
	end
	onToggle[name](not checked[name])
	SetChecked(name, not checked[name])
end

-- Writes a drop-down into its holder. Its value is the number of the item.
local function SetItems(name, items, selected)
	local rml = {'<select id="', name, '" value="', selected, '">'}
	for i = 1, #items do
		rml[#rml + 1] = '<option tooltip="" value="' .. i .. '">' .. RmlWindow.ToRml(items[i]) .. '</option>'
	end
	rml[#rml + 1] = '</select>'
	window:SetRml(name .. "-holder", table.concat(rml))
end

local function UpdateTeamControllerSelected()
	local newSelect
	if Spring.GetSpectatingState() then
		newSelect = 1
	else
		local myTeamID = Spring.GetMyTeamID()
		for item, teamID in pairs(controlItemToTeam) do
			if myTeamID == teamID then
				newSelect = item
			end
		end
	end
	if newSelect then
		currentControlTeamItem = newSelect
		window:GetElement("ctrlteam"):SetAttribute("value", tostring(newSelect))
	end
end

local function UpdateUnitPicker()
	local category = categories[selectedCategory - 1]
	window:SetStyle("unit-holder", "display", category and "block" or "none")
	if not category then
		spawnParams.unit = nil
		return
	end
	local items = {}
	for i = 1, #category.unitList do
		items[i] = Spring.Utilities.GetHumanName(UnitDefNames[category.unitList[i]])
	end
	local selected = selectedUnit[selectedCategory] or 1
	spawnParams.unit = category.unitList[selected]
	SetItems("unit", items, selected)
end

local onSelect = {
	ctrlteam = function(i)
		if currentControlTeamItem == i then
			return
		end
		if not Spring.IsCheatingEnabled() then
			-- So that the same team can be picked again once cheats are on.
			window:GetElement("ctrlteam"):SetAttribute("value", tostring(currentControlTeamItem))
			return
		end
		if i == 1 then
			Spring.SendCommands('spectator')
		elseif controlItemToTeam[i] then
			Spring.SendCommands('team ' .. controlItemToTeam[i])
		end
	end,
	category = function(i)
		if i ~= selectedCategory then
			selectedCategory = i
			UpdateUnitPicker()
		end
	end,
	unit = function(i)
		selectedUnit[selectedCategory] = i
		spawnParams.unit = categories[selectedCategory - 1].unitList[i]
	end,
	team = function(i)
		spawnParams.team = Spring.GetTeamList()[i]
	end,
}

local function UpdateCountTooltip()
	window:SetTooltip("count", WG.Translate("interface", "cheatsheet_count_slider"):format(spawnParams.count))
end

local function InitializeControls()
	if window then
		return
	end

	window = RmlWindow.New(widget, {
		name      = "CheatSheetWindow",
		document  = "LuaUI/Widgets/rmlui/cheats.rml",
		x         =  50,
		y         = 150,
		width     = 250,
		height    = 400,
		minWidth  = 250,
		minHeight = 400,
		dockable  = true,
		dockableSavePositionOnly = true,
		draggable = true,
		tweakResizable = true,
	})
	if not window then
		widgetHandler:RemoveWidget(widget)
		return
	end

	SetChecked("cheat", Spring.IsCheatingEnabled())
	SetChecked("nocost", GetNoCost())
	SetChecked("globallos", false) -- FIXME Spring.GetGlobalLos(Spring.GetLocalAllyTeamID())
	SetChecked("godmode", Spring.IsGodModeEnabled())
	SetChecked("allowfps", not (Spring.GetGameRulesParam("fps_need_cheat") == 1))
	for _, name in ipairs(CHECKBOXES) do
		window:OnClick(name, function()
			Toggle(name)
		end)
	end

	window:OnClick("atm", function()
		Spring.SendCommands("atm")
	end)
	window:OnClick("clear", function()
		Spring.SendCommands("luarules clear")
	end)
	window:OnClick("gk", function()
		Spring.SendCommands("luarules gk")
	end)
	window:OnClick("rez", function()
		Spring.SendCommands("luarules rez")
	end)
	window:OnClick("spawn", function()
		Spring.SetActiveCommand("cheatgive", 1)
	end)

	for name, func in pairs(onSelect) do
		window:OnChange(name, function(value)
			if tonumber(value) then
				func(tonumber(value))
			end
		end)
	end
	window:OnChange("count", function(value)
		spawnParams.count = math.floor(value + 0.5)
		UpdateCountTooltip()
	end)

	if WG.GlobalCommandBar then
		local function ToggleWindow()
			if window.visible then
				window:Hide()
			else
				window:Show()
			end
		end
		if WG.cheat_global_button and not WG.cheat_global_button.disposed then -- work around since GlobalCommandBar doesn't have a remove function
			WG.cheat_global_button.OnClick = {ToggleWindow}
			WG.cheat_global_button:Show()
		else
			WG.cheat_global_button = WG.GlobalCommandBar.AddCommand("LuaRules/Images/awards/trophy_friend.png", "", ToggleWindow)
		end
	end
	languageChanged() -- update texts
end

-- localisation

function languageChanged()
	if not window then
		return
	end

	if WG.cheat_global_button then
		WG.cheat_global_button.tooltip = WG.Translate("interface", "toggle_cheatsheet_name") .. "\n\n" .. WG.Translate("interface", "toggle_cheatsheet_desc")
		WG.cheat_global_button:Invalidate()
	end

	local categoryItems = {WG.Translate("interface", "cheatsheet_no_category")}
	for i = 1, #categories do
		categoryItems[i + 1] = WG.Translate("interface", categories[i].translation_key) or categories[i].translation_key
	end
	SetItems("category", categoryItems, selectedCategory)
	window:SetTooltip("category", WG.Translate("interface", "cheatsheet_pick_category"))
	UpdateUnitPicker()
	window:SetTooltip("unit", WG.Translate("interface", "cheatsheet_pick_unit"))

	for _, name in ipairs(BUTTONS) do
		window:SetTooltip(name, WG.Translate("interface", "cheatsheet_btn_" .. name))
	end
	for _, name in ipairs(CHECKBOXES) do
		window:SetTooltip(name, WG.Translate("interface", "cheatsheet_chb_" .. name .. "_desc"))
		window:SetText(name .. "-caption", WG.Translate("interface", "cheatsheet_chb_" .. name))
	end
	for _, name in ipairs(LABELS) do
		window:SetText("label-" .. name, WG.Translate("interface", "cheatsheet_lab_" .. name))
	end
	UpdateCountTooltip()

	local teamItems, controlItems = {}, {WG.Translate("interface", "cheatsheet_ctrlteam_spec")}
	local selectedTeam = 1
	local teams = Spring.GetTeamList()
	for i = 1, #teams do
		local teamID = teams[i]
		local _,playerID,_,isAI = Spring.GetTeamInfo(teamID, false)
		if teamID == spawnParams.team then
			selectedTeam = i
		end

		if Spring.GetGaiaTeamID() == teamID then
			teamItems[i] = WG.Translate("interface", "neutral")
			-- Spring refuse to give control of the neutral team, saying it doesn't exist
		else
			if isAI then
				local _,botID,_,shortName = Spring.GetAIInfo(teamID)
				teamItems[i] = (shortName or "Bot") .." - " .. (botID or "")
			else
				teamItems[i] = Spring.GetPlayerInfo(playerID, false) or "???"
			end
			controlItems[#controlItems + 1] = teamItems[i]
			controlItemToTeam[#controlItems] = teamID
		end
	end
	SetItems("team", teamItems, selectedTeam)
	window:SetTooltip("team", WG.Translate("interface", "cheatsheet_teampick_desc"))

	SetItems("ctrlteam", controlItems, currentControlTeamItem)
	window:SetTooltip("ctrlteam", WG.Translate("interface", "cheatsheet_ctrlteampick_desc"))
	UpdateTeamControllerSelected()
end

-- WH interface

function widget:PlayerChanged(playerID)
	if playerID == myPlayerID then
		if window then
			UpdateTeamControllerSelected()
		end
	end
end

function widget:CommandNotify(cmdID, cmdParams, cmdOptions)
	if cmdID ~= CMD_CHEAT_GIVE then
		return
	end

	if spawnParams.unit == nil then
		return true
	end

	Spring.SendCommands("give " .. spawnParams.count .. " " .. spawnParams.unit .. " " .. spawnParams.team)
	return true
end

function widget:AddConsoleLine(msg)
	if msg == "Cheating is enabled!" then
		InitializeControls()

		SetChecked("cheat", true)
		return
	end
	if msg == "Cheating is disabled!" then
		--[[ Don't disable the controls (in particular, keep
		     the button on the top bar). This is so that:
		     * you can easily reenable cheats
		     * check status (since /cheat just sets whether
		       you can toggle other cheats, not their effects)
		     * serves as a taint mark to detect haxed games. ]]
		SetChecked("cheat", false)
		return
	end

	if msg == "God-Mode is enabled!" or msg:find("[GodModeAction] god-mode enabled", 1, true) then
		SetChecked("godmode", true)
		return
	end
	if msg == "God-Mode is disabled!" or msg:find("[GodModeAction] god-mode disabled", 1, true) then
		SetChecked("godmode", false)
		return
	end

	if msg == "First person view enabled, select a unit and press Alt+P." then
		SetChecked("allowfps", true)
		return
	end
	if msg == "First person view disabled." then
		SetChecked("allowfps", false)
		return
	end

	if msg == "Everything-for-free (no resource costs for building) is enabled!" then
		SetChecked("nocost", true)
		return
	end
	if msg == "Everything-for-free (no resource costs for building) is disabled!" then
		SetChecked("nocost", false)
		return
	end

	-- Toggling based on messages is worse than doing nothing, because clicking the tickbox already toggles.
	-- At least togging on the UI will make the state correct for the host.
	--local a, b = msg:find("global LOS toggled for allyteam ")
	--if b then
	--	local teamID = tonumber(msg:sub(b+1))
	--	if teamID == Spring.GetLocalAllyTeamID() then
	--		chbox.globallos.state.checked = not chbox.globallos.state.checked
	--		chbox.globallos:Invalidate()
	--	end
	--	return
	--end
	--
	--if msg:find("global LOS toggled for all allyteams") then
	--	chbox.globallos.state.checked = not chbox.globallos.state.checked
	--	chbox.globallos:Invalidate()
	--	return
	--end
end

function widget:CommandsChanged()
	local customCommands = widgetHandler.customCommands
	table.insert(customCommands, setAiPosCommand)
end

function widget:Initialize()
	WG.InitializeTranslation (languageChanged, GetInfo().name)
	myPlayerID = Spring.GetMyPlayerID()

	--[[ Don't display the controls (esp. the top bar button) before
	     cheats are actually enabled for the first time. This way:
	     * clutter is avoided (most MP games won't have cheats)
	     * the button's presence is a soft "game is tainted" cheat mark
	     * having to manually type a /command first gives the ~HACKERMAN~ vibes ]]
	if WG.cheat_global_button or Spring.IsCheatingEnabled() or IsCheatingGameSetup() then
		InitializeControls()
	end
end

function widget:Shutdown()
	WG.ShutdownTranslation(GetInfo().name)
	if WG.cheat_global_button and not WG.cheat_global_button.disposed then
		WG.cheat_global_button:Hide()
	end
end
