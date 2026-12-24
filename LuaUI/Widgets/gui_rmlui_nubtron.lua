--------------------------------------------------------------------------------
-- RmlUi Nubtron
--
-- RmlUi port of nubtron.lua (Nubtron 2.0 tutorial robot). Task/step state
-- machine lives in nubtron_core.lua; this widget drives it from
-- engine callins and renders the current step in the document.
--
-- Dropped from the chili original: DrawWorld ground circles (raw GL).
--------------------------------------------------------------------------------

function widget:GetInfo()
	return {
		name      = "RmlUi Nubtron 2.0",
		desc      = "v0.411 Friendly Tutorial Robot (RmlUi port)",
		author    = "CarRepairer",
		date      = "2008-08-18",
		license   = "GNU GPL, v2 or later",
		layer     = 1,
		enabled   = false,
	}
end

local playerID = Spring.GetMyPlayerID()
local rank = playerID and select(9, Spring.GetPlayerInfo(playerID, false))

local function SingleplayerMode()
	local playerList = Spring.GetPlayerList()
	return #playerList == 1
end

local campaignBattleID = Spring.GetModOptions().singleplayercampaignbattleid
if VFS.FileExists("mission.lua") or campaignBattleID or Spring.GetSpectatingState() then
	return
end

VFS.Include("LuaRules/Configs/customcmds.h.lua")

local MODEL_NAME = "zk_nubtron"
local DOC_PATH = "LuaUI/Widgets/rmlui/nubtron.rml"

local CMD_REPAIR = CMD.REPAIR
local CMD_GUARD = CMD.GUARD

local GetActiveCmdDescs = Spring.GetActiveCmdDescs
local GetActiveCommand = Spring.GetActiveCommand
local GetAllUnits = Spring.GetAllUnits
local GetFullBuildQueue = Spring.GetFullBuildQueue
local GetGameFrame = Spring.GetGameFrame
local GetGameSeconds = Spring.GetGameSeconds
local GetUnitPosition = Spring.GetUnitPosition
local GetMapDrawMode = Spring.GetMapDrawMode
local GetUnitDefID = Spring.GetUnitDefID
local GetUnitHealth = Spring.GetUnitHealth
local GetUnitIsBuilding = Spring.GetUnitIsBuilding
local GetUnitTeam = Spring.GetUnitTeam
local GetTeamResources = Spring.GetTeamResources
local spGetUnitCurrentCommand = Spring.GetUnitCurrentCommand

local NUBTRON_IMAGE = 'LuaUI/Images/advisor2.jpg'
local NUBTRON_NAME = "nubtron_progress:task_"

local mThresh = 9
local eThresh = 11
local myLabID = 0
local myCommID = nil
local labBuildingUnitID = nil
local myTeamID = 0
local lang = 'en'
local cycle = 1

local classesByUnit = {}

local nubtronData = VFS.Include(LUAUI_DIRNAME .. "Configs/nubtron_config.lua", nil, VFS.ZIP)
local unitClasses = nubtronData.unitClasses
local unitClassNames = nubtronData.unitClassNames
local mClasses = nubtronData.mClasses
local steps = nubtronData.steps
local tasks = nubtronData.tasks
local taskOrder = nubtronData.taskOrder
nubtronData = nil

local factory_commands, econ_commands, defense_commands, special_commands = include("Configs/integral_menu_commands_processed.lua", nil, VFS.RAW_FIRST)
factory_commands = factory_commands or {}
econ_commands = econ_commands or {}
defense_commands = defense_commands or {}
special_commands = special_commands or {}

local CreateCore = VFS.Include("LuaUI/Headers/rmlui/nubtron_core.lua")
local core

local rmlContext, document, dm

local model = {
	visible = false,
	title_text = "",
	tip_text = "",
	blurb_text = "",
	portrait = NUBTRON_IMAGE,
	want_click = true,
}

--------------------------------------------------------------------------------
-- Texts
--------------------------------------------------------------------------------

