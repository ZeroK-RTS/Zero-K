-------------------------------------------------------------------------------

function widget:GetInfo()
  return {
    name      = "RmlUi Core Selector",
    desc      = "Manage your boi, idle cons, and factories (RmlUi version of Chili Core Selector).",
    author    = "KingRaptor, GoogleFrog, Sparkezel",
    date      = "2011-6-2",
    license   = "GNU GPL, v2 or later",
    layer     = 1001,
    enabled   = false,
    replaces  = "Chili Core Selector",
  }
end

-------------------------------------------------------------------------------
-------------------------------------------------------------------------------

include("Widgets/COFCTools/ExportUtilities.lua")
VFS.Include("LuaRules/Configs/customcmds.h.lua")

Spring.Utilities = Spring.Utilities or {}
VFS.Include("LuaRules/Utilities/unitDefReplacements.lua")
local GetUnitCanBuild = Spring.Utilities.GetUnitCanBuild

local RmlWindow = VFS.Include("LuaUI/Headers/rmlui/window.lua")

-------------------------------------------------------------------------------
-------------------------------------------------------------------------------
local spGetUnitDefID      = Spring.GetUnitDefID
local spGetUnitHealth     = Spring.GetUnitHealth
local spGetFullBuildQueue = Spring.GetFullBuildQueue
local spGetMouseState     = Spring.GetMouseState
local spTraceScreenRay    = Spring.TraceScreenRay
local spGetUnitRulesParam = Spring.GetUnitRulesParam
local spGetUnitPosition   = Spring.GetUnitPosition

-------------------------------------------------------------------------------
-------------------------------------------------------------------------------

local DEFAULT_IDLE_OPACITY = 0.45
local BUTTON_COLOR = {0.15, 0.39, 0.45, 0.85}
local BUTTON_COLOR_FACTORY = {0.15, 0.39, 0.45, 0.85}
local BUTTON_COLOR_WARNING = {1, 0.2, 0.1, 1}
local BUTTON_COLOR_DISABLED = {0.2,0.2,0.2,1}
local buttonColorHighlight = {0.8, 0.8, 0.2, DEFAULT_IDLE_OPACITY}
local IMAGE_COLOR = {1, 1, 1, 1}
local IMAGE_COLOR_DISABLED = {0.3, 0.3, 0.3, 1}

local HOTKEY_FONT_SIZE = 12
local BOTTOM_RIGHT_FONT_SIZE = 14

local stateCommands = { -- FIXME: is there a better way of doing this?
  [CMD_WANT_CLOAK] = true, -- this is the only one that's really needed, since it can occur without user input (when a temporarily decloaked unit recloaks)
  [CMD.FIRE_STATE] = true,
  [CMD.MOVE_STATE] = true,
  [CMD_WANT_ONOFF] = true,
  [CMD.REPEAT] = true,
  [CMD.IDLEMODE] = true,
}
--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local window, mainBackground

local echo = Spring.Echo

-- list and interface vars
local buttonList

local factoryList = {}
local commanderList = {}
local idleCons = {}	-- [unitID] = true
local idleTransports = {} -- [unitID] = true
local consCarriedByEnemyTransports = {} -- [unitID] = true
local fromConIDToCarryingTransportID = {}
local fromTransportIDToCarriedConID = {}

local wantUpdateCons = false
local readyUntaskedBombers = {}	-- [unitID] = true
local idleConCount = 0
local factoryIndex = 1
local commanderIndex = 1

local myTeamID = Spring.GetMyTeamID()

local buttonSizeShort = 4
local buttonCountLimit = 7

-------------------------------------------------------------------------------
-------------------------------------------------------------------------------

local IMAGE_REPEAT = LUAUI_DIRNAME .. 'Images/repeat.png'
local FACTORY_FRAME = "bitmaps/icons/frame_cons.png"
local BUILD_ICON_ACTIVE = LUAUI_DIRNAME .. 'Images/idlecon.png' --LUAUI_DIRNAME .. 'Images/commands/Bold/build.png'
local BUILD_ICON_DISABLED = LUAUI_DIRNAME .. 'Images/idlecon_bw.png'

local UPDATE_FREQUENCY = 0.25
local COMM_WARNING_TIME	= 2
local IDLE_CONS_HIGHLIGHT_TIME = 0.5

local CONSTRUCTOR_ORDER = 1
local COMMANDER_ORDER = 2
local FACTORY_ORDER = 3

local CONSTRUCTOR_BUTTON_ID = "cons"

local exceptionList = {
	staticrearm = true,
	reef = true,
}

local exceptionArray = {}
for name in pairs(exceptionList) do
	if UnitDefNames[name] then
		exceptionArray[UnitDefNames[name].id] = true
	end
end

local function SetButtonColorHighlight(opacity)
	buttonColorHighlight[4] = opacity
end

local function CanBeAnIdleCons(ud)
	return (ud.buildSpeed > 0) and (not exceptionArray[ud.id]) and (not ud.isFactory)
		and (options.monitoridlecomms.value or not ud.customParams.dynamic_comm)
		and (options.monitoridlenano.value or ud.canMove)
end
local function CheckHide(forceUpdate)
	local spec = Spring.GetSpectatingState()
	local showButtons, showBackground
	if options.showCoreSelector.value == 'always' then
		showBackground = true
		showButtons = true
	elseif options.showCoreSelector.value == 'specSpace' then
		showBackground = true
		showButtons = not spec
	elseif options.showCoreSelector.value == 'specHide' then
		showBackground = not spec
		showButtons = not spec
	else
		showBackground = false
		showButtons = false
	end
	
	window:SetStyle("buttons", "display", showButtons and "block" or "none")
	if showBackground == showButtons then
		mainBackground.SetVisible(showBackground)
	end
	mainBackground.UpdateSpecShowMode(showBackground ~= showButtons, forceUpdate)
end

function widget:PlayerChanged()
	CheckHide()
end

local function ButtonHolderResize()
	local longSize, shortSize = mainBackground.GetInnerSize()
	
	local longPadding = options.horPaddingRight.value + options.horPaddingLeft.value
	if options.vertical.value then
		longSize, shortSize = shortSize, longSize
		longPadding = 2*options.vertPadding.value
	end
	
	longSize = longSize - longPadding
	
	buttonSizeShort = shortSize
	buttonCountLimit = math.max(0, math.floor(longSize/(options.buttonSizeLong.value + options.buttonSpacing.value)))
	if (buttonCountLimit + 1)*options.buttonSizeLong.value + buttonCountLimit*options.buttonSpacing.value < longSize then
		buttonCountLimit = buttonCountLimit + 1
	end
	
	CheckHide(true)
	buttonList.UpdateLayout()
end

local function OptionsUpdateLayout()
	if mainBackground then
		ButtonHolderResize()
	end
end

-------------------------------------------------------------------------------
-------------------------------------------------------------------------------
-- Widget options

local defaultFacHotkeys = {
	{key='Q', mod='alt+'},
	{key='W', mod='alt+'},
	{key='E', mod='alt+'},
	{key='R', mod='alt+'},
	{key='T', mod='alt+'},
}

