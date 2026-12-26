function widget:GetInfo()
  return {
    name      = "Chili Widget Selector", --needs epic menu to dynamically update widget checkbox colors.
    desc      = "v1.013 Chili Widget Selector",
    author    = "CarRepairer",
    date      = "2012-01-11", --2013-06-11 (add crude filter/search capability)
    license   = "GNU GPL, v2 or later",
    layer     = -100000,
    handler   = true,
    enabled   = true,
    alwaysStart = true,
  }
end

function MakeWidgetList() end
function KillWidgetList() end
local window_widgetlist

options_path = 'Settings/Misc'
options =
{
	widgetlist_2 = {
		name = 'Widget List',
		type = 'button',
		--hotkey = {key='f11', mod='A'}, -- In zk_keys.lua
		advanced = true,
		OnChange = function(self)
			if window_widgetlist then
				KillWidgetList()
			elseif not window_widgetlist then
				MakeWidgetList()
			end
		end
	}
}


--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local echo = Spring.Echo

--------------------------------------------------------------------------------
-- Config file data
--------------------------------------------------------------------------------

local file = LUAUI_DIRNAME .. "Configs/epicmenu_conf.lua"
local confdata = VFS.Include(file, nil, VFS.ZIP)
local color = confdata.color


-- Chili control classes
local Chili
local Button
local Label
local Colorbars
local Checkbox
local Window
local ScrollPanel
local StackPanel
local LayoutPanel
local Grid
local Trackbar
local TextBox
local Image
local Progressbar
local Colorbars
local screen0

--------------------------------------------------------------------------------
-- Global chili controls


local widget_categorize = true
local filterUserInsertedTerm = "" --the term used to filter down the list of widget

--------------------------------------------------------------------------------
-- Misc
local B_HEIGHT = 26
local C_HEIGHT = 16

local scrH, scrW = 0,0

local window_w
local window_h
local window_x
local window_y


--------------------------------------------------------------------------------
--For widget list
local USERLOCAL = "User local"

local widget_checks = {}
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
--May not be needed with new chili functionality
local function AdjustWindow(window)
	local nx
	if (0 > window.x) then
		nx = 0
	elseif (window.x + window.width > screen0.width) then
		nx = screen0.width - window.width
	end

	local ny
	if (0 > window.y) then
		ny = 0
	elseif (window.y + window.height > screen0.height) then
		ny = screen0.height - window.height
	end

	if (nx or ny) then
		window:SetPos(nx,ny)
	end
end

-- Adding functions because of "handler=true"
local function AddAction(cmd, func, data, types)
	return widgetHandler.actionHandler:AddAction(widget, cmd, func, data, types)
end
local function RemoveAction(cmd, types)
	return widgetHandler.actionHandler:RemoveAction(widget, cmd, types)
end

-- returns whether widget is enabled
local function WidgetEnabled(wname)
	local order = widgetHandler.orderList[wname]
	return order and (order > 0)
end

function WG.WidgetEnabledAndActive(wname)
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
		wcheck.font:SetColor(hilite_color)
	end
end

WG.cws_checkWidget = function() end --function is declared in widget:Initialized()

-- Kill Widgetlist window
KillWidgetList = function()
	if window_widgetlist then
		window_x = window_widgetlist.x
		window_y = window_widgetlist.y
		
		window_h = window_widgetlist.clientHeight
		window_w = window_widgetlist.clientWidth
		
	end
	window_widgetlist:Dispose()
	window_widgetlist = nil
	filterUserInsertedTerm = ""
end

