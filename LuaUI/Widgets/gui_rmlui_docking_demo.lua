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

local dragging = false

local function GetPixels(el, property, default)
	return tonumber(string.match(el.style[property] or "", "^(-?[%d%.]+)px$")) or default
end

local function GetPosition()
	if not document then
		return 100, 100
	end
	local el = document:GetElementById("docking-demo-window")
	if not el then
		return 100, 100
	end
	return GetPixels(el, "left", 100), GetPixels(el, "top", 100)
end

local function SetPosition(x, y)
	if not document then
		return
	end
	local el = document:GetElementById("docking-demo-window")
	if not el then
		return
	end
	el.style.left = math.floor(x) .. "px"
	el.style.top = math.floor(y) .. "px"
end

local function GetSize()
	if not document then
		return 300, 200
	end
	local el = document:GetElementById("docking-demo-window")
	if not el then
		return 300, 200
	end
	return GetPixels(el, "width", 300), GetPixels(el, "height", 200)
end

local function SetSize(w, h)
	if not document then
		return
	end
	local el = document:GetElementById("docking-demo-window")
	if not el then
		return
	end
	el.style.width = math.floor(w) .. "px"
	el.style.height = math.floor(h) .. "px"
end

local model
model = {
	begin_drag = function(ev)
		if not WG.RmlUiDocking then
			return
		end
		dragging = WG.RmlUiDocking.BeginDrag(WINDOW_NAME, ev.parameters.mouse_x, ev.parameters.mouse_y)
	end,
	mouse_move = function(ev)
		if not (dragging and WG.RmlUiDocking) then
			return
		end
		WG.RmlUiDocking.DragMove(WINDOW_NAME, ev.parameters.mouse_x, ev.parameters.mouse_y)
	end,
	end_drag = function()
		if not (dragging and WG.RmlUiDocking) then
			return
		end
		dragging = false
		WG.RmlUiDocking.EndDrag(WINDOW_NAME)
	end,
	minimize = function()
		if document and WG.RmlUiDocking then
			WG.RmlUiDocking.Minimize(WINDOW_NAME)
			document:Hide()
		end
	end,
	restore = function()
		if WG.RmlUiDocking then
			WG.RmlUiDocking.Restore(WINDOW_NAME)
		end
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
