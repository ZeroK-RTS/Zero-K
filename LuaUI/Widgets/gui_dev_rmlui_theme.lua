function widget:GetInfo()
	return {
		name      = "RmlUi Theme Test",
		desc      = "Shows every control of the RmlUi theme next to the same control in Chili.",
		author    = "moss-orbit-9f339e",
		date      = "24 December 2026",
		license   = "GNU GPL, v2 or later",
		layer     = 0,
		enabled   = false,
	}
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Every entry is one control: position and size, the Chili class and its
-- parameters, and the same control in RML. {pos} becomes the id and the position;
-- {pos:x} adds the style x.

local DOCUMENT = "LuaUI/Widgets/rmlui/dev_theme.rml"
local GAP = 20

-- One line of text is centred by a line-height close to the height of the control.
local LINE_OFFSET = {
	Button = -1,
	Checkbox = -1,
	ComboBox = -1,
	EditBox = 0,
	TabBarItem = 0,
}

local pages = {}

local function Button(x, y, w, h, caption, class, params, rmlClass)
	params = params or {}
	params.classname = class
	params.caption = caption
	if h < 28 and class == "button" then
		rmlClass = "zk-low"
	end
	return {x, y, w, h, "Button", params, '<button class="zk-button ' .. (rmlClass or "") .. '" {pos}>' .. caption .. '</button>'}
end

local function ToRgba(color)
	return string.format("rgba(%d, %d, %d, %d)", color[1]*255, color[2]*255, color[3]*255, color[4]*255)
end

local function TintButton(x, y, w, h, caption, class, color, rmlClass)
	return {x, y, w, h, "Button", {classname = class, caption = caption, backgroundColor = color},
		'<div class="zk-button zk-tint ' .. rmlClass .. '" {pos}><div class="zk-tint-bk" style="image-color: ' .. ToRgba(color) .. ';"></div>' .. caption .. '</div>'}
end

local function Panel(x, y, w, h, class, rmlClass, params)
	params = params or {}
	params.classname = class
	return {x, y, w, h, "Panel", params, '<div class="' .. rmlClass .. '" {pos}></div>'}
end

local function Progress(x, y, w, h, value, color, caption, params, rmlClass, sizeProperty)
	params = params or {}
	params.value, params.color, params.caption = value, color, caption
	return {x, y, w, h, "Progressbar", params,
		'<div class="zk-progressbar ' .. (rmlClass or "") .. '" {pos}>' ..
		'<div class="zk-progressbar-fill" style="' .. (sizeProperty or "width") .. ': ' .. value .. '%; image-color: ' .. ToRgba(color) .. ';"></div>' ..
		'<div class="zk-progressbar-caption" style="line-height: ' .. (h - 1) .. 'dp;">' .. caption .. '</div></div>'}
end

local function Label(x, y, w, h, size)
	return {x, y, w, h, "Label", {caption = "Label " .. size .. " Metal: +12.3", fontSize = size, autosize = false, valign = "center"},
		'<div class="zk-label" {pos:font-size: ' .. size .. 'dp; line-height: ' .. (h + math.floor(size/6)) .. 'dp;}>Label ' .. size .. ' Metal: +12.3</div>'}
end

local LONG_TEXT = "Several lines of text that wrap at the same width in both versions, to compare the line height and the width of the letters."