options_path = 'Settings/HUD Panels/Quick Selection Bar'
options_order = {  'showCoreSelector', 'vertical', 'buttonSizeLong', 'buttonFontScale', 'background_opacity', 'allowclickthrough', 'highlightidleconsinc', 'highlightidleconsincopacity', 'monitoridlecomms','monitoridlenano', 'monitorInbuiltCons', 'leftMouseCenter', 'lblSelectionIdle', 'selectprecbomber', 'selectidlecon', 'selectidlecon_all', 'lblSelection', 'selectcomm', 'horPaddingLeft', 'horPaddingRight', 'vertPadding', 'buttonSpacing', 'minButtonSpaces', 'specSpaceOverride', 'fancySkinning', 'leftsideofscreen'}
options = {
	showCoreSelector = {
		name = 'Selection Bar Visibility',
		type = 'radioButton',
		value = 'specHide',
		items = {
			{key = 'always',    name = 'Always enabled'},
			{key = 'specSpace', name = 'Only keep space when spectating'},
			{key = 'specHide',  name = 'Hide when spectating'},
			{key = 'never',     name = 'Always disabled'},
		},
		OnChange = CheckHide,
		noHotkey = true,
	},
	vertical = {
		name = 'Vertical Bar',
		type = 'bool',
		value = false,
		noHotkey = true,
		OnChange = OptionsUpdateLayout,
	},
	buttonSizeLong = {
		name = 'Button Size',
		type = 'number',
		value = 58,
		min = 10, max = 200, step = 1,
		OnChange = OptionsUpdateLayout,
	},
	buttonFontScale = {
		name = "Button Font Scale",
		type = "number",
		value = 1, min = 1, max = 3, step = 0.01,
		OnChange = function ()
			if buttonList then
				buttonList.UpdateFontSizes()
			end
		end,
	},
	background_opacity = {
		name = "Opacity",
		type = "number",
		value = 0, min = 0, max = 1, step = 0.01,
		OnChange = function(self)
			if mainBackground then
				mainBackground.SetOpacity(self.value)
				OptionsUpdateLayout()
			end
		end
	},
	allowclickthrough = {
		name = 'Allow clicking through',
		type='bool',
		value=false,
		desc = 'Mouse clicks through empty parts of the panel act on whatever is underneath.',
		OnChange = function(self)
			if mainBackground then
				mainBackground.SetAllowClickThrough(self.value)
			end
		end,
	},
	highlightidleconsinc = {
		name = 'Highlight idle constructors increases',
		type = 'bool',
		value = true,
		noHotkey = true,
	},
	highlightidleconsincopacity = {
		name = 'Highlight opacity',
		type = 'number',
		value = DEFAULT_IDLE_OPACITY,
		min = 0.1, max = 1.0, step = 0.05,
		OnChange = function(self)
			SetButtonColorHighlight(self.value)
		end,
	},
	monitoridlecomms = {
		name = 'Track idle commanders',
		type = 'bool',
		value = true,
		noHotkey = true,
	},
	monitoridlenano = {
		name = 'Track idle nanotowers',
		type = 'bool',
		value = true,
		noHotkey = true,
	},
	monitorInbuiltCons = {
		name = 'Track constructors being built',
		type = 'bool',
		value = false,
		noHotkey = true,
	},
	leftMouseCenter = {
		name = 'Swap Camera Center Button',
		desc = 'When enabled left click a commander or factory to center the camera on it. When disabled right click centers.',
		type = 'bool',
		value = false,
		noHotkey = true,
	},
	lblSelectionIdle = { type='label', name='Idle Units', path='Hotkeys/Selection', },
	selectprecbomber = { type = 'button',
		name = 'Select idle precision bomber',
		desc = 'Selects an idle, armed precision bomber. Use multiple times to select more. Deselects any units which are not idle, armed precision bombers.',
		action = 'selectprecbomber',
		path = 'Hotkeys/Selection',
		dontRegisterAction = true,
	},
	selectidlecon = { type = 'button',
		name = 'Select idle constructor',
		desc = 'Selects an idle constructor. Use multiple times to select more. Deselects any units which are not idle constructors.',
		action = 'selectidlecon',
		path = 'Hotkeys/Selection',
		dontRegisterAction = true,
	},
	selectidlecon_all = { type = 'button',
		name = 'Select all idle constructors',
		action = 'selectidlecon_all',
		path = 'Hotkeys/Selection',
		dontRegisterAction = true,
	},
	lblSelection = { type='label', name='Quick Selection Bar', path='Hotkeys/Selection', },
	selectcomm = { type = 'button',
		name = 'Select Commander',
		action = 'selectcomm',
		path = 'Hotkeys/Selection',
		dontRegisterAction = true,
	},
	horPaddingLeft = {
		name = 'Horizontal Padding Left',
		type = 'number',
		value = 0,
		advanced = true,
		min = 0, max = 100, step = 0.25,
		OnChange = OptionsUpdateLayout,
	},
	horPaddingRight = {
		name = 'Horizontal Padding Right',
		type = 'number',
		value = 0,
		advanced = true,
		min = 0, max = 100, step = 0.25,
		OnChange = OptionsUpdateLayout,
	},
	vertPadding = {
		name = 'Vertical Padding',
		type = 'number',
		value = 0,
		advanced = true,
		min = 0, max = 100, step = 0.25,
		OnChange = OptionsUpdateLayout,
	},
	buttonSpacing = {
		name = 'Button Spacing',
		type = 'number',
		value = 0,
		advanced = true,
		min = 0, max = 100, step = 0.25,
		OnChange = OptionsUpdateLayout,
	},
	minButtonSpaces = {
		name = 'Minimum Button Space',
		type = 'number',
		value = 0,
		advanced = true,
		min = 0, max = 16, step = 1,
		OnChange = OptionsUpdateLayout,
	},
	specSpaceOverride = {
		name = 'Spectating Space Override',
		desc = 'Size of the spacer which is present while spectating with "Only keep space when spectating".',
		type = 'number',
		value = 50,
		advanced = true,
		min = 0, max = 400, step = 1,
		OnChange = OptionsUpdateLayout,
	},
	fancySkinning = {
		name = 'Fancy Skinning',
		type = 'radioButton',
		value = 'panel',
		items = {
			{key = 'panel', name = 'None'},
			{key = 'panel_1100_small', name = 'Bottom Left',},
			{key = 'panel_0110_small', name = 'Bottom Right'},
		},
		OnChange = function (self)
			if mainBackground then
				mainBackground.SetSkin(self.value)
			end
		end,
		hidden = true,
		ignoreReset = true,
		noHotkey = true,
	},
	leftsideofscreen = {
		name = 'Left side of screen',
		type = 'bool',
		value = true,
		hidden = true,
		ignoreReset = true,
		noHotkey = true,
		OnChange = OptionsUpdateLayout,
	},
}


local standardFactoryTooltip =  "\n\255\0\255\0" .. WG.Translate("interface", "lmb") .. ": " .. (options.leftMouseCenter.value and WG.Translate("interface", "select_and_go_to") or WG.Translate("interface", "select")) .. "\n\255\0\255\0" .. WG.Translate("interface", "rmb") .. ": " .. ((not options.leftMouseCenter.value) and WG.Translate("interface", "select_and_go_to") or WG.Translate("interface", "select")) .. "\n\255\0\255\0" .. WG.Translate("interface", "shift") .. ": " .. WG.Translate("interface", "append_to_current_selection") .. "\008"

--[[ local function debugIdleConsState()
	echo("idleCons:")	
	for uid in pairs(idleCons) do
		echo(uid)
	end
	echo("idleTransports:")
	for uid in pairs(idleTransports) do
		echo(uid)
	end
	echo("consCarriedByEnemyTransports:")
	for uid in pairs(consCarriedByEnemyTransports) do
		echo(uid)
	end
	echo("fromConIDToCarryingTransportID:")
	for uida, uidb in pairs(fromConIDToCarryingTransportID) do
		echo(uida, uidb)
	end
	echo("fromTransportIDToCarriedConID: ")
	for uida, uidb in pairs(fromTransportIDToCarriedConID) do
		echo(uida, uidb)
	end
end ]]

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Selection Functions

