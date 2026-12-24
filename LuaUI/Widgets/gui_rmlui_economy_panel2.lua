--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:GetInfo()
  return {
    name      = "RmlUi Economy Panel Default",
    desc      = "Implements the default resource bars (RmlUi version of Chili Economy Panel Default)",
    author    = "jK, Shadowfury333, GoogleFrog, Sparkezel",
    date      = "2014",
    license   = "GNU GPL, v2 or later",
    layer     = 0,
    enabled   = false,
    replaces  = "Chili Economy Panel Default",
  }
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

include("colors.lua")
VFS.Include("LuaRules/Configs/constants.lua")
local MIN_STORAGE = 0.5

--[[
WG.windEnergy = 0
WG.highPriorityBP = 0
WG.lowPriorityBP = 0
--]]

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local abs = math.abs
local spGetMyTeamID = Spring.GetMyTeamID
local spGetTeamResources = Spring.GetTeamResources
local spGetModKeyState = Spring.GetModKeyState

local spGetTeamRulesParam = Spring.GetTeamRulesParam

local STRIPES_IMAGE = "LuaUI/Configs/rmlui/white_stripes.png" -- whiteStripes.png with colours multiplied by alpha

local RmlWindow = VFS.Include("LuaUI/Headers/rmlui/window.lua")
local GetGridColor = VFS.Include("LuaUI/Headers/overdrive.lua")
local GetFlowStr = VFS.Include("LuaUI/Headers/ecopanels.lua")

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local col_metal   = {136/255,214/255,251/255,1}
local col_line    = {220/255,220/255,220/255,1}
local text_red    = '\255\255\100\100'

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local window

local metalWarningPanel
local energyWarningPanel
local metalNoStorage
local energyNoStorage

local savedFlow = {}

local positiveColourStr
local negativeColourStr
local col_income
local col_expense
local col_highlight
local col_overdrive

local RESERVE_SEND_TIME = 1

local reserveSentTimer = false
local blinkMetal = 0
local blinkEnergy = 0
local BLINK_UPDATE_RATE = 0.06
local blinkM_status = false
local blinkE_status = false
local flashModeEnabled = true
local externalForceHide = false

local strings = {
	local_metal_economy = "",
	local_energy_economy = "",
	team_metal_economy = "",
	team_energy_economy = "",
	resbar_expenses = "",
	resbar_income = "",
	resbar_storage = "",
	resbar_base_extraction = "",
	resbar_overdrive = "",
	resbar_reclaim = "",
	resbar_cons = "",
	resbar_sharing = "",
	resbar_construction = "",
	resbar_reserve = "",
	resbar_stored = "",
	resbar_no_storage = "",
	resbar_inc = "",
	resbar_pull = "",
	resbar_generators = "",
	resbar_sharing_and_overdrive = "",
	resbar_other = "",
	resbar_waste = "",
	resbar_waste_total = "",
	resbar_reclaim_total = "",
	resbar_unit_value = "",
	resbar_nano_value = "",
	resbar_overdrive_efficiency = "",
	resbar_economy_advice = "",
	advie_add_metal = "",
	advice_add_energy = "",
	advice_expand_both = "",
	metal = "",
	metal_excess_warning = "",
	energy_stall_warning = "",
}

function languageChanged ()
	for k, v in pairs(strings) do
		strings[k] = WG.Translate ("interface", k) or "MISSING " .. k
	end
	window:SetTooltip("metal-storage", WG.Translate("interface", "resbar_metal_storage_tooltip"))
	window:SetTooltip("energy-storage", WG.Translate("interface", "resbar_energy_storage_tooltip"))
	window:SetTooltip("metal-income", WG.Translate("interface", "resbar_metal_income_tooltip"))
	window:SetTooltip("energy-income", WG.Translate("interface", "resbar_energy_income_tooltip"))
	window:SetTooltip("metal-bar", WG.Translate("interface", "resbar_metal_bar_tooltip"))
	window:SetTooltip("energy-bar", WG.Translate("interface", "resbar_energy_bar_tooltip"))
	window:SetTooltip("metal-pull", WG.Translate("interface", "resbar_metal_expense_tooltip"))
	window:SetTooltip("energy-pull", WG.Translate("interface", "resbar_energy_expense_tooltip"))
	metalWarningPanel.SetText(strings.metal_excess_warning)
	energyWarningPanel.SetText(strings.energy_stall_warning)
	metalNoStorage.SetText(strings.resbar_no_storage)
	energyNoStorage.SetText(strings.resbar_no_storage)
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local function Format(input, override)
	local leadingString = positiveColourStr .. "+"
	if input < 0 then
		leadingString = negativeColourStr .. "-"
	end
	leadingString = override or leadingString
	input = math.abs(input)
	
	if input < 0.05 then
		if override then
			return override .. "0.0"
		end
		return WhiteStr .. "0"
	elseif input < 100 then
		return leadingString .. ("%.1f"):format(input) .. WhiteStr
	elseif input < 10^3 - 0.5 then
		return leadingString .. ("%.0f"):format(input) .. WhiteStr
	elseif input < 10^4 then
		return leadingString .. ("%.2f"):format(input/1000) .. "k" .. WhiteStr
	elseif input < 10^5 then
		return leadingString .. ("%.1f"):format(input/1000) .. "k" .. WhiteStr
	else
		return leadingString .. ("%.0f"):format(input/1000) .. "k" .. WhiteStr
	end
end

local function FormatPercent(input, colorFunc)
	local leadingString = ""
	if colorFunc then
		local color = colorFunc(input)
		leadingString = string.char(255, color[1] * 255, color[2] * 255, color[3] * 255)
	end
	return leadingString .. ("%.0f"):format(100*input) .. "%" .. WhiteStr
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local extraPanels

local function UpdateWindPanel()
	if extraPanels.wind and extraPanels.wind.window then
		local windStrength = Spring.GetGameRulesParam("WindStrength")
		if windStrength then
			extraPanels.wind.window:SetText("value1", FormatPercent(windStrength, extraPanels.wind.colorFunc))
		end
	end
end