pages[1] = {width = 640, height = 560, items = {
	Button(15, 15, 130, 30, "Button", "button"),
	Button(15, 50, 130, 30, "Tiny", "button_tiny", nil, "zk-button-tiny"),
	Button(15, 85, 130, 30, "Overlay", "overlay_button", nil, "zk-button-overlay"),
	Button(15, 120, 130, 30, "Overlay tiny", "overlay_button_tiny", nil, "zk-button-overlay-tiny"),
	Button(15, 155, 130, 30, "Square", "button_square", nil, "zk-button-square"),
	Button(15, 190, 130, 30, "Tab", "button_tab", nil, "zk-button-tab"),
	Button(15, 225, 130, 30, "Highlight", "button_highlight", nil, "zk-button-highlight"),
	Button(15, 260, 130, 30, "Action", "action_button", nil, "zk-button-action"),
	Button(15, 295, 130, 30, "Option", "option_button", nil, "zk-button-option"),
	Button(15, 330, 130, 30, "Negative", "negative_button", nil, "zk-button-negative"),
	Button(15, 365, 130, 30, "Disabled kind", "button_disabled", nil, "zk-button-disabled"),
	Button(15, 400, 130, 30, "Selected", "button", {state = {selected = true, enabled = true}}, "zk-selected"),
	Button(15, 435, 130, 30, "Disabled", "button", {state = {enabled = false}}, "zk-disabled"),
	TintButton(15, 470, 130, 30, "Green tint", "button", {0.2, 0.7, 0.2, 0.95}, ""),
	TintButton(15, 505, 130, 30, "Dark tint", "overlay_button_tiny", {0.05, 0.05, 0.05, 0.7}, "zk-button-overlay-tiny"),

	Button(160, 15, 60, 18, "18", "button"),
	Button(160, 38, 60, 20, "20", "button"),
	Button(160, 63, 60, 24, "24", "button"),
	Button(160, 92, 60, 40, "40", "button"),
	Button(160, 137, 60, 60, "60", "button"),
	Button(160, 202, 30, 30, "30", "button"),
	Button(195, 202, 20, 20, "x", "button"),
	Button(160, 237, 60, 20, "tiny", "button_tiny", nil, "zk-button-tiny"),
	Button(160, 262, 20, 20, "x", "button_tiny", nil, "zk-button-tiny"),
	Button(185, 262, 40, 40, "40", "button_tiny", nil, "zk-button-tiny"),

	{240, 15, 180, 18, "Checkbox", {caption = "Checked", checked = true},
		'<label class="zk-checkbox" {pos}><input type="checkbox" checked=""/>Checked</label>'},
	{240, 38, 180, 18, "Checkbox", {caption = "Unchecked", checked = false},
		'<label class="zk-checkbox" {pos}><input type="checkbox"/>Unchecked</label>'},
	{240, 61, 180, 18, "Checkbox", {caption = "Box on the left", checked = true, boxalign = "left"},
		'<label class="zk-checkbox zk-checkbox-left" {pos}><input type="checkbox" checked=""/>Box on the left</label>'},
	{240, 84, 180, 18, "Checkbox", {caption = "Radio", checked = true, round = true},
		'<label class="zk-checkbox" {pos}><input type="radio" name="dev" value="1" checked=""/>Radio</label>'},
	{240, 107, 180, 18, "Checkbox", {caption = "Radio off", checked = false, round = true},
		'<label class="zk-checkbox" {pos}><input type="radio" name="dev" value="2"/>Radio off</label>'},

	{240, 135, 180, 20, "Trackbar", {min = 0, max = 100, value = 0}, '<input type="range" min="0" max="100" value="0" {pos}/>'},
	{240, 160, 180, 20, "Trackbar", {min = 0, max = 100, value = 40}, '<input type="range" min="0" max="100" value="40" {pos}/>'},
	{240, 185, 180, 20, "Trackbar", {min = 0, max = 100, value = 100}, '<input type="range" min="0" max="100" value="100" {pos}/>'},

	{240, 215, 180, 20, "EditBox", {text = "Some text"}, '<input type="text" value="Some text" {pos}/>'},
	{240, 240, 180, 24, "EditBox", {text = "", hint = "Hint"}, '<input type="text" placeholder="Hint" {pos}/>'},
	{240, 270, 180, 22, "ComboBox", {items = {"First", "Second", "Third"}, selected = 2},
		'<select {pos}><option value="1">First</option><option value="2" selected="">Second</option><option value="3">Third</option></select>'},
	{240, 297, 180, 30, "ComboBox", {items = {"First", "Second", "Third"}, selected = 1},
		'<select {pos}><option value="1" selected="">First</option><option value="2">Second</option><option value="3">Third</option></select>'},

	Progress(240, 335, 180, 16, 60, {0.2, 0.9, 0.3, 1}, "60%"),
	Progress(240, 356, 180, 20, 100, {1, 0.7, 0.1, 1}, "Full"),
	Progress(240, 381, 180, 24, 8, {1, 0.1, 0.1, 1}, "Low"),
	Progress(240, 410, 180, 20, 50, {0.3, 0.5, 1, 0.6}, "Half transparent"),
	Progress(240, 435, 180, 10, 70, {0.2, 0.9, 0.3, 1}, "", {noSkin = true, fillPadding = {0, 0, 0, 0}}, "zk-progressbar-plain"),
	Progress(160, 310, 60, 7, 80, {0, 0.8, 0, 1}, "", {minHeight = 7}, "zk-low"),
	Progress(160, 325, 60, 10, 60, {0, 0.8, 0, 1}, "", nil, "zk-low"),
	Progress(160, 340, 45, 20, 20, {1, 0.1, 0.1, 1}, ""),
	Button(160, 365, 44, 30, "44", "button"),
	Progress(435, 335, 20, 95, 60, {0.2, 0.9, 0.3, 1}, "", {orientation = "vertical"}, "zk-progressbar-vertical", "height"),

	{240, 452, 180, 10, "Line", {}, '<div class="zk-line" {pos}></div>'},
	{435, 440, 10, 95, "Line", {style = "vertical"}, '<div class="zk-line-vertical" {pos}></div>'},

	{240, 470, 180, 65, "TextBox", {text = LONG_TEXT, autoHeight = false}, '<div class="zk-text" {pos}>' .. LONG_TEXT .. '</div>'},

	Label(435, 15, 190, 20, 11),
	Label(435, 40, 190, 20, 13),
	Label(435, 65, 190, 20, 14),
	Label(435, 90, 190, 20, 16),
	Label(435, 115, 190, 24, 18),
	Label(435, 145, 190, 30, 24),

	{435, 185, 190, 140, "ScrollPanel", {children = {{0, 0, 160, 300, "Label", {caption = "Tall content", valign = "top", autosize = false}}}},
		'<div class="zk-scrollpanel" {pos}><div style="height: 300dp;">Tall content</div></div>'},
	{470, 335, 155, 90, "ScrollPanel", {backgroundColor = {0, 0, 0, 0}, borderColor = {0, 0, 0, 0}, padding = {0, 0, 0, 0},
		children = {{0, 0, 300, 200, "Label", {caption = "Plain, both bars", valign = "top", autosize = false}}}},
		'<div class="zk-scroll" {pos}><div style="width: 300dp; height: 200dp;">Plain, both bars</div></div>'},

	{470, 440, 71, 24, "TabBarItem", {caption = "Tab"}, '<div class="zk-tab" {pos}>Tab</div>'},
	{545, 440, 71, 24, "TabBarItem", {caption = "Selected", state = {selected = true, enabled = true}}, '<div class="zk-tab zk-selected" {pos}>Selected</div>'},

	{15, 540, 130, 13, "Label", {caption = "Label autosize"}, '<div class="zk-label" {pos:line-height: 1;}>Label autosize</div>'},

	Panel(470, 475, 70, 60, "panel", "zk-panel"),
	Panel(550, 475, 70, 60, "panel_internal", "zk-panel-internal"),
}}

