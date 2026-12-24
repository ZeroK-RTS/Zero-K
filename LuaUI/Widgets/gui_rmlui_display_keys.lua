--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:GetInfo()
	return {
		name      = "RmlUi Display Keys 2",
		desc      = "Displays the current key combination (RmlUi version of Display Keys 2).",
		author    = "GoogleFrog, Sparkezel",
		date      = "12 August 2015",
		license   = "GNU GPL, v2 or later",
		layer     = -10000,
		enabled   = false,
		replaces  = "Display Keys 2",
	}
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

include("keysym.lua")

local RmlWindow = VFS.Include("LuaUI/Headers/rmlui/window.lua")

local keyData, mouseData

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Options

options_path = 'Settings/HUD Panels/Extras/Display Keys'

options_order = {
	'enable', 'keyReleaseTimeout', 'mouseReleaseTimeout',
}
 
options = {
	enable = {
		name = "Show input visualizer",
		desc = "Shows pressed key combinations and mouse buttons. Useful for video tutorials.",
		type = "bool",
		value = false,
	},
	keyReleaseTimeout = {
		name  = "Key Release Timeout",
		type  = "number",
		value = 0.6, min = 0, max = 2, step = 0.025,
	},
	mouseReleaseTimeout = {
		name  = "Mouse Release Timeout",
		type  = "number",
		value = 0.3, min = 0, max = 2, step = 0.025,
	},
}

local mouseButton -- held down on an RmlUi window

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Window Creation

local function InitializeDisplayLabelControl(name)
	local window = RmlWindow.New(widget, {
		name = name,
		document = "LuaUI/Widgets/rmlui/display_keys.rml",
		x = 0,
		y = 740,
		width = 380,
		height = 64,
		minWidth = 50,
		minHeight = 50,
		dockable = true,
		tweakDraggable = true,
		tweakResizable = true,
	})
	if not window then
		return
	end
	window:Show()

	return {
		UpdateWindow = function(val)
			window:SetText("label", val)
		end,
		Dispose = function()
			window:Dispose()
		end,
	}
end

local function InitializeMouseButtonControl(name)
	local window = RmlWindow.New(widget, {
		name = name,
		document = "LuaUI/Widgets/rmlui/display_mouse.rml",
		x = 60,
		y = 676,
		width = 260,
		height = 64,
		minWidth = 50,
		minHeight = 50,
		dockable = true,
		tweakDraggable = true,
		tweakResizable = true,
	})
	if not window then
		return
	end
	window:Show()

	return {
		UpdateWindow = function(val)
			for i = 1, 3 do
				window:SetClass("button" .. i, "highlight", val == i)
			end
		end,
		Dispose = function()
			window:Dispose()
		end,
	}
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- General Functions

local function DoDelayedUpdate(data, dt)
	if not data.updateTime then
		return
	end
	
	data.updateTime = data.updateTime - dt
	if data.updateTime > 0 then
		return
	end
	
	data.UpdateWindow(data.updateData)
	data.updateTime = false
end

function widget:Update(dt)
	if not mouseData then
		return
	end
	-- Clicks on RmlUi windows are not given to MousePress.
	if WG.RmlMouseButton ~= mouseButton then
		mouseButton = WG.RmlMouseButton
		if mouseButton then
			widget:MousePress(0, 0, mouseButton)
		end
	end

	if mouseData.pressed then
		local x, y, lmb, mmb, rmb = Spring.GetMouseState()
		if not (lmb or mmb or rmb or mouseButton) then
			mouseData.pressed = false
			mouseData.updateData = false
			mouseData.updateTime = options.mouseReleaseTimeout.value
		end
	end

	DoDelayedUpdate(keyData, dt)
	DoDelayedUpdate(mouseData, dt)
end

function widget:Initialize()
	options.enable.OnChange(options.enable)
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Keys

local function IsMod(key)
	return key == 32 or key >= 128
end

local onlyMods = false

local function Conc(str, add, val)
	if val then
		if onlyMods then
			return (str or "") .. (str and " + " or "") .. add
		else
			return (str or "") .. add .. " + "
		end
	else
		return str
	end
end

function widget:KeyPress(key, modifier, isRepeat)
	onlyMods = IsMod(key) and not keyData.pressed

	local keyText = Conc(false, "Space", modifier.meta)
	keyText = Conc(keyText, "Ctrl", modifier.ctrl)
	keyText = Conc(keyText, "Alt", modifier.alt)
	keyText = Conc(keyText, "Shift", modifier.shift)
	
	if not onlyMods then
		if not keyData.pressed then
			keyData.pressedString = string.upper(tostring(string.char(key)))
		end
		keyData.pressed = true
		keyText = (keyText or "") .. keyData.pressedString
	end
	
	keyData.UpdateWindow(keyText or "")
	keyData.updateData = keyText or ""
	keyData.updateTime = false
end

function widget:KeyRelease(key, modifier, isRepeat)
	if not IsMod(key) then
		keyData.pressed = false
	end
	
	onlyMods = not keyData.pressed
	
	local keyText = Conc(false, "Space", modifier.meta)
	keyText = Conc(keyText, "Ctrl", modifier.ctrl)
	keyText = Conc(keyText, "Alt", modifier.alt)
	keyText = Conc(keyText, "Shift", modifier.shift)
	
	if not onlyMods then
		keyText = (keyText or "") .. keyData.pressedString
	end
	
	keyData.updateData = keyText or ""
	keyData.updateTime = options.keyReleaseTimeout.value
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Mouse

function widget:MousePress(x, y, button)
	mouseData.pressed = true
	mouseData.UpdateWindow(button)
	mouseData.updateTime = false
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local callins = {"KeyPress", "KeyRelease", "MousePress"}

local function Enable()
	if not mouseData then
		mouseData = InitializeMouseButtonControl("Mouse Display")
	end
	if not keyData then
		keyData = InitializeDisplayLabelControl("Key Display")
	end
	if not (mouseData and keyData) then
		widgetHandler:RemoveWidget()
		return
	end
	for _, callin in pairs(callins) do
		widgetHandler:UpdateCallIn(callin)
	end
end

local function Disable()
	if keyData then
		keyData.Dispose()
		keyData = nil
	end
	if mouseData then
		mouseData.Dispose()
		mouseData = nil
	end
	for _, callin in pairs(callins) do
		widgetHandler:RemoveCallIn(callin)
	end
end

options.enable.OnChange = function(self)
	if self.value then
		Enable()
	else
		Disable()
	end
end

function widget:Shutdown()
	Disable()
end
