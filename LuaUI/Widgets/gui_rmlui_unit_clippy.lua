local playerID = Spring.GetMyPlayerID()
local customkeys = playerID and select(10, Spring.GetPlayerInfo(playerID))
local rank = (customkeys and tonumber(customkeys.level) or 0) or select(9, Spring.GetPlayerInfo(playerID, false))

function widget:GetInfo()
	return {
		name = "RmlUi Clippy Comments",
		desc = "Makes units give tips (RmlUi version of Clippy Comments).",
		author = "KingRaptor, Sparkezel",
		date = "2011.5.6",
		license = "Public Domain",
		layer = 0,
		enabled = false,
		replaces = "Clippy Comments",
	}
end

VFS.Include("LuaRules/Configs/constants.lua")
local RmlWindow = VFS.Include("LuaUI/Headers/rmlui/window.lua")

------------------------
-- speedups
local spGetGameSeconds = Spring.GetGameSeconds
local spGetMyTeamID = Spring.GetMyTeamID
local spGetTeamUnitsByDefs = Spring.GetTeamUnitsByDefs
local spGetTeamResources = Spring.GetTeamResources
local spGetTeamRulesParam = Spring.GetTeamRulesParam
local spGetUnitDefID = Spring.GetUnitDefID
local spGetUnitHealth = Spring.GetUnitHealth

------------------------
--  CONFIG
------------------------
options_path = 'Settings/Tips/Clippy Comments'
options = {
	rankLimit = {
		name = "Rank Limit",
		type = 'bool',
		value = false,
		noHotkey = true,
		desc = 'Units make comments only to newbies.',
	},
	warnExpensiveUnits = {
		name = "Warning for Expensive Units",
		type = 'bool',
		value = true,
		noHotkey = true,
		desc = 'Units complain about expensive units made early game.',
	},
	cartoonBubbles = {
		name = "Cartoon Bubbles",
		type = 'bool',
		value = false,
		noHotkey = true,
		desc = 'Use cartoon bubbles + font instead of a standard panel.',
	}
}

VFS.Include("LuaUI/Configs/clippy.lua",nil)

local activeTips = {}	-- [unitID] = {stuff for tip being displayed}

local units = {}
local haveFactoryDefIDs = {}
local lastFactoryTime = -100000 -- gameframe
local totalValue = 0
local defenseValue = 0

local fontSize = 12

local updateFrequency = 0.2

local myTeam = spGetMyTeamID()
local activeCommand
local currentBuilder

local gameframe = Spring.GetGameFrame()
local window

------------------------
------------------------
if VFS.FileExists("mission.lua") then
	return
end

--see gui_chili_economy_panel2.lua
local cp = {}

-- note works only in communism mode
local function UpdateCustomParamResourceData()

	local teamID = Spring.GetLocalTeamID()
	cp.allies               = spGetTeamRulesParam(teamID, "OD_allies") or 1
	
	if cp.allies < 1 then
		cp.allies = 1
	end
	
	cp.team_metalBase       = spGetTeamRulesParam(teamID, "OD_team_metalBase") or 0
	cp.team_metalOverdrive  = spGetTeamRulesParam(teamID, "OD_team_metalOverdrive") or 0
	cp.team_metalMisc       = spGetTeamRulesParam(teamID, "OD_team_metalMisc") or 0
	
	cp.team_energyIncome    = spGetTeamRulesParam(teamID, "OD_team_energyIncome") or 0
	cp.team_energyOverdrive = spGetTeamRulesParam(teamID, "OD_team_energyOverdrive") or 0
	cp.team_energyWaste     = spGetTeamRulesParam(teamID, "OD_team_energyWaste") or 0
	
	cp.metalBase       = spGetTeamRulesParam(teamID, "OD_metalBase") or 0
	cp.metalOverdrive  = spGetTeamRulesParam(teamID, "OD_metalOverdrive") or 0
	cp.metalMisc       = spGetTeamRulesParam(teamID, "OD_metalMisc") or 0
    
	cp.energyIncome    = spGetTeamRulesParam(teamID, "OD_energyIncome") or 0
	cp.energyOverdrive = spGetTeamRulesParam(teamID, "OD_energyOverdrive") or 0
	cp.energyChange    = spGetTeamRulesParam(teamID, "OD_energyChange") or 0
