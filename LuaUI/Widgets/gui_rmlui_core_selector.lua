--------------------------------------------------------------------------------
-- RmlUi Core Selector
--
-- RmlUi port of Chili Core Selector (gui_chili_core_selector.lua).
-- Simplified: per-category unit buttons (comms, factories, idle cons,
-- ready bombers) with click-to-select.
-- Deferred: health bars, factory build-option grids, transport tracking.
--------------------------------------------------------------------------------

function widget:GetInfo()
	return {
		name = "RmlUi Core Selector",
		desc = "Quick selection bar for commanders, factories, idle constructors and ready bombers (RmlUi port of Chili Core Selector).",
		author = "GoogleFrog",
		date = "2024",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = false,
	}
end

local MODEL_NAME = "zk_core_selector"
local DOC_PATH = "LuaUI/Widgets/rmlui/core_selector.rml"

local comms = {}           -- [unitID] = true (commanders)
local facs = {}            -- [unitID] = true (factories)
local idleCons = {}        -- [unitID] = true (idle constructors)
local readyBombers = {}    -- [unitID] = true (bombers ready to task)

local rmlContext, document, dm

local model = {
	buttons = {},
}

local function RebuildButtons()
	local list = {}
	for unitID in pairs(comms) do
		list[#list + 1] = { unitID = unitID, category = "comm", name = "Comm " .. unitID }
	end
	for unitID in pairs(facs) do
		list[#list + 1] = { unitID = unitID, category = "fac", name = "Fac " .. unitID }
	end
	for unitID in pairs(idleCons) do
		list[#list + 1] = { unitID = unitID, category = "con", name = "Con " .. unitID }
	end
	for unitID in pairs(readyBombers) do
		list[#list + 1] = { unitID = unitID, category = "bomber", name = "Bomber " .. unitID }
	end
	for i = 1, #list do
		list[i].index = i
	end
	model.buttons = list
	if dm then
		dm:__SetDirty("buttons")
	end
end

function model.selectUnit(idx)
	local button = model.buttons[idx]
	if button and button.unitID and Spring.SelectUnitArray then
		Spring.SelectUnitArray({ button.unitID })
	end
end

--------------------------------------------------------------------------------
-- Unit tracking callins
--------------------------------------------------------------------------------

function widget:UnitCreated(unitID, unitDefID, unitTeam)
	if unitTeam ~= Spring.GetMyTeamID() then
		return
	end
	local ud = UnitDefs[unitDefID]
	if ud and ud.isCommander then
		comms[unitID] = true
	elseif ud and ud.isFactory then
		facs[unitID] = true
	end
	RebuildButtons()
end

function widget:UnitDestroyed(unitID, unitDefID, unitTeam)
	comms[unitID] = nil
	facs[unitID] = nil
	idleCons[unitID] = nil
	readyBombers[unitID] = nil
	RebuildButtons()
end

function widget:UnitIdle(unitID, unitDefID, unitTeam)
	if unitTeam ~= Spring.GetMyTeamID() then
		return
	end
	local ud = UnitDefs[unitDefID]
	if ud and ud.isBuilder then
		idleCons[unitID] = true
	end
	RebuildButtons()
end

function widget:UnitFinished(unitID, unitDefID, unitTeam)
	if unitTeam ~= Spring.GetMyTeamID() then
		return
	end
	local ud = UnitDefs[unitDefID]
	if ud and ud.isFactory then
		facs[unitID] = true
	end
	RebuildButtons()
end

function widget:UnitGiven(unitID, unitDefID, unitTeam, newTeam)
	widget:UnitCreated(unitID, unitDefID, unitTeam)
end

function widget:UnitTaken(unitID, unitDefID, unitTeam, newTeam)
	widget:UnitDestroyed(unitID, unitDefID, unitTeam)
end

--------------------------------------------------------------------------------
-- Init / shutdown
--------------------------------------------------------------------------------

function widget:Initialize()
	if not RmlUi then
		widgetHandler:RemoveWidget(self)
		return
	end
	rmlContext = RmlUi.GetContext("shared")
	if not rmlContext then
		widgetHandler:RemoveWidget(self)
		return
	end
	dm = rmlContext:OpenDataModel(MODEL_NAME, model)
	if not dm then
		widgetHandler:RemoveWidget(self)
		return
	end

	for unitID in pairs(Spring.GetTeamUnits(Spring.GetMyTeamID()) or {}) do
		local unitDefID = Spring.GetUnitDefID(unitID)
		if unitDefID then
			widget:UnitCreated(unitID, unitDefID, Spring.GetMyTeamID())
		end
	end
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