pages[2] = {width = 900, height = 860, items = {
	Panel(10, 10, 430, 180, "main_window", "zk-main-window"),
	Panel(450, 10, 200, 200, "main_window_tall", "zk-main-window-tall"),
	Panel(660, 10, 230, 100, "main_window_small", "zk-main-window-small"),
	Panel(10, 200, 160, 140, "main_window_small_tall", "zk-main-window-small-tall"),
	Panel(180, 200, 250, 70, "main_window_small_flat", "zk-main-window-small-flat"),
	Panel(180, 280, 250, 62, "main_window_small_very_flat", "zk-main-window-small-very-flat"),
	Panel(660, 120, 100, 90, "panel_button", "zk-panel-button"),
	Panel(770, 120, 100, 90, "panel_button_rounded", "zk-panel-button-rounded"),
	Panel(450, 220, 100, 60, "panelSmall", "zk-panel-small"),
	Panel(10, 350, 90, 90, "panel_0100", "zk-panel-0100"),
	Panel(110, 350, 260, 90, "panel_0110", "zk-panel-0110"),
	Panel(380, 350, 260, 90, "panel_1100", "zk-panel-1100"),
	Panel(10, 450, 440, 80, "panel_0120", "zk-panel-0120"),
	Panel(455, 450, 440, 80, "panel_2100", "zk-panel-2100"),
	Panel(10, 540, 440, 60, "panel_1011", "zk-panel-1011"),
	Panel(455, 540, 200, 60, "panel_2011", "zk-panel-2011"),
	Panel(665, 540, 200, 60, "panel_1021", "zk-panel-1021"),
	Panel(10, 610, 300, 40, "panel_0011_small", "zk-panel-0011-small"),
	Panel(320, 610, 300, 40, "panel_1001_small", "zk-panel-1001-small"),
	Panel(630, 610, 250, 40, "panel_0001_small", "zk-panel-0001-small"),
	Panel(10, 660, 120, 90, "panel_0110_small", "zk-panel-0110-small"),
	Panel(140, 660, 120, 90, "panel_1100_small", "zk-panel-1100-small"),
	Panel(270, 660, 300, 90, "panel_0120_small", "zk-panel-0120-small"),
	Panel(580, 660, 300, 90, "panel_2100_small", "zk-panel-2100-small"),
	Panel(10, 760, 260, 90, "panel_0110_large", "zk-panel-0110-large"),
	Panel(280, 760, 260, 90, "panel_1100_large", "zk-panel-1100-large"),
	{560, 760, 200, 90, "Window", {draggable = false, resizable = true},
		'<div class="zk-window" {pos}><div class="zk-window-resize" style="display: block;"></div></div>'},
}}

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local page = 1
local state = "live"
local chiliWindow, document
local chiliControls = {}

