--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:GetInfo()
	return {
		name = "RmlUi Music Player",
		desc = "Plays music by presence of combat (RmlUi port of Music Player 2)",
		author = "Craig Lawrence, Klon, xponen",
		date = "24 June 2015",
		license = "GNU GPL, v2 or later",
		layer = 1,
		handler = true,
		enabled = false
	}
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local MODEL_NAME = "zk_music_player"
local DOC_PATH = "LuaUI/Widgets/rmlui/music_player.rml"

local rmlContext, document, dm

local model
model = {
	panel_visible = false,
	track_name = '',
	progress_text = '',
	progress_visible = true,
}

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local function SetRandomSeed()
	local seed
	if seed then
		math.randomseed(seed)
		seed = math.random(1e8)
	end
end

local function Deduplicate(files)
	-- NOTE: local user file paths have backslashes "\" and may have upper case compared to the game version of it
	-- since we list all files with RAW_FIRST mode, we may have duplicate with those differences
	-- however Spring.PlaySoundStream will always play the local version of that file if it exists, no matter how the path is actually written
	local i = 1
	local file = files[i]
	if not file then
		return
	end
	local common = {}
	while file do
		local uni_file = file:lower():gsub('/', '\\')
		if common[uni_file] then
			table.remove(files, i)
		else
			common[uni_file] = true
			i = i + 1
		end
		file = files[i]
	end
end