extraPanels = {
	efficiency = {
		title = "Efficiency",
		labelRight = "0%",
		colorFunc = function (value)
			if value <= 0 then
				return {0.5, 0.8, 0.3}
			end
			value = 1/value
			if value < 0.2 then
				return {1, 0.3, 0.3}
			end
			if value < 1.2 then
				local prop = (value - 0.2)
				return {1 - 0.7*prop, 0.3 + 0.7*prop, 0.3}
			end
			if value < 2 then
				return {0.3, 1, 0.3}
			end
			if value < 3.5 then
				local prop = (value - 2)/1.5
				return {0.3 + 0.2*prop, 1 - 0.2*prop, 0.3}
			end
			return {0.5, 0.8, 0.3}
		end,
	},
	usage = {
		title = "Usage",
		labelRight = "0%",
		colorFunc = function (value)
			if value < 0.2 then
				return {1, 0.3, 0.3}
			end
			if value < 1.2 then
				local prop = (value - 0.2)
				return {1 - 0.7*prop, 0.3 + 0.7*prop, 0.3}
			end
			if value < 2 then
				return {0.3, 1, 0.3}
			end
			if value < 3.5 then
				local prop = (value - 2)/1.5
				return {0.3 + 0.2*prop, 1 - 0.2*prop, 0.3}
			end
			return {0.5, 0.8, 0.3}
		end,
	},
	overdrive = {
		title = "Overdrive",
		labelCount = 3,
	},
	wind = {
		title = "Wind",
		labelRight = "0%",
		colorFunc = function (value)
			return {1 - 0.7*value, 0.3 + 0.7*value, 0.7}
		end,
	},
}

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

options_path = 'Settings/HUD Panels/Economy Panel'

local function UpdateExtraPanelHide(wantHide)
	for key, data in pairs(extraPanels) do
		if data.window then
			data.window:SetVisibility(data.show and not wantHide)
		end
	end
end

local function option_updateVisibility()
	local hide = externalForceHide or (options.ecoPanelHideSpec.value and Spring.GetSpectatingState())
	window:SetVisibility(not hide)
	UpdateExtraPanelHide(hide)
	return not hide
end

local PANEL_CLASS = {
	panel_2011 = "zk-panel-2011",
	panel_1021 = "zk-panel-1021",
}

local function UpdateSkin()
	local left = options.fancySkinning.value
	local right = (left == "panel_2011" and "panel_1021") or left
	window:SetAttribute("metal", "class", PANEL_CLASS[left] or "zk-panel")
	window:SetAttribute("energy", "class", PANEL_CLASS[right] or "zk-panel")
end

local function UpdateOpacity()
	local color = RmlWindow.ToColor({1, 1, 1, options.opacity.value})
	window:SetStyle("metal", "image-color", color)
	window:SetStyle("energy", "image-color", color)
end

local function UpdateFlow()
	local asArrows = options.flowAsArrows.value
	for _, resource in ipairs({"metal", "energy"}) do
		window:SetClass(resource .. "-flow", "arrows", asArrows)
		if savedFlow[resource] then
			window:SetText(resource .. "-flow", GetFlowStr(savedFlow[resource], asArrows, positiveColourStr, negativeColourStr))
		end
	end
end

local function UpdateFontSize()
	local size = options.fontSize.value .. "dp"
	local warningSize = options.warningFontSize.value .. "dp"
	for _, resource in ipairs({"metal", "energy"}) do
		window:SetStyle(resource .. "-storage", "font-size", size)
		window:SetStyle(resource .. "-income", "font-size", size)
		window:SetStyle(resource .. "-pull", "font-size", size)
		window:SetStyle(resource .. "-warning-text", "font-size", warningSize)
		window:SetStyle(resource .. "-no-storage-text", "font-size", warningSize)
	end
	for _, data in pairs(extraPanels) do
		if data.window then
			for i = 1, data.labelCount or 1 do
				data.window:SetStyle("value" .. i, "font-size", size)
			end
		end
	end
end

local function option_colourBlindUpdate()
	positiveColourStr = (options.colourBlind.value and YellowStr) or GreenStr
	negativeColourStr = (options.colourBlind.value and BlueStr) or RedStr
	col_income = (options.colourBlind.value and {.9,.9,.2,1}) or {.1,1,.2,1}
	col_expense = (options.colourBlind.value and {.2,.3,1,1}) or {1,.3,.2,1}
	col_overdrive = (options.colourBlind.value and {1,1,1,1}) or {.5,1,0,1}
	col_highlight = {1, 0.5, 0.5, 1}
end

local function option_toggleExtra(self, value)
	-- Global func
	DoExtraToggle(self.extraKey, self.value)
end

options_order = {
	'lbl_metal', 'metalFlash', 'metalWarning',
	'lbl_energy', 'energyFlash', 'energyWarning', 'eExcessFlash',
	'lbl_reserve', 'enableReserveBar', 'defaultEnergyReserve','defaultMetalReserve',
	'lbl_extra', 'panel_efficiency', 'panel_usage', 'panel_overdrive', 'panel_wind',
	'lbl_visual', 'ecoPanelHideSpec',
	'flowAsArrows', 'opacity',
	'colourBlind','fontSize','warningFontSize', 'fancySkinning'}

