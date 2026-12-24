--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:GetInfo()
  return {
    name      = "RmlUi Resource Bars Classic",
    desc      = "Classic CA style resource bars (RmlUi version of Chili Resource Bars Classic)",
    author    = "jK, Sparkezel",
    date      = "2010",
    license   = "GNU GPL, v2 or later",
    layer     = 0,
    experimental = false,
    enabled   = false,
    replaces  = "Chili Resource Bars Classic",
  }
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

include("colors.lua")
VFS.Include("LuaRules/Configs/constants.lua")

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local abs = math.abs
local GetMyTeamID = Spring.GetMyTeamID
local GetTeamResources = Spring.GetTeamResources

local spGetTeamRulesParam = Spring.GetTeamRulesParam

local RmlWindow = VFS.Include("LuaUI/Headers/rmlui/window.lua")

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local col_metal = {136/255,214/255,251/255,1}
local col_energy = {1,1,0,1}

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local window

local BLINK_UPDATE_RATE = 0.05
local blink_update = 0
local blink = 0
local blink_periode = 2
local blink_alpha = 1
local blinkM_status = false
local blinkE_status = false
local excessE = false

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local builderDefs = {}
for id,ud in pairs(UnitDefs) do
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
	window:SetClass("rows", "three", options.workerUsage.value)
end

local function option_opacityUpdate()
	window:SetStyle("background", "image-color", RmlWindow.ToColor({1, 1, 1, options.opacity.value}))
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
	workerUsage = {name = "Show Worker Usage", type = "bool", value=false, OnChange = option_workerUsageUpdate},
	energyFlash = {name = "Energy Stall Flash", type = "number", value=0.1, min=0,max=1,step=0.02},
	opacity = {
		name = "Opacity",
		type = "number",
		value = 0, min = 0, max = 1, step = 0.01,
		OnChange = option_opacityUpdate,
	}
}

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

local function SetReserve(resource, value)
	window:SetStyle(resource .. "-reserve", "display", value > 0 and "block" or "none")
	window:SetStyle(resource .. "-reserve", "width", (100*value) .. "%")
end

local function updateReserveBars(metal, energy, value, overrideOption)
	if options.enableReserveBar.value or overrideOption then
		if value < 0 then value = 0 end
		if value > 1 then value = 1 end
		if metal then
			local _, mStor = GetTeamResources(GetMyTeamID(), "metal")
			Spring.SendLuaRulesMsg("mreserve:"..value*(mStor - HIDDEN_STORAGE))
			WG.metalStorageReserve = value*(mStor - HIDDEN_STORAGE)
			SetReserve("metal", value)
		end
		if energy then
			local _, eStor = GetTeamResources(GetMyTeamID(), "energy")
			Spring.SendLuaRulesMsg("ereserve:"..value*(eStor - HIDDEN_STORAGE))
			WG.energyStorageReserve = value*(eStor - HIDDEN_STORAGE)
			SetReserve("energy", value)
		end
	end
end


--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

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

	if (n%TEAM_SLOWUPDATE_RATE ~= 0) then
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
		window:SetStyle("metal-fill", "image-color", RmlWindow.ToColor(col_metal))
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
		excessE = wastingE
	elseif (blinkE_status) then
		blinkE_status = false
		window:SetStyle("energy-fill", "image-color", RmlWindow.ToColor(col_energy))
		window:SetStyle("energy-overlay", "image-color", "transparent")
	end


	local mPercent = (mStor > 0 and math.max(0, math.min(100, 100 * mCurr / mStor))) or 0
	local ePercent = (eStor > 0 and math.max(0, math.min(100, 100 * eCurr / eStor))) or 0

	window:SetStyle("metal-fill", "width", ("%.2f%%"):format(mPercent))
	if wastingM then
		window:SetText("metal-caption", (GreenStr.."%i/%i"):format(mCurr, mStor))
	else
		window:SetText("metal-caption", ("%i/%i"):format(mCurr, mStor))
	end

	window:SetStyle("energy-fill", "width", ("%.2f%%"):format(ePercent))

	if stallingE then
		window:SetText("energy-caption", (RedStr.."%i/%i"):format(eCurr, eStor))
	elseif wastingE then
		window:SetText("energy-caption", (GreenStr.."%i/%i"):format(eCurr, eStor))
	else
		window:SetText("energy-caption", ("%i/%i"):format(eCurr, eStor))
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
	
	window:SetTooltip("metal-bar", "Local Metal Economy" ..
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
	"\n  Stored: " .. ("%i / %i"):format(teamTotalMetalStored, teamTotalMetalCapacity))
	
	window:SetTooltip("energy-bar", "Local Energy Economy" ..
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
	"\n  Stored: " .. ("%i / %i"):format(teamTotalEnergyStored, teamTotalEnergyCapacity))

	local mTotal
	if options.onlyShowExpense.value then
		mTotal = mInco - mExpe + mReci
	else
		mTotal = mInco - mPull + mReci
	end

	if (mTotal >= 2) then
		window:SetStyle("metal-net", "color", "rgb(0, 255, 0)")
	elseif (mTotal > 0.1) then
		window:SetStyle("metal-net", "color", "rgb(255, 179, 0)")
	else
		window:SetStyle("metal-net", "color", "rgb(255, 0, 0)")
	end
	local abs_mTotal = abs(mTotal)
	if (abs_mTotal <0.1) then
		window:SetText("metal-net", "\194\1770")
	elseif (abs_mTotal >=10)and((abs(mTotal%1)<0.1)or(abs_mTotal>99)) then
		window:SetText("metal-net", ("%+.0f"):format(mTotal))
	else
		window:SetText("metal-net", ("%+.1f"):format(mTotal))
	end

	local eTotal
	if options.onlyShowExpense.value then
		eTotal = eInco - eExpe
	else
		eTotal = eInco - ePull
	end
	
	if (eTotal >= 2) then
		window:SetStyle("energy-net", "color", "rgb(0, 255, 0)")
	elseif (eTotal > 0.1) then
		window:SetStyle("energy-net", "color", "rgb(255, 179, 0)")
	else
		window:SetStyle("energy-net", "color", "rgb(255, 0, 0)")
	end
	local abs_eTotal = abs(eTotal)
	if (abs_eTotal<0.1) then
		window:SetText("energy-net", "\194\1770")
	elseif (abs_eTotal>=10)and((abs(eTotal%1)<0.1)or(abs_eTotal>99)) then
		window:SetText("energy-net", ("%+.0f"):format(eTotal))
	else
		window:SetText("energy-net", ("%+.1f"):format(eTotal))
	end

	if options.onlyShowExpense.value then
		window:SetText("metal-pull", ("%.1f"):format(mExpe))
		window:SetText("energy-pull", ("%.1f"):format(eExpe))
	else
		window:SetText("metal-pull", ("%.1f"):format(mPull))
		window:SetText("energy-pull", ("%.1f"):format(ePull))
	end
	window:SetText("metal-income", ("%.1f"):format(mInco+mReci))
	window:SetText("energy-income", ("%.1f"):format(eInco))


	if options.workerUsage.value then
		local bp_aval = 0
		local bp_use = 0
		local builderIDs = Spring.GetTeamUnitsByDefs(GetMyTeamID(), builderDefs)
		if (builderIDs) then
			for i=1,#builderIDs do
				local unit = builderIDs[i]
				local ud = UnitDefs[Spring.GetUnitDefID(unit)]

				local _, metalUse, _,energyUse = Spring.GetUnitResources(unit)
				bp_use = bp_use + math.max(abs(metalUse), abs(energyUse))
				bp_aval = bp_aval + ud.buildSpeed
			end
		end
		if bp_aval == 0 then
			window:SetStyle("workers-fill", "width", "0%")
			window:SetText("workers-caption", "no workers")
		else
			local buildpercent = bp_use/bp_aval * 100
			window:SetStyle("workers-fill", "width", ("%.2f%%"):format(math.min(100, buildpercent)))
			window:SetText("workers-caption", ("%.1f%%"):format(buildpercent))
		end
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local pressedBar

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
	if bar then
		pressedBar = bar
		window:BringToFront()
		window:SetStyle("mouse-capture", "display", "block")
		ev:StopPropagation() -- the middle button would start to scroll
	end
