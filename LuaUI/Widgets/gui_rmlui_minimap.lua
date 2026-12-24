--------------------------------------------------------------------------------
-- RmlUi Minimap
--
-- RmlUi port of Chili Minimap (gui_chili_minimap.lua).
-- Deferred: fade shader edge fade, buttons panel, tabbed mode, dual-screen.
--------------------------------------------------------------------------------

function widget:GetInfo()
	return {
		name      = "RmlUi Minimap",
		desc      = "RmlUi port of Chili Minimap",
		author    = "Licho, CarRepairer",
		date      = "2010, 2026",
		license   = "GNU GPL, v2 or later",
		layer     = -100000,
		enabled   = false,
	}
end

options_path = 'Settings/HUD Panels/RmlUi Minimap'
options_order = {
	'disableMinimap',
	'leftClickOnMinimap',
}
options = {
	disableMinimap = {
		name = 'Disable Minimap',
		type = 'bool',
		value = false,
	},
	leftClickOnMinimap = {
		name = 'Left Click Action',
		type = 'radioButton',
		value = 'camera',
		items = {
			{ key = 'camera',       name = 'Camera' },
			{ key = 'unitselection', name = 'Unit Selection' },
		},
	},
}

local glDrawMiniMap = gl.DrawMiniMap
local glConfigMiniMap = gl.ConfigMiniMap

local MODEL_NAME = "zk_minimap"
local DOC_PATH = "LuaUI/Widgets/rmlui/minimap.rml"

local rmlContext, document, dm
local draggingCamera = false
local vsx, vsy = 0, 0

local model = {
	x = 4,
	y = 4,
	w = 200,
	h = 150,
}

local mapX, mapY, mapW, mapH = 4, 4, 200, 150

local function SyncMinimapRect()
	model.x = mapX
	model.y = mapY
	model.w = mapW
	model.h = mapH
	dm:__SetDirty("x")
	dm:__SetDirty("y")
	dm:__SetDirty("w")
	dm:__SetDirty("h")
end

local function DrawMiniMapGl()
	gl.Clear(GL.COLOR_BUFFER_BIT, 0, 0, 0, 0)
	glDrawMiniMap()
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

	vsx, vsy = Spring.GetViewSizes()
	mapW = math.floor(vsx * 0.2)
	mapH = math.floor(mapW / (Game.mapX / Game.mapY))
	if mapH > vsy * 0.3 then
		mapH = math.floor(vsy * 0.3)
		mapW = math.floor(mapH * (Game.mapX / Game.mapY))
	end
	SyncMinimapRect()

	document = rmlContext:LoadDocument(DOC_PATH, self)
	if not document then
		widgetHandler:RemoveWidget(self)
		return
	end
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

function widget:MousePress(x, y, button)
	if options.disableMinimap.value then
		return false
	end
	if x >= mapX and x <= mapX + mapW and y >= mapY and y <= mapY + mapH then
		draggingCamera = true
		return true
	end
	return false
end

function widget:MouseMove(x, y, dx, dy, button)
	if draggingCamera then
		local _, coord = Spring.TraceScreenRay(x, y, true)
		if coord then
			Spring.SetCameraTarget(coord[1], coord[2], coord[3], 0)
		end
	end
end

function widget:MouseRelease(x, y, button)
	draggingCamera = false
end