options = {
	lbl_metal = {name='Metal Warnings', type='label'},
	metalFlash = {
		name  = "Metal Excess Flash",
		type  = "number",
		value = 0.9, min = 0,max = 1, step = 0.02,
		desc = "Metal storage will flash when metal storage exceeds this value."
	},
	metalWarning = {
		name  = "Metal Excess Warning",
		type  = "number",
		value = 0.9, min = 0,max = 1, step = 0.02,
		desc = "Recieve a warning when metal storage exceeds this value."
	},
	lbl_energy = {name='Energy Warnings', type='label'},
	energyFlash = {
		name  = "Energy Stall Flash",
		type  = "number",
		value = 0.1, min=0,max=1,step=0.02,
		desc = "Energy storage will flash when it drops below this fraction of your total storage."
	},
	energyWarning = {
		name  = "Energy Stall Warning",
		type  = "number",
		value = 0.1, min = 0,max = 1, step = 0.02,
		desc = "Recieve a warning when energy storage drops below this value."
	},
	eExcessFlash = {
		name  = 'Flash On Energy Excess',
		type  = 'bool',
		value = false,
		noHotkey = true,
		desc = "When enabled, energy storage will flash if energy is being excessed. This only occurs if too much energy is left unlinked to metal extractors because normally excess is used for overdrive."
	},
	lbl_reserve = {name='Reserve', type='label'},
	enableReserveBar = {
		name  = 'Enable Reserve',
		type  = 'bool',
		value = true,
		noHotkey = true,
		desc = "Ctrl+Click on the resource bars will set reserve when enabled. Low and Normal priority constructors cannot use resources in reserve storage."
	},
	defaultEnergyReserve = {
		name  = "Initial Energy Reserve",
		type  = "number",
		value = 0.05, min = 0, max = 1, step = 0.01,
	},
	defaultMetalReserve = {
		name  = "Initial Metal Reserve",
		type  = "number",
		value = 0, min = 0, max = 1, step = 0.01,
	},
	lbl_extra = {name='Extras', type='label'},
	panel_efficiency = {
		name  = 'Show Efficiency',
		type  = 'bool',
		value = false,
		desc = "Show the minimum of Metal Income/Metal Pull and Energy Income/Energy Pull as a percentage. Use Ctrl+F11 to reposition as Escape to cancel.",
		OnChange = option_toggleExtra,
		extraKey = 'efficiency',
	},
	panel_usage = {
		name  = 'Show Usage',
		type  = 'bool',
		value = false,
		desc = "Show the Metal Pull/Metal Income as a percentage. Use Ctrl+F11 to reposition and Escape to cancel.",
		OnChange = option_toggleExtra,
		extraKey = 'usage',
	},
	panel_overdrive = {
		name  = 'Show Overdrive',
		type  = 'bool',
		value = false,
		desc = "Show overdrive energy:metal ratio, metal income, and energy cost. Use Ctrl+F11 to reposition and Escape to cancel.",
		OnChange = option_toggleExtra,
		extraKey = 'overdrive',
	},
	panel_wind = {
		name  = 'Show Wind',
		type  = 'bool',
		value = false,
		desc = "Show wind strength as a percentage. Use Ctrl+F11 to reposition and Escape to cancel.",
		OnChange = option_toggleExtra,
		extraKey = 'wind',
	},
	lbl_visual = {name='Visuals', type='label'},
	ecoPanelHideSpec = {
		name  = 'Hide if spectating',
		type  = 'bool',
		value = false,
		noHotkey = true,
		desc = "Should the panel hide when spectating?",
		OnChange = option_updateVisibility
	},
	flowAsArrows = {
		name  = "Flow as arrows",
		desc = "Use arrows instead of a number for the flow. Each arrow is 5 resources per second.",
		type  = "bool",
		value = true,
		noHotkey = true,
		OnChange = UpdateFlow,
	},
	opacity = {
		name  = "Opacity",
		type  = "number",
		value = 0.6, min = 0, max = 1, step = 0.01,
		OnChange = UpdateOpacity,
	},
	colourBlind = {
		name  = "Colourblind mode",
		type  = "bool",
		value = false,
		noHotkey = true,
		OnChange = option_colourBlindUpdate,
		desc = "Uses Blue and Yellow instead of Red and Green for number display"
	},
	fontSize = {
		name  = "Font Size",
		type  = "number",
		value = 20, min = 8, max = 40, step = 1,
		OnChange = UpdateFontSize
	},
	warningFontSize = {
		name  = "Warning Font Size",
		type  = "number",
		value = 14, min = 8, max = 40, step = 1,
		OnChange = UpdateFontSize
	},
	fancySkinning = {
		name = 'Fancy Skinning',
		type = 'radioButton',
		value = 'panel',
		items = {
			-- Item keys correspond to what the metal panel should look like.
			{key = 'panel', name = 'None'},
			{key = 'panel_2021', name = 'Flush',},
			{key = 'panel_2011', name = 'Not Flush',},
		},
		OnChange = UpdateSkin,
		hidden = true,
		ignoreReset = true,
		noHotkey = true,
	}
}

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local cp = {}

-- value is a fraction of the storage
local function SetReserve(resource, value)
	window:SetStyle(resource .. "-reserve", "display", value > 0 and "block" or "none")
	window:SetStyle(resource .. "-reserve", "width", ("%.2f%%"):format(100*math.min(1, value)))
end

