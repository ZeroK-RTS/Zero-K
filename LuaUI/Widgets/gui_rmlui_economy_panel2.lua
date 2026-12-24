--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:GetInfo()
	return {
		name      = "RmlUi Economy Panel 2",
		desc      = "Shows the resource bars and extra panels (RmlUi port of Chili Economy Panel 2)",
		author    = "GoogleFrog",
		date      = "2016",
		license   = "GNU GPL, v2 or later",
		layer     = -10,
		enabled   = false,
	}
end

include("colors.lua")
VFS.Include("LuaRules/Configs/constants.lua")

local MIN_STORAGE = 0.5
local spGetMyTeamID = Spring.GetMyTeamID
local spGetTeamResources = Spring.GetTeamResources
local spGetTeamRulesParam = Spring.GetTeamRulesParam

local GetGridColor = VFS.Include("LuaUI/Headers/overdrive.lua")
local GetFlowStr = VFS.Include("LuaUI/Headers/ecopanels.lua")

local efficiencyColorFunc, usageColorFunc, windColorFunc

local col_metal   = {136/255, 214/255, 251/255, 1}
local col_energy  = {.93, .93, 0, 1}
local col_reserve = {0, 0, 0, 0}

local RESERVE_SEND_TIME = 1
local BLINK_UPDATE_RATE = 0.06

local flashModeEnabled = true
local externalForceHide = false
local reserveSentTimer = false
local blinkM_status = false
local blinkE_status = false
local excessE = false
local timer = 0
local blinkIndex = 0
local initialReserveSet = false
local updateOpacity = false

local HIDDEN_STORAGE = HIDDEN_STORAGE or 0

local MODEL_NAME = "zk_economy_panel"

local rmlContext, document, dm

local cp = {}

--------------------------------------------------------------------------------
-- options
--------------------------------------------------------------------------------

options_path = 'Settings/HUD Panels/Economy Panel (RmlUi)'

local metalWarnOpt, energyWarnOpt

options = {
	backgroundOpacity = {
		name = 'Background Opacity',
		type = 'number',
		value = 0.6, min = 0, max = 1, step = 0.01,
		OnChange = function(self)
			updateOpacity = self.value
		end,
	},
	metalFlash = {
		name = 'Metal full flash point',
		desc = 'Sets the fraction of metal storage at which the metal bar flashes. Does not work if storage is disabled. A value of 1 disables flashing.',
		type = 'number',
		value = 1, min = 0, max = 1, step = 0.01,
	},
	energyFlash = {
		name = 'Energy stall flash point',
		desc = 'Sets the fraction of energy storage at which the energy bar flashes. A value of 0 disables flashing.',
		type = 'number',
		value = 0.08, min = 0, max = 1, step = 0.01,
	},
	eExcessFlash = {
		name = 'Energy waste flashing',
		type = 'bool',
		value = false,
	},
	metalWarning = {
		name = 'Metal Excess Warning',
		type = 'number',
		value = 0.99, min = 0, max = 1, step = 0.01,
	},
	energyWarning = {
		name = 'Energy Stall Warning',
		type = 'number',
		value = 0.05, min = 0, max = 1, step = 0.01,
	},
	enableReserveBar = {
		name = 'Enable Reserve Bars',
		desc = 'Allows you to click on the resource bars to set reserving.',
		type = 'bool',
		value = false,
		noHotkey = true,
	},
	defaultMetalReserve = {
		name = 'Default Metal Reserve',
		type = 'number',
		value = 0, min = 0, max = 1, step = 0.01,
	},
	defaultEnergyReserve = {
		name = 'Default Energy Reserve',
		type = 'number',
		value = 0, min = 0, max = 1, step = 0.01,
	},
	flowAsArrows = {
		name = 'Flow as arrows',
		type = 'bool',
		value = false,
	},
	showExtra = {
		name = 'Show extra info panel',
		type = 'bool',
		value = true,
		noHotkey = true,
		OnChange = function(self)
			if dm then
				dm.extra_visible = self.value
			end
		end,
	},
	ecoPanelHideSpec = {
		name = 'Hide economy panel when spectating',
		type = 'bool',
		value = false,
		noHotkey = true,
	},
	warningFontSize = {
		name = 'Warning size',
		type = 'number',
		value = 14, min = 10, max = 24, step = 1,
		advanced = true,
	},
}

