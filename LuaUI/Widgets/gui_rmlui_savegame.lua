--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:GetInfo()
	return {
		name      = "RmlUi Save Game Menu",
		desc      = "Implements autosaves and the save menu (RmlUi version of Save Game Menu)",
		author    = "KingRaptor, Sparkezel",
		date      = "2016.11.24",
		license   = "GNU GPL, v2 or later",
		layer     = -9999,
		enabled   = false,
		replaces  = "Save Game Menu",
	}
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
local RmlWindow = VFS.Include("LuaUI/Headers/rmlui/window.lua")

local SAVE_DIR = "Saves"
local SAVE_DIR_LENGTH = string.len(SAVE_DIR) + 2
local AUTOSAVE_DIR = SAVE_DIR .. "/auto"
local MAX_SAVES = 99999

local LOAD_GAME_STRING = "loadFilename "
local SAVE_TYPE = "save "
-- https://springrts.com/mantis/view.php?id=6219
-- https://springrts.com/mantis/view.php?id=6222

local mainWindow

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
options_path = 'Settings/Autosave'
options =
{
	enableautosave = {
		name = 'Enable Autosave',
		type = 'bool',
		value = false,
		simpleMode = true,
		everyMode = true,
	},
	autosaveFrequency = {
		name = 'Autosave Frequency (minutes)',
		type = 'number',
		min = 1, max = 60, step = 1,
		value = 10,
		simpleMode = true,
		everyMode = true,
	},
}

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local function WriteDate(dateTable)
	return string.format("%02d/%02d/%04d", dateTable.day, dateTable.month, dateTable.year)
	.. " " .. string.format("%02d:%02d:%02d", dateTable.hour, dateTable.min, dateTable.sec)
end

local function SecondsToClock(seconds)
	local seconds = tonumber(seconds)

	if seconds <= 0 then
		return "00:00";
	else
		hours = string.format("%02d", math.floor(seconds/3600));
		mins = string.format("%02d", math.floor(seconds/60 - (hours*60)));
		secs = string.format("%02d", math.floor(seconds - hours*3600 - mins *60));
		if seconds >= 3600 then
			return hours..":"..mins..":"..secs
		else
			return mins..":"..secs
		end
	end
end

local function DisposeWindow()
	if mainWindow then
		mainWindow:Dispose()
		mainWindow = nil
	end
end

local function trim(str)
  return str:match'^()%s*$' and '' or str:match'^%s*(.*%S)'
end

--------------------------------------------------------------------------------
-- Savegame utlity functions
--------------------------------------------------------------------------------
-- FIXME: currently unused as it doesn't seem to give the correct order
local function SortSavesByDate(a, b)
	if a == nil or b == nil then
		return false
	end
	--Spring.Echo(a.id, b.id, a.date.hour, b.date.hour, a.date.hour>b.date.hour)
	
	if a.date.year > b.date.year then return true end
	if a.date.yday > b.date.yday then return true end
	if a.date.hour > b.date.hour then return true end
	if a.date.min > b.date.min then return true end
	if a.date.sec > b.date.sec then return true end
	return false
end

local function SortSavesByFilename(a, b)
	if a == nil or b == nil then
		return false
	end
	if a.filename and b.filename then
		return a.filename < b.filename
	end
	return false
end

local function GetSaveExtension(path)
	if VFS.FileExists(path .. ".ssf") then
		return ".ssf"
	end
	return VFS.FileExists(path .. ".slsf") and ".slsf"
end

local function GetSaveWithExtension(path)
	local ext = GetSaveExtension(path)
	return ext and path .. ext
end

-- Returns the data stored in a save file
local function GetSave(path)
	local ret = nil
	local success, err = pcall(function()
		local saveData = VFS.Include(path)
		saveData.filename = string.sub(path, SAVE_DIR_LENGTH, -5)	-- pure filename without directory or extension
		saveData.path = path
		ret = saveData
	end)
	if (not success) then
		Spring.Log(widget:GetInfo().name, LOG.ERROR, "Error getting save " .. path .. ": " .. err)
	else
		local engineSaveFilename = GetSaveWithExtension(string.sub(path, 1, -5))
		if not engineSaveFilename then
			--Spring.Log(widget:GetInfo().name, LOG.ERROR, "Save " .. engineSaveFilename .. " does not exist")
			return nil
		else
			return ret
		end
	end
end