-- note works only in communism mode
function UpdateCustomParamResourceData()

	local teamID = Spring.GetLocalTeamID()
	cp.allies               = spGetTeamRulesParam(teamID, "OD_allies") or 1
	
	if cp.allies < 1 then
		cp.allies = 1
	end
	
	cp.team_metalBase       = spGetTeamRulesParam(teamID, "OD_team_metalBase") or 0
	cp.team_metalOverdrive  = spGetTeamRulesParam(teamID, "OD_team_metalOverdrive") or 0
	cp.team_metalMisc       = spGetTeamRulesParam(teamID, "OD_team_metalMisc") or 0
	
	cp.team_energyIncome    = spGetTeamRulesParam(teamID, "OD_team_energyIncome") or 0
	cp.team_energyMisc      = spGetTeamRulesParam(teamID, "OD_team_energyMisc") or 0
	cp.team_energyOverdrive = spGetTeamRulesParam(teamID, "OD_team_energyOverdrive") or 0
	cp.team_energyWaste     = spGetTeamRulesParam(teamID, "OD_team_energyWaste") or 0
	
	cp.metalBase       = spGetTeamRulesParam(teamID, "OD_metalBase") or 0
	cp.metalOverdrive  = spGetTeamRulesParam(teamID, "OD_metalOverdrive") or 0
	cp.metalMisc       = spGetTeamRulesParam(teamID, "OD_metalMisc") or 0
	cp.metalSkim       = spGetTeamRulesParam(teamID, "OD_metalSkim") or 0
	
	cp.metalReclaimTotal = spGetTeamRulesParam(teamID, "stats_history_metal_reclaim_current") or 0
	cp.metalValue        = spGetTeamRulesParam(teamID, "stats_history_unit_value_current") or 0
	cp.nanoframeValue    = spGetTeamRulesParam(teamID, "stats_history_nano_partial_current") or 0
	cp.nanoframeTotal    = spGetTeamRulesParam(teamID, "stats_history_nano_total_current") or 0
	
	cp.team_metalReclaimTotal = 0
	cp.team_metalValue = 0
	cp.team_nanoframeTotal = 0
	cp.team_nanoframeValue = 0
	cp.team_metalExcess = 0
	local allies = Spring.GetTeamList(Spring.GetMyAllyTeamID())
	if allies then
		for i = 1, #allies do
			local allyID = allies[i]
			cp.team_metalReclaimTotal = cp.team_metalReclaimTotal + (spGetTeamRulesParam(allyID, "stats_history_metal_reclaim_current") or 0)
			cp.team_metalValue        = cp.team_metalValue        + (spGetTeamRulesParam(allyID, "stats_history_unit_value_current")    or 0)
			cp.team_metalExcess       = cp.team_metalExcess       + (spGetTeamRulesParam(allyID, "stats_history_metal_excess_current")  or 0)
			cp.team_nanoframeValue    = cp.team_nanoframeValue    + (spGetTeamRulesParam(allyID, "stats_history_nano_partial_current")  or 0)
			cp.team_nanoframeTotal    = cp.team_nanoframeTotal    + (spGetTeamRulesParam(allyID, "stats_history_nano_total_current")    or 0)
		end
	end
	
	cp.energyIncome    = spGetTeamRulesParam(teamID, "OD_energyIncome") or 0
	cp.energyMisc      = spGetTeamRulesParam(teamID, "OD_energyMisc") or 0
	cp.energyOverdrive = spGetTeamRulesParam(teamID, "OD_energyOverdrive") or 0
	cp.energyChange    = spGetTeamRulesParam(teamID, "OD_energyChange") or 0
	
	-- Spectators read the reserve state of the player they are spectating.
	-- Players have the resource bar keep track of reserve locally.
	if (not reserveSentTimer) or Spring.GetSpectatingState() then
		local teamID = Spring.GetLocalTeamID()
		local mStor = select(2, spGetTeamResources(teamID, "metal")) - HIDDEN_STORAGE
		cp.metalStorageReserve = Spring.GetTeamRulesParam(teamID, "metalReserve") or 0
		SetReserve("metal", (mStor > 0 and cp.metalStorageReserve/mStor) or 0)
		
		local eStor = select(2, spGetTeamResources(teamID, "energy")) - HIDDEN_STORAGE
		cp.energyStorageReserve = Spring.GetTeamRulesParam(teamID, "energyReserve") or 0
		SetReserve("energy", (eStor > 0 and cp.energyStorageReserve/eStor) or 0)
	end
end

local function UpdateReserveBars(metal, energy, value, overrideOption, localOnly)
	if options.enableReserveBar.value or overrideOption then
		if value < 0 then
			value = 0
		end
		if value > 1 then
			value = 1
		end
		
		reserveSentTimer = RESERVE_SEND_TIME
		
		if metal then
			local _, mStor = spGetTeamResources(spGetMyTeamID(), "metal")
			if not localOnly then
				Spring.SendLuaRulesMsg("mreserve:"..value*(mStor - HIDDEN_STORAGE))
			end
			cp.metalStorageReserve = value*(mStor - HIDDEN_STORAGE)
			SetReserve("metal", value)
		end
		if energy then
			local _, eStor = spGetTeamResources(spGetMyTeamID(), "energy")
			if not localOnly then
				Spring.SendLuaRulesMsg("ereserve:"..value*(eStor - HIDDEN_STORAGE))
			end
			cp.energyStorageReserve = value*(eStor - HIDDEN_STORAGE)
			SetReserve("energy", value)
		end
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local function Mix(startColour, endColour, interpParam)
	return {endColour[1] * interpParam + startColour[1] * (1 - interpParam),
	endColour[2] * interpParam + startColour[2] * (1 - interpParam),
	endColour[3] * interpParam + startColour[3] * (1 - interpParam),
	endColour[4] * interpParam + startColour[4] * (1 - interpParam), }
end

local BlinkStatusFunc = {
	[1] = function (index)
		index = index%12
		if index < 6 then
			return 0.05 + index*0.9/5
		else
			return 0.05 + (11 - index)*0.9/5
		end
	end,
	[2] = function (index)
		index = index%8
		if index < 4 then
			return 0.2 + index*0.8/3
		else
			return 0.2 + (7 - index)*0.8/3
		end
	end,
}

local timer = 0
local blinkIndex = 0
local function UpdateBlink(dt)
	timer = timer + dt
	if timer < BLINK_UPDATE_RATE then
		return
	end
	timer = timer - BLINK_UPDATE_RATE
	blinkIndex = (blinkIndex + 1)%24
	
	if blinkM_status then
		window:SetStyle("metal-fill", "image-color", RmlWindow.ToColor(
			Mix({col_metal[1], col_metal[2], col_metal[3], 0.6}, col_highlight, BlinkStatusFunc[blinkM_status](blinkIndex))))
	end
	
	if blinkE_status then
		window:SetStyle("energy-overlay", "image-color", RmlWindow.ToColor(
			{col_expense[1], col_expense[2], col_expense[3], BlinkStatusFunc[blinkE_status](blinkIndex)}))
	end
	
	metalNoStorage.UpdateFlash(blinkIndex)
	energyNoStorage.UpdateFlash(blinkIndex)
end

local function UpdateReserveSentTimer(dt)
	if not reserveSentTimer then
		return
	end
	reserveSentTimer = reserveSentTimer - dt
	if reserveSentTimer < 0 then
		reserveSentTimer = false
	end
end

local function NoStorageEnergyStall(mInco, mPull, eInco, ePull)
	if eInco >= ePull then
		return false
	end
	-- Known: eInco < ePull
	if mInco >= mPull then
		return true
	end
	-- Known: eInco < ePull, mInco < mPull
	if ePull == 0 or mPull == 0 then
		-- Should be impossible
		return false
	end
	-- The following fails with some priority arrangements.
	return eInco/ePull > mInco/mPull
end

local  metalWarnOpt = options.metalWarning
local energyWarnOpt = options.energyWarning

