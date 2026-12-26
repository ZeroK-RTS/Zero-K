--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:GetInfo()
  return {
    name      = "RmlUi Inactivity Win",
    desc      = "GUI for winning the game through opponent inactivity (RmlUi version of Chili Inactivity Win).",
    author    = "GoogleFrog, Sparkezel",
    date      = "1 August 2015",
    license   = "GNU GPL, v2 or later",
    layer     = 0,
    enabled   = false,
    replaces  = "Chili Inactivity Win",
  }
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
local RmlWindow = VFS.Include("LuaUI/Headers/rmlui/window.lua")

local windowVisible = false
local timeSinceLastUpdate = 0
local mainWindow

local function GetDesiredWindowActivation()
	local allyTeamID = Spring.GetMyAllyTeamID()
	if not allyTeamID then
		return false
	end
	local inactivityWin = Spring.GetGameRulesParam("inactivity_win")
	if inactivityWin ~= allyTeamID then
		return false
	end
	
	local replay = Spring.IsReplay()
	if replay then
		return false
	end
	local specating = Spring.GetSpectatingState()
	if specating then
		return false
	end
	
	return true
end

function widget:Update(dt)
	timeSinceLastUpdate = timeSinceLastUpdate + dt
	if timeSinceLastUpdate < 0.2 then
		return
	end
	timeSinceLastUpdate = 0

	local desiredActive = GetDesiredWindowActivation()

	if desiredActive and Spring.IsGameOver() then
		desiredActive = false
	end
	
	if desiredActive ~= windowVisible then
		if desiredActive then
			windowVisible = true
			mainWindow:Show()
		else
			windowVisible = false
			mainWindow:Hide()
		end
	end
	
	if windowVisible then
		mainWindow:BringToFront()
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:Initialize()
	mainWindow = RmlWindow.New(widget, {
		name = "inactivityWindow2",
		document = "LuaUI/Widgets/rmlui/inactivity_win.rml",
		width = 280,
		height = 160,
		y = 80,
		right = 60,
		dockable = false,
		draggable = true,
		tweakDraggable = true,
	})
	if not mainWindow then
		widgetHandler:RemoveWidget()
		return
	end
	mainWindow:OnClick("win", function()
		Spring.SendCommands("luarules inactivitywin")
	end)
end