-- Make widgetlist window
MakeWidgetList = function()

	widget_checks = {}

	if window_widgetlist then
		window_widgetlist:Dispose()
	end

	local widget_children = {}
	local widgets_cats = {}
	local listIsEmpty = true
	
	
	local buttonWidth = window_w - 20
	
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
				listIsEmpty = false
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
		widget_children[#widget_children + 1] =
			Label:New{ caption = '- '.. catdesc ..' -', textColor = color.sub_header, align='center', }
		
		for _, wdata in ipairs(catwidgets) do
			local enabled = WidgetEnabled(wdata.name)
			
			--Add checkbox to table that is used to update checkbox label colors when widget becomes active/inactive
			widget_checks[wdata.name] = Checkbox:New{
					caption = wdata.name,
					checked = enabled,
					tooltip = tostring(wdata.desc),
					OnChange = {
						function(self)
							widgetHandler:ToggleWidget(GetActiveName(wdata.name))
						end,
					},
				}
			widget_children[#widget_children + 1] = widget_checks[wdata.name]
			checkWidget(wdata.name) --sets color of label for this widget checkbox
		end
	end
	if listIsEmpty then
		widget_children[1] =
			Label:New{ caption = "- no match for \"" .. filterUserInsertedTerm .."\" -", align='center', }
		widget_children[2] =
			Label:New{ caption = " ", align='center', }
	end
	
	local hotkey = WG.crude.GetHotkey("epic_chili_widget_selector_widgetlist_2")
	if hotkey and hotkey ~= "" then
		hotkey = " (" .. hotkey .. ")"
	else
		hotkey = ''
	end
	
	window_widgetlist = Window:New{
		x = window_x,
		y = window_y,
		clientWidth  = window_w,
		clientHeight = window_h,
		classname = "main_window_small_tall",
		parent = screen0,
		backgroundColor = color.sub_bg,
		caption = 'Widget List' .. hotkey,
		minWidth = 300,
		minHeight = 400,
		
		children = {
			ScrollPanel:New{
				x=5,
				y=15,
				right=5,
				bottom = C_HEIGHT*2,
				
				children = {
					StackPanel:New{
						x=1,
						y=1,
						height = #widget_children*C_HEIGHT,
						right = 1,
						
						itemPadding = {1,1,1,1},
						itemMargin = {0,0,0,0},
						children = widget_children,
					},
				},
			},
			
			
			--Categorization checkbox
			Checkbox:New{
				caption = 'Categorize',
				tooltip = 'List widgets by category',
				OnClick = { function() widget_categorize = not widget_categorize end, KillWidgetList, MakeWidgetList },
				textColor=color.sub_fg,
				checked = widget_categorize,
				
				x = 5,
				width = '30%',
				height= C_HEIGHT,
				bottom=4,
			},
			
			--Search button
			Button:New{
				caption = 'Search',
				OnClick = { function() Spring.SendCommands("chat","PasteText /search:") end },
				--backgroundColor=color.sub_close_bg,
				--textColor=color.sub_close_fg,
				--classname = "navigation_button",
				
				x = '33%',
				bottom=4,
				width='30%',
				height=B_HEIGHT,
			},
			
			--Close button
			Button:New{
				caption = 'Close',
				OnClick = { KillWidgetList },
				--backgroundColor=color.sub_close_bg,
				--textColor=color.sub_close_fg,
				--classname = "navigation_button",
				
				x = '66%',
				bottom=4,
				width='30%',
				height=B_HEIGHT,
			},

		},
	}
	AdjustWindow(window_widgetlist)
end


function widget:Initialize()
	if (not WG.Chili) then
		widgetHandler:RemoveWidget(widget)
		return
	end
	-- setup Chili
	Chili = WG.Chili
	Button = Chili.Button
	Label = Chili.Label
	Colorbars = Chili.Colorbars
	Checkbox = Chili.Checkbox
	Window = Chili.Window
	ScrollPanel = Chili.ScrollPanel
	StackPanel = Chili.StackPanel
	LayoutPanel = Chili.LayoutPanel
	Grid = Chili.Grid
	Trackbar = Chili.Trackbar
	TextBox = Chili.TextBox
	Image = Chili.Image
	Progressbar = Chili.Progressbar
	Colorbars = Chili.Colorbars
	screen0 = Chili.Screen0
	
	widget:ViewResize(Spring.GetViewGeometry())
	window_w = 200
	window_h = 300
	window_x = (scrW - window_w)/2
	window_y = (scrH - window_h)/2
	
	Spring.SendCommands({
		"unbindkeyset f11"
	})
	
	WG.cws_checkWidget = function(widget)
		checkWidget(widget)
	end
end

function widget:ViewResize(vsx, vsy)
	scrW = vsx
	scrH = vsy
end


function widget:Shutdown()
	  -- restore key binds
  Spring.SendCommands({
    "bind f11  luaui selector"
  })
end

function widget:TextCommand(command)
	if window_widgetlist and command:sub(1,7) == "search:" then
		filterUserInsertedTerm = command:sub(8)
		filterUserInsertedTerm = filterUserInsertedTerm:lower() --Reference: http://lua-users.org/wiki/StringLibraryTutorial
		Spring.Echo("Widget Selector: filtering \"" .. filterUserInsertedTerm.."\"")
		MakeWidgetList()
		return true
	end
	return false
end