local initialReserveSet = false
function widget:GameFrame(n)

	if (n%TEAM_SLOWUPDATE_RATE ~= 0) then
		return
	end
	
	if not window.visible then
		if not option_updateVisibility() then
			return
		end
	end
	
	if n > 5 and not initialReserveSet then
		UpdateReserveBars(true, false, options.defaultMetalReserve.value, true)
		UpdateReserveBars(false, true, options.defaultEnergyReserve.value, true)
		initialReserveSet = true
	end
	
	UpdateCustomParamResourceData()

	local myTeamID = Spring.GetLocalTeamID()
	local myAllyTeamID = Spring.GetMyAllyTeamID()
	local teams = Spring.GetTeamList(myAllyTeamID)
	
	local totalPull = 0
	local teamEnergyExp = 0
	
	local teamMInco = 0
	local teamMSpent = 0
	local teamMPull = 0
	local teamFreeStorage = 0
	
	local teamEnergyReclaim = 0
	
	local teamTotalMetalStored = 0
	local teamTotalMetalCapacity = 0
	local teamTotalEnergyStored = 0
	local teamTotalEnergyCapacity = 0
	for i = 1, #teams do
		local mCurr, mStor, mPull, mInco, mExpe, mShar, mSent, mReci = spGetTeamResources(teams[i], "metal")
		mStor = math.max(mStor - HIDDEN_STORAGE, MIN_STORAGE)
		teamMInco = teamMInco + mInco
		teamMSpent = teamMSpent + mExpe
		teamFreeStorage = teamFreeStorage + mStor - mCurr
		teamTotalMetalStored = teamTotalMetalStored + mCurr
		teamTotalMetalCapacity = teamTotalMetalCapacity + mStor
		
		local extraMetalPull = spGetTeamRulesParam(teams[i], "extraMetalPull") or 0
		teamMPull = teamMPull + mPull + extraMetalPull
		
		local eCurr, eStor, ePull, eInco, eExpe, eShar, eSent, eReci = spGetTeamResources(teams[i], "energy")
		eStor = math.max(eStor - HIDDEN_STORAGE, MIN_STORAGE)
		local extraEnergyPull = spGetTeamRulesParam(teams[i], "extraEnergyPull") or 0
		
		local energyOverdrive = spGetTeamRulesParam(teams[i], "OD_energyOverdrive") or 0
		local energyChange    = spGetTeamRulesParam(teams[i], "OD_energyChange") or 0
		local extraChange     = math.min(0, energyChange) - math.min(0, energyOverdrive)
		
		totalPull = totalPull + ePull + extraEnergyPull + extraChange
		teamEnergyExp = teamEnergyExp + eExpe + extraChange
		teamEnergyReclaim = teamEnergyReclaim + eInco - math.max(0, energyChange)
		
		teamTotalEnergyStored = teamTotalEnergyStored + eCurr
		teamTotalEnergyCapacity = teamTotalEnergyCapacity + eStor
	end

	local teamEnergyIncome = teamEnergyReclaim + cp.team_energyIncome
	
	local eCurr, eStor, ePull, eInco, eExpe, eShar, eSent, eReci = spGetTeamResources(myTeamID, "energy")
	local mCurr, mStor, mPull, mInco, mExpe, mShar, mSent, mReci = spGetTeamResources(myTeamID, "metal")
	
	local eReclaim = eInco - math.max(0, cp.energyChange)
	eInco = eReclaim + cp.energyIncome
	
	totalPull = totalPull - cp.team_energyWaste
	teamEnergyExp = teamEnergyExp - cp.team_energyWaste
	
	local extraMetalPull = spGetTeamRulesParam(myTeamID, "extraMetalPull") or 0
	local extraEnergyPull = spGetTeamRulesParam(myTeamID, "extraEnergyPull") or 0
	mPull = mPull + extraMetalPull
	
	local extraChange = math.min(0, cp.energyChange) - math.min(0, cp.energyOverdrive)
	eExpe = eExpe + extraChange
	ePull = ePull + extraEnergyPull + extraChange - cp.team_energyWaste/cp.allies
	-- Waste energy is reported as the equal fault of all players.
	
	-- reduce by hidden storage
	mStor = math.max(mStor - HIDDEN_STORAGE, MIN_STORAGE)
	eStor = math.max(eStor - HIDDEN_STORAGE, MIN_STORAGE)
	
	-- Waste
	local teamMetalWaste = math.min(0, teamTotalMetalCapacity - teamTotalMetalStored)
	if teamTotalMetalStored > teamTotalMetalCapacity then
		teamTotalMetalStored = teamTotalMetalCapacity
	end

	--// Storage, income and pull numbers
	local realEnergyPull = ePull
	local netMetal = mInco - mPull + mReci
	local netEnergy = eInco - realEnergyPull
	
	-- Metal Blink
	local metalFlashOptValue = options.metalFlash.value
	if flashModeEnabled and ((netMetal > 0 and mCurr >= mStor) or teamMetalWaste > 0) and metalFlashOptValue < 1 then
		blinkM_status = 2
	elseif flashModeEnabled and (netMetal > 0 and mCurr >= mStor * metalFlashOptValue and metalFlashOptValue < 1) then
		-- Blink less fast
		blinkM_status = 1
	elseif blinkM_status then
		blinkM_status = false
		window:SetStyle("metal-fill", "image-color", RmlWindow.ToColor(col_metal))
	end

	-- cap by storage
	if eCurr > eStor then
		eCurr = eStor
	end
	if mCurr > mStor then
		mCurr = mStor
	end
	
	local ODEFlashThreshold = 0.1

	-- Energy Blink
	local wastingE = false
	if options.eExcessFlash.value then
		wastingE = (cp.team_energyWaste > 0)
	end
	local stallingE = (eCurr <= eStor * options.energyFlash.value) and (eCurr < 1000) and (eCurr >= 0)
	if flashModeEnabled and (stallingE or wastingE) then
		if stallingE and netEnergy < 0 then
			blinkE_status = 2
		else
			blinkE_status = 1
		end
	elseif blinkE_status then
		blinkE_status = false
		window:SetStyle("energy-overlay", "image-color", "transparent")
	end

	-- Warnings
	local  metalWarnLevel =  metalWarnOpt.value
	local energyWarnLevel = energyWarnOpt.value
	local  metalWarning = (netMetal > 0 and mStor > 1 and mCurr > mStor *  metalWarnLevel) or (mStor <= 1 and netMetal > 0  and  metalWarnLevel < 1)
	local energyWarning = (eStor > 1 and eCurr < eStor * energyWarnLevel) or (eStor <= 1 and eInco < mInco and energyWarnLevel > 0 and not metalWarning)
	metalWarningPanel.ShowWarning(flashModeEnabled and (metalWarning and not energyWarning))
	energyWarningPanel.ShowWarning(flashModeEnabled and energyWarning)
	
	local mPercent, ePercent
	if mStor > 1 then
		mPercent = 100 * mCurr / mStor
	else
		mPercent = 0
		mCurr = 0
		metalNoStorage.SetFlash(metalWarning)
	end
	
	if eStor > 1 then
		ePercent = 100 * eCurr / eStor
	else
		ePercent = 0
		eCurr = 0
		energyNoStorage.SetFlash((cp.team_energyWaste > 0) or NoStorageEnergyStall(mInco+mReci, mPull, eInco, realEnergyPull))
	end
	
	metalNoStorage.Show(mStor <= 1)
	energyNoStorage.Show(eStor <= 1)
	
	mPercent = math.min(math.max(mPercent, 0), 100)
	ePercent = math.min(math.max(ePercent, 0), 100)

	window:SetStyle("metal-fill", "width", ("%.2f%%"):format(mPercent))
	window:SetStyle("energy-fill", "width", ("%.2f%%"):format(ePercent))
	
	local metalBase = Format(cp.metalBase)
	local metalOverdrive = Format(cp.metalOverdrive)
	local metalReclaim = Format(math.max(0, mInco - cp.metalOverdrive - cp.metalBase - cp.metalMisc - mReci))
	local metalConstructor = Format(cp.metalMisc)
	local metalShare = Format(mReci - mSent - cp.metalSkim)
	local metalConstruction = Format(-mExpe)
	
	local team_metalTotalIncome = Format(teamMInco)
	local team_metalPull = Format(-teamMPull)
	local team_metalBase = Format(cp.team_metalBase)
	local team_metalOverdrive = Format(cp.team_metalOverdrive)
	local team_metalReclaim = Format(math.max(0, teamMInco - cp.team_metalOverdrive - cp.team_metalBase - cp.team_metalMisc))
	local team_metalConstructor = Format(cp.team_metalMisc)
	local team_metalConstruction = Format(-teamMSpent)
	local team_metalWaste = Format(teamMetalWaste)
	
	local energyGenerators = Format(cp.energyIncome - cp.energyMisc)
	local energyReclaim = Format(eReclaim)
	local energyMisc = Format(cp.energyMisc)
	local energyOverdrive = Format(cp.energyOverdrive)
	local energyOther = Format(-eExpe + mExpe - math.min(0, cp.energyOverdrive))
	
	local team_energyIncome = Format(teamEnergyIncome)
	local team_energyGenerators = Format(cp.team_energyIncome - cp.team_energyMisc)
	local team_energyReclaim = Format(teamEnergyReclaim)
	local team_energyMisc = Format(cp.team_energyMisc)
	local team_energyPull = Format(-totalPull)
	local team_energyOverdrive = Format(-cp.team_energyOverdrive)
	local team_energyWaste = Format(-cp.team_energyWaste)
	local team_energyOther = Format(-teamEnergyExp + teamMSpent + cp.team_energyOverdrive)

	local odEff = (cp.team_metalOverdrive > 0) and (cp.team_energyOverdrive / cp.team_metalOverdrive) or 0
	local odColor = GetGridColor((odEff < 1) and 0 or (odEff < 4.2 and 4.2 or odEff)) -- grids below 4.2 have dark colors which make the text illegible; 0 is okay though
	local odEffStr = string.char(255, odColor[1] * 255, odColor[2] * 255, odColor[3] * 255) .. ("%.1f"):format(odEff) .. WhiteStr

	--Figure out what advice to show

	local advice = strings["advice_expand_both"]

	if odEff < 5 then
		advice = strings["advice_expand_both"]
	elseif odEff < 8 and odEff > 5 then
		advice = strings["advice_add_energy"]
	elseif odEff > 8 then
		advice = strings["advie_add_metal"]
	end

	window:SetTooltip("metal-icon", strings["local_metal_economy"] ..
	"\n   " .. strings["resbar_income"] ..
	"\n      " .. strings["resbar_base_extraction"] .. ": " .. metalBase ..
	"\n      " .. strings["resbar_overdrive"] .. ": " .. metalOverdrive ..
	"\n      " .. strings["resbar_reclaim"] .. ": " .. metalReclaim ..
	"\n      " .. strings["resbar_cons"] .. ": " .. metalConstructor ..
	"\n   " .. strings["resbar_expenses"] ..
	"\n      " .. strings["resbar_construction"] .. ": " .. metalConstruction ..
	"\n      " .. strings["resbar_sharing"] .. ": " .. metalShare ..
	"\n   " .. strings["resbar_storage"] ..
    "\n      " .. strings["resbar_reserve"] .. ": " .. math.ceil(cp.metalStorageReserve or 0) ..
    "\n      " .. strings["resbar_stored"] .. ": " .. ("%i / %i"):format(mCurr, mStor)  ..
	"\n      " .. strings["resbar_unit_value"] .. ": " .. math.ceil(cp.metalValue or 0) ..
	"\n      " .. strings["resbar_nano_value"] .. ": " .. math.ceil(cp.nanoframeValue or 0) .. " / " .. math.ceil(cp.nanoframeTotal or 0) ..
	"\n      " .. strings["resbar_reclaim_total"] .. ": " .. math.ceil(cp.metalReclaimTotal or 0) ..
	"\n " ..
	"\n" .. strings["team_metal_economy"] ..
	"\n   " .. strings["resbar_income"] ..
	"\n      " .. strings["resbar_inc"] .. ": " .. team_metalTotalIncome ..
	"\n      " .. strings["resbar_base_extraction"] .. ": " .. team_metalBase ..
	"\n      " .. strings["resbar_overdrive"] .. ": " .. team_metalOverdrive ..
	"\n      " .. strings["resbar_reclaim"] .. " : " .. team_metalReclaim ..
	"\n      " .. strings["resbar_cons"] .. ": " .. team_metalConstructor ..
	"\n   " .. strings["resbar_expenses"] ..
	"\n      " .. strings["resbar_pull"] .. ": " .. team_metalPull ..
	"\n      " .. strings["resbar_construction"] .. ": " .. team_metalConstruction ..
	"\n      " .. strings["resbar_waste"] .. ": " .. team_metalWaste ..
	"\n   " .. strings["resbar_storage"] ..
	"\n      " .. strings["resbar_stored"] .. ": " .. ("%i / %i"):format(teamTotalMetalStored, teamTotalMetalCapacity) ..
	"\n      " .. strings["resbar_unit_value"] .. ": " .. math.ceil(cp.team_metalValue or 0) ..
	"\n      " .. strings["resbar_nano_value"] .. ": " .. math.ceil(cp.team_nanoframeValue or 0) .. " / " .. math.ceil(cp.team_nanoframeTotal or 0) ..
	"\n      " .. strings["resbar_reclaim_total"] .. ": " .. math.ceil(cp.team_metalReclaimTotal or 0) ..
	"\n      " .. strings["resbar_waste_total"] .. ": " .. math.ceil(cp.team_metalExcess or 0))
	
	window:SetTooltip("energy-icon", strings["local_energy_economy"] ..
	"\n   " .. strings["resbar_income"] ..
	"\n      " .. strings["resbar_generators"] .. ": " .. energyGenerators ..
	"\n      " .. strings["resbar_reclaim"] .. ": " .. energyReclaim ..
	"\n      " .. strings["resbar_cons"] .. ": " .. energyMisc ..
	"\n   " .. strings["resbar_expenses"] ..
	"\n      " .. strings["resbar_sharing_and_overdrive"] .. ": " .. energyOverdrive ..
	"\n      " .. strings["resbar_construction"] .. ": " .. metalConstruction ..
	"\n      " .. strings["resbar_other"] .. ": " .. energyOther ..
	"\n   " .. strings["resbar_storage"] ..
	"\n      " .. strings["resbar_reserve"] .. ": " .. math.ceil(cp.energyStorageReserve or 0) ..
	"\n      " .. strings["resbar_stored"] .. ": " .. ("%i / %i"):format(eCurr, eStor)  ..
	"\n " ..
	"\n" .. strings["team_energy_economy"] ..
	"\n   " .. strings["resbar_income"] ..
	"\n      " .. strings["resbar_inc"] .. ": " .. team_energyIncome ..
	"\n      " .. strings["resbar_generators"] .. ": " .. team_energyGenerators ..
	"\n      " .. strings["resbar_reclaim"] .. ": " .. team_energyReclaim ..
	"\n      " .. strings["resbar_cons"] .. ": " .. team_energyMisc ..
	"\n   " .. strings["resbar_expenses"] ..
	"\n      " .. strings["resbar_pull"] .. ": " .. team_energyPull ..
	"\n      " .. strings["resbar_construction"] .. ": " .. team_metalConstruction ..
	"\n      " .. strings["resbar_other"] .. ": " .. team_energyOther ..
	"\n      " .. strings["resbar_waste"] .. ": " .. team_energyWaste ..
	"\n      " .. strings["resbar_overdrive"] .. ": " .. team_energyOverdrive .. " -> " .. team_metalOverdrive .. " " .. strings["metal"] ..
	"\n      " .. strings["resbar_overdrive_efficiency"] .. ": " .. odEffStr .. " E/M" ..
	"\n   " .. strings["resbar_storage"] ..
	"\n      " .. strings["resbar_stored"] .. ": " .. ("%i / %i"):format(teamTotalEnergyStored, teamTotalEnergyCapacity) ..
	"\n " ..
	"\n" .. strings["resbar_economy_advice"] .. ": " .. advice)

	window:SetText("metal-pull", Format(mPull, negativeColourStr.." -"))
	window:SetText("energy-pull", Format(realEnergyPull, negativeColourStr.." -"))
	window:SetText("metal-income", Format(mInco+mReci, positiveColourStr.."+"))
	window:SetText("energy-income", Format(eInco, positiveColourStr.."+"))
	window:SetText("energy-storage", ("%.0f"):format(eCurr))
	window:SetText("metal-storage", ("%.0f"):format(mCurr))

	--// Net income indicator on resource bars.
	savedFlow.metal = netMetal
	savedFlow.energy = netEnergy
	UpdateFlow()

	if extraPanels.overdrive.window then
		extraPanels.overdrive.window:SetText("value1", odEffStr)
		extraPanels.overdrive.window:SetText("value2", team_metalOverdrive)
		extraPanels.overdrive.window:SetText("value3", team_energyOverdrive)
	end
	if extraPanels.usage.window then
		if mInco+mReci > 0 then
			extraPanels.usage.window:SetText("value1", FormatPercent(mPull/(mInco + mReci), extraPanels.usage.colorFunc))
		else
			extraPanels.usage.window:SetText("value1", FormatPercent(0, extraPanels.usage.colorFunc))
		end
	end
	if extraPanels.efficiency.window then
		local energyEff = (realEnergyPull > 0 and eInco/realEnergyPull) or 0
		local metalEff = (mPull > 0 and (mInco+mReci)/mPull) or 0
		local efficiency = math.min(energyEff, metalEff)
		extraPanels.efficiency.window:SetText("value1", FormatPercent(efficiency, extraPanels.efficiency.colorFunc))
	end
	UpdateWindPanel()
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Warning Panels