local function addTabText(unitDefID)
	if factory_commands[-unitDefID] then
		return " under the <Factory> tab."
	elseif econ_commands[-unitDefID] then
		return " under the <Econ> tab."
	elseif defense_commands[-unitDefID] then
		return " under the <Defence> tab."
	elseif special_commands[-unitDefID] then
		return " under the <Special> tab."
	end
	return " under the <Units> tab."
end

-- Every unit class gets the same steps for selecting, placing and building it.
local function AddUnitClassSteps()
	for unitClass, units in pairs(unitClasses) do
		if mClasses[unitClass] then
			steps['selectBuild' .. unitClass] = {
				image = 'unitpics/' .. units[1] .. '.png',
				errIfAnyNot = { 'BotLabSelected' },
				passIfAny = { 'build' .. unitClass, 'have' .. unitClass },
			}
			steps['build' .. unitClass] = {
				errIfAnyNot = { 'BotLabSelected', 'build' .. unitClass },
			}
		else
			steps['finish' .. unitClass] = {
				errIfAnyNot = { 'commSelected' },
				passIfAny = { 'build' .. unitClass },
				passIfAnyNot = { 'unf' .. unitClass },
			}
			steps['selectBuild' .. unitClass] = {
				image = 'LuaUI/Images/nubtron/build' .. unitClass .. '.png',
				errIfAnyNot = { 'commSelected' },
				passIfAny = { 'selbuild' .. unitClass, 'build' .. unitClass },
			}
			steps['start' .. unitClass] = {
				errIfAnyNot = { 'commSelected', 'selbuild' .. unitClass },
				passIfAny = { 'build' .. unitClass },
			}
			steps['build' .. unitClass] = {
				errIfAnyNot = { 'commSelected', 'build' .. unitClass },
			}
		end
	end
end

local function SetupText(langCode)
	local texts = VFS.Include(LUAUI_DIRNAME .. "Configs/nubtron_texts.lua", nil, VFS.ZIP)
	local texts_lang = (texts and texts[langCode]) or (texts and texts.en)
	if not texts_lang then
		return
	end

	for i, taskName in ipairs(taskOrder) do
		tasks[taskName].desc = texts_lang.tasks.descs[taskName]
		tasks[taskName].tip = texts_lang.tasks.tips[taskName]
	end
	for k, _ in pairs(steps) do
		steps[k].message = texts_lang.steps[k] or "Missing Text"
	end

	for unitClass, units in pairs(unitClasses) do
		local unitClassName = unitClassNames[unitClass]
		local firstDef = UnitDefNames[units[1]]
		local tabText = (firstDef and firstDef.id) and addTabText(firstDef.id) or ""
		if mClasses[unitClass] then
			steps['selectBuild' .. unitClass].message = texts_lang.steps.selectBuild_m:gsub('#replace#', unitClassName) .. tabText
			steps['build' .. unitClass].message = texts_lang.steps.build_m:gsub('#replace#', unitClassName)
		else
			steps['finish' .. unitClass].message = texts_lang.steps.finish:gsub('#replace#', unitClassName)
			steps['selectBuild' .. unitClass].message = texts_lang.steps.selectBuild:gsub('#replace#', unitClassName) .. tabText
			steps['start' .. unitClass].message = texts_lang.steps.start:gsub('#replace#', unitClassName)
			steps['build' .. unitClass].message = texts_lang.steps.build:gsub('#replace#', unitClassName)
		end
	end
	steps.startMex.message = texts_lang.steps.startMex
	steps.startMex.image = 'LuaUI/Images/nubtron/mexSpotBuildTip.png'
	steps.selectBuildMex.message = texts_lang.steps.selectBuildMex
	steps.startBotLab.message = texts_lang.steps.startBotLab
end

--------------------------------------------------------------------------------
-- Spring-driven condition detection
--------------------------------------------------------------------------------

