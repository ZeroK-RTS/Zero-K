function widget:GetInfo()
  return {
    name      = "RmlUi Widget Selector", --needs epic menu to dynamically update widget checkbox colors.
    desc      = "v1.013 Widget Selector (RmlUi version of Chili Widget Selector)",
    author    = "CarRepairer, moss-orbit-9f339e",
    date      = "2012-01-11", --2013-06-11 (add crude filter/search capability)
    license   = "GNU GPL, v2 or later",
    layer     = -100000,
    handler   = true,
    enabled   = false,
    replaces  = "Chili Widget Selector",
  }
end

local RmlWindow = VFS.Include("LuaUI/Headers/rmlui/window.lua")

function MakeWidgetList() end
function KillWidgetList() end
local window

options_path = 'Settings/Misc'
options =
{
	widgetlist_2 = {
		name = 'Widget List',
		type = 'button',
		--hotkey = {key='f11', mod='A'}, -- In zk_keys.lua
		advanced = true,
		OnChange = function(self)
			if window.visible then
				KillWidgetList()
			else
				MakeWidgetList()
			end
		end
	}
}


--------------------------------------------------------------------------------

local widget_categorize = true
local filterUserInsertedTerm = "" --the term used to filter down the list of widget

--------------------------------------------------------------------------------
--For widget list
local USERLOCAL = "User local"

local widget_checks = {} --ids of the rows by widget name
local green = {0,1,0,1}
local orange =  {1,0.5,0,1}
local gray =  {0.7,0.7,0.7,1}
local groupDescs = {
	api     = "For Developers",
	camera  = "Camera",
	cmd     = "Commands",
	dbg     = "For Developers",
	gfx     = "Effects",
	gui     = "GUI",
	hook    = "Commands",
	ico     = "GUI",
	init    = "Initialization",
	map		= "Map",
	minimap = "Minimap",
	mission	= "Mission",
	snd     = "Sound",
	test    = "For Developers",
	unit    = "Units",
	ungrouped    = "Ungrouped",
	userlocal    = USERLOCAL,
}
----------------------------------------------------------------

local function SetChecked(id, checked)
	local box = window:GetElement(id)
	if checked then
		box:SetAttribute("checked", "")
	else
		box:RemoveAttribute("checked")
	end
end

-- returns whether widget is enabled
local function WidgetEnabled(wname)
	local order = widgetHandler.orderList[wname]
	return order and (order > 0)
end

local function WidgetEnabledAndActive(wname)
	if not WidgetEnabled(wname) then
		return false
	end
	local wdata = widgetHandler.knownWidgets[wname]
	return wdata and wdata.active
end

-- The RmlUi version of a panel has no entry of its own while it is used in place of the original.
local function GetActiveName(name)
	return (WG.GetActiveWidgetName and WG.GetActiveWidgetName(name)) or name
end

-- Update colors for labels of widget checkboxes in widgetlist window
local function checkWidget(widget)
	local name = (type(widget) == 'string') and widget or widget.whInfo.name
	local known = widgetHandler.knownWidgets[name]
	name = known and known.replaces or name
	
	local wcheck = widget_checks[name]
	if wcheck then
		local wdata = widgetHandler.knownWidgets[GetActiveName(name)]
		local hilite_color = (wdata.active and green) or (WidgetEnabled(name) and orange) or gray
		window:SetStyle(wcheck, "color", RmlWindow.ToColor(hilite_color))
	end
end

-- Hide widgetlist window
KillWidgetList = function()
	window:Hide()
	filterUserInsertedTerm = ""
end