local function GetWarningPanel(resource)
	local externalFunctions = {}
	
	function externalFunctions.ShowWarning(newShow)
		window:SetStyle(resource .. "-warning", "display", newShow and "block" or "none")
	end
	function externalFunctions.SetText(newText)
		window:SetText(resource .. "-warning-text", newText)
	end
	
	return externalFunctions
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- No Storage Warning Panels

local function GetNoStorageWarning(resource)
	local flash = false
	local text = strings.resbar_no_storage
	
	local externalFunctions = {}
	
	function externalFunctions.SetText(newText)
		if newText then
			text = newText
		end
		window:SetText(resource .. "-no-storage-text", (flash and text_red .. text) or text)
	end
	
	function externalFunctions.Show(newShow)
		window:SetStyle(resource .. "-no-storage", "display", newShow and "block" or "none")
		window:SetStyle(resource .. "-bar", "display", newShow and "none" or "block")
	end
	
	function externalFunctions.SetFlash(newFlash)
		if flash == newFlash then
			return
		end
		flash = newFlash
		externalFunctions.SetText()
		
		if not flash then
			window:SetStyle(resource .. "-no-storage-line", "image-color", RmlWindow.ToColor(col_line))
		end
	end
	
	function externalFunctions.UpdateFlash(blinkIndex)
		if not flash then
			return
		end
		local blink_alpha
		if blinkIndex%12 < 6 then
			blink_alpha = (blinkIndex%12)*0.20
		else
			blink_alpha = (11 - blinkIndex%12)*0.20
		end
		
		window:SetStyle(resource .. "-no-storage-line", "image-color", RmlWindow.ToColor(Mix(col_line, col_expense, blink_alpha)))
	end
	
	return externalFunctions
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Extra Panels

