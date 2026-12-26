--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:GetInfo()
	return {
		name    = "RmlUi EPIC Menu",
		desc    = "Draws the windows of EPIC Menu with RmlUi. EPIC Menu has to be on, it keeps the options and hotkeys.",
		author  = "CarRepairer, Sparkezel",
		date    = "2025",
		license = "GNU GPL, v2 or later",
		layer   = -100000, -- after EPIC Menu, before the panels
		enabled = false,
	}
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local RmlWindow = VFS.Include("LuaUI/Headers/rmlui/window.lua")
local confdata = VFS.Include("LuaUI/Configs/epicmenu_conf.lua", nil, VFS.RAW_FIRST)
local languages = VFS.Include("LuaUI/Headers/languages.lua")

local ToRml, ToColor = RmlWindow.ToRml, RmlWindow.ToColor
local floor, ceil, max, min = math.floor, math.ceil, math.max, math.min

local IMAGE_DIR = "LuaUI/Images/"
local STEP_IMAGE = "LuaUI/Widgets/chili/Skins/Evolved/trackbar_step.png"

local MENU_WIDTH = 320
local BUTTON_WIDTH = 81
local TWO_ROWS_HEIGHT = 45
local MUSIC_VOLUME_DEFAULT = 0.25

local menu -- WG.EpicMenu
local settings, pathoptions

local bar, subWindow, flagWindow, keybindWindow, confirmWindow

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Sliders and colour bars. They follow the mouse while its button is down.

local MOUSE_EVENTS = 'onmousedown="widget:PressControl(element.id, event)" ondrag="widget:DragControl(event)" '
	.. 'ondragend="widget:ReleaseControl(event)" onmouseup="widget:ReleaseControl(event)"'

local controls = {} -- by element id
local pressed

local function FormatNumber(value, valueFormat)
	if valueFormat then
		return valueFormat:format(value)
	elseif value == 0 then
		return "0"
	end
	local size = math.abs(value)
	return ((size < 0.01 and "%.3f") or (size < 1 and "%.2f") or (size < 10 and "%.1f") or "%.0f"):format(value)
end

local function SetSliderValue(slider, value)
	value = floor(value/slider.step + 0.5)*slider.step
	value = max(min(slider.min, slider.max), min(value, max(slider.min, slider.max)))
	slider.value = value
	slider.window:SetStyle(slider.id .. "-thumb", "left", ("%.2f%%"):format(100*(value - slider.min)/(slider.max - slider.min)))
	if slider.tooltipFunction then
		slider.window:SetTooltip(slider.id, slider.tooltipFunction(slider, value))
	elseif not slider.tooltip then
		slider.window:SetTooltip(slider.id, "Current: " .. FormatNumber(value, slider.tooltip_format))
	end
end

local function MoveSlider(slider, x, width)
	local scale = slider.window.context.dp_ratio
	local position = max(0, min((x - 4*scale)/(width - 9*scale), 1))
	SetSliderValue(slider, slider.min + position*(slider.max - slider.min))
	if slider.OnMove then
		slider.OnMove(slider)
	end
end

local function ReleaseSlider(slider)
	if slider.OnRelease then
		slider.OnRelease(slider)
	end
end