-- Make widgetlist window
MakeWidgetList = function()

	widget_checks = {}

	local rows = {}
	local listed = {}
	local widgets_cats = {}
	
	for name,data in pairs(widgetHandler.knownWidgets) do
		if not data.alwaysStart and not widgetHandler:IsRmlUiVersion(name) then
			data.basename = data.basename or ''
			data.desc = data.desc or '' --become NIL if zipfile/archive corrupted
			local _, _, category = string.find(data.basename, "([^_]*)")

			local lowercase_name = name:lower()
			local lowercase_category = category:lower()
			local lowercase_desc = data.desc:lower()
			
			if filterUserInsertedTerm == "" or
			lowercase_name:find(filterUserInsertedTerm, 1, true) or
			lowercase_desc:find(filterUserInsertedTerm, 1, true) or
			lowercase_category:find(filterUserInsertedTerm, 1, true)
			then
			
				if not data.fromZip then
					category = 'userlocal'
				elseif not groupDescs[category] or not widget_categorize then
					category = 'ungrouped'
				end

				local catdesc = groupDescs[category]
				widgets_cats[catdesc] = widgets_cats[catdesc] or {}

				widgets_cats[catdesc][#(widgets_cats[catdesc])+1] = {
					catname      = catdesc,
					name         = name,
					active       = data.active,
					desc         = data.desc,
				}
			end
		end
	end
	
	local widgets_cats_i = {}
	for catdesc, catwidgets in pairs(widgets_cats) do
		widgets_cats_i[#widgets_cats_i + 1] = {catdesc, catwidgets}
	end
	
	--Sort widget categories
	table.sort(widgets_cats_i, function(t1,t2)
		return (t1[1] == USERLOCAL) or (t2[1] ~= USERLOCAL and t1[1] < t2[1])
	end)
	
	for _, data in ipairs(widgets_cats_i) do
		local catdesc = data[1]
		local catwidgets = data[2]
	
		--Sort widget names within this category
		table.sort(catwidgets, function(t1,t2)
			return t1.name < t2.name
		end)
		rows[#rows + 1] = '<div class="header">- ' .. RmlWindow.Escape(catdesc) .. ' -</div>'
		
		for _, wdata in ipairs(catwidgets) do
			local id = "list-" .. #rows
			listed[#listed + 1] = wdata
			widget_checks[wdata.name] = id
			rows[#rows + 1] = '<div class="zk-checkbox" id="' .. id .. '">' .. RmlWindow.Escape(wdata.name)
				.. '<input type="checkbox" id="' .. id .. '-box"' .. (WidgetEnabled(wdata.name) and ' checked=""' or '') .. '/></div>'
		end
	end
	if #listed == 0 then
		rows[1] = '<div class="empty">' .. RmlWindow.Escape('- no match for "' .. filterUserInsertedTerm .. '" -') .. '</div>'
	end
	
	window:SetRml("list", table.concat(rows))
	window:GetElement("scroll").scroll_top = 0
	
	for _, wdata in ipairs(listed) do
		local id = widget_checks[wdata.name]
		local checked = WidgetEnabled(wdata.name)
		window:SetTooltip(id, tostring(wdata.desc))
		window:OnClick(id, function()
			checked = not checked
			SetChecked(id .. "-box", checked)
			widgetHandler:ToggleWidget(GetActiveName(wdata.name))
		end)
		checkWidget(wdata.name) --sets color of label for this widget checkbox
	end
	
	local hotkey = WG.crude.GetHotkey("epic_chili_widget_selector_widgetlist_2")
	if hotkey and hotkey ~= "" then
		hotkey = " (" .. hotkey .. ")"
	else
		hotkey = ''
	end
	window:SetText("title", 'Widget List' .. hotkey)
	SetChecked("categorize-box", widget_categorize)
	window:Show()
end


function widget:Initialize()
	local scrW, scrH = Spring.GetViewGeometry()
	window = RmlWindow.New(widget, {
		name = "widgetlist",
		document = "LuaUI/Widgets/rmlui/widgetselector.rml",
		x = (scrW - 200)/2,
		y = (scrH - 300)/2,
		width = 300,
		height = 400,
		minWidth = 300,
		minHeight = 400,
		dockable = false,
		draggable = true,
		resizable = true,
	})
	if not window then
		widgetHandler:RemoveWidget(widget)
		return
	end
	
	window:OnClick("categorize", function()
		widget_categorize = not widget_categorize
		KillWidgetList()
		MakeWidgetList()
	end)
	window:OnClick("search", function()
		Spring.SendCommands("chat","PasteText /search:")
	end)
	window:OnClick("close", KillWidgetList)
	
	Spring.SendCommands({
		"unbindkeyset f11"
	})
	
	WG.WidgetEnabledAndActive = WidgetEnabledAndActive
	WG.cws_checkWidget = checkWidget
end


function widget:Shutdown()
	widget_checks = {}
	  -- restore key binds
  Spring.SendCommands({
    "bind f11  luaui selector"
  })
end

function widget:TextCommand(command)
	if window and window.visible and command:sub(1,7) == "search:" then
		filterUserInsertedTerm = command:sub(8)
		filterUserInsertedTerm = filterUserInsertedTerm:lower() --Reference: http://lua-users.org/wiki/StringLibraryTutorial
		Spring.Echo("Widget Selector: filtering \"" .. filterUserInsertedTerm.."\"")
		MakeWidgetList()
		return true
	end
	return false
end
