--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:GetInfo()
  return {
    name      = "RmlUi Resource Bars Classic",
    desc      = "Classic CA style resource bars (RmlUi port of Chili Resource Bars Classic)",
    author    = "jK",
    date      = "2010",
    license   = "GNU GPL, v2 or later",
    layer     = 0,
    experimental = false,
    enabled   = false
  }
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

VFS.Include("LuaRules/Configs/constants.lua")

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local abs = math.abs
local echo = Spring.Echo
local GetMyTeamID = Spring.GetMyTeamID
local GetTeamResources = Spring.GetTeamResources

local spGetTeamRulesParam = Spring.GetTeamRulesParam

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local MODEL_NAME = "zk_resource_bars"
local DOC_PATH = "LuaUI/Widgets/rmlui/resource_bars.rml"

local rmlContext, document, dm

local col_metal = "rgba(136,214,251,255)"
local col_energy = "rgba(255,255,0,255)"
local col_buildpower = "rgba(204,204,51,255)"
local col_transparent = "rgba(0,0,0,0)"

local model
model = {
	m_fill = '0%',
	m_fill_color = col_metal,
	m_bar_color = col_transparent,
	m_reserve_fill = '0%',
	m_reserve_color = "rgba(120,255,120,110)",
	m_stored_text = '',
	m_total = '',
	m_total_color = 'rgba(255,0,0,255)',
	m_expense = '',
	m_income = '',
	m_tooltip = '',
	e_fill = '0%',
	e_fill_color = col_energy,
	e_bar_color = col_transparent,
	e_overlay_width = '0%',
	e_overlay_color = col_transparent,
	e_reserve_fill = '0%',
	e_reserve_color = "rgba(255,120,120,110)",
	e_stored_text = '',
	e_total = '',
	e_total_color = 'rgba(255,0,0,255)',
	e_expense = '',
	e_income = '',
	e_tooltip = '',
	bp_visible = false,
	bp_fill = '0%',
	bp_fill_color = col_buildpower,
	bp_caption = '',
}

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local blink = 0
local blink_periode = 2
local blink_alpha = 1
local blinkM_status = false
local blinkE_status = false
local excessE = false

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local builderDefs = {}
for id, ud in pairs(UnitDefs) do
	if (ud.isBuilder) then
		builderDefs[#builderDefs+1] = id
	elseif (ud.buildSpeed > 0) then
		builderDefs[#builderDefs+1] = id
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

options_path = 'Settings/HUD Panels/Resource Bars'

local function option_workerUsageUpdate()
	model.bp_visible = options.workerUsage.value
	if dm then dm:__SetDirty("bp_visible") end
end

options_order = {'eexcessflashalways', 'energyFlash', 'workerUsage','opacity','onlyShowExpense','enableReserveBar','defaultEnergyReserve','defaultMetalReserve'}

options = {
	eexcessflashalways = {name='Always Flash On Energy Excess', type='bool', value=false},
	onlyShowExpense = {name='Only Show Expense', type='bool', value=false},
	enableReserveBar = {name='Enable Reserve', type='bool', value=false, tooltip = "Enables high priority reserve"},
	defaultEnergyReserve = {
		name = "Initial Energy Reserve",
		type = "number",
		value = 0.05, min = 0, max = 1, step = 0.01,
	},
	defaultMetalReserve = {
		name = "Initial Metal Reserve",
		type = "number",
		value = 0, min = 0, max = 1, step = 0.01,
	},
	workerUsage = {name = "Show Worker Usage", type = 'bool', value=false, OnChange = option_workerUsageUpdate},
	energyFlash = {name = "Energy Stall Flash", type = "number", value=0.1, min=0,max=1,step=0.02},
	opacity = {
		name = "Opacity",
		type = "number",
		value = 0, min = 0, max = 1, step = 0.01,
		OnChange = function(self) end,
	}
}

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

-- 1 second lag as energy update will be included in next resource update, not this one
local lastChange = 0
local lastEnergyForOverdrive = 0
local lastEnergyWasted = 0
local lastMetalFromOverdrive = 0
local lastMyMetalFromOverdrive = 0

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local cp = {}

-- note works only in communism mode
function UpdateCustomParamResourceData()

	local teamID = Spring.GetLocalTeamID()
	cp.allies               = spGetTeamRulesParam(teamID, "OD_allies") or 1

	cp.team_metalBase       = spGetTeamRulesParam(teamID, "OD_team_metalBase") or 0
	cp.team_metalOverdrive  = spGetTeamRulesParam(teamID, "OD_team_metalOverdrive") or 0
	cp.team_metalMisc       = spGetTeamRulesParam(teamID, "OD_team_metalMisc") or 0

	cp.team_energyIncome    = spGetTeamRulesParam(teamID, "OD_team_energyIncome") or 0
	cp.team_energyOverdrive = spGetTeamRulesParam(teamID, "OD_team_energyOverdrive") or 0
	cp.team_energyWaste     = spGetTeamRulesParam(teamID, "OD_team_energyWaste") or 0

	cp.metalBase       = spGetTeamRulesParam(teamID, "OD_metalBase") or 0
	cp.metalOverdrive  = spGetTeamRulesParam(teamID, "OD_metalOverdrive") or 0
	cp.metalMisc       = spGetTeamRulesParam(teamID, "OD_metalMisc") or 0
	cp.metalSkim       = spGetTeamRulesParam(teamID, "OD_metalSkim") or 0

	cp.energyIncome    = spGetTeamRulesParam(teamID, "OD_energyIncome") or 0
	cp.energyOverdrive = spGetTeamRulesParam(teamID, "OD_energyOverdrive") or 0
	cp.energyChange    = spGetTeamRulesParam(teamID, "OD_energyChange") or 0
end

local function updateReserveBars(metal, energy, value, overrideOption)
	if options.enableReserveBar.value or overrideOption then
		if value < 0 then value = 0 end
		if value > 1 then value = 1 end
		if metal then
			local _, mStor = GetTeamResources(GetMyTeamID(), "metal")
			Spring.SendLuaRulesMsg("mreserve:"..value*(mStor - HIDDEN_STORAGE))
			WG.metalStorageReserve = value*(mStor - HIDDEN_STORAGE)
			model.m_reserve_fill = math.floor(value*100) .. "%"
			if dm then dm:__SetDirty("m_reserve_fill") end
		end
		if energy then
			local _, eStor = GetTeamResources(GetMyTeamID(), "energy")
			Spring.SendLuaRulesMsg("ereserve:"..value*(eStor - HIDDEN_STORAGE))
			WG.energyStorageReserve = value*(eStor - HIDDEN_STORAGE)
			model.e_reserve_fill = math.floor(value*100) .. "%"
			if dm then dm:__SetDirty("e_reserve_fill") end
		end
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:Update(s)

	blink = (blink+s)%blink_periode
	blink_alpha = math.abs(blink_periode/2 - blink)

	if blinkM_status then
		model.m_fill_color = "rgba(" .. math.floor(255 - 119*blink_alpha) .. ",214,251," .. math.floor((0.65 + 0.3*blink_alpha)*255) .. ")"
	end

	if blinkE_status then
		if excessE then
			model.e_overlay_color = col_transparent
			if dm then dm:__SetDirty("e_overlay_color") end
			model.e_fill_color = "rgba(" .. math.floor(255 - 127*blink_alpha) .. ",255,0," .. math.floor((0.65 + 0.35*blink_alpha)*255) .. ")"
		else
			-- flash red if stalling
			model.e_overlay_color = "rgba(255,0,0," .. math.floor(blink_alpha*255) .. ")"
			if dm then dm:__SetDirty("e_overlay_color") end
		end
	end

end

local GreenStr = ""
local RedStr = ""
local WhiteStr = ""

local function Format(input, override)

	local leadingString = GreenStr .. "+"
	if input < 0 then
		leadingString = RedStr .. "-"
	end
	leadingString = override or leadingString
	input = math.abs(input)

	if input < 0.05 then
		return WhiteStr .. "0"
	elseif input < 5 then
		return leadingString .. ("%.2f"):format(input) .. WhiteStr
	elseif input < 50 then
		return leadingString .. ("%.1f"):format(input) .. WhiteStr
	elseif input < 10^3 then
		return leadingString .. ("%.0f"):format(input) .. WhiteStr
	elseif input < 10^4 then
		return leadingString .. ("%.2f"):format(input/1000) .. "k" .. WhiteStr
	elseif input < 10^5 then
		return leadingString .. ("%.1f"):format(input/1000) .. "k" .. WhiteStr
	else
		return leadingString .. ("%.0f"):format(input/1000) .. "k" .. WhiteStr
	end
end

local initialReserveSet = false
function widget:GameFrame(n)

	if (n%TEAM_SLOWUPDATE_RATE ~= 0) or not dm then
		return
	end

	if n > 5 and not initialReserveSet then
		updateReserveBars(true, false, options.defaultMetalReserve.value, true)
		updateReserveBars(false, true, options.defaultEnergyReserve.value, true)
		initialReserveSet = true
	end

	UpdateCustomParamResourceData()

	local myTeamID = GetMyTeamID()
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
		local mCurr, mStor, mPull, mInco, mExpe, mShar, mSent, mReci = GetTeamResources(teams[i], "metal")
		teamMInco = teamMInco + mInco
		teamMSpent = teamMSpent + mExpe
		teamFreeStorage = teamFreeStorage + mStor - mCurr
		teamTotalMetalStored = teamTotalMetalStored + math.min(mCurr, mStor - HIDDEN_STORAGE)
		teamTotalMetalCapacity = teamTotalMetalCapacity + mStor - HIDDEN_STORAGE

		local extraMetalPull = spGetTeamRulesParam(teams[i], "extraMetalPull") or 0
		teamMPull = teamMPull + mPull + extraMetalPull

		local eCurr, eStor, ePull, eInco, eExpe, eShar, eSent, eReci = GetTeamResources(teams[i], "energy")
		local extraEnergyPull = spGetTeamRulesParam(teams[i], "extraEnergyPull") or 0

		local energyOverdrive = spGetTeamRulesParam(teams[i], "OD_energyOverdrive") or 0
		local energyChange    = spGetTeamRulesParam(teams[i], "OD_energyChange") or 0
		local extraChange     = math.min(0, energyChange) - math.min(0, energyOverdrive)

		totalPull = totalPull + ePull + extraEnergyPull + extraChange
		teamEnergyExp = teamEnergyExp + eExpe + extraChange
		teamEnergyReclaim = teamEnergyReclaim + eInco - math.max(0, energyChange)

		teamTotalEnergyStored = teamTotalEnergyStored + math.min(eCurr, eStor - HIDDEN_STORAGE)
		teamTotalEnergyCapacity = teamTotalEnergyCapacity + eStor - HIDDEN_STORAGE
	end

	local teamEnergyIncome = teamEnergyReclaim + cp.team_energyIncome

	local eCurr, eStor, ePull, eInco, eExpe, eShar, eSent, eReci = GetTeamResources(myTeamID, "energy")
	local mCurr, mStor, mPull, mInco, mExpe, mShar, mSent, mReci = GetTeamResources(myTeamID, "metal")

	local eReclaim = eInco
	eInco = eInco + cp.energyIncome - math.max(0, cp.energyChange)

	totalPull = totalPull - cp.team_energyWaste
	teamEnergyExp = teamEnergyExp - cp.team_energyWaste

	local extraMetalPull = spGetTeamRulesParam(myTeamID, "extraMetalPull") or 0
	local extraEnergyPull = spGetTeamRulesParam(myTeamID, "extraEnergyPull") or 0
	mPull = mPull + extraMetalPull

	ePull = ePull + extraEnergyPull - math.min(0, cp.energyOverdrive)

	mStor = mStor - HIDDEN_STORAGE -- reduce by hidden storage
	eStor = eStor - HIDDEN_STORAGE -- reduce by hidden storage
	if eCurr > eStor then
		eCurr = eStor -- cap by storage
	end

	if options.onlyShowExpense.value then
		eExpe = eExpe - cp.team_energyWaste/cp.allies -- if there is energy wastage, dont show it as used pull energy
	else
		ePull = ePull - cp.team_energyWaste/cp.allies
	end

	--// BLINK WHEN EXCESSING OR ON LOW ENERGY
	local wastingM = mCurr >= mStor * 0.9
	if wastingM then
		blinkM_status = true
	elseif (blinkM_status) then
		blinkM_status = false
		model.m_fill_color = col_metal
	end

	local wastingE = false
	if options.eexcessflashalways.value then
		wastingE = (cp.team_energyWaste > 0)
	else
		local waste = ((cp.allies > 0 and cp.team_energyWaste/cp.allies) or 0)
		wastingE = (waste > eInco*0.05) and (waste > 15)
	end
	local stallingE = (eCurr <= eStor * options.energyFlash.value) and (eCurr < 1000) and (eCurr >= 0)
	if stallingE or wastingE then
		blinkE_status = true
		model.e_fill = '100%'
		excessE = wastingE
	elseif (blinkE_status) then
		blinkE_status = false
		model.e_fill_color = col_energy
		model.e_overlay_color = col_transparent
		if dm then dm:__SetDirty("e_overlay_color") end
	end


	local mPercent = 100 * mCurr / mStor
	local ePercent = 100 * eCurr / eStor

	model.m_fill = math.floor(mPercent) .. "%"
	if wastingM then
		model.m_stored_text = GreenStr .. ("%i/%i"):format(mCurr, mStor)
	else
		model.m_stored_text = ("%i/%i"):format(mCurr, mStor)
	end

	model.e_fill = math.floor(ePercent) .. "%"

	if stallingE then
		model.e_stored_text = RedStr .. ("%i/%i"):format(eCurr, eStor)
	elseif wastingE then
		model.e_stored_text = GreenStr .. ("%i/%i"):format(eCurr, eStor)
	else
		model.e_stored_text = ("%i/%i"):format(eCurr, eStor)
	end

	local metalBase = Format(cp.metalBase)
	local metalOverdrive = Format(cp.metalOverdrive)
	local metalReclaim = Format(math.max(0, mInco - cp.metalOverdrive - cp.metalBase - cp.metalMisc - mReci))
	local metalConstructor = Format(cp.metalMisc)
	local metalShare = Format(mReci - mSent - cp.metalSkim)
	local metalConstuction = Format(-mExpe)

	local team_metalTotalIncome = Format(teamMInco)
	local team_metalPull = Format(-teamMPull)
	local team_metalBase = Format(cp.team_metalBase)
	local team_metalOverdrive = Format(cp.team_metalOverdrive)
	local team_metalReclaim = Format(math.max(0, teamMInco - cp.team_metalOverdrive - cp.team_metalBase - cp.team_metalMisc))
	local team_metalConstructor = Format(cp.team_metalMisc)
	local team_metalConstuction = Format(-teamMSpent)
	local team_metalWaste = Format(math.min(teamFreeStorage + teamMSpent - teamMInco,0))

	local energyGenerators = Format(cp.energyIncome)
	local energyReclaim = Format(eReclaim)
	local energyOverdrive = Format(cp.energyOverdrive)
	local energyOther = Format(-eExpe + mExpe - math.min(0, cp.energyOverdrive))

	local team_energyIncome = Format(teamEnergyIncome)
	local team_energyGenerators = Format(cp.team_energyIncome)
	local team_energyReclaim = Format(teamEnergyReclaim)
	local team_energyPull = Format(-totalPull)
	local team_energyOverdrive = Format(-cp.team_energyOverdrive)
	local team_energyWaste = Format(-cp.team_energyWaste)
	local team_energyOther = Format(-teamEnergyExp + teamMSpent + cp.team_energyOverdrive)

	model.m_tooltip = "Local Metal Economy" ..
	"\n  Base Extraction: " .. metalBase ..
	"\n  Overdrive: " .. metalOverdrive ..
	"\n  Reclaim: " .. metalReclaim ..
	"\n  Cons: " .. metalConstructor ..
	"\n  Sharing: " .. metalShare ..
	"\n  Construction: " .. metalConstuction ..
	"\n  Reserve: " .. math.ceil(WG.metalStorageReserve or 0) ..
	"\n  Stored: " .. ("%i / %i"):format(mCurr, mStor)  ..
	"\n " ..
	"\nTeam Metal Economy  " ..
	"\n  Income: " .. team_metalTotalIncome .. "      Pull: " .. team_metalPull ..
	"\n  Base Extraction: " .. team_metalBase ..
	"\n  Overdrive: " .. team_metalOverdrive ..
	"\n  Reclaim : " .. team_metalReclaim ..
	"\n  Cons: " .. team_metalConstructor ..
	"\n  Construction: " .. team_metalConstuction ..
	"\n  Waste: " .. team_metalWaste ..
	"\n  Stored: " .. ("%i / %i"):format(teamTotalMetalStored, teamTotalMetalCapacity)

	model.e_tooltip = "Local Energy Economy" ..
	"\n  Generators: " .. energyGenerators ..
	"\n  Reclaim: " .. energyReclaim ..
	"\n  Sharing & Overdrive: " .. energyOverdrive ..
	"\n  Construction: " .. metalConstuction ..
	"\n  Other: " .. energyOther ..
	"\n  Reserve: " .. math.ceil(WG.energyStorageReserve or 0) ..
	"\n  Stored: " .. ("%i / %i"):format(eCurr, eStor)  ..
	"\n " ..
	"\nTeam Energy Economy" ..
	"\n  Income: " .. team_energyIncome .. "      Pull: " .. team_energyPull ..
	"\n  Generators: " .. team_energyGenerators ..
	"\n  Reclaim: " .. team_energyReclaim ..
	"\n  Overdrive: " .. team_energyOverdrive .. " -> " .. team_metalOverdrive .. " metal" ..
	"\n  Construction: " .. team_metalConstuction ..
	"\n  Other: " .. team_energyOther ..
	"\n  Waste: " .. team_energyWaste ..
	"\n  Stored: " .. ("%i / %i"):format(teamTotalEnergyStored, teamTotalEnergyCapacity)

	local mTotal
	if options.onlyShowExpense.value then
		mTotal = mInco - mExpe + mReci
	else
		mTotal = mInco - mPull + mReci
	end

	if (mTotal >= 2) then
		model.m_total_color = 'rgba(0,255,0,255)'
		if dm then dm:__SetDirty("m_total_color") end
	elseif (mTotal > 0.1) then
		model.m_total_color = 'rgba(255,178,0,255)'
		if dm then dm:__SetDirty("m_total_color") end
	else
		model.m_total_color = 'rgba(255,0,0,255)'
		if dm then dm:__SetDirty("m_total_color") end
	end
	local abs_mTotal = abs(mTotal)
	if (abs_mTotal < 0.1) then
		model.m_total = "\1770"
		if dm then dm:__SetDirty("m_total") end
	elseif (abs_mTotal >= 10) and ((abs(mTotal%1) < 0.1) or (abs_mTotal > 99)) then
		model.m_total = ("%+.0f"):format(mTotal)
		if dm then dm:__SetDirty("m_total") end
	else
		model.m_total = ("%+.1f"):format(mTotal)
		if dm then dm:__SetDirty("m_total") end
	end

	local eTotal
	if options.onlyShowExpense.value then
		eTotal = eInco - eExpe
	else
		eTotal = eInco - ePull
	end

	if (eTotal >= 2) then
		model.e_total_color = 'rgba(0,255,0,255)'
		if dm then dm:__SetDirty("e_total_color") end
	elseif (eTotal > 0.1) then
		model.e_total_color = 'rgba(255,178,0,255)'
		if dm then dm:__SetDirty("e_total_color") end
	else
		model.e_total_color = 'rgba(255,0,0,255)'
		if dm then dm:__SetDirty("e_total_color") end
	end
	local abs_eTotal = abs(eTotal)
	if (abs_eTotal < 0.1) then
		model.e_total = "\1770"
		if dm then dm:__SetDirty("e_total") end
	elseif (abs_eTotal >= 10) and ((abs(eTotal%1) < 0.1) or (abs_eTotal > 99)) then
		model.e_total = ("%+.0f"):format(eTotal)
		if dm then dm:__SetDirty("e_total") end
	else
		model.e_total = ("%+.1f"):format(eTotal)
		if dm then dm:__SetDirty("e_total") end
	end

	if options.onlyShowExpense.value then
		model.m_expense = ("%.1f"):format(mExpe)
		if dm then dm:__SetDirty("m_expense") end
		model.e_expense = ("%.1f"):format(eExpe)
		if dm then dm:__SetDirty("e_expense") end
	else
		model.m_expense = ("%.1f"):format(mPull)
		if dm then dm:__SetDirty("m_expense") end
		model.e_expense = ("%.1f"):format(ePull)
		if dm then dm:__SetDirty("e_expense") end
	end
	model.m_income = ("%.1f"):format(mInco + mReci)
	if dm then dm:__SetDirty("m_income") end
	model.e_income = ("%.1f"):format(eInco)
	if dm then dm:__SetDirty("e_income") end

	if options.workerUsage.value then
		local bp_aval = 0
		local bp_use = 0
		local builderIDs = Spring.GetTeamUnitsByDefs(GetMyTeamID(), builderDefs)
		if (builderIDs) then
			for i = 1, #builderIDs do
				local unit = builderIDs[i]
				local ud = UnitDefs[Spring.GetUnitDefID(unit)]

				local _, metalUse, _, energyUse = Spring.GetUnitResources(unit)
				bp_use = bp_use + math.max(abs(metalUse), abs(energyUse))
				bp_aval = bp_aval + ud.buildSpeed
			end
		end
		if bp_aval == 0 then
			model.bp_fill = '0%'
			model.bp_caption = "no workers"
		else
			local buildpercent = bp_use/bp_aval * 100
			model.bp_fill = math.floor(buildpercent) .. "%"
			model.bp_caption = ("%.1f%%"):format(buildpercent)
		end
	end

	-- RmlUi data models are dirty-driven: re-evaluate every binding written this tick
	if dm then
		dm:__SetDirty("m_fill")
		dm:__SetDirty("m_fill_color")
		dm:__SetDirty("m_stored_text")
		dm:__SetDirty("m_tooltip")
		dm:__SetDirty("e_fill")
		dm:__SetDirty("e_fill_color")
		dm:__SetDirty("e_stored_text")
		dm:__SetDirty("e_tooltip")
		dm:__SetDirty("bp_fill")
		dm:__SetDirty("bp_caption")
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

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

	document = rmlContext:LoadDocument(DOC_PATH, widget)
	if not document then
		Spring.Log(widget:GetInfo().name, LOG.ERROR, "failed to load document")
		widgetHandler:RemoveWidget(self)
		return
	end
	document:Show()

	model.bp_visible = options.workerUsage.value
	if dm then dm:__SetDirty("bp_visible") end

	Spring.SendCommands("resbar 0")
end