end

local function DisposeTip(unitID)
	if not unitID then return end
	
	if activeTips[unitID] then
		window:RemoveElement("tip" .. unitID)
	end
	activeTips[unitID] = nil
end

local function GetTipDimensions(unitID, str, height)
	local textHeight, _, numLines = gl.GetTextHeight(str)
	local size = fontSize
	if not options.cartoonBubbles.value then
		size = size + 2
	end
	textHeight = textHeight*size*numLines
	local textWidth = gl.GetTextWidth(str)*size

	local ux, uy, uz = Spring.GetUnitPosition(unitID)
	uy = uy + height
	local x,y,z = Spring.WorldToScreenCoords(ux, uy, uz)
	-- To the units of the document, which count from the top.
	local _, viewSizeY = Spring.Orig.GetViewSizes()
	x, y = x/WG.uiScale, (viewSizeY - y)/WG.uiScale
	
	return textWidth, textHeight, x, y
end

local function MakeTip(unitID, tip)
	if not (unitID and tip) then return end
	if (options.rankLimit.value and (rank > RANK_LIMIT)) then
		return
	end
	if Spring.GetUnitIsDead(unitID) then
		return
	end
	DisposeTip(unitID)

	local strings = tips[tip].str
	local str = strings[math.random(#strings)]
	
	local height = Spring.GetUnitHeight(unitID)
	if not height then return end
	
	local textWidth, textHeight, x, y = GetTipDimensions(unitID, str, height)

	local id = "tip" .. unitID
	local text = '<div class="text">' .. RmlWindow.ToRml(str, true) .. '</div>'
	if options.cartoonBubbles.value then
		window:AddElement("tips", id, "tip cartoon", '<texture src="LuaUI/Images/speechbubble.png"/>' .. text)
	else
		window:AddElement("tips", id, "tip zk-panel", text)
	end
	window:SetStyle(id, "width", (textWidth + 4) .. "dp")
	window:SetStyle(id, "height", (textHeight + 4 + fontSize) .. "dp")
	window:SetStyle(id, "left", x - (textWidth + 8)/2 .. "dp")
	window:SetStyle(id, "top", y - textHeight - 4 - fontSize .. "dp")
	
	activeTips[unitID] = {str = str, expire = gameframe + tips[tip].life*30, height = height}
	tips[tip].lastUsed = gameframe
end

local function ProcessCommand(unitID, command)
	if not (unitID and Spring.ValidUnitID(unitID)) then return end
	if -command == NANO_DEF_ID then
		if tips.nano_excess.lastUsed > gameframe - tips.nano_excess.cooldown*30 then
			return
		end
		--local _,_,_,metalIncome,metalExpense = spGetTeamResources(myTeam, "metal")
		--if (metalIncome - metalExpense) < MIN_PULL_FOR_NANOS then
		local metalIncome = select(4, spGetTeamResources(myTeam, "metal"))
		local numNanos = #(Spring.GetTeamUnitsByDefs(myTeam, NANO_DEF_ID) or {})
		if numNanos > 0 and (metalIncome/numNanos < METAL_PER_NANO) then
			MakeTip(unitID, "nano_excess")
		end
	elseif factories[-command] then
		if haveFactoryDefIDs[-command] then
			MakeTip(unitID, "factory_duplicate")
			return
		elseif (gameframe < lastFactoryTime + DELAY_BETWEEN_FACS) and not (Spring.GetUnitRulesParam(unitID, "facplop") == 1) then
			MakeTip(unitID, "factory_multiple")
			return
		end
	elseif superweapons[-command] and TIMER_SUPERWEAPON > gameframe/30 then
		if tips.superweapon.lastUsed > gameframe - tips.superweapon.cooldown*30 then
			return
		end
		MakeTip(unitID, "superweapon")
		return
	elseif hyperweapons[-command] and TIMER_HYPERWEAPON > gameframe/30 then
		if tips.superweapon.lastUsed > gameframe - tips.superweapon.cooldown*30 then
			return
		end
		MakeTip(unitID, "superweapon")
		return
	elseif expensive_units[-command] and options.warnExpensiveUnits.value and TIMER_EXPENSIVE_UNITS > gameframe/30 then
		if tips.expensive_unit.lastUsed > gameframe - tips.expensive_unit.cooldown*30 then
			return
		end
		local metalIncome = select(4, spGetTeamResources(myTeam, "metal"))
		if metalIncome < INCOME_TO_SPLURGE then
			MakeTip(currentBuilder, "expensive_unit")
			return
		end
	end
	if defenses[-command] then
		if tips.defense_excess.lastUsed > gameframe - tips.defense_excess.cooldown*30 then
			return
		end
		if totalValue == 0 then return end
		if defenseValue/totalValue > DEFENSE_QUOTA then
			MakeTip(unitID, "defense_excess")
			return
		end
	end
	
	if energy[-command] == nil then
		if (tips.energy_deficit.lastUsed > gameframe - tips.energy_deficit.cooldown*30) or (tips.metal_excess.lastUsed > gameframe - tips.metal_excess.cooldown*30) then
			return
		end
	end
	
	-- resource tips
	local eCurr, eStor, ePull, eInco, eExpe, eShar, eSent, eReci = spGetTeamResources(myTeam, "energy")
	local mCurr, mStor, mPull, mInco, mExpe, mShar, mSent, mReci = spGetTeamResources(myTeam, "metal")
	UpdateCustomParamResourceData()
	
	local eReclaim = eInco
	eInco = eInco + cp.energyIncome - math.max(0, cp.energyChange)
	
	local extraMetalPull = Spring.GetTeamRulesParam(myTeam, "extraMetalPull") or 0
	local extraEnergyPull = Spring.GetTeamRulesParam(myTeam, "extraEnergyPull") or 0
	mPull = mPull + extraMetalPull
	
	local extraChange = math.min(0, cp.energyChange) - math.min(0, cp.energyOverdrive)
	eExpe = eExpe + extraChange
	ePull = ePull + extraEnergyPull + extraChange - cp.team_energyWaste/cp.allies
	
	eStor = eStor - HIDDEN_STORAGE
	mStor = mStor - HIDDEN_STORAGE
	
	if energy[-command] then
		if tips.energy_excess.lastUsed > gameframe - tips.energy_excess.cooldown*30 then
			return
		end
		
		if (eInco/mInco > ENERGY_TO_METAL_RATIO) and eStor > 0 and (eCurr/eStor > 0.9) then
			MakeTip(unitID, "energy_excess")
			return
		end
	end
	
	if ((eInco/mInco < 1) or (eInco - ePull < 0)) and (eCurr < ENERGY_LOW_THRESHOLD) and not energy[-command] then
		MakeTip(unitID, "energy_deficit")
	elseif mStor > 0 and mCurr/mStor > 0.95 and mInco - mExpe > 0 then
		MakeTip(unitID, "metal_excess")
	--elseif metalCurrent/metalStorage > 0.05 and metalIncome - metalExpense < 0 then
	--	MakeTip(unitID, "metal_deficit")
	end
end

------------------------
------------------------

local timer = 0

function widget:Update(dt)
	timer = timer + dt
	if timer > updateFrequency then
		 if (Spring.GetSpectatingState() or Spring.IsReplay()) and (not Spring.IsCheatingEnabled()) then
			Spring.Echo("<Clippy Comments> Spectator mode or replay. Widget removed.")
			widgetHandler:RemoveWidget()
			return
		end
		
		myTeam = spGetMyTeamID()	-- just refresh for fun
		timer = 0
		local command = select(2, Spring.GetActiveCommand())
		if command and command < 0 and (activeCommand ~= command) then
			ProcessCommand(currentBuilder, command)
			activeCommand = command
		end
	end
	
	for unitID, tipData in pairs(activeTips) do
		local id = "tip" .. unitID
		if Spring.IsUnitInView(unitID) then
			local textWidth, textHeight, x, y = GetTipDimensions(unitID, tipData.str, tipData.height)
			if options.cartoonBubbles.value then
				x, y = x - (textWidth + 8)/2, y - textHeight - 4 - fontSize
			else
				x, y = x - textWidth/4, y - textHeight - 12 - fontSize
			end
			window:SetStyle(id, "left", math.floor(x) .. "dp")
			window:SetStyle(id, "top", math.floor(y) .. "dp")
			window:SetStyle(id, "display", "block")
		else
			window:SetStyle(id, "display", "none")
		end
		if tipData.expire < gameframe then
			DisposeTip(unitID)
		end
	end
end

function widget:UnitDestroyed(unitID, unitDefID, unitTeam)
	if units[unitID] then
		local cost = UnitDefs[unitDefID].metalCost or 0
		totalValue = totalValue - cost
		if defenses[unitDefID] then
			defenseValue = defenseValue - cost
		elseif factories[unitDefID] then
			haveFactoryDefIDs[unitDefID] = nil
			lastFactoryTime = -100000
		end
	end
	DisposeTip(unitID)
end

function widget:UnitFinished(unitID, unitDefID, unitTeam)
	if unitTeam == myTeam then
		units[unitID] = true
		local cost = UnitDefs[unitDefID].metalCost or 0
		totalValue = totalValue + cost
		if defenses[unitDefID] then
			defenseValue = defenseValue + cost
		elseif factories[unitDefID] then
			haveFactoryDefIDs[unitDefID] = true
			lastFactoryTime = gameframe
		end
	end
end

function widget:UnitGiven(unitID, unitDefID, newTeamID, teamID)
	if newTeamID == myTeam then
		widget:UnitFinished(unitID, unitDefID, teamID)
	elseif teamID == myTeam then
		widget:UnitDestroyed(unitID, unitDefID, teamID)
	end
end

function widget:GameFrame(n)
	gameframe = n
end

function widget:UnitCommand(unitID, unitDefID, unitTeam, cmdID, cmdParams, cmdOptions)
	if unitTeam == myTeam and cmdID < 0 then
		ProcessCommand(unitID, cmdID)
	end
end
function widget:SelectionChanged(newSelection)
	--get new selected con, if any
	for i=1,#newSelection do
		local id = newSelection[i]
		local unitDefID = spGetUnitDefID(id)
		if unitDefID and UnitDefs[unitDefID] and UnitDefs[unitDefID].isBuilder then
			currentBuilder = id
			return
		end
	end
	currentBuilder = nil
end

function widget:Initialize()
	if VFS.FileExists("mission.lua") then
		widgetHandler:RemoveWidget()	-- no need for tips in mission
		return
	end
	local selection = Spring.GetSelectedUnits()
	widget:SelectionChanged(selection)
	
	window = RmlWindow.New(widget, {
		name = "clippy",
		document = "LuaUI/Widgets/rmlui/unit_clippy.rml",
		x = 0,
		y = 0,
		width = "100%",
		height = "100%",
		dockable = false,
	})
	if not window then
		widgetHandler:RemoveWidget()
		return
	end
	window:Show()
	
	-- reload compatibility
	local units = Spring.GetTeamUnits(myTeam)
	for i=1,#units do
		widget:UnitFinished(units[i], Spring.GetUnitDefID(units[i]), myTeam)
	end
end