local function ConvertConIDToTransportIdCarryingItIfNeeded(unitID)
	local transportID = fromConIDToCarryingTransportID[unitID]
	return transportID or unitID
end

local function IsConNotCarriedByEnemyTransport(unitID)
	return not consCarriedByEnemyTransports[unitID]
end

-- comm selection functionality
local commIndex = 1
local function SelectComm()
	local commCount = #commanderList
	if commCount <= 0 then
		return
	end
	
	-- This check deals with the case of spectators selecting
	-- teams with different numbers of commanders.
	if commCount < commIndex then
		commIndex = commCount
	end
	
	local unitID
	-- Loop long enough to check every commander.
	-- The most recently Ctrl+C selected commander is checked last.
	-- Select the first non-selected commander encountered.
	for i = 1, commCount do
		unitID = commanderList[commIndex].unitID
		commIndex = commIndex + 1
		if commIndex > commCount then
			commIndex = 1
		end
		if not Spring.IsUnitSelected(unitID) then
			break
		end
	end
	
	local alt, ctrl, meta, shift = Spring.GetModKeyState()
	unitID = ConvertConIDToTransportIdCarryingItIfNeeded(unitID)
	Spring.SelectUnit(unitID, shift)
	if not shift then
		local x, y, z = Spring.GetUnitPosition(unitID)
		SetCameraTarget(x, y, z)
	end
end