end

local function OnMouseUp(_, ev)
	if not pressedBar then
		return
	end
	local area = window:GetElement(pressedBar .. "-area")
	local reserve = (ev.parameters.mouse_x - area.absolute_left)/area.offset_width
	local both = ev.parameters.button ~= 1
	updateReserveBars(both or pressedBar == "metal", both or pressedBar == "energy", reserve)
	EndPress()
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:Update(s)
	if pressedBar and not window.shown then -- it will not get the release
		EndPress()
	end
	
	blink = (blink+s)%blink_periode
	blink_alpha = math.abs(blink_periode/2 - blink)
	
	blink_update = blink_update + s
	if blink_update < BLINK_UPDATE_RATE or not window.shown then
		return
	end
	blink_update = 0

	if blinkM_status then
		window:SetStyle("metal-fill", "image-color", RmlWindow.ToColor({1 - 119/255*blink_alpha, 214/255, 251/255, 0.65 + 0.3*blink_alpha}))
	end

	if blinkE_status then
		if excessE then
			window:SetStyle("energy-overlay", "image-color", "transparent")
			window:SetStyle("energy-fill", "image-color", RmlWindow.ToColor({1 - 0.5*blink_alpha, 1, 0, 0.65 + 0.35*blink_alpha}))
		else
			-- flash red if stalling
			window:SetStyle("energy-overlay", "image-color", RmlWindow.ToColor({1, 0, 0, blink_alpha}))
		end
	end

end

function widget:Initialize()
	-- Set the size for the default settings.
	local screenWidth = Spring.GetViewGeometry()
	local width = 430
	
	window = RmlWindow.New(widget, {
		name = "ResourceBars",
		document = "LuaUI/Widgets/rmlui/resource_bars.rml",
		x = math.min(screenWidth/2 - width/2, screenWidth - 400 - width),
		y = 0,
		width  = width,
		height = 50,
		dockable = true,
		tweakDraggable = true,
		tweakResizable = true,
		minWidth = 50,
		minHeight = 50,
		optionsPath = options_path,
	})
	if not window then
		widgetHandler:RemoveWidget()
		return
	end
	window:Listen("mousedown", OnMouseDown)
	window:Listen("mouseup", OnMouseUp)
	
	window:SetTooltip("metal-net", "Your net metal income")
	window:SetTooltip("metal-income", "Your metal Income.\nGained primarilly from metal extractors, overdrive and reclaim")
	window:SetTooltip("metal-pull", "This is the metal demand of your construction")
	window:SetTooltip("metal-bar", "This shows your current metal reserves")
	window:SetTooltip("energy-net", "Your net energy income.")
	window:SetTooltip("energy-income", "Your energy income.\nGained from powerplants.")
	window:SetTooltip("energy-pull", "This is the energy demand of your economy, cloakers, shields and overdrive")
	window:SetTooltip("energy-bar", "Shows your current energy reserves.\n Anything above 100% will be burned by 'mex overdrive'\n which increases production of your mines")

	Spring.SendCommands("resbar 0")
	option_workerUsageUpdate()
	option_opacityUpdate()
	window:Show()
end
