--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:GetInfo()
	return {
		name      = "RmlUi Display Keys 2",
		desc      = "Displays the current key combination. (RmlUi port of Display Keys 2)",
		author    = "GoogleFrog",
		date      = "12 August 2015",
		license   = "GNU GPL, v2 or later",
		layer     = -10000,
		enabled   = false
	}
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

include("keysym.lua")

local MODEL_NAME = "zk_display_keys"

local rmlContext, document, dm

local model = {
	key_text = "",
	lmb_text = "",
	rmb_text = "",
	lmb = false,
	mmb = false,
	rmb = false,
}

local panelColor = {1,1,1,0.8}
local highlightColor = {1,0.7, 0, 1}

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

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local keyData, mouseData

local function DoDelayedUpdate(data, dt)
	if not data.updateTime then
		return
	end

	data.updateTime = data.updateTime - dt
	if data.updateTime > 0 then
		return
	end

	data.apply(data.updateData)
	data.updateTime = false
end

function widget:Update(dt)
	if mouseData.pressed then
		local x, y, lmb, mmb, rmb = Spring.GetMouseState()
		if not (lmb or mmb or rmb) then
			mouseData.pressed = false
			mouseData.updateData = false
			mouseData.updateTime = options.mouseReleaseTimeout.value
		end
	end

	DoDelayedUpdate(keyData, dt)
	DoDelayedUpdate(mouseData, dt)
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

	dm.key_text = keyText or ""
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
	dm.lmb = (button == 1)
	dm.mmb = (button == 2)
	dm.rmb = (button == 3)
	dm.lmb_text = (button == 1) and "Left" or ""
	dm.rmb_text = (button == 3) and "Right" or ""
	mouseData.updateTime = false
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local callins = {"Update", "KeyPress", "KeyRelease", "MousePress"}

local function Enable()
	local ok = true
	if not document then
		document = rmlContext:LoadDocument("LuaUI/Widgets/rmlui/display_keys.rml", widget)
		ok = document ~= nil
		if ok then
			document:Show()
		end
	end
	if ok then
		keyData = {
			pressedString = "",
			pressed = false,
			updateData = false,
			updateTime = false,
			apply = function(val)
				dm.key_text = val or ""
			end,
		}
		mouseData = {
			pressed = false,
			updateData = false,
			updateTime = false,
			apply = function(val)
				dm.lmb = false
				dm.mmb = false
				dm.rmb = false
				dm.lmb_text = ""
				dm.rmb_text = ""
			end,
		}
		for _, callin in pairs(callins) do
			widgetHandler:UpdateCallIn(callin)
		end
	end
end

local function Disable()
	keyData = nil
	mouseData = nil
	if document then
		document:Hide()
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
	if document then
		document:Close()
		document = nil
	end
	if rmlContext and dm then
		rmlContext:RemoveDataModel(MODEL_NAME)
		dm = nil
	end
end