local mapMiddle = {Game.mapSizeX / 2, 0, Game.mapSizeZ / 2}
local function SelectPrecBomber()

	-- Check to see if anything other than a ready bomber is selected
	--	If not, then we'll increment the number of ready bombers selected
	--	If so, then we'll either:
	--		Select one ready bomber if none are selected
	--		Select only the already selected ready bombers if at least one is selected
	
	local toBeSelected = {}
	
	local currentSelection = Spring.GetSelectedUnits()
	local isAnythingElseSelected = nil
	for i,uid in ipairs(currentSelection) do
		if not readyUntaskedBombers[uid] then
			isAnythingElseSelected = true
			break
		end
	end
	
	local mx,my = spGetMouseState()
	local pos = select(2, spTraceScreenRay(mx,my,true)) or mapMiddle
	local mindist = math.huge
	local muid = nil

	for uid, v in pairs(readyUntaskedBombers) do
		if (Spring.IsUnitSelected(uid)) then
			table.insert(toBeSelected,uid)
		else
			local x,_,z = spGetUnitPosition(uid)
			dist = (pos[1]-x)*(pos[1]-x) + (pos[3]-z)*(pos[3]-z)
			if (dist < mindist) then
				mindist = dist
				muid = uid
			end
		end
	end
	if (muid ~= nil) and (not isAnythingElseSelected or #toBeSelected == 0) then
		table.insert(toBeSelected,muid)
	end
	Spring.SelectUnitArray(toBeSelected)
end

local function SelectIdleCon_all()
	local consToSelect = {}
	for uid in pairs(idleCons) do
		if uid and uid ~= "count" then
			if IsConNotCarriedByEnemyTransport(uid) then
				consToSelect[ConvertConIDToTransportIdCarryingItIfNeeded(uid)] = true
			end
		end
	end
	if WG.SelectMapIgnoringRank then
		WG.SelectMapIgnoringRank(consToSelect, select(4, Spring.GetModKeyState()))
	else
		Spring.SelectUnitMap(consToSelect, select(4, Spring.GetModKeyState()))
	end
end

local conIndex = 1
local function SelectIdleCon()
	local shift = select(4, Spring.GetModKeyState())
	if shift then
		local mx,my = spGetMouseState()
		local pos = select(2, spTraceScreenRay(mx,my,true)) or mapMiddle
		local mindist = math.huge
		local muid = nil

		for uid, v in pairs(idleCons) do
			if uid ~= "count" then
				uid = ConvertConIDToTransportIdCarryingItIfNeeded(uid)
				if (not Spring.IsUnitSelected(uid)) then
					local x,_,z = spGetUnitPosition(uid)
					dist = (pos[1]-x)*(pos[1]-x) + (pos[3]-z)*(pos[3]-z)
					if (dist < mindist) then
						mindist = dist
						muid = uid
					end
				end
			end
		end

		Spring.SelectUnit(muid, true)
	else
		if idleConCount == 0 then
			Spring.SelectUnit(nil)
		else
			conIndex = (conIndex % idleConCount) + 1
			local i = 1
			for uid, v in pairs(idleCons) do
				if uid ~= "count" then
					if i == conIndex then
						uid = ConvertConIDToTransportIdCarryingItIfNeeded(uid)
						Spring.SelectUnit(uid)
						local x, y, z = Spring.GetUnitPosition(uid)
						SetCameraTarget(x, y, z)
						return
					else
						i = i + 1
					end
				end
			end
		end
	end
end


local function SelectFactory(index)
	if factoryList[index] then
		factoryList[index].SelectUnit()
	end
end

local SELECT_FACTORY = "epic_chili_core_selector_select_factory_"

-- Factory hotkeys
local hotkeyPath = 'Hotkeys/Selection/Factory Selection'
for i = 1, 16 do
	local optionName = "select_factory_" .. i
	options_order[#options_order + 1] = optionName
	options[optionName] = {
		name = "Select Factory " .. i,
		desc = "Selects the factory in position " .. i .. " of the selection bar.",
		type = 'button',
		hotkey = defaultFacHotkeys[i],
		path = hotkeyPath,
		OnChange = function()
			SelectFactory(i)
		end
	}
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Helper Functions

local function GetHealthColor(fraction, wantString)
	local midpt = (fraction > 0.5)
	local r, g
	if midpt then
		r = ((1 - fraction)/0.5)
		g = 1
	else
		r = 1
		g = (fraction)/0.5
	end
	if wantString then
		return string.char(255,math.floor(255*r),math.floor(255*g),0)
	else
		return {r, g, 0, 1}
	end
end

-------------------------------------------------------------------------------
-------------------------------------------------------------------------------
-- Background Handling

local function GetBackground()
	
	local buttonCount = 0
	local opacity = options.background_opacity.value
	local visible = true
	local specShowMode = false
	local specShow = false
	
	-- Distance from the edges of the window
	local paddingLeft, paddingRight = -1, -1
	
	local externalFunctions = {}
	
	function externalFunctions.GetInnerSize()
		return window.width - paddingLeft - paddingRight, window.height + 1
	end
	
	local function SetPadding(newLeft, newRight)
		if newLeft == paddingLeft and newRight == paddingRight then
			return
		end
		paddingLeft, paddingRight = newLeft, newRight
		window:SetStyle("holder", "left", paddingLeft .. "dp")
		window:SetStyle("holder", "right", paddingRight .. "dp")
		ButtonHolderResize()
	end
	
	function externalFunctions.SetAllowClickThrough(allowClickThrough)
		window:SetStyle("background", "pointer-events", allowClickThrough and "none" or "auto")
	end
	
	function externalFunctions.SetSkin(className)
		if specShowMode and className ~= "panel" then
			className = "panel_0100"
		end
		window:SetAttribute("background", "class", "zk-" .. className:gsub("_", "-"))
	end

	function externalFunctions.UpdateSize(newButtonCount)
		buttonCount = newButtonCount or buttonCount
		
		local buttons = math.min(buttonCountLimit, math.max(buttonCount, options.minButtonSpaces.value))
		
		local size = buttons*options.buttonSizeLong.value + (buttons - 1)*options.buttonSpacing.value
		if options.vertical.value then
			size = size + 2*options.vertPadding.value
		else
			size = size + options.horPaddingRight.value + options.horPaddingLeft.value
		end
		
		if specShowMode then
			size = options.specSpaceOverride.value
		end
		
		if options.vertical.value then
			window:SetStyle("background", "top", "auto")
			window:SetStyle("background", "width", "100%")
			window:SetStyle("background", "height", size .. "dp")
		else
			window:SetStyle("background", "top", "0")
			window:SetStyle("background", "width", size .. "dp")
			window:SetStyle("background", "height", "auto")
		end
	end
	
	function externalFunctions.SetVisible(newVisible)
		if newVisible == visible then
			return
		end
		visible = newVisible
		window:SetStyle("background", "display", visible and "block" or "none")
		if visible then
			externalFunctions.UpdateSize()
		end
	end
	
	function externalFunctions.SetOpacity(newOpacity)
		opacity = newOpacity
		window:SetStyle("background", "image-color", RmlWindow.ToColor({1, 1, 1, opacity}))
	end
	
	function externalFunctions.UpdateSpecShowMode(newSpecShowMode, forceUpdate)
		if (not forceUpdate) and (newSpecShowMode == specShowMode) then
			return
		end
		specShowMode = newSpecShowMode
		if options.fancySkinning.value ~= "panel" then
			externalFunctions.SetSkin(options.fancySkinning.value)
		end
		
		externalFunctions.UpdateSize()
		if specShowMode then
			externalFunctions.SetVisible(specShow)
			if options.leftsideofscreen.value then
				SetPadding(-1, 3)
			else
				SetPadding(3, -1)
			end
		else
			SetPadding(-1, -1)
		end
	end
	
	function externalFunctions.UpdateSpecSpace(newSpecShow)
		if newSpecShow == specShow then
			return
		end
		specShow = newSpecShow
		if specShowMode then
			externalFunctions.SetVisible(specShow)
		end
	end
	
	function externalFunctions.GetSpecMode()
		return specShowMode
	end
	
	externalFunctions.SetSkin(options.fancySkinning.value)
	externalFunctions.SetOpacity(opacity)
	externalFunctions.SetAllowClickThrough(options.allowclickthrough.value)
	
	return externalFunctions
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Button Handling

-- Everything a button can show is there from the start and hidden until it is used.
local BUTTON_RML = [[
<div class="zk-tint-border"></div>
<div class="zk-tint-bk" id="ID-tint"></div>
<div class="content"><div class="image" id="ID-content">
	<texture class="fill" id="ID-image"/>
	<texture class="repeat" id="ID-repeat" src="IMAGE_REPEAT"/>
	<div class="build-progress" id="ID-progress"><div id="ID-progress-done"></div></div>
	<div class="health" id="ID-health"><div class="zk-progressbar zk-low"><div class="zk-progressbar-fill" id="ID-health-fill"></div></div></div>
	<div class="bottom-label" id="ID-bottom"></div>
</div></div>
<div class="hotkey" id="ID-hotkey"></div>
]]

local buttonsCreated = 0

local function GetNewButton(onClick, category, index, backgroundColor, imageFile, imageFile2)
	local position = 1
	local hotkeyText
	
	buttonsCreated = buttonsCreated + 1
	local id = "button" .. buttonsCreated
	window:AddElement("buttons", id, "zk-button zk-tint", (BUTTON_RML:gsub("ID", id):gsub("IMAGE_REPEAT", IMAGE_REPEAT)))
	window:OnClick(id, onClick)
	
	local externalFunctions = {}
	
	-- Update attributes
	function externalFunctions.SetImage(newImageFile)
		window:SetImage(id .. "-image", newImageFile, imageFile2)
	end
	
	function externalFunctions.SetImageColor(color)
		window:SetStyle(id .. "-image", "image-color", RmlWindow.ToColor(color or IMAGE_COLOR))
	end
	
	function externalFunctions.SetBackgroundColor(newBackgroundColor)
		window:SetStyle(id .. "-tint", "image-color", RmlWindow.ToColor(newBackgroundColor))
		window:SetClass(id, "tint-85", newBackgroundColor[4] == 0.85)
	end
	
	function externalFunctions.SetProgress(newProgress)
		window:SetStyle(id .. "-progress", "display", "block")
		window:SetStyle(id .. "-progress-done", "display", newProgress > 0 and "block" or "none")
		window:SetStyle(id .. "-progress-done", "width", (100*newProgress) .. "%")
	end
	
	function externalFunctions.SetRepeat(newRepeat)
		window:SetStyle(id .. "-repeat", "display", newRepeat and "block" or "none")
	end
	
	function externalFunctions.SetHealthbar(newHealth)
		window:SetStyle(id .. "-health", "display", newHealth and "block" or "none")
		if newHealth then
			window:SetStyle(id .. "-health-fill", "width", (100*newHealth) .. "%")
			window:SetStyle(id .. "-health-fill", "image-color", RmlWindow.ToColor(GetHealthColor(newHealth)))
		end
	end

	function externalFunctions.SetTooltip(newTooltip)
		window:SetTooltip(id, newTooltip)
	end

	function externalFunctions.SetHotkey(newHotkeyText)
		if newHotkeyText == hotkeyText then
			return
		end
		hotkeyText = newHotkeyText
		window:SetText(id .. "-hotkey", '\255\0\255\0' .. hotkeyText)
	end
	
	function externalFunctions.SetBottomLabel(caption)
		window:SetText(id .. "-bottom", caption)
	end
	
	-- Movement
	function externalFunctions.UpdatePosition()
		if position > buttonCountLimit then
			window:SetStyle(id, "display", "none")
			return
		end
		window:SetStyle(id, "display", "block")
		
		local offset = (position - 1)*(options.buttonSizeLong.value + options.buttonSpacing.value)
		if options.vertical.value then
			window:SetStyle(id, "left", options.horPaddingLeft.value .. "dp")
			window:SetStyle(id, "right", options.horPaddingRight.value .. "dp")
			window:SetStyle(id, "top", "auto")
			window:SetStyle(id, "bottom", (offset + options.vertPadding.value) .. "dp")
			window:SetStyle(id, "width", "auto")
			window:SetStyle(id, "height", options.buttonSizeLong.value .. "dp")
		else
			window:SetStyle(id, "left", (offset + options.horPaddingLeft.value) .. "dp")
			window:SetStyle(id, "right", "auto")
			window:SetStyle(id, "top", options.vertPadding.value .. "dp")
			window:SetStyle(id, "bottom", options.vertPadding.value .. "dp")
			window:SetStyle(id, "width", options.buttonSizeLong.value .. "dp")
			window:SetStyle(id, "height", "auto")
		end
	end
	
	function externalFunctions.SetPosition(newPosition)
		position = newPosition
		externalFunctions.UpdatePosition()
	end
	
	function externalFunctions.GetPosition()
		return position
	end
	
	function externalFunctions.UpdateFontSize()
		window:SetStyle(id .. "-hotkey", "font-size", math.floor(HOTKEY_FONT_SIZE*options.buttonFontScale.value + 0.5) .. "dp")
		window:SetStyle(id .. "-bottom", "font-size", math.floor(BOTTOM_RIGHT_FONT_SIZE*options.buttonFontScale.value + 0.5) .. "dp")
	end
	
	function externalFunctions.MoveUp(compCategory, compIndex)
		if compCategory < category or (compCategory == category and compIndex < index) then
			externalFunctions.SetPosition(position + 1)
			return true
		else
			return false -- Button did not move
		end
	end
	
	function externalFunctions.MoveDown(compCategory, compIndex)
		if compCategory < category or (compCategory == category and compIndex < index) then
			externalFunctions.SetPosition(position - 1)
			return true -- Button moved
		else
			return false -- Button did not move
		end
	end
	
	function externalFunctions.GetOrder()
		return category, index
	end
	
	-- Desctruction
	function externalFunctions.Destroy()
		window:RemoveElement(id)
	end
	
	externalFunctions.SetImage(imageFile)
	externalFunctions.SetBackgroundColor(backgroundColor)
	externalFunctions.UpdateFontSize()
	
	return externalFunctions
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Factory Handling

local function GetFactoryButton(unitID, unitDefID, categoryOrder)
	
	local function OnClick(mouse)
		local alt, ctrl, meta, shift = Spring.GetModKeyState()
		Spring.SelectUnit(unitID, shift)
		if mouse == ((options.leftMouseCenter.value and 1) or 3) then
			local x, y, z = Spring.GetUnitPosition(unitID)
			SetCameraTarget(x, y, z)
		end
	end
	
	local constructionDefID
	local buildProgress
	local repeatState
	
	local button = GetNewButton(
		OnClick,
		FACTORY_ORDER,
		categoryOrder,
		BUTTON_COLOR_FACTORY,
		'#' .. unitDefID,
		FACTORY_FRAME
	)
	
	local function UpdateConstruction(newConstructionDefID)
		if newConstructionDefID == constructionDefID then
			return
		end
		constructionDefID = newConstructionDefID
		button.SetImage('#' .. (constructionDefID or unitDefID))
	end
	
	local function UpdateBuildProgress(newBuildProgress)
		if newBuildProgress == buildProgress then
			return
		end
		buildProgress = newBuildProgress
		button.SetProgress(buildProgress)
	end
	
	local function UpdateRepeat(newRepeat)
		if newRepeat == repeatState then
			return
		end
		repeatState = newRepeat
		button.SetRepeat(repeatState)
	end
	
	local oldConstructionCount, oldConstructionDefID, oldBuildProgress
	local function UpdateTooltip(constructionCount)
		if constructionCount == oldConstructionCount and constructionDefID == oldConstructionDefID and buildProgress == oldBuildProgress then
			return
		end
		oldConstructionCount, oldConstructionDefID, oldBuildProgress = constructionCount, constructionDefID, buildProgress
		
		local tooltip = WG.Translate("interface", "factory") .. ": ".. Spring.Utilities.GetHumanName(UnitDefs[unitDefID]) .. "\n" .. WG.Translate("interface", "x_units_in_queue", {count = constructionCount})
		if repeatState then
			tooltip = tooltip .. "\255\0\255\255 (" .. WG.Translate("interface", "repeating") .. ")\008"
		end
		if constructionDefID then
			tooltip = tooltip .. "\n" .. WG.Translate("interface", "current_project") .. ": " .. Spring.Utilities.GetHumanName(UnitDefs[constructionDefID]) .. " (".. WG.Translate("interface", "x%_done", {x = math.floor(buildProgress*100)}) .. ")"
		end
		tooltip = tooltip .. standardFactoryTooltip
		
		button.SetTooltip(tooltip)
	end
	
	local externalFunctions = {
		unitID = unitID,
		GetOrder = button.GetOrder,
		UpdatePosition = button.UpdatePosition,
		UpdateFontSize = button.UpdateFontSize,
	}
	
	function externalFunctions.UpdateButton()
		if not Spring.ValidUnitID(unitID) then
			return false
		end
		
		-- Update progress and construction
		local buildeeID = Spring.GetUnitIsBuilding(unitID)
		if buildeeID then
			local progress = select(5, Spring.GetUnitHealth(buildeeID))
			local buildeeDefID = Spring.GetUnitDefID(buildeeID)
			UpdateConstruction(buildeeDefID)
			UpdateBuildProgress(progress)
		else
			UpdateConstruction()
			UpdateBuildProgress(0)
		end
		
		-- Update repeat
		UpdateRepeat(Spring.Utilities.GetUnitRepeat(unitID))
		
		-- Update tooltip
		local queue = Spring.GetFullBuildQueue(unitID) or {}
		local constructionCount = 0
		for i = 1, #queue do
			local udid, num = next(queue[i])
			constructionCount = constructionCount + num
		end
		
		UpdateTooltip(constructionCount)
		return true
	end
	
	function externalFunctions.UpdateHotkey()
		local factoryPos = button.GetPosition() - (#commanderList + 1)
		button.SetHotkey(WG.crude.GetHotkey(SELECT_FACTORY .. factoryPos) or '')
	end
	
	function externalFunctions.SetPosition(position)
		button.SetPosition(position)
		externalFunctions.UpdateHotkey()
	end
	
	function externalFunctions.MoveUp(category, index)
		local moved = button.MoveUp(category, index)
		if moved then
			externalFunctions.UpdateHotkey()
		end
		return moved
	end
	
	function externalFunctions.MoveDown(category, index)
		local moved = button.MoveDown(category, index)
		if moved then
			externalFunctions.UpdateHotkey()
		end
		return moved
	end
	
	function externalFunctions.SelectUnit()
		OnClick()
	end
	
	function externalFunctions.Destroy()
		button.Destroy()
		button = nil
	end
	
	externalFunctions.UpdateButton()
	externalFunctions.UpdateHotkey()
	
	return externalFunctions
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Commander Handling

local function GetCommanderButton(unitID, unitDefID, categoryOrder)

	local function OnClick(mouse)
		Spring.SelectUnit(unitID, shift)
		if mouse == ((options.leftMouseCenter.value and 1) or 3) then
			local x, y, z = Spring.GetUnitPosition(unitID)
			SetCameraTarget(x, y, z)
		end
	end
	
	local healthProp, health, maxHealth = 1, 1, 1
	local warningTime = false
	local warningPhase = true
	
	local button = GetNewButton(
		OnClick,
		COMMANDER_ORDER,
		categoryOrder,
		BUTTON_COLOR,
		'#' .. unitDefID
	)
	
	local function UpdateHealth(newHealthProp)
		if newHealthProp == healthProp then
			return
		end
		healthProp = newHealthProp
		button.SetHealthbar(healthProp ~= 1 and healthProp)
	end
	
	local oldHealth, oldMaxHealth
	local function UpdateTooltip()
		if health == oldHealth and maxHealth == oldMaxHealth then
			return
		end
		oldHealth, oldMaxHealth = health, maxHealth
		local tooltip = WG.Translate("interface", "commander") .. ": " .. Spring.Utilities.GetHumanName(UnitDefs[unitDefID], unitID) ..
			"\n\255\0\255\255" .. WG.Translate("interface", "health") .. ":\008 "..GetHealthColor(health/maxHealth, true)..math.floor(health).."/"..maxHealth.."\008"..
			"\n\255\0\255\0" .. WG.Translate("interface", "lmb") .. ": " .. (options.leftMouseCenter.value and WG.Translate("interface", "select_and_go_to") or WG.Translate("interface", "select")) ..
			"\n\255\0\255\0" .. WG.Translate("interface", "rmb") .. ": " .. ((not options.leftMouseCenter.value) and WG.Translate("interface", "select_and_go_to") or WG.Translate("interface", "select")) ..
			"\n\255\0\255\0" .. WG.Translate("interface", "shift") .. ": " .. WG.Translate("interface", "append_to_current_selection") .. "\008"
	
		button.SetTooltip(tooltip)
	end
	
	local externalFunctions = {
		unitID = unitID,
		SetPosition = button.SetPosition,
		MoveUp = button.MoveUp,
		MoveDown = button.MoveDown,
		GetOrder = button.GetOrder,
		UpdatePosition = button.UpdatePosition,
		UpdateFontSize = button.UpdateFontSize,
	}
	
	function externalFunctions.UpdateButton(dt)
		if not Spring.ValidUnitID(unitID) then
			return false
		end
		
		health, maxHealth = spGetUnitHealth(unitID)
		if not health then
			return false
		end
		UpdateHealth(health/maxHealth)
		
		if warningTime then
			warningTime = warningTime - dt
			if warningTime <= 0 then
				warningTime = false
				warningPhase = false
			else
				warningPhase = not warningPhase
			end
			
			button.SetBackgroundColor((warningPhase and BUTTON_COLOR_WARNING) or BUTTON_COLOR)
		end
		
		UpdateTooltip()
		return true
	end
	
	function externalFunctions.UpdateHotkey()
		button.SetHotkey(WG.crude.GetHotkey("selectcomm") or '')
	end
	
	function externalFunctions.SetWarning(newWarningTime)
		warningTime = newWarningTime
	end
	
	function externalFunctions.Destroy()
		button.Destroy()
		button = nil
	end
	
	externalFunctions.UpdateButton(0)
	externalFunctions.UpdateHotkey()
	
	return externalFunctions
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Constructor Handling

local function GetConstructorButton()

	local function OnClick(mouse)
		if mouse == 1 then
			SelectIdleCon()
		elseif mouse == 3 and idleConCount > 0 then
			SelectIdleCon_all()
		end
	end
	
	local active = true
	local highlightTime = false
	local highlightPhase = true
	
	local button = GetNewButton(
		OnClick,
		CONSTRUCTOR_ORDER,
		0,
		BUTTON_COLOR,
		BUILD_ICON_ACTIVE
	)
	
	local function SetActive(newActive)
		if newActive == active then
			return
		end
		active = newActive
		button.SetImage((active and BUILD_ICON_ACTIVE) or BUILD_ICON_DISABLED)
		button.SetImageColor(((not active) and IMAGE_COLOR_DISABLED) or nil)
		button.SetBackgroundColor((active and BUTTON_COLOR) or BUTTON_COLOR_DISABLED)
	end
	
	local externalFunctions = {
		SetPosition = button.SetPosition,
		MoveUp = button.MoveUp,
		MoveDown = button.MoveDown,
		GetOrder = button.GetOrder,
		UpdatePosition = button.UpdatePosition,
		UpdateFontSize = button.UpdateFontSize,
	}
	
	local oldTotal
	function externalFunctions.UpdateButton(dt)
		if options.highlightidleconsinc.value and highlightTime then
			highlightTime = highlightTime - dt
			if highlightTime <= 0 then
				highlightTime = false
				highlightPhase = false
			else
				highlightPhase = not highlightPhase
			end
			
			button.SetBackgroundColor((highlightPhase and buttonColorHighlight) or BUTTON_COLOR)
		end
		
		local total = 0
		for unitID in pairs(idleCons) do
			local transportID = fromConIDToCarryingTransportID[unitID]
			-- only count idle constructors that aren't being carried by busy transports
			if not (transportID and (not idleTransports[transportID])) then
				total = total + 1
			end
		end
		idleConCount = total
		
		if total == oldTotal then
			return true
		end
		if options.highlightidleconsinc.value and oldTotal ~= nil and oldTotal < total then
			highlightTime = IDLE_CONS_HIGHLIGHT_TIME
		else
			highlightTime = false
		end
		oldTotal = total
		
		button.SetTooltip(WG.Translate("interface", "idle_cons", {count = total}) ..
						"\n\255\0\255\0" .. WG.Translate("interface", "lmb") .. ": " .. WG.Translate("interface", "select") ..
						"\n\255\0\255\0" .. WG.Translate("interface", "rmb") .. ": " .. WG.Translate("interface", "select_all") .. "\008")

		SetActive(total > 0)
		button.SetBottomLabel(tostring(total))
		
		return true
	end
	
	function externalFunctions.UpdateHotkey()
		local hotkeyCaption
		if WG.crude.GetHotkey("selectidlecon") and WG.crude.GetHotkey("selectidlecon_all") then
			hotkeyCaption = WG.crude.GetHotkey("selectidlecon") .. "\n" .. WG.crude.GetHotkey("selectidlecon_all")
		else
			hotkeyCaption = (WG.crude.GetHotkey("selectidlecon") or WG.crude.GetHotkey("selectidlecon_all") or '')
		end
		button.SetHotkey(hotkeyCaption)
	end
	
	function externalFunctions.Destroy()
		button.Destroy()
		button = nil
	end
	
	externalFunctions.UpdateButton(dt)
	externalFunctions.UpdateHotkey()
	
	return externalFunctions
end

-------------------------------------------------------------------------------
-------------------------------------------------------------------------------
-- Unit List Handler

local function GetButtonListHandler(buttonBackground)

	local buttons = {}
	local buttonMap = {}
	local buttonList = {}
	local buttonCount = 0
	
	local externalFunctions = {}
	
	function externalFunctions.GetButton(buttonID)
		return buttonID and buttons[buttonID]
	end
	
	function externalFunctions.MoveDown(category, index)
		for i = 1, buttonCount do
			local button = buttons[buttonList[i]]
			button.MoveDown(category, index)
		end
	end
	
	function externalFunctions.RemoveButton(buttonID)
		if not externalFunctions.GetButton(buttonID) then
			return
		end
		local category, index = buttons[buttonID].GetOrder()
		buttons[buttonID].Destroy()
		buttons[buttonID] = nil
		
		buttonList[buttonMap[buttonID]] = buttonList[buttonCount]
		buttonMap[buttonList[buttonCount]] = buttonMap[buttonID]
		buttonMap[buttonID] = nil
		buttonList[buttonCount] = nil
		buttonCount = buttonCount - 1
		
		externalFunctions.MoveDown(category, index)
		buttonBackground.UpdateSize(buttonCount)
	end
		
	function externalFunctions.MoveUp(category, index)
		local position = 1
		for i = 1, buttonCount do
			local buttonID = buttonList[i]
			local button = buttons[buttonID]
			local moved = button.MoveUp(category, index)
			if not moved then
				position = position + 1
			end
		end
		return position
	end
	
	function externalFunctions.AddButton(buttonID, button)
		buttons[buttonID] = button
		
		local category, index = button.GetOrder()
		local position = externalFunctions.MoveUp(category, index)
		button.SetPosition(position)
		
		buttonCount = buttonCount + 1
		buttonList[buttonCount] = buttonID
		buttonMap[buttonID] = buttonCount
		buttonBackground.UpdateSize(buttonCount)
	end
	
	function externalFunctions.UpdateButtons(dt)
		local i = 1
		while i <= buttonCount do
			local buttonID = buttonList[i]
			if buttons[buttonID].UpdateButton(dt) then
				i = i + 1
			else
				externalFunctions.RemoveButton(buttonID)
			end
		end
	end
	
	function externalFunctions.UpdateLayout()
		for i = 1, buttonCount do
			local button = buttons[buttonList[i]]
			button.UpdatePosition()
		end
		buttonBackground.UpdateSize(buttonCount)
	end
	
	function externalFunctions.UpdateFontSizes()
		for i = 1, buttonCount do
			local button = buttons[buttonList[i]]
			button.UpdateFontSize()
		end
	end
	
	function externalFunctions.DeleteButtons()
		for i = 1, buttonCount do
			local button = buttons[buttonList[i]]
			button.Destroy()
		end
		buttons = {}
		buttonMap = {}
		buttonList = {}
		buttonCount = 0
		buttonBackground.UpdateSize(buttonCount)
	end
	
	function externalFunctions.Destroy()
		for i = 1, buttonCount do
			local buttonID = buttonList[i]
			buttons[buttonID].Destroy()
		end
	end
	
	return externalFunctions
end

-------------------------------------------------------------------------------
-------------------------------------------------------------------------------
-- Factory and Commander Handling

local function AddComm(unitID, unitDefID)
	if buttonList.GetButton(unitID) then
		return
	end
	
	local button = GetCommanderButton(unitID, unitDefID, commanderIndex)
	commanderIndex = commanderIndex + 1
	
	commanderList[#commanderList + 1] = button
	
	buttonList.AddButton(unitID, button)
end

local function RemoveComm(unitID)
	local i = 1
	local removing = false
	local commCount = #commanderList
	for i = 1, commCount do
		if removing then
			commanderList[i - 1] = commanderList[i]
		elseif commanderList[i].unitID == unitID then
			removing = true
		end
	end
	if removing then
		commanderList[commCount] = nil
	end

	buttonList.RemoveButton(unitID)
end

local function AddFac(unitID, unitDefID)
	if buttonList.GetButton(unitID) then
		return
	end
	
	local button = GetFactoryButton(unitID, unitDefID, factoryIndex)
	factoryIndex = factoryIndex + 1
	
	factoryList[#factoryList + 1] = button
	
	buttonList.AddButton(unitID, button)
end

local function RemoveFac(unitID)
	local i = 1
	local removing = false
	local facCount = #factoryList
	for i = 1, facCount do
		if removing then
			factoryList[i - 1] = factoryList[i]
		elseif factoryList[i].unitID == unitID then
			removing = true
		end
	end
	if removing then
		factoryList[facCount] = nil
	end
	
	buttonList.RemoveButton(unitID)
end

-------------------------------------------------------------------------------
-------------------------------------------------------------------------------
-- Constructor Handling

local function RefreshConsList()
	idleCons = {}
	if Spring.GetGameFrame() > 1 and myTeamID then
		local buttonList = Spring.GetTeamUnits(myTeamID)
		for _,unitID in pairs(buttonList) do
			local unitDefID = spGetUnitDefID(unitID)
			if unitDefID then
				widget:UnitFinished(unitID, unitDefID, myTeamID)
			end
		end
	end
end

options.monitoridlecomms.OnChange = RefreshConsList
options.monitoridlenano.OnChange = RefreshConsList
options.monitorInbuiltCons.OnChange = RefreshConsList

-- Check current cmdID and the queue for a double-wait
local function HasDoubleCommand(unitID, cmdID)
	if cmdID == CMD.WAIT or cmdID == CMD.SELFD then
		local cmdsLen = Spring.GetUnitCommandCount(unitID)
		if cmdsLen == 0 then -- Occurs in the case of SELFD
			return true
		elseif cmdsLen == 1 then
			local currCmdID = Spring.GetUnitCurrentCommand(unitID)
			return currCmdID == CMD.WAIT
		end
	end
	return false
end

-- Check the queue for an attack command
local function isAttackQueued(unitID)
	local cmdsLen = Spring.GetUnitCommandCount(unitID)
	if cmdsLen and (cmdsLen > 0) then
		local cmds = Spring.GetUnitCommands(unitID,-1)
		for i = 1,cmdsLen do
			if cmds and cmds[i] and ((cmds[i].id == CMD.ATTACK) or (cmds[i].id == CMD.AREA_ATTACK)) then
				return true
			end
		end
	end
	return false
end

-- Check to see if the bomber is ready and untasked
local function setBomberReadyStatus(unitID)
	local noAmmo = spGetUnitRulesParam(unitID, "noammo")
	if (noAmmo and noAmmo ~= 0) or select(3, Spring.GetUnitIsStunned(unitID)) or isAttackQueued(unitID) then
		readyUntaskedBombers[unitID] = nil
	else
		readyUntaskedBombers[unitID] = true
	end
end

-------------------------------------------------------------------------------
-------------------------------------------------------------------------------
-- Initialization

local function InitializeUnits()
	if myTeamID then
		local buttonList = Spring.GetTeamUnits(myTeamID)
		for _,unitID in pairs(buttonList) do
			local unitDefID = spGetUnitDefID(unitID)
			--Spring.Echo(unitID, unitDefID)
			if unitDefID then
				widget:UnitCreated(unitID, unitDefID, myTeamID)
				widget:UnitFinished(unitID, unitDefID, myTeamID)
			end
		end
	end
end

local function InitializeControls()
	-- Set the size for the default settings.
	local screenWidth, screenHeight = Spring.GetViewGeometry()
	local BUTTON_HEIGHT = 55*options.buttonSizeLong.value/60
	local integralWidth = math.max(350, math.min(450, screenWidth*screenHeight*0.0004))
	local integralHeight = math.min(screenHeight/4.5, 200*integralWidth/450)
	local bottom = integralHeight
	local windowY = bottom - BUTTON_HEIGHT
	
	window = RmlWindow.New(widget, {
		name = "selector_window",
		document = "LuaUI/Widgets/rmlui/core_selector.rml",
		x = 0,
		y = windowY,
		width = integralWidth,
		height = BUTTON_HEIGHT,
		dockable = true,
		tweakDraggable = true,
		tweakResizable = true,
		minWidth = 32,
		minHeight = 32,
		optionsPath = options_path,
		OnResize = OptionsUpdateLayout,
	})
	if not window then
		return false
	end
	
	mainBackground = GetBackground()
	buttonList = GetButtonListHandler(mainBackground)
	buttonList.AddButton(CONSTRUCTOR_BUTTON_ID, GetConstructorButton())
	ButtonHolderResize()
	
	InitializeUnits()
	CheckHide()
	window:Show()
	return true
end

local function ClearData()
	factoryList = {}
	commanderList = {}
	idleCons = {}
	idleTransports = {}
	fromTransportIDToCarriedConID = {}
	fromConIDToCarryingTransportID = {}
	consCarriedByEnemyTransports = {}
	wantUpdateCons = false
	readyUntaskedBombers = {}
	
	idleConCount = 0
	factoryIndex = 1
	commanderIndex = 1
	
	buttonList.Destroy()
	buttonList = GetButtonListHandler(mainBackground)
	buttonList.AddButton(CONSTRUCTOR_BUTTON_ID, GetConstructorButton())
	InitializeUnits()
end

-------------------------------------------------------------------------------
-------------------------------------------------------------------------------
-- Callins

function widget:UnitCreated(unitID, unitDefID, unitTeam)
	if (not myTeamID or unitTeam ~= myTeamID) then
		return
	end
	local ud = UnitDefs[unitDefID]
	
	if ud.isFactory and (not exceptionArray[unitDefID]) then
		AddFac(unitID, unitDefID)
	elseif ud.customParams.level then
		AddComm(unitID, unitDefID)
	elseif options.monitorInbuiltCons.value and CanBeAnIdleCons(ud) then
		idleCons[unitID] = true
		wantUpdateCons = true
	end
end

function widget:UnitLoaded(unitID, unitDefID, unitTeam, transportID, transportTeam)
	if CanBeAnIdleCons(UnitDefs[unitDefID]) and GetUnitCanBuild(unitID, unitDefID) then
		if myTeamID == unitTeam then
			if unitTeam == transportTeam then
				idleCons[unitID] = true
				fromConIDToCarryingTransportID[unitID] = transportID
				fromTransportIDToCarriedConID[transportID] = unitID
				wantUpdateCons = true
			else
				consCarriedByEnemyTransports[unitID] = true
				widget:UnitTaken(unitID, unitDefID, unitTeam)
			end
		end
	end
end

function widget:UnitUnloaded(unitID, unitDefID, unitTeam, transportID, transportTeam)
	if consCarriedByEnemyTransports[unitID] then 
		consCarriedByEnemyTransports[unitID] = nil
		wantUpdateCons = true
	end
	if myTeamID == unitTeam and GetUnitCanBuild(unitID, unitDefID) then
		if fromConIDToCarryingTransportID[unitID] then
			fromConIDToCarryingTransportID[unitID] = nil
			fromTransportIDToCarriedConID[transportID] = nil
			wantUpdateCons = true
		else
			widget:UnitGiven(unitID, unitDefID, unitTeam, nil)
		end
	end
end

function widget:UnitFinished(unitID, unitDefID, unitTeam)
	if (not myTeamID or unitTeam ~= myTeamID) or exceptionArray[unitDefID] then
		return
	end
	local ud = UnitDefs[unitDefID]
	if fromTransportIDToCarriedConID[unitID] then
		local cQueue = Spring.GetUnitCommandCount(unitID)
		if cQueue == 0 then -- no commands
			widget:UnitIdle(unitID, unitDefID, myTeamID)
		end
	end
	-- don't consider cons units loaded onto enemy transports as idle
	if GetUnitCanBuild(unitID, unitDefID) and IsConNotCarriedByEnemyTransport(unitID) then  --- can build
		local bQueue = spGetFullBuildQueue(unitID)
		if not bQueue[1] then  --- has no build queue
			if not ud.isFactory then
				local cQueue = Spring.GetUnitCommandCount(unitID)
				--Spring.Echo("Con "..unitID.." queue "..tostring(cQueue[1]))
				if cQueue == 0 then
					--Spring.Echo("\tCon "..unitID.." must be idle")
					widget:UnitIdle(unitID, unitDefID, myTeamID)
				end
			end
		end
	end
	local unitName = UnitDefs[unitDefID].name
	if (unitName == "bomberprec") then
		setBomberReadyStatus(unitID)
	end
end

function widget:UnitGiven(unitID, unitDefID, unitTeam, oldTeam)
	widget:UnitCreated(unitID, unitDefID, unitTeam)
	widget:UnitFinished(unitID, unitDefID, unitTeam)
end

function widget:UnitDestroyed(unitID, unitDefID, unitTeam)
	if (not myTeamID or unitTeam ~= myTeamID) then
		return
	end
	-- constructor carried by a transport?
	if fromConIDToCarryingTransportID[unitID] then
		local transportID = fromConIDToCarryingTransportID[unitID]
		fromConIDToCarryingTransportID[unitID] = nil
		fromTransportIDToCarriedConID[transportID] = nil
		idleTransports[transportID] = nil
		wantUpdateCons = true
	end
	-- transport carrying a constructor?
	if fromTransportIDToCarriedConID[unitID] then
		local conID = fromTransportIDToCarriedConID[unitID]
		fromConIDToCarryingTransportID[conID] = nil
		fromTransportIDToCarriedConID[unitID] = nil
		idleTransports[unitID] = nil
		wantUpdateCons = true
	end
	if idleCons[unitID] then
		idleCons[unitID] = nil
		wantUpdateCons = true
	end
	if readyUntaskedBombers[unitID] then
		readyUntaskedBombers[unitID] = nil
	end
	
	local ud = UnitDefs[unitDefID]
	if ud.isFactory and (not exceptionArray[unitDefID]) then
		RemoveFac(unitID)
	elseif ud.customParams.level then
		RemoveComm(unitID)
	end
end

function widget:UnitTaken(unitID, unitDefID, unitTeam, newTeam)
	widget:UnitDestroyed(unitID, unitDefID, unitTeam)
end

function widget:UnitIdle(unitID, unitDefID, unitTeam)
	if (unitTeam ~= myTeamID) then
		return
	end
	if fromTransportIDToCarriedConID[unitID] then
		idleTransports[unitID] = true
		wantUpdateCons = true
	end
	local ud = UnitDefs[unitDefID]
	if CanBeAnIdleCons(ud) and IsConNotCarriedByEnemyTransport(unitID) and Spring.GetUnitIsDead(unitID) == false then
		idleCons[unitID] = true
		wantUpdateCons = true
	end
	local unitName = UnitDefs[unitDefID].name
	if (unitName == "bomberprec") then
		setBomberReadyStatus(unitID)
	end
end

function widget:UnitCommand(unitID, unitDefID, unitTeam, cmdID, cmdOpts, cmdParams)
	if (not myTeamID or unitTeam ~= myTeamID) then
		return
	end
	if cmdID and stateCommands[cmdID] then
		return
	end
	
	-- Double wait means the same as an empty queue
	-- It is just an engine hack
	if HasDoubleCommand(unitID,cmdID) then
		widget:UnitIdle(unitID,unitDefID,unitTeam)
		return
	end
	
	if idleTransports[unitID] then
		idleTransports[unitID] = nil
		wantUpdateCons = true
	end
	
	if idleCons[unitID] then
		idleCons[unitID] = nil
		wantUpdateCons = true
	end

	local unitName = UnitDefs[unitDefID].name
	if (unitName == "bomberprec") then
		setBomberReadyStatus(unitID)
	end
end

local timer = 0
function widget:Update(dt)
	if mainBackground and mainBackground.GetSpecMode() then
		return
	end
	
	if myTeamID ~= Spring.GetMyTeamID() then
		myTeamID = Spring.GetMyTeamID()
		ClearData()
	end
	
	if wantUpdateCons then
		buttonList.GetButton(CONSTRUCTOR_BUTTON_ID).UpdateButton(dt)
		wantUpdateCons = false
		--debugIdleConsState()
	end

	timer = timer + dt
	if timer < UPDATE_FREQUENCY then
		return
	end
	
	buttonList.UpdateButtons(timer)
	timer = 0
end

-- for "under attack" achtung sign
function widget:UnitDamaged(unitID, unitDefID, unitTeam, damage)
	if damage > 1 then
		local button = buttonList.GetButton(unitID)
		if button and button.SetWarning then
			button.SetWarning(COMM_WARNING_TIME)
		end
	end
end

-------------------------------------------------------------------------------
-------------------------------------------------------------------------------
-- External functions

local externalFunctions = {}

function externalFunctions.SetSpecSpaceVisible(newVisible)
	if mainBackground then
		mainBackground.UpdateSpecSpace(newVisible)
	end
end

function externalFunctions.ForceUpdate()
	if mainBackground and mainBackground.GetSpecMode() then
		return
	end
	buttonList.UpdateButtons(timer)
	timer = 0
end

-------------------------------------------------------------------------------
-------------------------------------------------------------------------------

function widget:Shutdown()
	widgetHandler:RemoveAction("selectcomm")
	widgetHandler:RemoveAction("selectprecbomber")
	WG.CoreSelector = nil
end

function widget:Initialize()
	if not InitializeControls() then
		widgetHandler:RemoveWidget(widget)
		return
	end
	
	widgetHandler:AddAction("selectcomm", SelectComm, nil, 'tp')
	widgetHandler:AddAction("selectprecbomber", SelectPrecBomber, nil, 'tp')
	widgetHandler:AddAction("selectidlecon", SelectIdleCon, nil, 'tp')
	widgetHandler:AddAction("selectidlecon_all", SelectIdleCon_all, nil, 'tp')

	WG.CoreSelector = externalFunctions
end
