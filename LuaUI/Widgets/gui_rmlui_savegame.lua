--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:GetInfo()
	return {
		name      = "RmlUi Save Game Menu",
		desc      = "Implements autosaves and the save menu (RmlUi port of Chili Save Game Menu)",
		author    = "KingRaptor",
		date      = "2016.11.24",
		license   = "GNU GPL, v2 or later",
		layer     = -9999,
		enabled   = false
	}
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local MODEL_NAME = "zk_savegame"
local DOC_PATH = "LuaUI/Widgets/rmlui/savegame.rml"

local rmlContext, document, dm

local function MarkDirty(...)
	if not dm then return end
	for i = 1, select('#', ...) do
		dm:__SetDirty((select(i, ...)))
	end
end

local SAVEGAME_BUTTON_HEIGHT = 128
local SAVE_DIR = "Saves"
local SAVE_DIR_LENGTH = string.len(SAVE_DIR) + 2
local MAX_SAVES = 99999

local LOAD_GAME_STRING = "loadFilename "
local SAVE_TYPE = "save "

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

local function trim(str)
	return str:match'^()%s*$' and '' or str:match'^%s*(.*%S)'
end

--------------------------------------------------------------------------------
-- Savegame utlity functions
--------------------------------------------------------------------------------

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
		if not VFS.FileExists(SAVE_DIR .. "/" .. name .. num .. ".lua") then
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
		.. "\n" .. (WG.Translate("interface", "time_ingame") or "Ingame time") .. ": " .. SecondsToClock((saveFile.totalGameframe or saveFile.gameframe or 0)/30)
		.. "\n" .. WriteDate(saveFile.date)
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local function SaveGame(filename, description, requireOverwrite)
	local success, err = pcall(
		function()
			Spring.CreateDir(SAVE_DIR)
			filename = (filename and trim(filename)) or FindFirstEmptySaveSlot("save")
			local path = SAVE_DIR .. "/" .. filename .. ".lua"
			local saveData = {}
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

			if requireOverwrite then
				Spring.SendCommands(SAVE_TYPE .. filename .. " -y")
			else
				Spring.SendCommands(SAVE_TYPE .. filename)
			end
			Spring.Log(widget:GetInfo().name, LOG.INFO, "Saved game to " .. path)

			if dm then
				dm.visible = false
			end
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
-- Data model / UI
--------------------------------------------------------------------------------

local model
model = {
	visible = false,
	save_mode = true,
	load_mode = false,
	title = 'Save Game',
	filename = '',
	description = '',
	saves = {},
	confirm_visible = false,
	confirm_text = '',
	close = function()
		model.visible = false
		if dm then dm:__SetDirty("visible") end
		MarkDirty("visible")
		if document then document:Hide() end
	end,
	click_save = function()
		MarkDirty("confirm_text", "confirm_action", "confirm_filename", "confirm_visible", "visible", "saves")
		local filename = model.filename
		if filename and string.len(filename) ~= 0 then
			filename = trim(filename)
			filename = string.gsub(filename, " ", "_")
			if filename and VFS.FileExists(SAVE_DIR .. "/" .. filename .. ".lua") then
				model.confirm_text = WG.Translate("interface", "save_overwrite_confirm") or ("Save \"" .. filename .. "\" already exists. Overwrite?")
				if dm then dm:__SetDirty("confirm_text") end
				model.confirm_action = 'overwrite_save'
				if dm then dm:__SetDirty("confirm_action") end
				model.confirm_filename = filename
				if dm then dm:__SetDirty("confirm_filename") end
				model.confirm_visible = true
				if dm then dm:__SetDirty("confirm_visible") end
			else
				SaveGame(filename, model.description)
				model.visible = false
				if dm then dm:__SetDirty("visible") end
			end
		end
	end,
	click_load = function()
		MarkDirty("confirm_text", "confirm_action", "confirm_filename", "confirm_visible")
		local filename = model.filename
		if filename and string.len(filename) ~= 0 then
			model.confirm_text = WG.Translate("interface", "load_confirm") or ("Loading will lose any unsaved progress.\nDo you wish to continue?")
			if dm then dm:__SetDirty("confirm_text") end
			model.confirm_action = 'load'
			if dm then dm:__SetDirty("confirm_action") end
			model.confirm_filename = filename
			if dm then dm:__SetDirty("confirm_filename") end
			model.confirm_visible = true
			if dm then dm:__SetDirty("confirm_visible") end
		end
	end,
	click_entry = function(ev, filename)
		if not filename then return end
		MarkDirty("confirm_text", "confirm_action", "confirm_filename", "confirm_visible", "visible")
		if model.save_mode then
			local description
			for i = 1, #model.saves do
				if model.saves[i].filename == filename then
					description = model.saves[i].raw_description
					break
				end
			end
			if filename and VFS.FileExists(SAVE_DIR .. "/" .. filename .. ".lua") then
				model.confirm_text = WG.Translate("interface", "save_overwrite_confirm") or ("Save \"" .. filename .. "\" already exists. Overwrite?")
				if dm then dm:__SetDirty("confirm_text") end
				model.confirm_action = 'overwrite_save'
				if dm then dm:__SetDirty("confirm_action") end
				model.confirm_filename = filename
				if dm then dm:__SetDirty("confirm_filename") end
				model.confirm_description = description
				if dm then dm:__SetDirty("confirm_description") end
				model.confirm_visible = true
				if dm then dm:__SetDirty("confirm_visible") end
			else
				SaveGame(filename, description)
				model.visible = false
				if dm then dm:__SetDirty("visible") end
			end
		else
			model.confirm_text = WG.Translate("interface", "load_confirm") or ("Loading will lose any unsaved progress.\nDo you wish to continue?")
			if dm then dm:__SetDirty("confirm_text") end
			model.confirm_action = 'load'
			if dm then dm:__SetDirty("confirm_action") end
			model.confirm_filename = filename
			if dm then dm:__SetDirty("confirm_filename") end
			model.confirm_visible = true
			if dm then dm:__SetDirty("confirm_visible") end
		end
	end,
	click_delete = function(ev, filename)
		if not filename then return end
		model.confirm_text = "Are you sure you want to delete this save?"
		if dm then dm:__SetDirty("confirm_text") end
		model.confirm_action = 'delete'
		if dm then dm:__SetDirty("confirm_action") end
		model.confirm_filename = filename
		if dm then dm:__SetDirty("confirm_filename") end
		model.confirm_visible = true
		if dm then dm:__SetDirty("confirm_visible") end
	end,
	confirm_yes = function()
		local action = model.confirm_action
		local filename = model.confirm_filename
		model.confirm_visible = false
		if dm then dm:__SetDirty("confirm_visible") end
		MarkDirty("confirm_visible")
		if action == 'overwrite_save' then
			DeleteSave(filename)
			SaveGame(filename, model.confirm_description, true)
		elseif action == 'load' then
			LoadGameByFilename(filename)
		elseif action == 'delete' then
			DeleteSave(filename)
			local saves = GetSaves()
			local t = dm and dm:__GetTable()
			if t then
				t.saves = {}
				for i = 1, #saves do
					t.saves[i] = {
						filename = saves[i].filename,
						desc = GetSaveDescText(saves[i]),
						raw_description = saves[i].description,
					}
				end
				dm:__SetDirty("saves")
			end
		end
	end,
	confirm_no = function()
		model.confirm_visible = false
		if dm then dm:__SetDirty("confirm_visible") end
		MarkDirty("confirm_visible")
	end,
}

local function FillSavesList()
	local saves = GetSaves()
	local t = dm:__GetTable()
	t.saves = {}
	for i = 1, #saves do
		t.saves[i] = {
			filename = saves[i].filename,
			desc = GetSaveDescText(saves[i]),
			raw_description = saves[i].description,
		}
	end
	dm:__SetDirty("saves")
end

local function CreateWindow(saveMode)
	if document then
		document:Show()
	end
	model.visible = false
	if dm then dm:__SetDirty("visible") end
	model.save_mode = saveMode
	if dm then dm:__SetDirty("save_mode") end
	model.load_mode = not saveMode
	if dm then dm:__SetDirty("load_mode") end
	model.title = saveMode and "Save Game" or "Load Game"
	if dm then dm:__SetDirty("title") end
	model.filename = ''
	if dm then dm:__SetDirty("filename") end
	model.description = ''
	if dm then dm:__SetDirty("description") end
	model.confirm_visible = false
	if dm then dm:__SetDirty("confirm_visible") end

	if WG.crude and WG.crude.AllowPauseOnMenuChange and WG.crude.AllowPauseOnMenuChange(true) then
		Spring.SendCommands("pause 1")
	end

	FillSavesList()
	model.visible = true
	if dm then dm:__SetDirty("visible") end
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
	if not RmlUi then
		widgetHandler:RemoveWidget(self)
		return
	end

	rmlContext = RmlUi.GetContext("shared")
	dm = rmlContext:OpenDataModel(MODEL_NAME, model)
	if not dm then
		Spring.Log(widget:GetInfo().name, LOG.ERROR, "failed to open data model")
		widgetHandler:RemoveWidget(self)
		return
	end

	document = rmlContext:LoadDocument(DOC_PATH, widget)
	if not document then
		Spring.Log(widget:GetInfo().name, LOG.ERROR, "failed to load document")
		widgetHandler:RemoveWidget(self)
		return
	end
	document:Hide()

	WG.SaveGame = externalFunctions
end

function widget:Shutdown()
	if document then
		document:Close()
		document = nil
	end
	if rmlContext and dm then
		rmlContext:RemoveDataModel(MODEL_NAME)
		dm = nil
	end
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
