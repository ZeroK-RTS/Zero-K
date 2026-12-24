--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:GetInfo()
	return {
		name	= "RmlUi Startup Info and Selector",
		desc	= "Shows important information and options on startup (RmlUi version of Startup Info and Selector).",
		author	= "SirMaverick, moss-orbit-9f339e",
		date	= "2009,2010",
		license	= "GNU GPL, v2 or later",
		layer	= 0,
		enabled	= false,
		replaces = "Startup Info and Selector",
	}
end

function CheckForSpec()
   if (Spring.GetSpectatingState() or Spring.IsReplay()) and (not Spring.IsCheatingEnabled()) then
    widgetHandler:RemoveWidget()
    return true
  end
end

include("Widgets/COFCTools/ExportUtilities.lua")
VFS.Include("LuaRules/Utilities/tobool.lua")
local RmlWindow = VFS.Include("LuaUI/Headers/rmlui/window.lua")
local GetRawBoxes = VFS.Include("LuaUI/Headers/startbox_utilities.lua")
--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
local coop = false

local vsx, vsy = Spring.GetViewGeometry()
local modoptions = Spring.GetModOptions()
local isMission = (modoptions.singleplayercampaignbattleid or Spring.GetGameRulesParam("is_mod_mission") == 1)
local fixedStartPos = modoptions.fixedstartpos
local mainWindow, buttonWindow
local buttonData = {}
local actionShow = "showstartupinfoselector"
local optionData

local noComm = false
local wantClose = false

local WINDOW_WIDTH = 720
local WINDOW_HEIGHT = 480

if (vsx < 1024 or vsy < 768) then
	--shrinker
	WINDOW_WIDTH = vsx*(WINDOW_WIDTH/1024)
	WINDOW_HEIGHT = vsy*(WINDOW_HEIGHT/768)
end

local commTips = {}
local function regenerateCommTips()
	commTips["LuaUI/Images/startup_info_selector/chassis_benzcom.png"]     = WG.Translate("interface", "startup_commenu_guardian_name") .. "\n" .. WG.Translate("interface", "startup_commenu_guardian_desc")
	commTips["LuaUI/Images/startup_info_selector/chassis_commrecon.png"]   = WG.Translate("interface", "startup_commenu_recon_name")    .. "\n" .. WG.Translate("interface", "startup_commenu_recon_desc")
	commTips["LuaUI/Images/startup_info_selector/chassis_commstrike.png"]  = WG.Translate("interface", "startup_commenu_strike_name")   .. "\n" .. WG.Translate("interface", "startup_commenu_strike_desc")
	commTips["LuaUI/Images/startup_info_selector/chassis_commsupport.png"] = WG.Translate("interface", "startup_commenu_engineer_name") .. "\n" .. WG.Translate("interface", "startup_commenu_engineer_desc")
	commTips["LuaUI/Images/startup_info_selector/chassis_cremcom.png"]     = WG.Translate("interface", "startup_commenu_campaign_name") .. "\n" .. WG.Translate("interface", "startup_commenu_campaign_desc")
end
regenerateCommTips()

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

