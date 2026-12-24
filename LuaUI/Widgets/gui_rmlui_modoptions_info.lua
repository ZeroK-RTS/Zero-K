--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:GetInfo()
  return {
    name      = "RmlUi Custom Modoptions Info",
    desc      = "Display list of customized modoptions if available (RmlUi version of Chili Custom Modoptions Info)",
    author    = "xponen, Sparkezel",
    date      = "15 March 2014",
    license   = "GNU GPL, v2 or later",
    layer     = 1,
    enabled   = false,
    replaces  = "Chili Custom Modoptions Info",
  }
end
--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local RmlWindow = VFS.Include("LuaUI/Headers/rmlui/window.lua")
local options = VFS.Include("ModOptions.lua")

local displayExceptions = {
	mutespec = true,
	mutelobby = true,
	minspeed = true,
	maxspeed = true,
}

local forceHideModoptions = {
	hidemodoptionswindow = true
}

local IMAGE_EXPANDED = "LuaUI/Widgets/chili/Skins/Evolved/treeview_node_expanded.png"
local IMAGE_COLLAPSED = "LuaUI/Widgets/chili/Skins/Evolved/treeview_node_collapsed.png"

local window2, window3
local selectedNode

local function NewWindow(name, document, y, height)
	local window = RmlWindow.New(widget, {
		name = name,
		document = document,
		x = 50,
		y = y,
		width = 220,
		height = height,
		minWidth = 50,
		minHeight = 50,
		dockable = true,
		dockableSavePositionOnly = true,
		draggable = true,
		resizable = true,
	})
	if window then
		window:OnClick("close", function()
			window:Hide()
		end)
		window:Show()
	end
	return window
end

-- Adds texts[level] with the following texts inside it, closed.
local function AddNode(parentId, id, texts, level, isLast)
	local hasChildren = texts[level + 1]
	window2:AddElement(parentId, id, "node",
		(isLast and '' or '<div class="line"/>') ..
		'<div class="row" id="' .. id .. '-row"><div class="stem"/><div class="branch"/>' ..
		(hasChildren and '<div class="toggle" id="' .. id .. '-toggle"><texture id="' .. id .. '-image" src="' .. IMAGE_COLLAPSED .. '"/></div>' or '') ..
		RmlWindow.ToRml(texts[level], true) .. '</div><div class="children" id="' .. id .. '-children"/>')

	local function Select()
		if selectedNode then
			window2:SetClass(selectedNode, "zk-node-selected", false)
		end
		selectedNode = id .. "-row"
		window2:SetClass(selectedNode, "zk-node-selected", true)
	end
	window2:OnClick(id .. "-row", Select)
	if not selectedNode then
		Select()
	end

	if hasChildren then
		local expanded = false
		window2:OnClick(id .. "-toggle", function()
			expanded = not expanded
			window2:SetStyle(id .. "-children", "display", expanded and "block" or "none")
			window2:SetImage(id .. "-image", expanded and IMAGE_EXPANDED or IMAGE_COLLAPSED)
		end)
		AddNode(id .. "-children", id .. "-node", texts, level + 1, true)
	end
end

function widget:Initialize()
	-- ZK Mission Editor mission
	if VFS.FileExists("mission.lua") then
		widgetHandler:RemoveWidget()
		return
	end
	
	-- Chobby campaign mission
	if Spring.GetModOptions().singleplayercampaignbattleid then
		widgetHandler:RemoveWidget()
		return
	end

	if Spring.GetGameFrame() > 0 then
		widgetHandler:RemoveWidget() -- GameStart, which closes the windows, does not come again
		return
	end
	
	local displayWindow = false
	local forceHideWindow = false

	local optionsNotes = false
	local customizedModOptions = {}
	for i = 1, #options do
		local optType = options[i].type
		if optType == 'bool' or optType == 'number' or optType == 'string' or optType == 'list' then
			local keyName = options[i].key
			local defValue = options[i].def
			local value = Spring.GetModOptions()[keyName]
			if keyName == "option_notes" then
				optionsNotes = value
			end
			if optType == 'bool' then
				defValue = (defValue and 1) or 0
				value = tonumber(value) or defValue
			elseif optType == 'number' then
				value = tonumber(value) or defValue
			elseif optType == 'string' or optType == 'list' then
				defValue = defValue or ''
				value = value or defValue
			end
			if value and value ~= defValue then
				if not displayExceptions[keyName] then
					displayWindow = true
				end
				if forceHideModoptions[keyName] then
					forceHideWindow = true
				end
				customizedModOptions[#customizedModOptions + 1] = {options[i].name, "value: "..value, options[i].desc}
			end
		end
	end

	local autoHandicapValue = Spring.GetGameRulesParam("econ_mult_auto_value")
	--Spring.Echo("Widget_autoHandicapValue", autoHandicapValue)
	if autoHandicapValue then
		customizedModOptions[#customizedModOptions + 1] = {
			"Handicap Value: " .. math.round(autoHandicapValue * 100) .. "%",
			"value: " .. math.round(autoHandicapValue, 3),
			"The income multipler for the lower rated player.",
		}
	end

	if forceHideWindow or (not displayWindow) then
		widgetHandler:RemoveWidget()
		return
	end
	local vsx, vsy = Spring.GetViewGeometry()

	local height = math.min(180,vsy/2)

	window2 = NewWindow("active_modoptions_window", "LuaUI/Widgets/rmlui/modoptions_info.rml", vsy - 480, height)
	if not window2 then
		widgetHandler:RemoveWidget()
		return
	end
	for i = 1, #customizedModOptions do
		AddNode("tree", "node" .. i, customizedModOptions[i], 1, i == #customizedModOptions)
	end

	if optionsNotes then
		window3 = NewWindow("modoptions_notes_window", "LuaUI/Widgets/rmlui/modoptions_notes.rml", vsy - 480 - height*1.1, height)
		if window3 then
			window3:SetText("notes", (optionsNotes:gsub("\\n", "\n")), true)
		end
	end
end

function widget:GameStart()
	widgetHandler:RemoveWidget()
end
