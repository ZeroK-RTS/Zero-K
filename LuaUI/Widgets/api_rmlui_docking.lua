function widget:GetInfo()
	return {
		name        = "RmlUi Docking",
		desc        = "Dragging, edge/panel snapping and layout persistence for RmlUi documents",
		author      = "Vibe",
		date        = "2025",
		license     = "GNU GPL, v2 or later",
		layer       = 50,
		handler     = true,
		alwaysStart = true,
		enabled     = false,
	}
end

local windows = {}   -- name -> registration {GetPosition, SetPosition, GetSize, SetSize, snap, onMinimize}
local minimized = {} -- name -> bool
local dragging = nil -- {name, offsetX, offsetY}

--------------------------------------------------------------------------------
-- snap math (ported from Chili Docking)
--------------------------------------------------------------------------------

local function GetBoxRelation(boxa, boxb)
	-- box = {x, y, w, h}; returns axis ('L'/'R'/'T'/'D') and the distance
	-- between the facing edges when the boxes overlap on the other axis
	local verticalOverlap = not (boxa.y + boxa.h <= boxb.y or boxb.y + boxb.h <= boxa.y)
	local horizontalOverlap = not (boxa.x + boxa.w <= boxb.x or boxb.x + boxb.w <= boxa.x)
	if verticalOverlap and horizontalOverlap then
		local aMid, bMid = boxa.x + boxa.w/2, boxb.x + boxb.w/2
		local aMidY, bMidY = boxa.y + boxa.h/2, boxb.y + boxb.h/2
		if math.abs(boxa.x - boxb.x) >= math.abs(boxa.y - boxb.y) then
			if aMid < bMid then
				return 'R', boxb.x - (boxa.x + boxa.w)
			else
				return 'L', boxa.x - (boxb.x + boxb.w)
			end
		else
			if aMidY < bMidY then
				return 'D', boxb.y - (boxa.y + boxa.h)
			else
				return 'T', boxa.y - (boxb.y + boxb.h)
			end
		end
	end
	return nil, nil
end

local function GetClosestAxis(winPos, dockWindows, win, screenEdgeOnly)
	local vsx, vsy = Spring.GetViewGeometry()
	local dockDist = 8
	local minDist, minAxis = dockDist + 1, nil

	local function CheckAxis(dist, newAxis)
		if dist < minDist and dist > 0 then
			if newAxis == 'L' and (winPos.x - dist < 0 or winPos.x + winPos.w - dist > vsx) then return end
			if newAxis == 'R' and (winPos.x + dist < 0 or winPos.x + winPos.w + dist > vsx) then return end
			if newAxis == 'T' and (winPos.y - dist < 0 or winPos.y + winPos.h - dist > vsy) then return end
			if newAxis == 'D' and (winPos.y + dist < 0 or winPos.y + winPos.h + dist > vsy) then return end
			minDist = dist
			minAxis = newAxis
		end
	end

	CheckAxis(winPos.x, 'L')
	CheckAxis(vsx - winPos.x - winPos.w, 'R')
	CheckAxis(winPos.y, 'T')
	CheckAxis(vsy - winPos.y - winPos.h, 'D')

	if minDist <= dockDist and minAxis then
		return minAxis, minDist -- screen edges have priority
	end
	if screenEdgeOnly then
		return nil, nil
	end

	for name, box in pairs(dockWindows) do
		if win ~= name then
			local axis, dist = GetBoxRelation(winPos, box)
			if axis then
				CheckAxis(dist, axis)
			end
		end
	end

	if minDist <= dockDist and minAxis then
		return minAxis, minDist
	end
	return nil, nil
end

local function SnapBox(winPos, axis, dist)
	local vsx, vsy = Spring.GetViewGeometry()
	if axis == 'L' then
		winPos.x = winPos.x - dist
	elseif axis == 'R' then
		winPos.x = winPos.x + dist
	elseif axis == 'T' then
		winPos.y = winPos.y - dist
	elseif axis == 'D' then
		winPos.y = winPos.y + dist
	end
	if winPos.x < 0 then winPos.x = 0 end
	if winPos.y < 0 then winPos.y = 0 end
	if winPos.x + winPos.w > vsx then winPos.x = vsx - winPos.w end
	if winPos.y + winPos.h > vsy then winPos.y = vsy - winPos.h end
	return winPos
end

--------------------------------------------------------------------------------
-- geometry helpers
--------------------------------------------------------------------------------

local function GetWindowPosAndSize(name)
	local def = windows[name]
	if not def then
		return false
	end
	local x, y = def.GetPosition()
	local w, h = def.GetSize()
	return x, y, w, h
end

local function SetWindowPosAndSize(name, x, y, w, h)
	local def = windows[name]
	if not def then
		return false
	end
	def.SetPosition(x, y)
	if w and h then
		def.SetSize(w, h)
	end
	return true
end

WG.GetWindowPosAndSize = GetWindowPosAndSize
WG.SetWindowPosAndSize = SetWindowPosAndSize

--------------------------------------------------------------------------------
-- persistence
--------------------------------------------------------------------------------

local function ConfigKey(name, field)
	return "rmlui_dock_" .. name .. "_" .. field
end