-- Places the shown buttons like Chili's Grid: as many columns as rows, if possible.
local function UpdateButtons()
	mainWindow:Set("hideTrainers", options.hideTrainers.value)
	local shown = {}
	for i = 1, #buttonData do
		local show = not (options.hideTrainers.value and buttonData[i].trainer and #buttonData > 4)
		mainWindow:SetStyle("comm" .. i, "display", (show and "block") or "none")
		if show then
			shown[#shown + 1] = i
		end
	end
	
	local columns = math.ceil((#shown)^0.5)
	local rows = math.ceil(#shown/columns)
	local cellWidth = (WINDOW_WIDTH - 10)/columns
	local cellHeight = (WINDOW_HEIGHT - 51)/rows
	local imageSize = math.min(cellWidth - 24, cellHeight - 34)
	for i = 1, #shown do
		local id = "comm" .. shown[i]
		mainWindow:SetStyle(id, "left", ((i - 1)%columns)*cellWidth + 10 .. "dp")
		mainWindow:SetStyle(id, "top", math.floor((i - 1)/columns)*cellHeight + 10 .. "dp")
		mainWindow:SetStyle(id, "width", cellWidth - 10 .. "dp")
		mainWindow:SetStyle(id, "height", cellHeight - 10 .. "dp")
		mainWindow:SetStyle(id .. "-image", "left", (cellWidth - 10 - imageSize)/2 .. "dp")
		mainWindow:SetStyle(id .. "-image", "top", (cellHeight - 20 - imageSize)/2 .. "dp")
		mainWindow:SetStyle(id .. "-image", "width", imageSize .. "dp")
		mainWindow:SetStyle(id .. "-image", "height", imageSize .. "dp")
	end
end

local function UpdateTooltips()
	mainWindow:Set("showModules", options.showModules.value)
	for i = 1, #buttonData do
		mainWindow:SetTooltip("comm" .. i, ((options.showModules.value and (buttonData[i].tooltip .. "\n\n\n")) or "") .. (commTips[buttonData[i].image] or ""))
	end
end

options_path = 'Settings/HUD Panels/Commander Selector'
options = {
	hideTrainers = {
		name = WG.Translate("interface", "startup_commenu_hide_default_commanders"),
		desc = WG.Translate("interface", "startup_commenu_sitelink"),
		-- use the below after Chobby replaces site for customisation
		-- desc = 'You can customize your commanders before the game, in the main menu.',
		type = 'bool',
		value = false,
		noHotkey = true,
		OnChange = function(self)
			if mainWindow then
				UpdateButtons()
			end
		end
	},
	showModules = {
		name = WG.Translate("interface", "startup_commenu_module_tooltips"),
		type = 'bool',
		value = false,
		noHotkey = true,
		OnChange = function(self)
			if mainWindow then
				UpdateTooltips()
			end
		end
	},
	cameraZoom = {
		name = 'Zoom camera to start position',
		type = 'bool',
		value = true,
		noHotkey = true,
	},
	cameraZoomDistance = {
		name = 'Start position zoom distance',
		desc = "Distance that the start position zoom zooms the camera to.",
		type = 'number',
		value = 1100,
		min = 400, max = 3000, step = 50,
		noHotkey = true,
	},
}
--------------------------------------------------------------------------------
--------------------------------------------------------------------------------


local function PlaySound(filename, ...)
	local path = filename..".wav"
	if (VFS.FileExists(path)) then
		Spring.PlaySoundFile(path, ...)
	else
	--Spring.Echo(filename)
		Spring.Echo("<Startup Info Selector>: Error - file "..path.." doesn't exist.")
	end
end

function widget:ViewResize(viewSizeX, viewSizeY)
	vsx = viewSizeX
	vsy = viewSizeY
	if WG.uiScale and WG.uiScale ~= 1 then
		vsx, vsy = vsx/(WG.uiScale or 1), vsy/(WG.uiScale or 1)
	end
	if mainWindow then
		mainWindow:SetPos(
			math.floor((vsx - WINDOW_WIDTH)/2),
			math.floor((vsy - WINDOW_HEIGHT)/2)
		)
	end
end

local function GetStartZoomBounds()
	if fixedStartPos then
		local teamID = Spring.GetMyTeamID()
		local teamInfo = teamID and select(7, Spring.GetTeamInfo(teamID))
		local x, z = tonumber(teamInfo.start_x), tonumber(teamInfo.start_z)
		if not x then
			x, _, z = Spring.GetTeamStartPosition(teamID)
		end
		return x, z, x, z, 0, options.cameraZoomDistance.value, 0
	end

	local minX, minZ, maxX, maxZ, maxY = Game.mapSizeX, Game.mapSizeZ, 0, 0, 0

	local myBoxID = Spring.GetTeamRulesParam(Spring.GetMyTeamID(), "start_box_id")
	if not myBoxID then
		return minX, minZ, maxX, maxZ, maxY
	end

	local rawBoxes = GetRawBoxes()
	if not rawBoxes then
		return minX, minZ, maxX, maxZ, maxY
	end

	local myBox = rawBoxes[myBoxID]
	if not myBox then
		return minX, minZ, maxX, maxZ, maxY
	end

	local polygons = myBox.boxes
	if not polygons then
		return minX, minZ, maxX, maxZ, maxY
	end

	for i = 1, #polygons do
		local vertices = polygons[i]
		for j = 1, #vertices do
			local vertex = vertices[j]
			minX = math.min(minX, vertex[1])
			minZ = math.min(minZ, vertex[2])
			maxX = math.max(maxX, vertex[1])
			maxZ = math.max(maxZ, vertex[2])
			maxY = math.max(maxY, Spring.GetGroundHeight(vertex[1], vertex[2]))
		end
	end

	return minX, minZ, maxX, maxZ, maxY
end

local function ZoomToStart()
	local minX, minZ, maxX, maxZ, maxY, height, smoothness = GetStartZoomBounds()
	SetCameraTargetBox(minX, minZ, maxX, maxZ, 1000, maxY, smoothness or 0.67, true, height)
	if WG.DelaySmoothCam then
		WG.DelaySmoothCam((smoothness or 0.67) + 0.2)
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local function Close(permanently, wantMoveCamera)
	if mainWindow then
		mainWindow:Hide()
	end

	if wantMoveCamera and not Spring.GetSpectatingState() then
		ZoomToStart()
	end

	if permanently and mainWindow then
		mainWindow:Dispose()
		buttonWindow:Dispose()
		mainWindow, buttonWindow = nil, nil
		widgetHandler:RemoveAction(actionShow)
	end
end

local function OpenWindow()
	mainWindow:Show()
	mainWindow:BringToFront()
end

-- Changes an option and its check box in the settings menu.
local function ToggleOption(option)
	local value = not option.value
	if option.epic_reference then
		option.epic_reference.checked = value
		option.epic_reference.state.checked = value
		option.epic_reference:Invalidate()
	end
	option.value = value
end

local COMMANDER_RML = [[
<texture id="ID-image" src="IMAGE"/>
<div class="name" id="ID-name"></div>
]]

local function AddCommanderButton(index, option)
	local id = "comm" .. index
	mainWindow:AddElement("commanders", id, "zk-button", (COMMANDER_RML:gsub("ID", id):gsub("IMAGE", option.image or "")))
	mainWindow:SetText(id .. "-name", option.name)
	mainWindow:OnClick(id, function()
		Spring.SendLuaRulesMsg("customcomm:" .. option.commProfile)
		Spring.SendCommands({'say a:I choose: ' .. option.name .. '!'})
		Close(false, true)
	end)
	buttonData[index] = {
		trainer = option.trainer,
		tooltip = option.tooltip:gsub("\t", "  "), -- Chili draws a tab as wide as two spaces
		image = option.image,
	}
end

local function CreateMainWindow()
	mainWindow = RmlWindow.New(widget, {
		name = "commanderSelectorWindow",
		document = "LuaUI/Widgets/rmlui/startup_selector.rml",
		modelName = "zk_startup_selector",
		model = {
			hideTrainers = false,
			showModules = false,
		},
		x = math.floor((vsx - WINDOW_WIDTH)/2),
		y = math.floor((vsy - WINDOW_HEIGHT)/2),
		width = WINDOW_WIDTH + 20,
		height = WINDOW_HEIGHT + 12,
		dockable = false,
	})
	if not mainWindow then
		return false
	end

	for i = 1, #optionData do
		AddCommanderButton(i, optionData[i])
	end
	UpdateButtons()

	mainWindow:SetStyle("hide-trainers", "display", (#optionData > 4 and "block") or "none")
	mainWindow:OnClick("hide-trainers", function()
		ToggleOption(options.hideTrainers)
		UpdateButtons()
	end)
	mainWindow:OnClick("show-modules", function()
		ToggleOption(options.showModules)
		UpdateTooltips()
	end)
	mainWindow:SetStyle("close", "left", WINDOW_WIDTH*0.55 .. "dp")
	mainWindow:SetStyle("close", "width", WINDOW_WIDTH*0.4 .. "dp")
	mainWindow:OnClick("close", function()
		Close(false, false)
	end)
	return true
end

-- The button at the edge of the screen that opens the window again
local function CreateButtonWindow()
	buttonWindow = RmlWindow.New(widget, {
		name = "commanderSelectorButton",
		document = "LuaUI/Widgets/rmlui/startup_selector_button.rml",
		right = 0,
		y = 160,
		width = 64,
		height = 64,
		dockable = false,
		tweakDraggable = true,
	})
	if not buttonWindow then
		return false
	end
	buttonWindow:OnClick("open", function()
		Spring.SendCommands({"luaui " .. actionShow})
	end)
	return true
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
local function languageChanged ()
	regenerateCommTips()
	options.showModules.name = WG.Translate("interface", "startup_commenu_module_tooltips")
	options.hideTrainers.name = WG.Translate("interface", "startup_commenu_hide_default_commanders")
	options.hideTrainers.desc = WG.Translate("interface", "startup_commenu_sitelink")

	if mainWindow then
		UpdateTooltips()
		mainWindow:SetText("title", WG.Translate("interface", "startup_commenu_title"))
		mainWindow:SetText("show-modules-text", options.showModules.name)
		mainWindow:SetText("hide-trainers-text", options.hideTrainers.name)
		mainWindow:SetTooltip("hide-trainers", options.hideTrainers.desc)
		mainWindow:SetText("close", WG.Translate("interface", "startup_commenu_close"))
		buttonWindow:SetTooltip("open", WG.Translate("interface", "startup_commenu_open"))
	end
end

function widget:Initialize()
	WG.ZoomToStart = ZoomToStart
	optionData = include("Configs/startup_info_selector.lua")

	if UnitDefNames.unitdefs_failed_to_load then
		widgetHandler:RemoveWidget()
		return
	end
	if CheckForSpec() then
		return
	end

	-- FIXME: because this code runs before gadget:GameLoad(), the selector window pops up
	-- even if comm is already selected
	-- nothing serious, just annoying
	local playerID = Spring.GetMyPlayerID()
	local teamID = Spring.GetMyTeamID()
	local teamInfo = teamID and select(7, Spring.GetTeamInfo(teamID))
	if (teamInfo and teamInfo.staticcomm) or isMission then
		wantClose = true
		return
	end
	
	if ((coop and playerID and Spring.GetGameRulesParam("commSpawnedPlayer"..playerID) == 1)
	or (not coop and Spring.GetTeamRulesParam(teamID, "commSpawned") == 1)
	or Spring.GetSpectatingState() or Spring.IsReplay())
	--and (not Spring.IsCheatingEnabled())
	then
		noComm = true -- will prevent window from auto-appearing; can still be brought up from the button
	end

	vsx, vsy = Spring.GetViewGeometry()

	if (not noComm) then
		if not (CreateButtonWindow() and CreateMainWindow()) then
			widgetHandler:RemoveWidget()
			return
		end
		widgetHandler:AddAction(actionShow, OpenWindow, nil, "t")
		if Spring.GetGameSeconds() <= 0 then
			buttonWindow:Show()
		end
		OpenWindow()
	end

	WG.InitializeTranslation (languageChanged, GetInfo().name)
end

-- hide window if game was loaded
local timer = 0
local startPosTimer = 0
function widget:Update(dt)
	if timer then
		timer = timer + dt
		if timer >= 0.01 then
			if wantClose then
				Close(true, wantClose)
			end
			timer = false
		end
	end
	
	if startPosTimer and options.cameraZoom.value and (not isMission) then
		startPosTimer = startPosTimer + dt
		if Spring.GetGameFrame() <= 0 then
			if startPosTimer > 0.1 then
				local _, active, spec, teamID = Spring.GetPlayerInfo(Spring.GetMyPlayerID(), false)
				if not spec then
					local x, y, z = Spring.GetTeamStartPosition(teamID)
					if not (x == 0 and y == 0 and z == 0) then
						if WG.DelaySmoothCam then
							WG.DelaySmoothCam(1)
						end
						SetCameraTarget(x, y, z, 0.8, nil, options.cameraZoomDistance.value)
						startPosTimer = false
					end
				end
			end
		else
			startPosTimer = false
		end
	end
end

function widget:Shutdown()
	Close(true, false)
	WG.ShutdownTranslation(GetInfo().name)
end

function widget:GameStart()
	Close(true, false)
end

-- this a pretty retarded place to put this but:
-- Update can fire before the game is actually loaded
-- GameStart is the actual game starting (not loading finished)
-- there is probably some better way
function widget:DrawWorld()
	if (Spring.GetGameFrame() < 1) then
		PlaySound("sounds/reply/advisor/command_console_activated", 1, 'ui')
	end
	widgetHandler:RemoveCallIn('DrawWorld')
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