local function GetExtraPanel(name, extraData)
	local labelCount = extraData.labelCount or 1
	local extraWindow = RmlWindow.New(widget, {
		name = name .. "_extraWindow",
		document = "LuaUI/Widgets/rmlui/economy_panel_extra.rml",
		x = 150,
		y = 150,
		width  = 100,
		height = 37 + 35*labelCount,
		minWidth  = 100,
		minHeight = 72,
		dockable = true,
		dockableSavePositionOnly = true,
		tweakDraggable = true,
		tweakResizable = true,
	})
	if extraWindow then
		extraWindow:SetText("title", extraData.title)
		for i = 1, labelCount do
			extraWindow:SetText("value" .. i, "0.0")
			extraWindow:SetStyle("value" .. i, "right", extraData.labelRight or "10%")
		end
	end
	return extraWindow
end

function DoExtraToggle(name, value)
	if not extraPanels[name] then
		return
	end
	local extraData = extraPanels[name]
	extraData.show = value
	if value and not extraData.window then
		extraData.window = GetExtraPanel(name, extraData)
		UpdateFontSize()
		UpdateWindPanel()
	end
	if extraData.window then
		extraData.window:SetVisibility(value)
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local externalFunctions = {}

function externalFunctions.SetEconomyPanelVisibility(newVisibility)
	externalForceHide = not newVisibility
	window:SetVisibility(newVisibility)
	UpdateExtraPanelHide(not newVisibility)