local function FindAlbums(path)
	local musicTypes = {'war', 'peace', 'briefing', 'victory', 'defeat'}
	local vfsMode = VFS.RAW_FIRST
	local supportedFileTypes = '*.{ogg,mp3}'
	local albums = {}

	-- VFS.SubDirs returns paths with backslash on windows for local VFS.RAW,
	-- but passing backslash to the regex seems to crash the engine. Thus we
	-- must do a lenient filter and trim it manually
	local subdirs = {}
	for _, path in pairs(VFS.SubDirs(path, '*peace*', vfsMode, true)) do
		if path:sub(-7) == "/peace/"
		or path:sub(-7) == "\\peace\\" then
			subdirs[#subdirs + 1] = path
		end
	end

	for i, path in pairs(subdirs) do
		path = path:gsub('peace[\\/]', '')
		local tracks = {}
		for _, musicType in ipairs(musicTypes) do
			local files = VFS.DirList(path .. musicType .. '/' , supportedFileTypes, vfsMode)
			Deduplicate(files)
			tracks[musicType .. 'Tracks'] = files
		end

		local dir = path:gsub('sounds[\\/]music[\\/]', '')
		local name = dir:gsub('[\\/]$', '')
		albums[name] = {
			tracks = tracks,
			dir = dir,
		}
	end

	local function ParseMetadata(albumPath, albumData)
		local metaFilePath = path .. albumPath .. "/metadata.lua"
		if not VFS.FileExists(metaFilePath, vfsMode) then
			return
		end

		local ok, data = pcall(VFS.Include, metaFilePath, nil, vfsMode)
		if not ok then
			Spring.Log("Music", LOG.ERROR, "Failed to load music album metadata file", metaFilePath, data)
			return
		end

		if not data then
			Spring.Log("Music", LOG.ERROR, "Failed to load music album metadata - invalid format", metaFilePath)
			return
		end

		albumData.humanName = data.humanName
	end

	for albumPath, albumData in pairs(albums) do
		ParseMetadata(albumPath, albumData)
		albumData.humanName = albumData.humanName or albumPath
	end

	return albums
end

local unitExceptions = include("Configs/snd_music_exception.lua")

local warThreshold = 5000
local peaceThreshold = 1000
local LOOP_BUFFER = 0.015 -- if looping track is this close to the end, go ahead and loop
local UPDATE_PERIOD = 1
local MUSIC_VOLUME_DEFAULT = 0.25

local musicType = 'peace'
local dethklok = {} -- keeps track of the number of doods killed in each time frame
local timeframetimer = 0
local timeframetimer_short = 0
local loopTrack = ''
local previousTrack = ''
local previousTrackType = ''
local currentTrackName = ''
local haltMusic = false
local looping = false
local musicMuted = false
local musicPaused = false

local initialized = false
local gameStarted = Spring.GetGameFrame() > 0
local widgetReloaded = gameStarted

local myTeam = Spring.GetMyTeamID()
local isSpec = Spring.GetSpectatingState() or Spring.IsReplay()
local defeat = false

local spToggleSoundStreamPaused = Spring.PauseSoundStream
local spGetUnitRulesParam = Spring.GetUnitRulesParam

local includedAlbums = FindAlbums('sounds/music/')
local trackListName = includedAlbums.d700 and 'd700' or next(includedAlbums)
local trackList = includedAlbums[trackListName].tracks

panel_path = 'Settings/HUD Panels/Music Player'
options_path = 'Settings/Audio'

local function UpdateMusicText(track)
	currentTrackName = track or currentTrackName
	model.track_name = currentTrackName
	if dm then dm:__SetDirty("track_name") end
end

local function FormatSeconds(seconds)
	local minutes = math.floor(seconds / 60)
	return minutes .. ":" .. string.format("%02d", seconds - 60 * minutes)
end

local function UpdateMusicProgress(seconds, trackLength)
	model.progress_text = FormatSeconds(seconds) .. " / " .. FormatSeconds(trackLength)
	if dm then dm:__SetDirty("progress_text") end
end

local function SetPanelVisible(value)
	model.panel_visible = value and true or false
	if dm then dm:__SetDirty("panel_visible") end
end

options = {
	pausemusic = {
		name = 'Pause Music',
		type = 'bool',
		value = false,
		desc = "Music pauses with game",
		noHotkey = true,
	},
	background_opacity = {
		name = "Opacity",
		type = "number",
		value = 1, min = 0, max = 1, step = 0.01,
		path = panel_path,
		OnChange = function(self) end,
	},
	show_music = {
		name = 'Show Track',
		type = 'bool',
		value = false,
		desc = "Show currently playing music track",
		path = panel_path,
		OnChange = function(self)
			SetPanelVisible(self.value)
		end,
	},
	music_progress = {
		name = 'Show Progress',
		type = 'bool',
		value = true,
		desc = "Show progress through current track",
		path = panel_path,
		OnChange = function(self)
			model.progress_visible = self.value
			if dm then dm:__SetDirty("progress_visible") end
		end,
	},
	albumSelection_2 = {
		name = 'Track list',
		type = 'radioButton',
		value = trackListName,
		items = (function()
			local t = {}
			for k, v in pairs(includedAlbums) do
				t[#t+1] = {key = k, name = v.humanName}
			end
			t[#t+1] = {key = 'random', name = 'Chosen at random'}
			return t
		end)(),
		OnChange = function(self)
			local value = self.value
			if value == 'random' then
				if randomChosen then
					return
				end
				randomChosen = true
				if continueAlbum then
					value = continueAlbum
				else
					if randomAlbumUseSeed then
						math.randomseed(seed)
					end

					value = trackListName
					local r = math.random(#self.items - 1)

					local item = self.items[r]
					value = item.key
				end
			else
				randomChosen = false
			end
			if value ~= trackListName then
				if includedAlbums[value] and includedAlbums[value].tracks then
					trackListName = value
					trackList = includedAlbums[value].tracks
					if WG.Music then
						WG.Music.StopTrack()
					end
				end
			end

		end,
	},
}

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local function GetMusicType()
	return musicType
end

local function StartLoopingTrack(trackInit, trackLoop)
	if not (VFS.FileExists(trackInit) and VFS.FileExists(trackLoop)) then
		Spring.Log(widget:GetInfo().name, LOG.ERROR, "Missing one or both tracks for looping")
	end
	haltMusic = true
	Spring.StopSoundStream()
	musicType = 'custom'

	loopTrack = trackLoop
	Spring.PlaySoundStream(trackInit, WG.music_volume or MUSIC_VOLUME_DEFAULT)
	UpdateMusicText(trackInit)
	looping = 0.5
end

local function StartTrack(track)
	if not trackList.peaceTracks then
		Spring.Echo("Missing peaceTracks file, no music started")
		return
	end

	haltMusic = false
	looping = false
	Spring.StopSoundStream()

	local newTrack = previousTrack
	if musicType == 'custom' then
		previousTrackType = "peace"
		musicType = "peace"
	end
	if track then
		newTrack = track -- play specified track
		musicType = 'custom'
	else
		local tries = 0
		repeat
			if (not gameStarted) then
				if (#trackList.briefingTracks == 0) then
					return
				end
				SetRandomSeed()
				newTrack = trackList.briefingTracks[math.random(1, #trackList.briefingTracks)]
				musicType = "briefing"
			elseif musicType == 'peace' then
				if (#trackList.peaceTracks == 0) then
					return
				end
				SetRandomSeed()
				newTrack = trackList.peaceTracks[math.random(1, #trackList.peaceTracks)]
			elseif musicType == 'war' then
				if (#trackList.warTracks == 0) then
					return
				end
				SetRandomSeed()
				newTrack = trackList.warTracks[math.random(1, #trackList.warTracks)]
			end
			tries = tries + 1
		until newTrack ~= previousTrack or tries >= 10
	end
	previousTrack = newTrack
	Spring.PlaySoundStream(newTrack, WG.music_volume or MUSIC_VOLUME_DEFAULT)
	UpdateMusicText(newTrack)

	WG.music_start_volume = WG.music_volume
end

local function StopTrack(noContinue)
	looping = false
	Spring.StopSoundStream()
	if noContinue then
		haltMusic = true
	else
		haltMusic = false
		StartTrack()
	end
end

local function SetWarThreshold(num)
	if num and num >= 0 then
		warThreshold = num
	else
		warThreshold = 5000
	end
end

local function SetPeaceThreshold(num)
	if num and num >= 0 then
		peaceThreshold = num
	else
		peaceThreshold = 1000
	end
end

function widget:Update(dt)
	if not initialized then
		initialized = true
		if gameID then
			-- update the tracklistName case: reload, random chosen at start
			widget:GameID(gameID)
		else
			math.randomseed(math.floor(os.clock()* 100))
		end
		trackList = includedAlbums[trackListName].tracks
	elseif randomAlbumUseSeed == nil then
		-- case replay: widget:gameID() hasn't been triggered yet
		randomAlbumUseSeed = false
		continueAlbum = false
	end

	timeframetimer_short = timeframetimer_short + dt
	if timeframetimer_short > 0.03 then
		local playedTime, totalTime = Spring.GetSoundStreamTime()
		UpdateMusicProgress(playedTime, totalTime)
		playedTime = tonumber( ("%.2f"):format(playedTime) )
		if looping then
			if looping == 0.5 then
				looping = 1
			elseif playedTime >= totalTime - LOOP_BUFFER then
				Spring.StopSoundStream()
				Spring.PlaySoundStream(loopTrack, WG.music_volume or MUSIC_VOLUME_DEFAULT)
				UpdateMusicText(loopTrack)
			end
		end
		timeframetimer_short = 0
	end
	if not musicMuted and WG.music_volume == 0 then
		Spring.StopSoundStream()
		musicMuted = true
		musicPaused = false
	elseif musicMuted and WG.music_volume > 0 then
		musicMuted = false
	end
	timeframetimer = timeframetimer + dt
	if (timeframetimer > UPDATE_PERIOD) then -- every second
		timeframetimer = 0
		local totalKilled = 0
		for i = 1, 10, 1 do --calculate the first half of the table (1-15)
			totalKilled = totalKilled + (dethklok[i] * 2)
		end

		for i = 11, 20, 1 do -- calculate the second half of the table (16-45)
			totalKilled = totalKilled + dethklok[i]
		end

		for i = 20, 1, -1 do -- shift value(s) to the end of table
			dethklok[i+1] = dethklok[i]
		end
		dethklok[1] = 0 -- empty the first row

		if (musicType == 'war' or musicType == 'peace') then
			if (totalKilled >= warThreshold) then
				musicType = 'war'
			elseif (totalKilled <= peaceThreshold) then
				musicType = 'peace'
			end
		end

		local playedTime, totalTime = Spring.GetSoundStreamTime()
		UpdateMusicProgress(playedTime, totalTime)
		playedTime = math.floor(playedTime)
		totalTime = math.floor(totalTime)
		local _, _, paused = Spring.GetGameSpeed()
		if ( previousTrackType == "peace" and musicType == 'war' )
		 or (playedTime >= totalTime)   -- both zero means track stopped
		 and not(haltMusic or looping) then
			previousTrackType = musicType
			if not musicMuted and not (paused and options.pausemusic.value) then -- prevents music player from starting again until it is not muted and not "paused" (see: pausemusic option).
				StartTrack()
			end
		end
		if not musicPaused and totalTime > 0 and paused and options.pausemusic.value then -- game got paused with the pausemusic option enabled, so pause the music stream.
			spToggleSoundStreamPaused()
			musicPaused = true
		end
		if musicPaused and (not paused or not options.pausemusic.value) then -- user disabled pausemusic option or game gets unpaused so unpause the music.
			spToggleSoundStreamPaused()
			musicPaused = false
		end
	end
end

function widget:GameID(id)
	-- Idempotence issue:
	-- -when on replay we can't know the id until player connect, meanwhile the briefing track (if any) is playing and is not following the randomseed sequence
	-- -when not on replay the GameID trigger after first round of Update
	-- In any case option.OnChange got triggered before
	gameID = id
	seed = tonumber('0x' .. id)
	-- when number given is too big, the resulting sequence is the same / when difference between numbers is too small, the resulting number is the same
	while seed > 1e8 do
		seed = seed^0.8
	end
	if options.albumSelection_2.value == 'random' then
		if Spring.GetSoundStreamTime() < 0.5 then -- we don't change current album if a briefing track has started
			randomChosen = false
			randomAlbumUseSeed = true
			options.albumSelection_2:OnChange()
		end
	end
	randomAlbumUseSeed = false
	continueAlbum = false
end

function widget:GameStart()
	if not gameStarted then
		gameStarted = true
		previousTrackType = musicType
		musicType = "peace"
		if Spring.GetSoundStreamTime() > 0 then -- if there's a briefing track playing, stop it and start peace track.
			Spring.StopSoundStream()
		end
	end
end

-- Safety of a heisenbug. (Running game through chobby)
-- see: https://github.com/ZeroK-RTS/Zero-K/commit/0d2398cbc7c05eabda9f25dc3eeb56363793164e#diff-55f47403c24513e47b4350a108deb5f0)
function widget:GameFrame()
	widget:GameStart()
	widgetHandler:RemoveCallIn('GameFrame')
end

function widget:UnitDamaged(unitID, unitDefID, unitTeam, damage, paralyzer)
	if unitExceptions[unitDefID] then
		return
	end

	if (damage < 1.5) then return end

	if (UnitDefs[unitDefID] == nil) then return end

	if paralyzer then
		return
	else
		dethklok[1] = dethklok[1] + damage
	end
end

function widget:UnitDestroyed(unitID, unitDefID, teamID)
	if unitExceptions[unitDefID] then
		return
	end
	if spGetUnitRulesParam(unitID, "wasMorphedTo") then
		return
	end
	local unitWorth = 50
	if (UnitDefs[unitDefID].metalCost > 500) then
		unitWorth = 200
	end
	if (UnitDefs[unitDefID].metalCost > 1000) then
		unitWorth = 300
	end
	if (UnitDefs[unitDefID].metalCost > 3000) then
		unitWorth = 500
	end
	if (UnitDefs[unitDefID].metalCost > 8000) then
		unitWorth = 700
	end
	dethklok[1] = dethklok[1] + unitWorth
end

function widget:TeamDied(team)
	if team == myTeam and not isSpec then
		defeat = true
	end
end

local function PlayGameOverMusic(gameWon)
	local track
	if gameWon then
		if #trackList.victoryTracks <= 0 then
			return
		end
		SetRandomSeed()
		track = trackList.victoryTracks[math.random(1, #trackList.victoryTracks)]
		musicType = "victory"
	else
		if #trackList.defeatTracks <= 0 then
			return
		end
		SetRandomSeed()
		track = trackList.defeatTracks[math.random(1, #trackList.defeatTracks)]
		musicType = "defeat"
	end
	looping = false
	Spring.StopSoundStream()
	Spring.PlaySoundStream(track, WG.music_volume or MUSIC_VOLUME_DEFAULT)
	UpdateMusicText(track)
	WG.music_start_volume = WG.music_volume
end

function widget:GameOver()
	PlayGameOverMusic(not defeat)
	widgetHandler:RemoveCallIn('Update') -- stop music player on game over.
end

function widget:Initialize()
	if not RmlUi then
		widgetHandler:RemoveWidget(self)
		return
	end

	WG.Music = WG.Music or {}
	WG.Music.StartTrack = StartTrack
	WG.Music.StartLoopingTrack = StartLoopingTrack
	WG.Music.StopTrack = StopTrack
	WG.Music.SetWarThreshold = SetWarThreshold
	WG.Music.SetPeaceThreshold = SetPeaceThreshold
	WG.Music.GetMusicType = GetMusicType
	WG.Music.PlayGameOverMusic = PlayGameOverMusic

	for i = 1, 30, 1 do
		dethklok[i] = 0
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
	document:Show()

	SetPanelVisible(options.show_music.value)
end

function widget:Shutdown()
	Spring.StopSoundStream()
	WG.Music = nil
	if document then
		document:Close()
		document = nil
	end
	if rmlContext and dm then
		rmlContext:RemoveDataModel(MODEL_NAME)
		dm = nil
	end
end

-- save up current album to be continued in case of /luaui reload or simple widget reload
function widget:GetConfigData()
	return {currentGameAlbum = {gameID = gameID, trackListName =  trackListName}}
end

function widget:SetConfigData(data)
	if not gameID then -- no reload occurred (or replay case before user connect), nothing to do
		return
	end
	local current = data.currentGameAlbum
	if current and current.gameID == gameID then
		continueAlbum = current.trackListName
	end
end