local function SaveLayout()
	for name, def in pairs(windows) do
		if def.persist then
			local x, y, w, h = GetWindowPosAndSize(name)
			if x then
				Spring.SetConfigInt(ConfigKey(name, 'x'), math.floor(x))
				Spring.SetConfigInt(ConfigKey(name, 'y'), math.floor(y))
				Spring.SetConfigInt(ConfigKey(name, 'w'), math.floor(w or 0))
				Spring.SetConfigInt(ConfigKey(name, 'h'), math.floor(h or 0))
			end
		end
	end
end

local function RestoreLayout()
	local restored = 0
	for name, def in pairs(windows) do
		if def.persist then
			local x = Spring.GetConfigInt(ConfigKey(name, 'x'), nil)
			local y = Spring.GetConfigInt(ConfigKey(name, 'y'), nil)
			local w = Spring.GetConfigInt(ConfigKey(name, 'w'), nil)
			local h = Spring.GetConfigInt(ConfigKey(name, 'h'), nil)
			if x and y and w and h then
				if def.fixedRatio then
					local limit = (w > h) and w or h
					w = limit
					h = limit
				end
				def.SetPosition(x, y)
				def.SetSize(w, h)
				restored = restored + 1
			end
		end
	end
	return restored
end

--------------------------------------------------------------------------------
-- drag state machine
--------------------------------------------------------------------------------

local function BeginDrag(name, mouseX, mouseY)
	local def = windows[name]
	if not def then
		return false
	end
	local x, y = def.GetPosition()
	dragging = {
		name = name,
		offsetX = mouseX - x,
		offsetY = mouseY - y,
	}
	return true
end

local function DragMove(name, mouseX, mouseY)
	local def = windows[name]
	if not def or not dragging or dragging.name ~= name then
		return false
	end
	local newX = mouseX - dragging.offsetX
	local newY = mouseY - dragging.offsetY

	if def.snap then
		local vsx, vsy = Spring.GetViewGeometry()
		local w, h = def.GetSize()
		local winPos = {x = newX, y = newY, w = w or 0, h = h or 0}
		local dockWindows = {}
		for otherName in pairs(windows) do
			if otherName ~= name then
				local ox, oy, ow, oh = GetWindowPosAndSize(otherName)
				if ox then
					dockWindows[otherName] = {x = ox, y = oy, w = ow or 0, h = oh or 0}
				end
			end
		end
		local axis, dist = GetClosestAxis(winPos, dockWindows, name, false)
		if axis and dist then
			SnapBox(winPos, axis, dist)
			newX, newY = winPos.x, winPos.y
		end
	end

	local vsx, vsy = Spring.GetViewGeometry()
	local w, h = def.GetSize()
	w, h = w or 0, h or 0
	if newX < 0 then newX = 0 end
	if newY < 0 then newY = 0 end
	if newX + w > vsx then newX = vsx - w end
	if newY + h > vsy then newY = vsy - h end

	def.SetPosition(newX, newY)
	return true
end

local function EndDrag(name)
	if not dragging or dragging.name ~= name then
		return false
	end
	dragging = nil
	SaveLayout()
	return true
end

--------------------------------------------------------------------------------
-- minimize
--------------------------------------------------------------------------------

local function Minimize(name)
	local def = windows[name]
	if not def then
		return false
	end
	minimized[name] = true
	if def.onMinimize then
		def.onMinimize()
	end
	return true
end

local function Restore(name)
	if not minimized[name] then
		return false
	end
	minimized[name] = nil
	local def = windows[name]
	if def and def.onRestore then
		def.onRestore()
	end
	return true
end

local function IsMinimized(name)
	return minimized[name] == true
end

--------------------------------------------------------------------------------
-- registration
--------------------------------------------------------------------------------

local function RestoreWindowLayout(name, def)
	if not def.persist then
		return false
	end
	local x = Spring.GetConfigInt(ConfigKey(name, 'x'), nil)
	local y = Spring.GetConfigInt(ConfigKey(name, 'y'), nil)
	local w = Spring.GetConfigInt(ConfigKey(name, 'w'), nil)
	local h = Spring.GetConfigInt(ConfigKey(name, 'h'), nil)
	if not (x and y and w and h) then
		return false
	end
	if def.fixedRatio then
		local limit = (w > h) and w or h
		w = limit
		h = limit
	end
	def.SetPosition(x, y)
	def.SetSize(w, h)
	return true
end

local function Register(name, def)
	if not name or not def or not def.SetPosition or not def.GetSize or not def.GetPosition then
		Spring.Echo("<RmlUi Docking> rejected anonymous or incomplete registration", tostring(name))
		return false
	end
	RestoreWindowLayout(name, def)
	windows[name] = def
	minimized[name] = nil
	return true
end

local function Unregister(name)
	windows[name] = nil
	minimized[name] = nil
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

WG.RmlUiDocking = {
	Register = Register,
	Unregister = Unregister,
	BeginDrag = BeginDrag,
	DragMove = DragMove,
	EndDrag = EndDrag,
	Minimize = Minimize,
	Restore = Restore,
	IsMinimized = IsMinimized,
	SaveLayout = SaveLayout,
	RestoreLayout = RestoreLayout,
	GetWindowPosAndSize = GetWindowPosAndSize,
	SetWindowPosAndSize = SetWindowPosAndSize,
}

function widget:Initialize()
	RestoreLayout()
end