local function CheckAllUnits()
	for unitClass, units in pairs(unitClasses) do
		core.RemCondition('build' .. unitClass)
		core.RemCondition('selbuild' .. unitClass)
	end

	if myCommID then
		local cmdID, _, _, cmdParam1 = spGetUnitCurrentCommand(myCommID)
		if cmdID then
			local udBuilding = UnitDefs[-cmdID]
			if udBuilding then
				local buildeeClass = classesByUnit[udBuilding.name]
				if buildeeClass then
					core.SetCondition('build' .. buildeeClass)
				end
			elseif cmdID == CMD_REPAIR then
				local repaireeID = cmdParam1
				local repaireeDefID = GetUnitDefID(repaireeID)
				local udRepairee = repaireeDefID and UnitDefs[repaireeDefID]
				local repaireeClass = udRepairee and classesByUnit[udRepairee.name]
				if repaireeClass then
					local _, _, _, _, repaireeBuildProgress = GetUnitHealth(repaireeID)
					if repaireeBuildProgress < 1 then
						core.SetCondition('build' .. repaireeClass)
					end
				end
			end
		end
	end

	local bq = GetFullBuildQueue(myLabID)
	if bq and bq[1] then
		for udid, uCount in pairs(bq[1]) do
			local ud = UnitDefs[udid]
			local buildeeClass = ud and classesByUnit[ud.name]
			if buildeeClass then
				core.SetCondition('build' .. buildeeClass)
			end
		end
		labBuildingUnitID = GetUnitIsBuilding(myLabID)
	end

	local activeCmdIndex, activeid, _, buildUnitName = GetActiveCommand()
	if activeid == CMD.AREA_MEX then
		core.SetCondition('cmdAreaMex')
	end
	if classesByUnit[buildUnitName] then
		core.SetCondition('selbuild' .. classesByUnit[buildUnitName])
	end
end

--------------------------------------------------------------------------------
-- Model sync
--------------------------------------------------------------------------------

local function SyncModel()
	local curTask = core.GetCurTask()
	local curStepName = core.GetCurStepName()
	local curStep = steps[curStepName]
	if not (curTask and curStep) then
		return
	end

	model.title_text = curTask.desc or ''
	model.tip_text = curTask.tip or ''
	local message = curStep.message or ''
	model.blurb_text = message:gsub('<', ''):gsub('>', '')
	local imageToUse = NUBTRON_IMAGE
	if curStep.image then
		imageToUse = curStep.image
	end
	model.portrait = imageToUse
	model.want_click = core.GetWantClick()
	if dm then
		dm:__SetDirty("title_text")
		dm:__SetDirty("tip_text")
		dm:__SetDirty("blurb_text")
		dm:__SetDirty("portrait")
		dm:__SetDirty("want_click")
	end
end

--------------------------------------------------------------------------------
-- Callins
--------------------------------------------------------------------------------

function widget:UnitCreated(unitID, unitDefID, unitTeam)
	if unitTeam == myTeamID then
		local ud = UnitDefs[unitDefID]
		local unitClass = ud and classesByUnit[ud.name]
		if unitClass then
			core.AddUnfinishedUnit(unitClass, unitID)
			if unitClass == 'BotLab' then
				myLabID = unitID
			end
		end
	end
end

function widget:UnitFinished(unitID, unitDefID, unitTeam)
	if unitTeam == myTeamID then
		local ud = UnitDefs[unitDefID]
		local unitClass = ud and classesByUnit[ud.name]
		if unitClass then
			core.AddFinishedUnit(unitClass, unitID)
			core.RemUnfinishedUnit(unitClass, unitID)
		end
		if ud and ud.customParams.commtype then
			myCommID = unitID
		end
	end
end

function widget:UnitDestroyed(unitID, unitDefID, unitTeam)
	if unitTeam == myTeamID then
		local ud = UnitDefs[unitDefID]
		local unitClass = ud and classesByUnit[ud.name]
		if unitClass then
			core.RemFinishedUnit(unitClass, unitID)
			core.RemUnfinishedUnit(unitClass, unitID)
		end
		if unitClass == 'BotLab' then
			myLabID = 0
		end
		if unitID == myCommID then
			myCommID = nil
		end
	end
end

