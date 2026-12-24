--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:GetInfo()
	return {
		name      = "RmlUi Rogue-K Rewards",
		desc      = "Select Rogue-K upgrades and prepare for the next battle. (RmlUi port of Chili Rogue-K Rewards)",
		author    = "GoogleFrog",
		date      = "9 January 2026",
		license   = "GNU GPL, v2 or later",
		layer     = 0,
		enabled   = false
	}
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local CustomKeyToUsefulTable = Spring.Utilities.CustomKeyToUsefulTable
local UsefulTableToCustomKey = Spring.Utilities.UsefulTableToCustomKey

local modOptions = Spring.GetModOptions() or {}
local rewardDefs = VFS.Include("LuaRules/Configs/RogueK/reward_defs.lua")

local MODEL_NAME = "zk_rogue_rewards"
local DOC_PATH = "LuaUI/Widgets/rmlui/rogue_rewards.rml"

local rmlContext, document, dm

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Globals

local rewardButtons = {}
local currentLoadout = {}
local planetButtons = {}

local optionRewardNames = {}
local currentButtonID, currentRewardID

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Data model

local ClickRewardCategoryButton
local ClickPlanet
local ClickOption
local StartBattle

local model
model = {
	categories = {},
	planets = {},
	options = {},
	galaxy_visible = false,
	options_visible = false,
	loadout_sections = {},
	click_category = function(ev, i) ClickRewardCategoryButton(i) end,
	click_planet = function(ev, i) ClickPlanet(i) end,
	click_option = function(ev, i) ClickOption(i) end,
	start_battle = function() StartBattle() end,
}

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Loadout Handling

local function AddToLoadoutDisplay(item)

	local idx
	if item.factory then
		idx = 2 + item.factory
	elseif item.structure then
		idx = 1
	elseif item.commander then
		idx = 2
	end
	if not idx then
		return
	end

	local t = dm:__GetTable()
	local section = t.loadout_sections[idx]
	section.items[#section.items + 1] = {
		image = item.image,
		label = item.humanName or item.name,
		tip = item.description,
	}
	dm:__SetDirty("loadout_sections")
end

