--------------------------------------------------------------------------------
-- RmlUi Selections & CursorTip
--
-- RmlUi port of Chili Selections & CursorTip v2 (gui_chili_selections_and_cursortip.lua).
-- Selection window: unit-type icon grid + group stats text; cursor tooltip:
-- single-unit readout following the mouse. All formatting, grouping, sorting
-- and stats math come from selections_core.lua.
--
-- Deferred from the original: per-unit reload/shield/jump/ammo/rearm detail
-- bars in the tooltip, feature tooltips, ctrl-filter release handling,
-- wind/tidal econ tooltip detail, panel skinning.
--------------------------------------------------------------------------------

function widget:GetInfo()
	return {
		name = "RmlUi Selections & CursorTip",
		desc = "Selection window and cursor tooltip (RmlUi port of Chili Selections & CursorTip v2)",
		author = "GoogleFrog, KingRaptor",
		date = "2024",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = false,
	}
end

--------------------------------------------------------------------------------

local CreateSelectionsCore = VFS.Include("LuaUI/Headers/rmlui/selections_core.lua")
local core = CreateSelectionsCore()

local MODEL_NAME = "zk_selections"
local DOC_PATH = "LuaUI/Widgets/rmlui/selections.rml"

local rmlContext, document, dm

local screenWidth, screenHeight = Spring.GetViewGeometry()

local options_path = 'Settings/HUD Panels/Selected Units Panel'
options_order = { 'showTooltip', 'sortByHealth', 'groupbehaviour' }
options = {
	showTooltip = {
		name = 'Show Cursor Tooltip',
		type = 'bool',
		value = true,
	},
	sortByHealth = {
		name = 'Sort selection by health',
		type = 'bool',
		value = true,
	},
	groupbehaviour = {
		name = 'Group Icons',
		type = 'radioButton',
		value = 'always',
		items = {
			{key = 'overflow', name = 'Only On Overflow', desc = "Only group when there are too many units to fit."},
			{key = 'multitype', name = 'Group Multiple Types', desc = "Group unless there is one type of few units."},
			{key = 'always', name = 'Always Group', desc = "Always group units."},
		},
	},
}

local model
model = {
	visible = false,
	buttons = {},
	stats_text = '',
	single = false,
	single_name = '',
	single_health_text = '',
	single_health_color = 'rgba(255,255,0,255)',
	single_cost_text = '',
	tooltip_visible = false,
	tooltip_x = '0px',
	tooltip_y = '0px',

	select_group = function(ev, defID)
		local units = model.buttons
		for i = 1, #units do
			if units[i].defID == defID and units[i].unitList then
				Spring.SelectUnitArray(units[i].unitList)
				return
			end
		end
	end,
}

local function MarkDirty(...)
	if not dm then return end
	for i = 1, select('#', ...) do
		dm:__SetDirty((select(i, ...)))
	end
end

--------------------------------------------------------------------------------
-- Selection window
--------------------------------------------------------------------------------

local selectedUnits = {}
local selectedUnitDefIDs = {}

