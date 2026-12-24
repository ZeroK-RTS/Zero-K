--------------------------------------------------------------------------------
-- RmlUi Context Menu
--
-- RmlUi port of Chili Context Menu (gui_contextmenu.lua).
-- Simplified: meta+click on a unit shows a stats window with the core
-- fields (health, cost, mass, speed). Deferred: weapon tables, abilities
-- breakdown, commander modules, price window, ground tooltips.
--------------------------------------------------------------------------------

function widget:GetInfo()
	return {
		name      = "RmlUi Context Menu",
		desc      = "RmlUi port of Chili Context Menu",
		author    = "CarRepairer, GoogleFrog",
		date      = "2012, 2026",
		license   = "GNU GPL, v2 or later",
		layer     = 1500,
		enabled   = false,
	}
end

local MODEL_NAME = "zk_contextmenu"
local DOC_PATH = "LuaUI/Widgets/rmlui/contextmenu.rml"

local rmlContext, document, dm
local scrW, scrH = 0, 0

local model = {
	visible = false,
	x = 0,
	y = 0,
	name = '',
	health = 0,
	cost = 0,
	mass = 0,
	speed = 0,
}

local function ShowStats(ud, x, y)
	if not dm then
		return
	end
	model.name = ud.humanName or ud.name or '?'
	model.health = math.floor(ud.health or 0)
	model.cost = math.floor(ud.metalCost or 0)
	model.mass = math.floor(ud.mass or 0)
	model.speed = math.floor((ud.speed or 0) * 10) / 10
	model.x = x
	if dm then dm:__SetDirty("x") end
	model.y = y
	if dm then dm:__SetDirty("y") end
	model.visible = true
	dm:__SetDirty("name")
	dm:__SetDirty("health")
	dm:__SetDirty("cost")
	dm:__SetDirty("mass")
	dm:__SetDirty("speed")
	dm:__SetDirty("visible")
end

local function HideStats()
	model.visible = false
	if dm then
		dm:__SetDirty("visible")
	end
end

function widget:MousePress(x, y, button)
	if button ~= 3 then
		HideStats()
		return false
	end
	local traceType, data = Spring.TraceScreenRay(x, y, false, true)
	if traceType == 'unit' then
		local unitDefID = Spring.GetUnitDefID(data)
		local ud = unitDefID and UnitDefs[unitDefID]
		if ud then
			ShowStats(ud, x, y)
			return true
		end
	elseif traceType == 'feature' then
		local featureDefID = Spring.GetFeatureDefID(data)
		local fd = featureDefID and FeatureDefs[featureDefID]
		if fd then
			ShowStats(fd, x, y)
			return true
		end
	end
	return false
end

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
	document = rmlContext:LoadDocument(DOC_PATH, self)
	if not document then
		widgetHandler:RemoveWidget(self)
		return
	end
	scrW, scrH = Spring.GetViewSizes()
	document:Show()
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