local function AddItemToLoadout(reward)
	local targetTable
	if reward.factory then
		targetTable = currentLoadout.factories[reward.factory].units
	elseif reward.structure then
		targetTable = currentLoadout.structures
	elseif reward.commander then
		targetTable = currentLoadout.commander
	end
	targetTable[#targetTable + 1] = reward
	AddToLoadoutDisplay(reward)
end

local function SendLoadout()
	local encoded = UsefulTableToCustomKey(currentLoadout)
	Spring.SendLuaRulesMsg("rk_loadout " .. encoded)
end

local function ReadLoadout()
	local teamID = Spring.GetMyTeamID()
	local encoded = Spring.GetTeamRulesParam(teamID, "rk_loadout")
	local loadout = CustomKeyToUsefulTable(encoded)
	if loadout.needInit then
		loadout = VFS.Include("LuaRules/Configs/RogueK/base_loadout.lua")
	end
	return loadout
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Utils

local function GetSelectedPlanet()
	for i = 1, #planetButtons do
		if planetButtons[i].IsSelected() then
			local planetID, planetDef = planetButtons[i].GetPlanet()
			return planetID, planetDef
		end
	end
end

ClickPlanet = function(planetID)
	for i = 1, #planetButtons do
		planetButtons[i].SetSelection(planetID == i)
	end
end

ClickRewardCategoryButton = function(buttonID)
	for i = 1, #rewardButtons do
		rewardButtons[i].SetSelection(buttonID == i)
	end
	rewardButtons[buttonID].ShowReward()
end

local function DisableRewardCategoryButton(buttonID)
	rewardButtons[buttonID].SetDisabled(true)
end

local function ClickFirstEnabledButton()
	for i = 1, #rewardButtons do
		if not rewardButtons[i].IsDisabled() then
			ClickRewardCategoryButton(i)
			return
		end
	end
end

local function SelectReward(buttonID, rewardID, rewardName)
	local reward = rewardDefs.flatRewards[rewardName]
	Spring.SendLuaRulesMsg("rk_selected_reward " .. rewardID)
	AddItemToLoadout(reward)
	SendLoadout()
	DisableRewardCategoryButton(buttonID)
	ClickFirstEnabledButton()
end

ClickOption = function(optionIndex)
	local rewardName = optionRewardNames[optionIndex]
	if not rewardName then
		return
	end
	SelectReward(currentButtonID, currentRewardID, rewardName)
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Galaxy Map

StartBattle = function()
	local planetID, planetDef = GetSelectedPlanet()
	if not planetID then
		return
	end
	local startScript = CustomKeyToUsefulTable(modOptions.start_script)
	local modoptions = startScript.modoptions
	Spring.Utilities.TableEcho(startScript)

	-- Encode loadout so it can be added to after the battle.
	local teamList = Spring.GetTeamList()
	for i = 1, #teamList do
		local teamID = teamList[i]
		local teamLoadout = Spring.GetTeamRulesParam(teamID, "rk_loadout")
		if teamLoadout then
			local teamString = "team" .. teamID
			startScript[teamString].rk_loadout = teamLoadout
		end
	end

	-- Set map parameters
	startScript.mapname = planetDef.map
	local currentPlanetID = modoptions.rk_battle_planet

	-- Galaxy map update
	modoptions.rk_battle_planet = planetID
	modoptions.rk_post_game_only = 0

	-- Save script
	modoptions.start_script = UsefulTableToCustomKey(startScript)
	local encodedScript = UsefulTableToCustomKey(startScript)
	Spring.SendLuaMenuMsg("startFromScript_" .. encodedScript)
end

local function SetupGalaxyMap()
	local galaxy = CustomKeyToUsefulTable(modOptions.rk_galaxy)
	local t = dm:__GetTable()

	for i = 1, #galaxy.planets do
		local planetDef = galaxy.planets[i]
		local disabled = (planetDef.state ~= nil)
		t.planets[i] = {
			idx = i,
			name = planetDef.humanName,
			tip = planetDef.humanName .. "\n" .. planetDef.map,
			x = tostring(200 + planetDef.pos[1] * 100) .. "px",
			y = tostring(planetDef.pos[2] * 100) .. "px",
			disabled = disabled,
			selected = false,
		}

		planetButtons[i] = {}
		planetButtons[i].SetSelection = function(newIsSelected)
			if t.planets[i].selected == newIsSelected then
				return
			end
			t.planets[i].selected = newIsSelected
			dm:__SetDirty("planets")
		end
		planetButtons[i].IsSelected = function()
			return t.planets[i].selected
		end
		planetButtons[i].GetPlanet = function()
			return i, planetDef
		end
	end
	dm:__SetDirty("planets")
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Reward selection area

local function ShowRewards(newButtonID, newRewardID)
	currentButtonID = newButtonID
	currentRewardID = newRewardID
	local teamID = Spring.GetMyTeamID()
	local optionsShown = Spring.GetTeamRulesParam(teamID, "rk_reward_display_count_" .. currentRewardID)
	local rewardOptions = {}
	for i = 1, optionsShown do
		rewardOptions[i] = Spring.GetTeamRulesParam(teamID, "rk_reward_option_" .. currentRewardID .. "_" .. i)
	end

	optionRewardNames = {}
	local t = dm:__GetTable()
	for i = 1, #rewardOptions do
		local rewardName = rewardOptions[i]
		optionRewardNames[i] = rewardName
		t.options[i] = {
			idx = i,
			name = rewardDefs.flatRewards[rewardName].humanName,
		}
	end
	dm:__SetDirty("options")
	model.options_visible = true
	if dm then dm:__SetDirty("options_visible") end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Reward list

local function NewRewardListButton(reward, buttonID, rewardID)
	local t = dm:__GetTable()
	t.categories[buttonID] = {
		idx = buttonID,
		name = reward.humanName,
		disabled = false,
		selected = false,
		is_galaxy = (reward.isGalaxyMap and true) or false,
	}
	dm:__SetDirty("categories")

	local entry = t.categories[buttonID]

	local externalFuncs = {}
	function externalFuncs.SetDisabled(newDisabled)
		if entry.disabled == newDisabled then
			return
		end
		entry.disabled = newDisabled
		dm:__SetDirty("categories")
	end

	function externalFuncs.SetSelection(newIsSelected)
		if entry.selected == newIsSelected then
			return
		end
		entry.selected = newIsSelected
		dm:__SetDirty("categories")
	end

	function externalFuncs.IsSelected()
		return entry.selected
	end

	function externalFuncs.IsDisabled()
		return entry.disabled
	end

	function externalFuncs.ShowReward()
		if not rewardID then
			model.options_visible = false
			if dm then dm:__SetDirty("options_visible") end
			model.galaxy_visible = true
			if dm then dm:__SetDirty("galaxy_visible") end
			return
		end
		model.galaxy_visible = false
		if dm then dm:__SetDirty("galaxy_visible") end
		ShowRewards(buttonID, rewardID)
	end

	return externalFuncs
end

local function SetupRewardList()
	local teamID = Spring.GetMyTeamID()
	local rewards = {}
	do
		local rewardID = 1
		local found = Spring.GetTeamRulesParam(teamID, "rk_reward_name_" .. rewardID)
		while found do
			rewards[rewardID] = found
			rewardID = rewardID + 1
			found = Spring.GetTeamRulesParam(teamID, "rk_reward_name_" .. rewardID)
		end
	end

	SetupGalaxyMap()

	for i = #rewards, 1, -1 do
		local reward = rewardDefs.categories[rewards[i]]
		local buttonID = #rewardButtons + 1
		rewardButtons[buttonID] = NewRewardListButton(reward, buttonID, i)
		if Spring.GetTeamRulesParam(teamID, "rk_reward_used_" .. i) == 1 then
			rewardButtons[buttonID].SetDisabled(true)
		end
	end

	local galaxyViewButton = {
		humanName = "Galaxy Map",
		isGalaxyMap = true,
	}
	local buttonID = #rewardButtons + 1
	rewardButtons[buttonID] = NewRewardListButton(galaxyViewButton, buttonID)
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Loadout panel

local function SetupLoadoutPanel()
	local t = dm:__GetTable()
	t.loadout_sections[1] = { name = "Structures", items = {} }
	t.loadout_sections[2] = { name = "Commander", items = {} }
	if currentLoadout.factories then
		for i = 1, #currentLoadout.factories do
			t.loadout_sections[2 + i] = { name = "Factory " .. i, items = {} }
		end
	end
	dm:__SetDirty("loadout_sections")

	for i = 1, #(currentLoadout.structures or {}) do
		AddToLoadoutDisplay(currentLoadout.structures[i])
	end
	for i = 1, #(currentLoadout.commander or {}) do
		AddToLoadoutDisplay(currentLoadout.commander[i])
	end
	if currentLoadout.factories then
		for i = 1, #currentLoadout.factories do
			local units = currentLoadout.factories[i].units or {}
			for j = 1, #units do
				AddToLoadoutDisplay(units[j])
			end
		end
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local function InitializeRewardSelection()
	currentLoadout = ReadLoadout()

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

	SetupLoadoutPanel()
	SetupRewardList()
	ClickFirstEnabledButton()

	document:Show()
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:Initialize()
	if not RmlUi then
		widgetHandler:RemoveWidget(self)
		return
	end
	if tonumber(modOptions.rk_enabled or 0) ~= 1 then
		widgetHandler:RemoveWidget()
		return
	end

	if tonumber(modOptions.rk_post_game_only or 0) == 1 then
		InitializeRewardSelection()
	end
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