local function UpdateSelectionWindow()
	if #selectedUnits == 0 then
		model.visible = false
		MarkDirty("visible")
		return
	end

	local grouped = core.GroupUnitsByDef(selectedUnits, function(unitID, fromMap)
		return fromMap or Spring.GetUnitDefID(unitID)
	end)

	local buttons = {}
	local sortOrderCount = #grouped.defIDs
	for i = 1, #grouped.defIDs do
		local defID = grouped.defIDs[i]
		local ud = UnitDefs[defID]
		local unitList = {}
		for j = 1, #selectedUnits do
			if (selectedUnits.defIDs and selectedUnits.defIDs[selectedUnits[j]] or Spring.GetUnitDefID(selectedUnits[j])) == defID then
				unitList[#unitList + 1] = selectedUnits[j]
			end
		end
		local representative = grouped.firstUnits[defID]
		local hp = Spring.GetUnitHealth(representative)
		local maxHp = hp and select(2, Spring.GetUnitHealth(representative)) or 1
		buttons[i] = {
			defID = defID,
			name = (ud and ud.humanName) or '?',
			count = grouped.counts[defID],
			icon = 'unitpics/' .. ud.buildpicname,
			health_color = core.GetHealthColor((hp or 0) / (maxHp or 1)),
			unitList = unitList,
		}
	end
	model.buttons = buttons

	-- group stats (static per selection + dynamic per update)
	local staticStats = core.ComputeStaticGroupStats(selectedUnits, {
		getUnitDefID = function(unitID)
			return selectedUnitDefIDs[unitID] or Spring.GetUnitDefID(unitID)
		end,
		getUnitHealth = Spring.GetUnitHealth,
		getUnitBuildSpeed = function(unitID, defID)
			local ud = UnitDefs[defID]
			return ud and ud.buildSpeed or 0
		end,
		getRuleParam = Spring.GetUnitRulesParam,
		getUnitCost = Spring.Utilities.GetUnitCost,
		maxShield = {},
		burstDamages = {},
		filterUnitDefIDs = {},
	})
	local unitDefIDList = {}
	for i = 1, #selectedUnits do
		unitDefIDList[i] = selectedUnitDefIDs[selectedUnits[i]] or Spring.GetUnitDefID(selectedUnits[i])
	end
	local dynamicStats = core.ComputeDynamicGroupStats(selectedUnits, unitDefIDList, {
		getUnitDef = function(defID) return UnitDefs[defID] end,
		getUnitHealth = Spring.GetUnitHealth,
		getUnitBuildSpeed = function(unitID, defID)
			local ud = UnitDefs[defID]
			return nil, (ud and ud.buildSpeed or 0)
		end,
		getRuleParam = Spring.GetUnitRulesParam,
		getUnitCost = Spring.Utilities.GetUnitCost,
		maxShield = {},
		burstDamages = {},
		filterUnitDefIDs = {},
		getUnitShieldState = Spring.GetUnitShieldState,
		getUnitIsStunned = Spring.GetUnitIsStunned,
		getUnitResources = function(unitID)
			return core.AggregateUnitResources(Spring.GetUnitResources(unitID))
		end,
		getCurrentBuildSpeed = function(unitID, buildSpeed)
			return (Spring.GetUnitCurrentBuildPower(unitID) or 0) * (Spring.GetUnitRulesParam(unitID, "totalBuildPowerChange") or 1) * (buildSpeed or 0)
		end,
	})
	model.stats_text = core.BuildGroupStatsString(dynamicStats, staticStats, function(key)
		return key
	end)

	model.visible = true
	model.single = (#selectedUnits == 1)
	MarkDirty("visible", "buttons", "stats_text", "single")
end

--------------------------------------------------------------------------------
-- Cursor tooltip
--------------------------------------------------------------------------------

local function UpdateTooltip()
	if not options.showTooltip.value or #selectedUnits ~= 1 then
		if model.tooltip_visible then
			model.tooltip_visible = false
			MarkDirty("tooltip_visible")
		end
		return
	end

	local unitID = selectedUnits[1]
	local unitDefID = selectedUnitDefIDs[unitID] or Spring.GetUnitDefID(unitID)
	local ud = UnitDefs[unitDefID]
	if not ud then
		return
	end

	local hp, maxHp = Spring.GetUnitHealth(unitID)
	local mx, my = Spring.GetMouseState()

	model.tooltip_visible = true
	model.tooltip_x = math.floor(mx) .. "px"
	local _, viewSizeY = Spring.GetViewSizes()
	model.tooltip_y = math.floor(viewSizeY - my) .. "px"
	model.single_name = ud.humanName or ud.name or '?'
	model.single_health_text = math.floor(hp or 0) .. " / " .. math.floor(maxHp or 0)
	model.single_health_color = core.GetHealthColor((hp or 0) / (maxHp and maxHp ~= 0 and maxHp or 1))
	model.single_cost_text = tostring(math.floor(Spring.Utilities.GetUnitCost(unitID, unitDefID) or 0))
	MarkDirty("tooltip_visible", "tooltip_x", "tooltip_y", "single_name", "single_health_text", "single_health_color", "single_cost_text")
end

--------------------------------------------------------------------------------
-- Callins
--------------------------------------------------------------------------------

local updateTimer = 0
local UPDATE_FREQUENCY = 0.5

function widget:Update(dt)
	updateTimer = updateTimer + dt
	UpdateTooltip()
	if updateTimer > UPDATE_FREQUENCY then
		if #selectedUnits > 1 then
			UpdateSelectionWindow()
		end
		updateTimer = 0
	end
end

function widget:CommandsChanged()
	local selectionDefIDs = Spring.GetSelectedUnitsSorted()
	local defIDs = {}
	local newSelection = { defIDs = defIDs }
	local n = 0
	for defID, units in pairs(selectionDefIDs) do
		for i, unitID in ipairs(units) do
			n = n + 1
			newSelection[n] = unitID
			defIDs[unitID] = defID
		end
	end

	if options.sortByHealth.value then
		local prevOrder = {}
		for i = 1, #selectedUnits do
			prevOrder[selectedUnits[i]] = i
		end
		core.SortSelectionByHealth(newSelection, Spring.GetUnitHealth, prevOrder)
	end

	selectedUnits = newSelection
	selectedUnitDefIDs = defIDs
	UpdateSelectionWindow()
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

	Spring.SendCommands({ "tooltip 0" })
	Spring.SetDrawSelectionInfo(false)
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
	Spring.SetDrawSelectionInfo(true)
end
