local versionNumber = "1.337"
--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
function widget:GetInfo()
	return {
		name	= "Startup Info and Selector",
		desc	= "[v" .. string.format("%s", versionNumber ) .. "] Shows important information and options on startup.",
		author	= "SirMaverick",
		date	= "2009,2010",
		license	= "GNU GPL, v2 or later",
		layer	= 0,
		enabled	= true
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
local GetRawBoxes = VFS.Include("LuaUI/Headers/startbox_utilities.lua")
--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
--[[
-- Features:
_ Show a windows at game start with pictures to choose commander type.
]]--
--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
local spGetGameRulesParam = Spring.GetGameRulesParam
local coop = false

local Chili
local Window
local ScrollPanel
local Grid
local Label
local screen0
local Image
local Button

local vsx, vsy = Spring.GetViewGeometry()
local modoptions = Spring.GetModOptions() --used in LuaUI\Configs\startup_info_selector.lua for planetwars
local isMission = (modoptions.singleplayercampaignbattleid or Spring.GetGameRulesParam("is_mod_mission") == 1)
local fixedStartPos = modoptions.fixedstartpos
local selectorShown = false
local mainWindow
local scroll
local grid
local trainerCheckbox
local showModulesCheckbox
local sideOpenButton
local closeButton
local showModulesCheckbox
local buttonData = {}
local buttonLabels = {}
local trainerLabels = {}
local actionShow = "showstartupinfoselector"
local optionData

local noComm = false
local wantClose = false

local WINDOW_WIDTH = 720
local WINDOW_HEIGHT = 480
local BUTTON_WIDTH = 128
local BUTTON_HEIGHT = 128

if (vsx < 1024 or vsy < 768) then
	--shrinker
	WINDOW_WIDTH = vsx*(WINDOW_WIDTH/1024)
	WINDOW_HEIGHT = vsy*(WINDOW_HEIGHT/768)
	BUTTON_WIDTH = vsx*(BUTTON_WIDTH/1024)
	BUTTON_HEIGHT = vsy*(BUTTON_HEIGHT/768)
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

--local wantLabelUpdate = false
--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- wait for next screenframe so Grid can resize its elements first	-- doesn't actually work
local function ToggleTrainerButtons(bool)
	for i=1,#buttonData do
		if buttonData[i].trainer and (#buttonData > 4) then
			if bool then
				grid:AddChild(buttonData[i].control)
			else
				grid:RemoveChild(buttonData[i].control)
			end
		end
	end
end

local function ToggleModuleTooltip(bool)
	for i = 1, #buttonData do
		buttonData[i].control.tooltip = ((bool and (buttonData[i].tooltip .. "\n\n\n")) or "") .. (commTips[buttonData[i].image] or "")
		buttonData[i].control:Invalidate()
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
			if trainerCheckbox then
				trainerCheckbox.checked = self.value
				trainerCheckbox.state.checked = self.value
				trainerCheckbox:Invalidate()
			end
			ToggleTrainerButtons(not self.value)
		end
	},
	showModules = {
		name = WG.Translate("interface", "startup_commenu_module_tooltips"),
		type = 'bool',
		value = false,
		noHotkey = true,
		OnChange = function(self)
			if showModulesCheckbox then
				showModulesCheckbox.checked = self.value
				showModulesCheckbox.state.checked = self.value
				showModulesCheckbox:Invalidate()
			end
			ToggleModuleTooltip(self.value)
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

local function RemoveSideButton()
	if not buttonWindow then
		return
	end

	screen0:RemoveChild(buttonWindow)
	buttonWindow:Dispose()
	buttonWindow = nil
	widgetHandler:RemoveAction(actionShow)
end

local cameraAlreadyMoved = false
function WG.ZoomToStart()
	cameraAlreadyMoved = true
	local minX, minZ, maxX, maxZ, maxY, height, smoothness = GetStartZoomBounds()
	SetCameraTargetBox(minX, minZ, maxX, maxZ, 1000, maxY, smoothness or 0.67, true, height)
	if WG.DelaySmoothCam then
		WG.DelaySmoothCam((smoothness or 0.67) + 0.2)
	end
end

function Close(permanently, wantMoveCamera)
	if mainWindow then
		mainWindow:Dispose()
	end

	local moveCamera = wantMoveCamera and not cameraAlreadyMoved and not Spring.GetSpectatingState()
	if moveCamera then
		WG.ZoomToStart()
	end

	if permanently then
		RemoveSideButton()
	end
end

local function CreateWindow()
	if mainWindow then
		mainWindow:Dispose()
	end

	local numColumns = math.floor(WINDOW_WIDTH/BUTTON_WIDTH)
	local numRows = math.ceil(#optionData/numColumns)

	mainWindow = Window:New{
		name = "commanderSelectorWindow",
		resizable = false,
		draggable = false,
		dockable = false,
		clientWidth  = WINDOW_WIDTH,
		clientHeight = WINDOW_HEIGHT,
		x = math.floor((vsx - WINDOW_WIDTH)/2),
		y = math.floor((vsy - WINDOW_HEIGHT)/2),
		classname = "main_window",
		parent = screen0,
		caption = WG.Translate("interface", "startup_commenu_title"),
	}
	--scroll = ScrollPanel:New{
	--	parent = mainWindow,
	--	horizontalScrollbar = false,
	--	bottom = 36,
	--	x = 2,
	--	y = 12,
	--	right = 2,
	--}
	grid = Grid:New{
		parent = mainWindow,
		autosize = false,
		resizeItems = true,
		x=0, right=0,
		y=3, bottom=38,
		centerItems = false,
	}
	-- add posters
	local i = 0
	for index, option in ipairs(optionData) do
		i = i + 1
		local hideButton = options.hideTrainers.value and option.trainer and (#optionData > 4)
		
		local tooltip = ((options.showModules.value and (option.tooltip .. "\n\n\n")) or "") .. (commTips[option.image] or "")
		
		local button = Button:New {
			parent = (not hideButton) and grid or nil,
			caption = "",
			valign = "bottom",
			tooltip = tooltip, --added comm name under cursor on tooltip too, like for posters
			width = BUTTON_WIDTH,
			height = BUTTON_HEIGHT,
			padding = {5,5,5,5},
			OnClick = {function()
				Spring.SendLuaRulesMsg("customcomm:"..option.commProfile)
				Spring.SendCommands({'say a:I choose: '..option.name..'!'})
				Close(false, true)
			end},
		}
		
		buttonData[i] = {
			control = button,
			trainer = option.trainer,
			tooltip = option.tooltip,
			image = option.image,
		}
		
		local image = Image:New{
			parent = button,
			file = option.image,--lookup Configs/startup_info_selector.lua to get optiondata
			tooltip = option.tooltip,
			x = 2,
			y = 2,
			right = 2,
			bottom = 12,
		}
		local label = Label:New{
			parent = button,
			x = 0, right = 0,
			bottom = 4,
			caption = option.name,
			align = "center",
			autosize = false,
			font = {size = 14},
		}
		--if option.trainer then
		--	local trainerLabel = Label:New{
		--		parent = image,
		--		x = 0, right = 0,
		--		y = "50%",
		--		caption = "TRAINER",
		--		align = "center",
		--		autosize = false,
		--		font = {color = {1,0.2,0.2,1}, size=16, outline=true, outlineColor={1,1,1,0.8}},
		--	}
		--	trainerLabels[i] = trainerLabel
		--end
	end
	local cbWidth = WINDOW_WIDTH*0.4
	closeButton = Button:New{
		parent = mainWindow,
		caption = WG.Translate("interface", "startup_commenu_close"),
		width = cbWidth,
		x = WINDOW_WIDTH*0.5 + (WINDOW_WIDTH*0.5 - cbWidth)/2,
		height = 30,
		bottom = 5,
		OnClick = {function() Close(false, false) end}
	}
	if #optionData > 4 then
		trainerCheckbox = Chili.Checkbox:New{
			parent = mainWindow,
			x = 160,
			bottom = 5,
			width = 180,
			caption = options.hideTrainers.name,
			tooltip = options.hideTrainers.desc,
			checked = options.hideTrainers.value,
			OnChange = { function(self)
				-- this is called *before* the 'checked' value is swapped, hence negation everywhere
				if options.hideTrainers.epic_reference then
					options.hideTrainers.epic_reference.checked = not self.checked
					options.hideTrainers.epic_reference.state.checked = not self.checked
					options.hideTrainers.epic_reference:Invalidate()
				end
				options.hideTrainers.value = not self.checked
				ToggleTrainerButtons(self.checked)
			end },
		}
	end
	showModulesCheckbox = Chili.Checkbox:New{
		parent = mainWindow,
		x = 16,
		bottom = 5,
		width = 115,
		caption = options.showModules.name,
		tooltip = options.showModules.desc,
		checked = options.showModules.value,
		OnChange = { function(self)
			-- this is called *before* the 'checked' value is swapped, hence negation everywhere
			if options.showModules.epic_reference then
				options.showModules.epic_reference.checked = not self.checked
				options.showModules.epic_reference.state.checked = not self.checked
				options.showModules.epic_reference:Invalidate()
			end
			options.showModules.value = not self.checked
			ToggleModuleTooltip(not self.checked)
		end },
	}
	grid:Invalidate()
end
--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
local function languageChanged ()
	regenerateCommTips()

	local optShowModules = options.showModules
	optShowModules.name = WG.Translate("interface", "startup_commenu_module_tooltips")
	if showModulesCheckbox then
		showModulesCheckbox.caption = optShowModules.name
		showModulesCheckbox:Invalidate()
	end
	ToggleModuleTooltip(optShowModules.value)

	local optHideTrainers = options.hideTrainers
	optHideTrainers.name = WG.Translate("interface", "startup_commenu_hide_default_commanders")
	optHideTrainers.desc = WG.Translate("interface", "startup_commenu_sitelink")
	if trainerCheckbox then
			trainerCheckbox.caption = optHideTrainers.name
			trainerCheckbox.tooltip = optHideTrainers.desc
			trainerCheckbox:Invalidate()
	end

	if sideOpenButton then
		sideOpenButton.tooltip = WG.Translate("interface", "startup_commenu_open")
	end

	if closeButton then
		closeButton.caption = WG.Translate("interface", "startup_commenu_close")
		closeButton:Invalidate()
	end

	if mainWindow then
		mainWindow.caption = WG.Translate("interface", "startup_commenu_title")
		mainWindow:Invalidate()
	end
end

function widget:Initialize()
	optionData = include("Configs/startup_info_selector.lua")

	if not (WG.Chili) or UnitDefNames.unitdefs_failed_to_load then
		widgetHandler:RemoveWidget()
		return
	end
	CheckForSpec()

	-- chili setup
	Chili = WG.Chili
	Window = Chili.Window
	ScrollPanel = Chili.ScrollPanel
	Grid = Chili.Grid
	Label = Chili.Label
	screen0 = Chili.Screen0
	Image = Chili.Image
	Button = Chili.Button
	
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
		widgetHandler:AddAction(actionShow, CreateWindow, nil, "t")
		buttonWindow = Window:New{
			resizable = false,
			draggable = false,
			width = 64,
			height = 64,
			right = 0,
			y = 160,
			tweakDraggable = true,
			color = {0, 0, 0, 0},
			padding = {0, 0, 0, 0},
			itemMargin = {0, 0, 0, 0}
		}
		if Spring.GetGameSeconds() <= 0 then
			screen0:AddChild(buttonWindow)
		end
		
		sideOpenButton = Button:New{
			parent = buttonWindow,
			caption = '',
			tooltip = WG.Translate("interface", "startup_commenu_open"),
			width = "100%",
			height = "100%",
			x = 0,
			y = 0,
			classname = "overlay_button",
			OnClick = {function() Spring.SendCommands({"luaui "..actionShow}) end}
		}
		
		Image:New{
			parent = sideOpenButton,
			width="100%";
			height="100%";
			x=0;
			y=0;
			file = "LuaUI/Images/startup_info_selector/selecticon.png",
			keepAspect = false,
		}
		CreateWindow()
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
						cameraAlreadyMoved = true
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
end

function widget:GameStart()
	Close(true, false)
	widgetHandler:RemoveCallIn('Update')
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