-- Loads the list of save files and their contents
local function GetSaves()
	Spring.CreateDir(SAVE_DIR)
	local saves = {}
	local savefiles = VFS.DirList(SAVE_DIR, "*.lua")
	for i = 1, #savefiles do
		local path = savefiles[i]
		local saveData = GetSave(path)
		if saveData then
			saves[#saves + 1] = saveData
		end
	end
	table.sort(saves, SortSavesByFilename)
	return saves
end

-- e.g. if save slots 1, 2, 5, and 7 are used, return 3
-- only use for save name fallback
local function FindFirstEmptySaveSlot(name)
	for i = 0, MAX_SAVES do
		local num = string.format("%05d", i)
		if not VFS.FileExists(SAVE_DIR .. "/" .. name.. num .. ".lua") then
			return name .. string.format("%05d", i)
		end
	end
	return name .. string.format("%05d", MAX_SAVES)
end

local function GetSaveDescText(saveFile)
	if not saveFile then return "" end
	return (saveFile.description or "no description")
		.. "\n" .. saveFile.gameName .. " " .. saveFile.gameVersion
		.. "\n" .. saveFile.map
		.. "\n" .. (WG.Translate("interface", "time_ingame") or "Ingame time").. ": " ..  SecondsToClock((saveFile.totalGameframe or saveFile.gameframe or 0)/30)
		.. "\n" .. WriteDate(saveFile.date)
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local function SaveGame(filename, description, requireOverwrite)
	local success, err = pcall(
		function()
			Spring.CreateDir(SAVE_DIR)
			filename = (filename and trim(filename)) or  FindFirstEmptySaveSlot("save")
			path = SAVE_DIR .. "/" .. filename .. ".lua"
			local saveData = {}
			--saveData.filename = filename
			saveData.date = os.date('*t')
			saveData.description = description or "No description"
			saveData.gameName = Game.gameName
			saveData.gameVersion = Game.gameVersion
			saveData.engineVersion = Spring.Utilities.GetEngineVersion()
			saveData.map = Game.mapName
			saveData.gameID = Game.gameID
			saveData.gameframe = Spring.GetGameFrame()
			saveData.totalGameframe = Spring.GetGameFrame()
			saveData.playerName = Spring.GetPlayerInfo(Spring.GetMyPlayerID(), false)
			table.save(saveData, path)
			
			-- TODO: back up existing save?
			--if VFS.FileExists(SAVE_DIR .. "/" .. filename) then
			--end
			
			if requireOverwrite then
				Spring.SendCommands(SAVE_TYPE .. filename .. " -y")
			else
				Spring.SendCommands(SAVE_TYPE .. filename)
			end
			Spring.Log(widget:GetInfo().name, LOG.INFO, "Saved game to " .. path)
			
			DisposeWindow()
		end
	)
	if (not success) then
		Spring.Log(widget:GetInfo().name, LOG.ERROR, "Error saving game: " .. err)
		return false
	end
	return filename
end

local function LoadGameByFilename(filename)
	local saveData = GetSave(SAVE_DIR .. '/' .. filename .. ".lua")
	if saveData then
		if Spring.GetMenuName and Spring.SendLuaMenuMsg and Spring.GetMenuName() then
			Spring.SendLuaMenuMsg(LOAD_GAME_STRING .. filename)
		else
			local ext = GetSaveExtension(SAVE_DIR .. '/' .. filename)
			if not ext then
				Spring.Log(widget:GetInfo().name, LOG.ERROR, "Error loading game: cannot find save file.")
				return
			end
			local success, err = pcall(
				function()
					-- This should perhaps be handled in chobby first?
					--Spring.Log(widget:GetInfo().name, LOG.INFO, "Save file " .. path .. " loaded")
					
					local script = [[
	[GAME]
	{
		SaveFile=__FILE__;
		IsHost=1;
		OnlyLocal=1;
		MyPlayerName=__PLAYERNAME__;
	}
	]]
					script = script:gsub("__FILE__", filename .. ext)
					script = script:gsub("__PLAYERNAME__", saveData.playerName)
					Spring.Reload(script)
				end
			)
			if (not success) then
				Spring.Log(widget:GetInfo().name, LOG.ERROR, "Error loading game: " .. err)
			end
		end
	else
		Spring.Log(widget:GetInfo().name, LOG.ERROR, "Save game " .. filename .. " not found")
	end
end

local function DeleteSave(filename)
	if not filename then
		Spring.Log(widget:GetInfo().name, LOG.ERROR, "No filename specified for save deletion")
	end
	local success, err = pcall(function()
		local pathNoExtension = SAVE_DIR .. "/" .. filename
		os.remove(pathNoExtension .. ".lua")
		local saveFilePath = GetSaveWithExtension(pathNoExtension)
		if saveFilePath then
			os.remove(saveFilePath)
		end
	end)
	if (not success) then
		Spring.Log(widget:GetInfo().name, LOG.ERROR, "Error deleting save " .. filename .. ": " .. err)
	end
end

--------------------------------------------------------------------------------
-- Save/Load UI
--------------------------------------------------------------------------------
local function SaveLoadConfirmationDialogPopup(filename, saveMode, description)
	local text
	if saveMode then
		text = WG.Translate("interface", "save_overwrite_confirm") or ("Save \"" .. filename .. "\" already exists. Overwrite?")
	else
		text = WG.Translate("interface", "load_confirm") or ("Loading will lose any unsaved progress.\nDo you wish to continue?")
	end
	
	local yesFunc = function()
			if (saveMode) then
				DeleteSave(filename)
				SaveGame(filename, description, true)
				-- TODO refresh UI
			else
				LoadGameByFilename(filename)
			end
		end
	WG.crude.MakeExitConfirmWindow(text, yesFunc, 78, true, false)
end

local function PromptSave(filename, description)
	filename = trim(filename)
	filename = string.gsub(filename, " ", "_")
	local saveExists = filename and VFS.FileExists(SAVE_DIR .. "/" .. filename .. ".lua") or false
	if saveExists then
		SaveLoadConfirmationDialogPopup(filename, true, description)
	else
		SaveGame(filename, description)
		WG.crude.KillSubWindow(false)
	end
end

-- Makes a button for a save game on the save/load screen
local function AddSaveEntryButton(id, saveFile, saveMode)
	mainWindow:AddElement("list", id, "entry",
		'<button class="zk-button" id="' .. id .. '-button"><div class="name">' .. RmlWindow.ToRml(saveFile.filename) .. '</div>'
		.. '<div class="description">' .. RmlWindow.ToRml(GetSaveDescText(saveFile), true) .. '</div></button>'
		.. '<button class="zk-button" id="' .. id .. '-delete"><div class="centered">'
		.. RmlWindow.ToRml(WG.Translate("interface", "delete") or "Delete") .. '</div></button>')

	mainWindow:OnClick(id .. "-button", function()
		if saveMode then
			PromptSave(saveFile.filename, saveFile.description)
		else
			SaveLoadConfirmationDialogPopup(saveFile.filename, false)
		end
	end)
	mainWindow:OnClick(id .. "-delete", function()
		local window = mainWindow
		WG.crude.MakeExitConfirmWindow("Are you sure you want to delete this save?", function()
			DeleteSave(saveFile.filename)
			if window == mainWindow then
				window:RemoveElement(id)
			end
		end, 78, false, false)
	end)
end

local function CreateWindow(saveMode)
	DisposeWindow()
	if WG.crude and WG.crude.AllowPauseOnMenuChange(true) then
		Spring.SendCommands("pause 1")
	end
	
	mainWindow = RmlWindow.New(widget, {
		name = 'zk_saveUI_saveWindow',
		document = "LuaUI/Widgets/rmlui/savegame.rml",
		x = Spring.GetViewGeometry() / 2 - 320,
		y = "20%",
		width = 640,
		height = "60%",
		minWidth = 50,
		minHeight = 50,
		dockable = false,
		draggable = true,
	})
	if not mainWindow then
		return
	end
	
	mainWindow:SetText("caption", saveMode and "Save Game" or "Load Game")
	mainWindow:SetText("save", WG.Translate("interface", "save") or "Save")
	mainWindow:SetText("close", WG.Translate("interface", "close") or "Close")
	mainWindow:SetStyle("save-controls", "display", saveMode and "block" or "none")
	
	local saves = GetSaves()
	for i = 1, #saves do
		AddSaveEntryButton("save" .. i, saves[i], saveMode)
	end
	
	for _, id in ipairs({"filename", "description"}) do
		mainWindow:OnChange(id, function(value)
			mainWindow:SetStyle(id .. "-hint", "display", value == "" and "block" or "none")
		end)
	end
	
	mainWindow:OnClick("save", function()
		local filename = mainWindow:GetElement("filename"):GetValue()
		if string.len(filename) ~= 0 then
			PromptSave(filename, mainWindow:GetElement("description"):GetValue())
		end
	end)
	mainWindow:OnClick("close", DisposeWindow)
	mainWindow:Show()
end

--------------------------------------------------------------------------------
-- External Functions
--------------------------------------------------------------------------------

local externalFunctions = {}

function externalFunctions.CreateSaveWindow()
	CreateWindow(true)
end

function externalFunctions.CreateLoadWindow()
	CreateWindow(false)
end

--------------------------------------------------------------------------------
-- callins
--------------------------------------------------------------------------------

function widget:Initialize()
	WG.SaveGame = externalFunctions
end

function widget:Shutdown()
	WG.SaveGame = nil
	DisposeWindow()
end

function widget:RecvLuaMsg(msg, playerID)
	if msg == "MatchmakerAutosaveRequired" then
		local description = "Autosave"
		if WG.campaign_planetInformation and WG.campaign_planetInformation.name then
			description = description .. " on planet " .. WG.campaign_planetInformation.name .. "."
		else
			description = description .. " from a skirmish game."
		end
		local saveName = SaveGame(FindFirstEmptySaveSlot("SaveMM"), description)
		if saveName then
			Spring.SendLuaMenuMsg("autosaveComplete_" .. saveName)
		end
	end
end

function widget:GameFrame(n)
	if not options.enableautosave.value then
		return
	end
	if options.autosaveFrequency.value == 0 then
		return
	end
	if n % (options.autosaveFrequency.value * 1800) == 0 and n ~= 0 then
		if Spring.GetSpectatingState() or Spring.IsReplay() or (not Spring.Utilities.Gametype.IsSinglePlayer()) then
			return
		end
		Spring.Log(widget:GetInfo().name, LOG.INFO, "Autosaving")
		SaveGame("autosave", "", true)
	end
end