--------------------------------------------------------------------------------
-- formatting helpers
--------------------------------------------------------------------------------

local positiveColourStr, negativeColourStr
local col_income, col_expense, col_highlight

local function UpdateColors(colourBlind)
	positiveColourStr = (colourBlind and YellowStr) or GreenStr
	negativeColourStr = (colourBlind and BlueStr) or RedStr
	col_income = (colourBlind and {.2, .3, 1, 1}) or {0.3, 1, 0.3, 1}
	col_expense = (colourBlind and {.2, .3, 1, 1}) or {1, .3, .2, 1}
	col_highlight = {1, 0.5, 0.5, 1}
end
UpdateColors(false)

-- strips chili \255\R\G\B escapes from header-formatted strings and
-- returns {text, rgba}
local function EscapeStrParts(str, fallbackColor)
	if not str then
		return '', fallbackColor or "rgba(255,255,255,255)"
	end
	local out = {}
	local color
	local i = 1
	local n = #str
	while i <= n do
		local b = string.byte(str, i)
		if b == 255 and i + 3 <= n then
			local r, g, bl = string.byte(str, i + 1, i + 3)
			if not color then
				color = string.format("rgba(%i, %i, %i, 255)", r, g, bl)
			end
			i = i + 4
		elseif b == 8 then
			i = i + 1
		else
			out[#out + 1] = str:sub(i, i)
			i = i + 1
		end
	end
	return table.concat(out), color or fallbackColor or "rgba(255,255,255,255)"
end

local function Rgba(color, a)
	return string.format("rgba(%i, %i, %i, %i)",
		math.floor(color[1] * 255), math.floor(color[2] * 255),
		math.floor(color[3] * 255), math.floor((a or color[4] or 1) * 255))
end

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
	if colorFunc then
		local color = colorFunc(input)
		return ("%.0f"):format(100 * input) .. "%", Rgba(color)
	end
	return ("%.0f"):format(100 * input) .. "%", "rgba(255,255,255,255)"
end

--------------------------------------------------------------------------------
-- data model (flat keys for direct handle writes)
--------------------------------------------------------------------------------

local model
model = {
	m_fill_pct = "0%", m_reserve_pct = "0%", m_storage_text = "", m_income_text = "", m_expense_text = "",
	m_income_color = "rgba(255,255,255,255)", m_expense_color = "rgba(255,255,255,255)",
	m_flow_text = "", m_fill_color = Rgba(col_metal), m_reserve_color = Rgba({1,1,1,0.35}),
	m_tooltip = "", m_warn_visible = false, m_warn_text = "", m_nostorage_visible = false,
	e_fill_pct = "0%", e_reserve_pct = "0%", e_storage_text = "", e_income_text = "", e_expense_text = "",
	e_income_color = "rgba(255,255,255,255)", e_expense_color = "rgba(255,255,255,255)",
	e_flow_text = "", e_fill_color = Rgba(col_energy), e_overlay_color = "rgba(0,0,0,0)",
	e_tooltip = "", e_warn_visible = false, e_warn_text = "", e_nostorage_visible = false,
	panel_bg = "rgba(12, 16, 20, 153)",
	extra_visible = true,
	od1_text = "", od2_text = "", od3_text = "", od_color = "rgba(255,255,255,255)",
	usage_text = "0%", usage_color = "rgba(255,255,255,255)",
	eff_text = "0%", eff_color = "rgba(255,255,255,255)",
	wind_text = "0%", wind_color = "rgba(255,255,255,255)",
	toggle_extra = function()
		options.showExtra.value = not options.showExtra.value
		model.extra_visible = options.showExtra.value
		if dm then dm:__SetDirty("extra_visible") end
	end,
}

local function SyncReserveFill(metal, pct)
	if metal then
		dm.m_reserve_pct = math.floor(pct * 100) .. "%"
	else
		dm.e_reserve_pct = math.floor(pct * 100) .. "%"
	end
end

--------------------------------------------------------------------------------
-- custom param resource data (ported)
--------------------------------------------------------------------------------

local function UpdateCustomParamResourceData()
	local teamID = Spring.GetLocalTeamID()
	cp.allies = spGetTeamRulesParam(teamID, "OD_allies") or 1
	if cp.allies < 1 then
		cp.allies = 1
	end
	WG.allies = cp.allies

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

	if (not reserveSentTimer) or Spring.GetSpectatingState() then
		local _, mStor = spGetTeamResources(teamID, "metal")
		mStor = mStor - HIDDEN_STORAGE
		cp.metalStorageReserve = spGetTeamRulesParam(teamID, "metalReserve") or 0
		if mStor <= 0 then
			SyncReserveFill(true, 0)
		else
			SyncReserveFill(true, cp.metalStorageReserve / mStor)
		end

		local _, eStor = spGetTeamResources(teamID, "energy")
		eStor = eStor - HIDDEN_STORAGE
		cp.energyStorageReserve = spGetTeamRulesParam(teamID, "energyReserve") or 0
		if eStor <= 0 then
			SyncReserveFill(false, 0)
		else
			SyncReserveFill(false, cp.energyStorageReserve / eStor)
		end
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
				Spring.SendLuaRulesMsg("mreserve:" .. value * (mStor - HIDDEN_STORAGE))
			end
			cp.metalStorageReserve = value * (mStor - HIDDEN_STORAGE)
			SyncReserveFill(true, value)
		end
		if energy then
			local _, eStor = spGetTeamResources(spGetMyTeamID(), "energy")
			if not localOnly then
				Spring.SendLuaRulesMsg("ereserve:" .. value * (eStor - HIDDEN_STORAGE))
			end
			cp.energyStorageReserve = value * (eStor - HIDDEN_STORAGE)
			SyncReserveFill(false, value)
		end
	end
end

--------------------------------------------------------------------------------
-- blink (ported)
--------------------------------------------------------------------------------

local function Mix(startColour, endColour, interpParam)
	return {
		endColour[1] * interpParam + startColour[1] * (1 - interpParam),
		endColour[2] * interpParam + startColour[2] * (1 - interpParam),
		endColour[3] * interpParam + startColour[3] * (1 - interpParam),
		endColour[4] * interpParam + startColour[4] * (1 - interpParam),
	}
end

local BlinkStatusFunc = {
	[1] = function (index)
		index = index % 12
		if index < 6 then
			return 0.05 + index * 0.9 / 5
		else
			return 0.05 + (11 - index) * 0.9 / 5
		end
	end,
	[2] = function (index)
		index = index % 8
		if index < 4 then
			return 0.2 + index * 0.8 / 3
		else
			return 0.2 + (7 - index) * 0.8 / 3
		end
	end,
}

local function UpdateBlink(dt)
	timer = timer + dt
	if timer < BLINK_UPDATE_RATE then
		return
	end
	timer = timer - BLINK_UPDATE_RATE
	blinkIndex = (blinkIndex + 1) % 24

	if blinkM_status then
		dm.m_fill_color = Rgba(Mix({col_metal[1], col_metal[2], col_metal[3], 0.6}, col_highlight, BlinkStatusFunc[blinkM_status](blinkIndex)))
	elseif dm.m_fill_color ~= Rgba(col_metal) then
		dm.m_fill_color = Rgba(col_metal)
	end

	if blinkE_status then
		dm.e_fill_color = Rgba(col_energy)
		dm.e_overlay_color = Rgba(col_expense, BlinkStatusFunc[blinkE_status](blinkIndex))
	elseif dm.e_overlay_color ~= "rgba(0,0,0,0)" then
		dm.e_overlay_color = "rgba(0,0,0,0)"
		dm.e_fill_color = Rgba(col_energy)
	end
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
	if mInco >= mPull then
		return true
	end
	if ePull == 0 or mPull == 0 then
		return false
	end
	return eInco / ePull > mInco / mPull
end

local function UpdateWindowOpacity()
	if updateOpacity then
		model.panel_bg = string.format("rgba(12, 16, 20, %i)", math.floor(updateOpacity * 255))
		if dm then dm:__SetDirty("panel_bg") end
		if dm then
			dm.panel_bg = model.panel_bg
		end
		updateOpacity = false
	end
end

metalWarnOpt = options.metalWarning
energyWarnOpt = options.energyWarning

--------------------------------------------------------------------------------
-- per-frame economy aggregation (ported from GameFrame)
--------------------------------------------------------------------------------

local function GetFlowParts(net, arrows)
	local str = GetFlowStr(net, arrows, positiveColourStr, negativeColourStr)
	return EscapeStrParts(str, "rgba(255,255,255,255)")
end

function widget:GameFrame(n)
	if (n % TEAM_SLOWUPDATE_RATE ~= 0) then
		return
	end

	if not document then
		return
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
	ePull = ePull + extraEnergyPull + extraChange - cp.team_energyWaste / cp.allies

	mStor = math.max(mStor - HIDDEN_STORAGE, MIN_STORAGE)
	eStor = math.max(eStor - HIDDEN_STORAGE, MIN_STORAGE)

	local teamMetalWaste = math.min(0, teamTotalMetalCapacity - teamTotalMetalStored)
	if teamTotalMetalStored > teamTotalMetalCapacity then
		teamTotalMetalStored = teamTotalMetalCapacity
	end

	local realEnergyPull = ePull
	local netMetal = mInco - mPull + mReci
	local netEnergy = eInco - realEnergyPull

	-- Metal Blink
	local metalFlashOptValue = options.metalFlash.value
	if flashModeEnabled and ((netMetal > 0 and mCurr >= mStor) or teamMetalWaste > 0) and metalFlashOptValue < 1 then
		blinkM_status = 2
	elseif flashModeEnabled and (netMetal > 0 and mCurr >= mStor * metalFlashOptValue and metalFlashOptValue < 1) then
		blinkM_status = 1
	elseif blinkM_status then
		blinkM_status = false
		dm.m_fill_color = Rgba(col_metal)
	end

	-- cap by storage
	if eCurr > eStor then
		eCurr = eStor
	end
	if mCurr > mStor then
		mCurr = mStor
	end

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
		dm.e_fill_pct = "100%"
		excessE = wastingE
	elseif blinkE_status then
		blinkE_status = false
		dm.e_fill_color = Rgba(col_energy)
		dm.e_overlay_color = "rgba(0,0,0,0)"
	end

	-- Warnings
	local metalWarnLevel = metalWarnOpt.value
	local energyWarnLevel = energyWarnOpt.value
	local metalWarning = (netMetal > 0 and mStor > 1 and mCurr > mStor * metalWarnLevel) or (mStor <= 1 and netMetal > 0 and metalWarnLevel < 1)
	local energyWarning = (eStor > 1 and eCurr < eStor * energyWarnLevel) or (eStor <= 1 and eInco < mInco and energyWarnLevel > 0 and not metalWarning)
	dm.m_warn_visible = flashModeEnabled and (metalWarning and not energyWarning)
	dm.e_warn_visible = flashModeEnabled and energyWarning

	local mPercent, ePercent
	if mStor > 1 then
		mPercent = 100 * mCurr / mStor
	else
		mPercent = 0
		mCurr = 0
		dm.m_nostorage_visible = metalWarning
	end

	if eStor > 1 then
		ePercent = 100 * eCurr / eStor
	else
		ePercent = 0
		eCurr = 0
		dm.e_nostorage_visible = (cp.team_energyWaste > 0) or NoStorageEnergyStall(mInco + mReci, mPull, eInco, realEnergyPull)
	end

	dm.m_nostorage_visible = (mStor <= 1)
	dm.e_nostorage_visible = (eStor <= 1)

	mPercent = math.min(math.max(mPercent, 0), 100)
	ePercent = math.min(math.max(ePercent, 0), 100)

	dm.m_fill_pct = math.floor(mPercent) .. "%"
	dm.e_fill_pct = math.floor(ePercent) .. "%"

	-- economy numbers (escape-coded strings from headers -> plain text + colors)
	dm.m_income_text, dm.m_income_color = EscapeStrParts(Format(mInco + mReci, positiveColourStr .. "+"))
	dm.e_income_text, dm.e_income_color = EscapeStrParts(Format(eInco, positiveColourStr .. "+"))
	dm.m_expense_text, dm.m_expense_color = EscapeStrParts(Format(mPull, negativeColourStr .. " -"))
	dm.e_expense_text, dm.e_expense_color = EscapeStrParts(Format(realEnergyPull, negativeColourStr .. " -"))
	dm.m_storage_text = ("%.0f"):format(mCurr)
	dm.e_storage_text = ("%.0f"):format(eCurr)

	dm.m_flow_text = GetFlowParts(netMetal, options.flowAsArrows.value)
	dm.e_flow_text = GetFlowParts(netEnergy, options.flowAsArrows.value)

	-- extra panel numbers
	local odEff = (cp.team_metalOverdrive > 0) and (cp.team_energyOverdrive / cp.team_metalOverdrive) or 0
	local odColor = GetGridColor((odEff < 1) and 0 or (odEff < 4.2 and 4.2 or odEff))
	dm.od1_text = ("%.1f"):format(odEff) .. " E/M"
	dm.od2_text = Format(cp.team_metalOverdrive)
	dm.od3_text = Format(-cp.team_energyOverdrive)
	dm.od_color = Rgba(odColor)

	if mInco + mReci > 0 then
		dm.usage_text, dm.usage_color = FormatPercent(mPull / (mInco + mReci), usageColorFunc)
	else
		dm.usage_text, dm.usage_color = FormatPercent(0, usageColorFunc)
	end

	local energyEff = (realEnergyPull > 0 and eInco / realEnergyPull) or 0
	local metalEff = (mPull > 0 and (mInco + mReci) / mPull) or 0
	dm.eff_text, dm.eff_color = FormatPercent(math.min(energyEff, metalEff), efficiencyColorFunc)

	local windStrength = Spring.GetGameRulesParam("WindStrength")
	if windStrength then
		dm.wind_text, dm.wind_color = FormatPercent(windStrength, windColorFunc)
	end

	dm.m_tooltip = dm.m_flow_text
	dm.e_tooltip = dm.e_flow_text
end

--------------------------------------------------------------------------------
-- extra panel color funcs (ported from extraPanels)
--------------------------------------------------------------------------------

--------------------------------------------------------------------------------
-- external contract (ported)
--------------------------------------------------------------------------------

local externalFunctions = {}

function externalFunctions.SetEconomyPanelVisibility(newVisibility, dispose)
	externalForceHide = not newVisibility
	if document then
		if dispose then
			document:Close()
			document = nil
		elseif externalForceHide then
			document:Hide()
		else
			document:Show()
		end
	end
end

function externalFunctions.SetFlashEnabled(newEnabled)
	flashModeEnabled = newEnabled
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:GetConfigData()
	return {}
end

function widget:SetConfigData(data)
end

function widget:Update(dt)
	UpdateBlink(dt)
	UpdateReserveSentTimer(dt)
	UpdateWindowOpacity()
end

function widget:Initialize()
	if not RmlUi then
		widgetHandler:RemoveWidget(self)
		return
	end
	rmlContext = RmlUi.GetContext("shared")
	dm = rmlContext:OpenDataModel(MODEL_NAME, model)
	if not dm then
		Spring.Log(widget:GetInfo().name, LOG.ERROR, "failed to open data model")
		widgetHandler:RemoveWidget(self)
		return
	end
	document = rmlContext:LoadDocument("LuaUI/Widgets/rmlui/economy_panel.rml", widget)
	if not document then
		Spring.Log(widget:GetInfo().name, LOG.ERROR, "failed to load document")
		widgetHandler:RemoveWidget(self)
		return
	end
	dm.extra_visible = options.showExtra.value
	dm.panel_bg = string.format("rgba(12, 16, 20, %i)", math.floor(options.backgroundOpacity.value * 255))
	document:Show()

	WG.allies = 1
	WG.windEnergy = 0
	WG.highPriorityBP = 0
	WG.lowPriorityBP = 0
	WG.EconomyPanel = externalFunctions

	UpdateColors(options.colourBlind and options.colourBlind.value)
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