local function SliderRml(id, slider)
	local rml = {'<div class="slider" id="', id, '" ' .. MOUSE_EVENTS .. '><div class="track">'}
	-- Marks for the steps when there are few of them.
	local steps = (slider.max - slider.min)/slider.step
	if steps < 20 then
		local trackWidth = MENU_WIDTH - 60
		local stepWidth = 1/steps
		for _, factor in ipairs({1, 2, 5, 10}) do
			if stepWidth*factor*trackWidth >= 20 or factor == 10 then
				stepWidth = stepWidth*factor
				break
			end
		end
		for i = 1, ceil(1/stepWidth - 0.001) - 1 do
			rml[#rml + 1] = ('<texture class="step" src="%s" style="left: %.2f%%;"/>'):format(STEP_IMAGE, 100*i*stepWidth)
		end
	end
	rml[#rml + 1] = '<div class="thumb" id="' .. id .. '-thumb"/></div></div>'
	return table.concat(rml)
end

-- Call this when the element exists.
local function AddSlider(window, id, slider)
	slider.window, slider.id = window, id
	slider.Move, slider.Release = MoveSlider, ReleaseSlider
	controls[id] = slider
	if slider.tooltip then
		window:SetTooltip(id, slider.tooltip)
	end
	SetSliderValue(slider, slider.value)
end

local COLOR_BAR = {"r", "g", "b", "a"}

local function DrawColorBars(bars)
	for i = 1, 4 do
		bars.window:SetStyle(bars.id .. "-" .. COLOR_BAR[i], "width", ("%.2f%%"):format(100*(bars.color[i] or 1)))
	end
	bars.window:SetStyle(bars.id .. "-preview", "background-color", ToColor(bars.color))
end

local function MoveColorBars(bars, x, width, y, height)
	local barsWidth = width - height - 4*bars.window.context.dp_ratio
	local position = 7*y/height
	if x <= barsWidth and position >= 0 and position < 7 and position%2 <= 1 then
		bars.color[floor(position/2) + 1] = max(0, min(x/barsWidth, 1))
		DrawColorBars(bars)
	end
end

local function ReleaseColorBars(bars, x, width, y, height)
	if x >= 0 and x <= width and y >= 0 and y <= height then
		bars.OnRelease(bars)
	end
end

-- The documents call these three.

function widget:PressControl(id, event)
	if event.parameters.button == 0 then
		pressed = controls[id]
		widget:DragControl(event)
	end
end

local function CallControl(control, name, event)
	local element = control.window:GetElement(control.id)
	control[name](control, event.parameters.mouse_x - element.absolute_left, element.offset_width,
		event.parameters.mouse_y - element.absolute_top, element.offset_height)
end

function widget:DragControl(event)
	if pressed then
		CallControl(pressed, "Move", event)
	end
end

function widget:ReleaseControl(event)
	-- dragend has no button
	if pressed and (event.parameters.button or 0) == 0 then
		local control = pressed
		pressed = nil
		CallControl(control, "Release", event)
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Menu bar

local clockShown = false

local gameTime = {
	caption = "",
	SetCaption = function(self, text)
		self.caption = text
		bar:SetText("gametime", text)
	end,
}
local clock = {
	caption = "",
	SetCaption = function(self, text)
		self.caption = text
		if clockShown then
			bar:SetText("clock", text)
		end
	end,
}

local function SetVolume(slider)
	WG.crude.SetMasterVolume(slider.value, true)
	if WG.ttsNotify then
		WG.ttsNotify()
	end
end

local function SetMusicVolume(slider)
	WG.crude.SetMusicVolume(slider.value, true)
end

local volumeSlider = {
	min = 0, max = 100, step = 1, value = 0,
	tooltip = "Volume",
	OnMove = SetVolume,
	SetValue = function(self, value)
		SetSliderValue(self, value)
		SetVolume(self)
	end,
}
local musicSlider = {
	min = 0, max = 1, step = 0.01, value = 0,
	tooltip = "Music",
	OnMove = SetMusicVolume,
	SetValue = function(self, value)
		SetSliderValue(self, value)
		SetMusicVolume(self)
	end,
}

local function GetFlagImage(lang)
	for i = 1, #languages do
		if languages[i].lang == lang then
			return IMAGE_DIR .. "flags/" .. languages[i].flag .. ".png"
		end
	end
end

local function HasLobby()
	return (Spring.GetMenuName and Spring.SendLuaMenuMsg and Spring.GetMenuName() or "") ~= ""
end

local function ClockRml(id, image, class)
	return ('<div class="%s"><texture src="%s"/><span id="%s"></span></div>'):format(class, IMAGE_DIR .. image, id)
end

local function BuildBar(width, height)
	local lobby = HasLobby()
	if lobby then
		Spring.SendLuaMenuMsg("disableLobbyButton")
	end
	local sliderWidth = ((width < 372 and width - 276) or 96) - 25

	local rml = {}
	local function Add(itemWidth, content)
		rml[#rml + 1] = ('<div class="item" style="width: %ddp;">%s</div>'):format(itemWidth, content)
	end
	local gameRml = ClockRml("gametime", "epicmenu/game.png", "clock yellow")
	local clockRml = ClockRml("clock", "clock.png", "clock")
	local volume, music = SliderRml("volume", volumeSlider), SliderRml("music", musicSlider)
	if height < TWO_ROWS_HEIGHT then
		if width > 435 then
			Add(62, clockRml)
		end
		Add(78, gameRml)
		Add(17, '<texture class="volume-icon" tooltip="Volume" src="LuaUI/Images/epicmenu/vol.png"/>')
		Add(sliderWidth, volume .. music)
	else
		Add(80, gameRml .. clockRml)
		Add(18, '<texture class="volume-icon" tooltip="Volume" src="LuaUI/Images/epicmenu/vol.png"/>'
			.. '<texture class="volume-icon" tooltip="Music" src="LuaUI/Images/epicmenu/vol_music.png"/>')
		Add(sliderWidth, volume .. music)
	end
	Add(16, '<texture id="flag" tooltip="Choose Language"/>')
	local buttonStyle = ("height: %ddp; line-height: %ddp;"):format(height - 9, height - 10)
	Add(BUTTON_WIDTH, '<button class="zk-button" id="menu" style="' .. buttonStyle .. '"></button>')
	if lobby then
		Add(BUTTON_WIDTH, '<button class="zk-button" id="lobby" style="' .. buttonStyle .. '"></button>')
	end
	bar:SetRml("content", table.concat(rml))
	bar:SetClass("content", "one-row", height < TWO_ROWS_HEIGHT)

	volumeSlider.value = Spring.GetConfigInt("snd_volmaster", 50)
	musicSlider.value = settings.config["epic_Settings/Audio_Music_Volume"] or MUSIC_VOLUME_DEFAULT
	AddSlider(bar, "volume", volumeSlider)
	AddSlider(bar, "music", musicSlider)

	clockShown = height >= TWO_ROWS_HEIGHT or width > 435
	gameTime:SetCaption(gameTime.caption)
	clock:SetCaption(clock.caption)
	bar:SetImage("flag", GetFlagImage(settings.lang))
	bar:SetText("menu", "Menu (\255\0\255\0" .. WG.crude.GetHotkey("crudesubmenu") .. "\008)")
	bar:OnClick("flag", menu.MakeFlags)
	bar:OnClick("menu", function() menu.ActionSubmenu(nil, '') end)
	if lobby then
		bar:SetText("lobby", "Lobby (\255\0\255\0" .. WG.crude.GetHotkey("viewlobby") .. "\008)")
		bar:OnClick("lobby", function() menu.ViewLobby() end)
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Rows of the settings window

local rows -- pieces of RML
local rowCount
local page = 0 -- counts the pages shown, an old row must not write to a new page
local afterRows -- functions to call when the rows exist

local function Add(...)
	for i = 1, select("#", ...) do
		rows[#rows + 1] = (select(i, ...))
	end
end

local function NewId()
	rowCount = rowCount + 1
	return "list-" .. rowCount
end

local function AfterRows(func)
	afterRows[#afterRows + 1] = func
end

local function OnClick(id, func, tooltip)
	AfterRows(function()
		subWindow:OnClick(id, func)
		subWindow:SetTooltip(id, tooltip)
	end)
end

local function SetTooltip(id, tooltip)
	AfterRows(function()
		subWindow:SetTooltip(id, tooltip)
	end)
end

local function ImageRml(file, class)
	return ('<texture class="%s" src="%s"/>'):format(class, RmlWindow.Escape(file))
end

local function LabelRml(text, class, id)
	return ('<div class="label %s"%s>%s</div>'):format(class, id and ' id="' .. id .. '"' or "", ToRml(text or ""))
end

-- Puts a button for the hotkey to the right of a control.
local function AddWithHotkey(control, path, option, noHotkey, class)
	if noHotkey then
		Add('<div class="row ', class, '">', control, '</div>')
		return
	end
	local id = NewId()
	local ownPage = page
	local hotkey = menu.GetHotkeyData(path, option)
	local function Width(text)
		return max(text:len()*10, 20)
	end
	Add('<div class="row hotkeyed ', class, '" id="', id, '-row" style="padding-right: ', Width(hotkey) + 2, 'dp;">', control,
		'<button class="zk-button hotkey" id="', id, '" style="width: ', Width(hotkey), 'dp;">', ToRml(hotkey), '</button></div>')
	OnClick(id, function()
		menu.ChangeHotkey(path, option, {
			SetCaption = function(_, text)
				if ownPage == page then
					subWindow:SetText(id, text)
					subWindow:SetStyle(id, "width", Width(text) .. "dp")
					subWindow:SetStyle(id .. "-row", "padding-right", Width(text) + 2 .. "dp")
				end
			end,
		})
	end, "Hotkey: " .. hotkey)
end

local function CheckboxRml(id, text, checked, class)
	return ('<div class="check %s%s" id="%s"><div class="box"/>%s</div>'):format(class or "", checked and " checked" or "", id, ToRml(text or ""))
end

local AddOption = {}

function AddOption.button(path, option, searching)
	local id = NewId()
	local disabled = option.DisableFunc and option.DisableFunc()
	local control = ('<button class="zk-button%s big" id="%s">%s<span class="caption">%s</span></button>'):format(
		disabled and " zk-button-disabled" or "", id,
		option.icon and ImageRml(option.icon, path == "" and "icon-root" or "icon") or "", ToRml(option.name))
	AddWithHotkey(control, path, option, option.isDirectoryButton or option.noHotkey, "")
	OnClick(id, function()
		if searching and option.isDirectoryButton then
			menu.ClearSearch()
		end
		option.OnChange()
	end, option.desc)
end

function AddOption.label(_, option, _, labelId)
	Add(LabelRml(option.value or option.name, "yellow", labelId))
end

function AddOption.iconlabel(_, option, _, labelId)
	local margin = option.margin or {0, 0, 0, 0}
	local marginTop = #rows > 0 and margin[2] or 0
	Add(('<div class="icon-label"%s style="margin: %ddp %ddp %ddp %ddp;">'):format(labelId and ' id="' .. labelId .. '"' or "", marginTop, margin[3], margin[4], margin[1]),
		ImageRml(option.icon, ""), LabelRml(option.value or option.name, "yellow"), '</div>')
end

function AddOption.text(_, option)
	Add(LabelRml(option.name, "yellow"), '<div class="text">', ToRml(option.value or "", true), '</div>')
end

function AddOption.bool(path, option)
	local id = NewId()
	local ownPage = page
	local checked = option.value or false
	-- Other widgets change these fields and call Invalidate.
	local checkbox = {
		checked = checked,
		state = {checked = checked},
		Invalidate = function(self)
			if ownPage == page and subWindow.document then
				subWindow:SetClass(id, "checked", self.state.checked)
			end
		end,
	}
	option.epic_reference = checkbox
	AddWithHotkey(CheckboxRml(id, option.name, checked), path, option, option.noHotkey, "bool")
	OnClick(id, function()
		checkbox.checked = not checkbox.checked
		checkbox.state.checked = checkbox.checked
		checkbox:Invalidate()
		option.OnChange(checkbox)
	end, option.desc)
end

local function GetIndex(list, value)
	local index = 1
	while list[index] < value and list[index + 1] do
		index = index + 1
	end
	return index
end

function AddOption.number(_, option)
	local id = NewId()
	local slider = {
		min = option.min or 0,
		max = option.max or 100,
		step = option.step or 1,
		value = (option.valuelist and GetIndex(option.valuelist, option.value)) or option.value or 50,
		tooltipFunction = option.tooltipFunction,
		tooltip_format = option.tooltip_format,
		[option.update_on_the_fly and "OnMove" or "OnRelease"] = option.OnChange,
	}
	Add('<div class="number">')
	if option.icon then
		Add(ImageRml(option.icon, "number-icon"), '<div class="number-name with-icon">', ToRml(option.name), '</div>')
	else
		Add('<div class="number-name" id="', id, '-name">', ToRml(option.name), '</div>')
		SetTooltip(id .. "-name", option.desc)
	end
	Add(SliderRml(id, slider), '</div>')
	AfterRows(function()
		AddSlider(subWindow, id, slider)
	end)
end

function AddOption.list(_, option)
	Add(LabelRml(option.name, "yellow"))
	for i = 1, #option.items do
		local item = option.items[i]
		item.value = item.key
		local id = NewId()
		Add('<div class="list-row"><button class="zk-button zk-low list-item" id="', id, '">', ToRml(item.name), '</button></div>')
		OnClick(id, function() option.OnChange(item) end, item.desc)
	end
end

function AddOption.iconButtonRow(_, option)
	local rowId = NewId()
	local ownPage = page
	Add('<div class="icon-row"><div class="number-name" id="', rowId, '">', ToRml(option.name), '</div>')
	SetTooltip(rowId, option.desc)

	local function PaintSelection()
		for i = 1, #option.items do
			local selected = option.items[i].value == option.value
			subWindow:SetClass(rowId .. "-" .. i, "zk-tint", selected)
			subWindow:SetClass(rowId .. "-" .. i, "zk-static", selected)
		end
	end
	local x = 0
	for i = 1, #option.items do
		local item = option.items[i]
		local id = rowId .. "-" .. i
		local width = item.icon and 40 or 62
		Add('<button class="zk-button choice" id="', id, '" style="left: ', x, 'dp; width: ', width, 'dp;"><div class="zk-tint-bk"/>',
			item.icon and ImageRml(item.icon, "") or ToRml(item.name), '</button>')
		x = x + width + 2
		OnClick(id, function()
			option.OnChange(item)
			if ownPage == page then
				PaintSelection()
			end
		end, item.desc or item.name)
	end
	Add('</div>')
	AfterRows(PaintSelection)
end

function AddOption.radioButton(path, option)
	Add('<div class="radio-title">', LabelRml(option.name, "yellow"), '</div>')
	for i = 1, #option.items do
		local item = option.items[i]
		local id = NewId()
		local control = CheckboxRml(id, item.name, option.value == item.value, "round")
		if item.icon then
			control = ImageRml(item.icon, "radio-icon") .. control
		end
		AddWithHotkey(control, path, item, option.noHotkey, item.icon and "radio with-icon" or "radio")
		OnClick(id, function() option.OnChange(item) end, item.desc)
	end
	Add('<div class="radio-end"/>')
end

function AddOption.colors(_, option)
	local id = NewId()
	Add(LabelRml(option.name, ""), '<div class="colors" id="', id, '" ' .. MOUSE_EVENTS .. '><div class="bars">')
	for i = 1, 4 do
		Add('<div class="bar ', COLOR_BAR[i], '" id="', id, '-', COLOR_BAR[i], '"/>')
	end
	Add('</div><div class="preview" id="', id, '-preview"/></div>')
	SetTooltip(id, option.desc)
	local bars = {
		window = subWindow,
		id = id,
		color = option.value or {1, 1, 1, 1},
		Move = MoveColorBars,
		Release = ReleaseColorBars,
		OnRelease = option.OnChange,
	}
	controls[id] = bars
	AfterRows(function()
		DrawColorBars(bars)
	end)
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Settings window

local function IsHidden(path, option)
	if option.hidden or (option.advanced and not settings.showAdvanced) then
		return true
	end
	if path == "" or option.everyMode or (not option.simpleMode) ~= settings.simpleSettingsMode then
		return false
	end
	for i = 1, #confdata.simpleModeFullDirectory do
		if path:find(confdata.simpleModeFullDirectory[i]) then
			return false
		end
	end
	return not (option.isDirectoryButton and confdata.simpleModeDirectory[option.name])
end

local function AddRows(path, searchedElement, messages, labelScroll)
	for i = 1, #messages do
		Add(LabelRml(messages[i].caption, "postit"))
	end
	local lastLocation = ""
	local scrollId
	for _, elem in ipairs(searchedElement or pathoptions[path]) do
		local location, option = elem[1], elem[2]
		if searchedElement and location ~= lastLocation then
			lastLocation = location
			local id = NewId()
			Add('<button class="zk-button zk-low zk-tint location" id="', id, '"><div class="zk-tint-bk"/>- Location: ', ToRml(location), '</button>')
			OnClick(id, function()
				menu.ClearSearch()
				menu.MakeSubWindow(location, false)
			end, location)
		end
		option.OnChange = option.OnChange or function() end
		option.desc = option.desc or ''
		if AddOption[option.type] and not IsHidden(path, option) then
			local labelId
			if labelScroll and not scrollId and (option.type == "label" or option.type == "iconlabel")
					and labelScroll == (option.value or option.name) then
				labelId = NewId()
				scrollId = labelId
			end
			AddOption[option.type](path, option, searchedElement, labelId)
		end
	end
	return scrollId
end

local function ShowSubWindow(path, parentPath, searchedElement, messages, labelScroll, keepScroll)
	local root = path == ""
	local list = subWindow:GetElement("list")
	local scrollTop = keepScroll and list.scroll_top or 0

	for id, control in pairs(controls) do
		if control.window == subWindow then
			controls[id] = nil
		end
	end
	if pressed and pressed.window == subWindow then
		pressed = nil
	end

	page = page + 1
	rows, rowCount, afterRows = {}, 0, {}
	local scrollId = AddRows(path, searchedElement, messages, labelScroll)
	subWindow:SetRml("list", table.concat(rows))
	for i = 1, #afterRows do
		afterRows[i]()
	end
	rows, afterRows = nil, nil

	subWindow:SetText("caption", (searchedElement and 'Searching in: "' .. path .. '..."') or (root and "INGAME MENU") or path)
	subWindow:SetClass("simple", "checked", settings.simpleSettingsMode)
	subWindow:OnClick("back", function()
		menu.KillSubWindow(not root)
		menu.ClearSearch()
		if not root then
			menu.MakeSubWindow(parentPath, false)
		end
	end)
	local resetSettings = not searchedElement and menu.HasSettingsToReset(path)
	subWindow:SetTooltip("reset", resetSettings
		and "Reset the settings and hotkeys within this submenu. Use 'Settings/Reset Settings' to reset all settings."
		or "Reset the hotkeys within this submenu.")
	subWindow:OnClick("reset", function()
		if resetSettings then
			menu.ResetWinSettings(path)
		end
		menu.ResetWinHotkeys(path)
		menu.RemakeEpicMenu()
	end)

	subWindow:SetPos(settings.sub_pos_x, floor(settings.sub_pos_y), not keepScroll and MENU_WIDTH or nil, floor(settings.subwindow_height))
	subWindow:SetVisibility(settings.show_crudemenu)
	subWindow.document:UpdateDocument()
	list.scroll_top = scrollId and subWindow:GetElement(scrollId).offset_top - 10*subWindow.context.dp_ratio or scrollTop
	return subWindow
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Small windows

-- The original centres them without their frame, which is 10 to the left and 6 above.
local function Center(window, height)
	window:SetPos(floor((window.screenWidth - window.width)/2) + 10, floor((window.screenHeight - (height or window.height))/2) + 6, nil, height)
end

local function ShowFlags()
	if not flagWindow.visible then
		flagWindow:SetPos(settings.sub_pos_x, settings.sub_pos_y)
		flagWindow:Show()
	end
end

local function ShowKeybindWindow()
	Center(keybindWindow)
	keybindWindow:Show()
	return keybindWindow
end

local function ShowConfirmWindow(text, height, OnYes, OnNo)
	confirmWindow:SetText("question", text)
	confirmWindow:OnClick("yes", OnYes)
	confirmWindow:OnClick("no", OnNo)
	Center(confirmWindow, height + 12)
	confirmWindow:Show()
	return confirmWindow
end

local function MakeFlagRows()
	local rml = {}
	for i = 1, #languages do
		local language = languages[i]
		rml[i] = ('<div class="language"><div class="flag" id="list-flag%d">%s</div><button class="zk-button zk-low" id="list-name%d"><div class="name">%s</div></button></div>'):format(
			i, ImageRml(GetFlagImage(language.lang), ""), i, ToRml(language.name))
	end
	flagWindow:SetRml("list", table.concat(rml))
	for i = 1, #languages do
		local function SetLanguage()
			menu.SetLang({lang = languages[i].lang})
		end
		flagWindow:OnClick("list-flag" .. i, SetLanguage)
		flagWindow:OnClick("list-name" .. i, SetLanguage)
	end
	flagWindow:OnClick("close", function() flagWindow:Hide() end)
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local function MakeWindows()
	bar = RmlWindow.New(widget, {
		name = "epicmenubar",
		document = "LuaUI/Widgets/rmlui/epicmenu_bar.rml",
		right = 0, y = 0, width = 380, height = 34,
		minWidth = 350, minHeight = 34,
		tweakDraggable = true, tweakResizable = true,
		OnResize = BuildBar,
	})
	subWindow = bar and RmlWindow.New(widget, {
		name = "epicmenu_settings",
		document = "LuaUI/Widgets/rmlui/epicmenu.rml",
		width = MENU_WIDTH, height = settings.subwindow_height,
		minWidth = 250, minHeight = 350,
		draggable = true, resizable = true, dockable = false,
	})
	flagWindow = subWindow and RmlWindow.New(widget, {
		name = "epicmenu_language",
		document = "LuaUI/Widgets/rmlui/epicmenu_language.rml",
		width = 190, height = 312,
		minWidth = 50, minHeight = 50,
		draggable = true, resizable = true, dockable = false,
	})
	keybindWindow = flagWindow and RmlWindow.New(widget, {
		name = "epicmenu_hotkey",
		document = "LuaUI/Widgets/rmlui/epicmenu_hotkey.rml",
		width = 320, height = 92,
		noClickThrough = true, dockable = false,
	})
	confirmWindow = keybindWindow and RmlWindow.New(widget, {
		name = "exitwindow_confirm",
		document = "LuaUI/Widgets/rmlui/epicmenu_confirm.rml",
		width = 340, height = 76,
		noClickThrough = true, dockable = false,
	})
	return confirmWindow
end

local function AttachToMenu()
	menu = WG.EpicMenu
	settings, pathoptions = menu.settings, menu.pathoptions
	BuildBar(bar.width, bar.height)
	menu.SetView({
		bar = bar,
		gameTime = gameTime,
		clock = clock,
		flag = {
			Invalidate = function()
				bar:SetImage("flag", GetFlagImage(settings.lang))
			end,
		},
		masterVolume = volumeSlider,
		musicVolume = musicSlider,
		ShowSubWindow = ShowSubWindow,
		ShowFlags = ShowFlags,
		ShowKeybindWindow = ShowKeybindWindow,
		ShowConfirmWindow = ShowConfirmWindow,
		SetBarSkin = function(class)
			bar:GetElement("background").class_name = "zk-" .. class:gsub("_", "-")
		end,
	})
end

function widget:Initialize()
	if not WG.EpicMenu then
		widgetHandler:RemoveWidget()
		return
	end
	settings = WG.EpicMenu.settings
	if not MakeWindows() then
		widgetHandler:RemoveWidget()
		return
	end

	MakeFlagRows()
	subWindow:OnClick("simple", function()
		settings.simpleSettingsMode = not settings.simpleSettingsMode
		menu.RemakeEpicMenu()
	end)
	subWindow:SetTooltip("simple", "Untick to expand the number of graphics and interface options.")
	subWindow:OnClick("search", function()
		Spring.SendCommands("chat", "PasteText /search:")
	end)
	subWindow:OnClick("close", function()
		menu.KillSubWindow()
		menu.ClearSearch()
	end)
	AttachToMenu()
end

function widget:Update()
	-- EPIC Menu was turned off and on again.
	if WG.EpicMenu and WG.EpicMenu ~= menu then
		AttachToMenu()
	end
end

function widget:Shutdown()
	if menu and WG.EpicMenu == menu then
		menu.SetView(nil)
	end
end