local function CreateChiliControl(item, parent)
	local params = Spring.Utilities.CopyTable(item[6], true)
	params.parent = parent
	params.x, params.y, params.width, params.height = item[1], item[2], item[3], item[4]
	local children = params.children
	params.children = nil
	local control = WG.Chili[item[5]]:New(params)
	if children then
		for i = 1, #children do
			CreateChiliControl(children[i], control)
		end
	end
	return control
end

local function CreateChiliSide(x, y)
	local data = pages[page]
	chiliWindow = WG.Chili.Window:New{
		parent = WG.Chili.Screen0,
		x = x, y = y, width = data.width, height = data.height,
		padding = {0, 0, 0, 0},
		resizable = false,
	}
	for i = 1, #data.items do
		local control = CreateChiliControl(data.items[i], chiliWindow)
		if state ~= "live" and control.classname ~= "progressbar" then
			control.state.hovered = (state == "hover")
			control.state.pressed = (state == "pressed")
			control:Invalidate()
		end
		chiliControls[i] = control
	end
end

local function CreateRmlSide(x, y)
	local data = pages[page]
	local context = RmlUi.GetContext("shared")
	context.dp_ratio = WG.uiScale or 1
	document = context:LoadDocument(DOCUMENT, widget)
	if not document then
		return
	end
	local rml = {}
	for i = 1, #data.items do
		local item = data.items[i]
		local style = string.format("left: %ddp; top: %ddp; width: %ddp; height: %ddp;", item[1], item[2], item[3], item[4])
		local lineOffset = LINE_OFFSET[item[5]]
		if lineOffset then
			style = style .. " line-height: " .. (item[4] + lineOffset) .. "dp;"
		end
		rml[i] = item[7]:gsub("{pos:?([^}]*)}", function(extra)
			return 'id="item' .. i .. '" style="' .. style .. extra .. '"'
		end)
	end
	document:GetElementById("items").inner_rml = table.concat(rml, "\n")
	local style = document.style
	style.left, style.top = x .. "dp", y .. "dp"
	style.width, style.height = data.width .. "dp", data.height .. "dp"
	document:Show(RmlUi.RmlModalFlag.None, RmlUi.RmlFocusFlag.None)
	if state ~= "live" then
		for i = 1, #data.items do
			document:GetElementById("item" .. i):SetPseudoClass(state == "hover" and "hover" or "active", true)
		end
	end
end

local function RemoveBoth()
	if chiliWindow then
		chiliWindow:Dispose()
		chiliWindow = nil
	end
	if document then
		document:Close()
		document = nil
	end
	chiliControls = {}
end

-- side is "chili", "rml" or nil for both next to each other.
local function Show(newPage, newState, side, x, y)
	RemoveBoth()
	page, state = newPage, newState
	x, y = x or GAP, y or GAP
	if side ~= "rml" then
		CreateChiliSide(x, y)
	end
	if side ~= "chili" then
		CreateRmlSide(side and x or (x + pages[page].width + GAP), y)
	end
end

local function Reload()
	Show(page, state)
end

options_path = "Settings/Toolbox/RmlUi Theme Test"
options_order = {"page", "state"}
options = {
	page = {
		name = "Page",
		type = "radioButton",
		value = "1",
		items = {
			{key = "1", name = "Controls"},
			{key = "2", name = "Windows and panels"},
		},
		OnChange = function(self)
			page = tonumber(self.value)
			if chiliWindow then
				Reload()
			end
		end,
	},
	state = {
		name = "State",
		type = "radioButton",
		value = "live",
		items = {
			{key = "live", name = "Live"},
			{key = "hover", name = "Everything hovered"},
			{key = "pressed", name = "Everything pressed"},
		},
		OnChange = function(self)
			state = self.value
			if chiliWindow then
				Reload()
			end
		end,
	},
}

function widget:Initialize()
	if not (RmlUi and WG.Chili) then
		widgetHandler:RemoveWidget()
		return
	end
	WG.RmlUiThemeTest = {
		Show = Show,
		Remove = RemoveBoth,
		pages = pages,
		GetDocument = function() return document end,
		GetChiliControls = function() return chiliControls end,
	}
	Reload()
end

function widget:ViewResize()
	if chiliWindow then
		Reload()
	end
end

function widget:Shutdown()
	RemoveBoth()
	WG.RmlUiThemeTest = nil
end