function widget:SelectionChanged(selectedUnits)
	for unitClass, units in pairs(unitClasses) do
		core.RemCondition(unitClass .. 'Selected')
	end
	core.RemCondition('commSelected')

	if #selectedUnits == 1 then
		local unitID = selectedUnits[1]
		local unitDefID = GetUnitDefID(unitID)
		local ud = unitDefID and UnitDefs[unitDefID]
		if ud then
			if ud.customParams.commtype then
				core.SetCondition('commSelected')
			elseif classesByUnit[ud.name] then
				core.SetCondition(classesByUnit[ud.name] .. 'Selected')
			end
		end
	end
end

function widget:Update()
	cycle = (cycle + 1) % 100
	if cycle == 1 then
		if WG.lang and (lang ~= WG.lang()) then
			lang = (WG.lang and WG.lang()) or "en"
			SetupText(lang)
		end
	end

	local gameFrame = GetGameFrame()
	local frame32 = (gameFrame) % 32

	if (frame32 < 0.1) then
		if GetGameSeconds() > 2 then
			core.SetCondition('gameStarted')
		end
		if GetMapDrawMode() == 'metal' or WG.showeco == true then
			core.SetCondition('metalMapView')
		else
			core.RemCondition('metalMapView')
		end

		local mCurrentLevel, mStorage, mPull, mIncome = GetTeamResources(myTeamID, 'metal')
		local eCurrentLevel, eStorage, ePull, eIncome = GetTeamResources(myTeamID, 'energy')

		if eIncome then
			local energyIncomeOD = Spring.GetTeamRulesParam(myTeamID, "OD_energyIncome") or 0
			local energyChange = Spring.GetTeamRulesParam(myTeamID, "OD_energyChange") or 0
			eIncome = eIncome + energyIncomeOD - math.max(0, energyChange)
		end

		if mIncome and mIncome < mThresh then
			core.SetCondition('lowMetalIncome')
		else
			core.RemCondition('lowMetalIncome')
		end

		if eIncome and eIncome < eThresh then
			core.SetCondition('lowEnergyIncome')
		else
			core.RemCondition('lowEnergyIncome')
		end

		CheckAllUnits()
	end

	SyncModel()
end

function widget:Initialize()
	if not RmlUi then
		widgetHandler:RemoveWidget(self)
		return
	end

	AddUnitClassSteps()
	core = CreateCore({
		unitClasses = unitClasses,
		mClasses = mClasses,
		steps = steps,
		tasks = tasks,
		taskOrder = taskOrder,
	})

	for unitClass, units in pairs(unitClasses) do
		for _, unit in pairs(units) do
			classesByUnit[unit] = unitClass
		end
	end

	rmlContext = RmlUi.GetContext("shared")
	dm = rmlContext:OpenDataModel(MODEL_NAME, model)
	if not dm then
		widgetHandler:RemoveWidget(self)
		return
	end
	document = rmlContext:LoadDocument(DOC_PATH, self)
	if not document then
		widgetHandler:RemoveWidget(self)
		return
	end
	document:Show()

	model.visible = true
	if dm then dm:__SetDirty("visible") end

	curTaskNumFix = nil
	myTeamID = Spring.GetLocalTeamID()

	local allUnits = GetAllUnits()
	for _, unitID in pairs(allUnits) do
		local unitDefID = GetUnitDefID(unitID)
		local unitTeam = GetUnitTeam(unitID)
		local ud = unitDefID and UnitDefs[unitDefID]
		local _, _, _, _, buildProgress = GetUnitHealth(unitID)

		if ud and ud.customParams.commtype and unitTeam == myTeamID then
			myCommID = unitID
		end

		widget:UnitCreated(unitID, unitDefID, unitTeam)
		if buildProgress == 1 then
			widget:UnitFinished(unitID, unitDefID, unitTeam)
		end
	end

	SetupText(lang)
	SyncModel()
end

function widget:Shutdown()
	if rmlContext and dm then
		rmlContext:RemoveDataModel(MODEL_NAME)
		dm = nil
	end
	if document then
		document:Close()
		document = nil
	end
end

model.next = function()
	core.ClickNubtron()
	SyncModel()
end

model.close = function()
	Spring.SendCommands({ "luaui togglewidget RmlUi Nubtron 2.0" })
end
