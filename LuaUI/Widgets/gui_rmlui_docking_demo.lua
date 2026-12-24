function widget:GetInfo()
	return {
		name      = "RmlUi Docking Demo",
		desc      = "Demo port consuming the RmlUi docking API: draggable window with edge snapping, layout persistence and a minimize tab",
		author    = "Vibe",
		date      = "2025",
		license   = "GNU GPL, v2 or later",
		layer     = 0,
		enabled   = false,
	}
end

local WINDOW_NAME = "docking_demo"
local MODEL_NAME = "zk_docking_demo"

local rmlContext, document, dm

local dragState = nil

local function GetPosition()
	if not document then
		return 100, 100
	end
	local el = document:GetElementById("docking-demo-window")
	if not el then
		return 100, 100
	end
	return (tonumber(el:GetProperty("left")) or 100), (tonumber(el:GetProperty("top")) or 100)
end

local function SetPosition(x, y)
	if not document then
		return
	end
	local el = document:GetElementById("docking-demo-window")
	if not el then
		return
	end
	el:SetProperty("left", math.floor(x) .. "px")
	el:SetProperty("top", math.floor(y) .. "px")
end

local function GetSize()
	if not document then
		return 300, 200
	end
	local el = document:GetElementById("docking-demo-window")
	if not el then
		return 300, 200
	end
	return (tonumber(el:GetProperty("width")) or 300), (tonumber(el:GetProperty("height")) or 200)
end

local function SetSize(w, h)
	if not document then
		return
	end
	local el = document:GetElementById("docking-demo-window")
	if not el then
		return
	end
	el:SetProperty("width", math.floor(w) .. "px")
	el:SetProperty("height", math.floor(h) .. "px")
end

local model
model = {
	begin_drag = function(mx, my)
		if not WG.RmlUiDocking then
			return
		end
		local x, y = GetPosition()
		WG.RmlUiDocking.BeginDrag(WINDOW_NAME, mx, my)
		dragState = {
			offsetX = mx - x,
			offsetY = my - y,
		}
	end,
	mouse_move = function(mx, my)
		if not (dragState and WG.RmlUiDocking) then
			return
		end
		WG.RmlUiDocking.DragMove(WINDOW_NAME, mx, my)
	end,
	end_drag = function()
		if not (dragState and WG.RmlUiDocking) then
			return
		end
		dragState = nil
		WG.RmlUiDocking.EndDrag(WINDOW_NAME)
	end,
	minimize = function()
		if document then
			WG.RmlUiDocking.Minimize(WINDOW_NAME)
			document:Hide()
		end
	end,
	restore = function()
		WG.RmlUiDocking.Restore(WINDOW_NAME)
		if document then
			document:Show()
		end
	end,
}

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
	document = rmlContext:LoadDocument("LuaUI/Widgets/rmlui/docking_demo.rml", widget)
	if not document then
		Spring.Log(widget:GetInfo().name, LOG.ERROR, "failed to load document")
		widgetHandler:RemoveWidget(self)
		return
	end
	document:Show()

	if WG.RmlUiDocking then
		WG.RmlUiDocking.Register(WINDOW_NAME, {
			GetPosition = GetPosition,
			SetPosition = SetPosition,
			GetSize = GetSize,
			SetSize = SetSize,
			snap = true,
			persist = WINDOW_NAME,
		})
		WG.RmlUiDocking.RestoreLayout()
	end
end

function widget:Shutdown()
	if WG.RmlUiDocking then
		WG.RmlUiDocking.Unregister(WINDOW_NAME)
	end
	if document then
		document:Close()
		document = nil
	end
	if rmlContext and dm then
		rmlContext:RemoveDataModel(MODEL_NAME)
		dm = nil
	end
end