end

function externalFunctions.SetFlashEnabled(newEnabled)
	-- Probably used in tutorial missions
	flashModeEnabled = newEnabled
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

-- The bar and the button that were pressed on it
local pressedBar, pressedButton

local function SetReserveByMouse(mouseX)
	local a,c,m,s = spGetModKeyState()
	if not c then
		return
	end
	
	local area = window:GetElement(pressedBar .. "-area")
	local reserve = (mouseX - area.absolute_left)/area.offset_width
	if pressedButton ~= 0 then
		UpdateReserveBars(true, true, reserve)
	elseif pressedBar == "metal" then
		UpdateReserveBars(true, false, reserve)
	else
		UpdateReserveBars(false, true, reserve)
	end
end

local RESERVE_BAR = {
	["metal-bar"] = "metal",
	["energy-bar"] = "energy",
}

local function EndPress()
	pressedBar = nil
	window:SetStyle("mouse-capture", "display", "none")
end

local function OnMouseDown(_, ev)
	local bar = RESERVE_BAR[ev.target_element.id]
	if not bar then
		return
	end
	pressedBar, pressedButton = bar, ev.parameters.button
	window:BringToFront()
	window:SetStyle("mouse-capture", "display", "block")
	SetReserveByMouse(ev.parameters.mouse_x)
	ev:StopPropagation() -- the middle button would start to scroll
end

local function OnMouseMove(_, ev)
	if pressedBar then
		SetReserveByMouse(ev.parameters.mouse_x)
	end
end

local function OnMouseUp(_, ev)
	if pressedBar then
		SetReserveByMouse(ev.parameters.mouse_x)
		EndPress()
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:Shutdown()
	WG.ShutdownTranslation(GetInfo().name)
	if WG.EconomyPanel == externalFunctions then
		WG.EconomyPanel = nil
	end
end

function widget:Update(dt)
	if window.shown then
		UpdateBlink(dt)
	end
	if pressedBar and not window.shown then -- it will not get the release
		EndPress()
	end
	UpdateReserveSentTimer(dt)
end

function widget:Initialize()
	local screenWidth = Spring.GetViewGeometry()
	local economyPanelWidth = math.min(660, screenWidth - 10)
	
	window = RmlWindow.New(widget, {
		name = "EconomyPanelDefaultTwo",
		document = "LuaUI/Widgets/rmlui/economy_panel.rml",
		x = screenWidth/2 - economyPanelWidth/2,
		y = 0,
		width  = economyPanelWidth,
		height = 116,
		minHeight = 100,
		dockable = true,
		tweakDraggable = true,
		tweakResizable = true,
		optionsPath = options_path,
	})
	if not window then
		widgetHandler:RemoveWidget()
		return
	end
	window:Listen("mousedown", OnMouseDown)
	window:Listen("mousemove", OnMouseMove)
	window:Listen("mouseup", OnMouseUp)
	window:SetAttribute("metal-stripes", "src", STRIPES_IMAGE)
	window:SetAttribute("energy-stripes", "src", STRIPES_IMAGE)
	window:SetAttribute("metal-stripes", "rect", "0 0 4800 48") -- only counts with an image
	window:SetAttribute("energy-stripes", "rect", "0 0 4800 48")
	
	WG.EconomyPanel = externalFunctions
	
	Spring.SendCommands("resbar 0")
	option_colourBlindUpdate()
	UpdateSkin()
	UpdateOpacity()
	UpdateFlow()
	UpdateFontSize()
	for _, resource in ipairs({"metal", "energy"}) do
		window:SetText(resource .. "-storage", "0")
		window:SetText(resource .. "-income", positiveColourStr .. "+0.0")
		window:SetText(resource .. "-pull", negativeColourStr .. "-0.0")
	end
	
	metalWarningPanel = GetWarningPanel("metal")
	energyWarningPanel = GetWarningPanel("energy")
	metalNoStorage = GetNoStorageWarning("metal")
	energyNoStorage = GetNoStorageWarning("energy")
	WG.InitializeTranslation(languageChanged, GetInfo().name)
	
	option_updateVisibility()
end
