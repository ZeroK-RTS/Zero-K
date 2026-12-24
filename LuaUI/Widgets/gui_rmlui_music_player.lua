--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:GetInfo()
	return {
		name    = "RmlUi Music Player",
		desc    = "Shows the current music track (RmlUi version of the track box of Music Player v2)",
		author  = "cake, trepan, Smoth, Licho, xponen, moss-orbit",
		date    = "24 December 2026",
		license = "GNU GPL, v2 or later",
		layer   = 1,
		enabled = false,
	}
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Music Player v2 plays the music and has the options.

local RmlWindow = VFS.Include("LuaUI/Headers/rmlui/window.lua")

local MUSIC_WIDGET = "Music Player v2"
local PANEL_PATH = "Settings/HUD Panels/Music Player"
local UPDATE_PERIOD = 0.1

local window
local updateTime = 0

local function GetOption(key)
	return WG.GetWidgetOption(MUSIC_WIDGET, PANEL_PATH, key).value
end

local function FormatSeconds(seconds)
	local minutes = math.floor(seconds / 60)
	return minutes .. ":" .. string.format("%02d", seconds - 60 * minutes)
end

local function UpdateWindow()
	if not (WG.Music and GetOption("show_music")) then
		window:Hide()
		return
	end
	window:SetText("track", WG.Music.GetTrack())
	if GetOption("music_progress") then
		local seconds, trackLength = Spring.GetSoundStreamTime()
		window:SetText("progress", FormatSeconds(seconds) .. " / " .. FormatSeconds(trackLength))
	else
		window:SetText("progress", "")
	end
	window:SetStyle("panel", "image-color", RmlWindow.ToColor({1, 1, 1, GetOption("background_opacity")}))
	window:Show()
end

function widget:Update(dt)
	updateTime = updateTime + dt
	if updateTime > UPDATE_PERIOD then
		updateTime = 0
		UpdateWindow()
	end
end

function widget:Initialize()
	window = RmlWindow.New(widget, {
		name = "MusicPlayerWindow",
		document = "LuaUI/Widgets/rmlui/music_player.rml",
		x = 0,
		y = 120,
		width = 300,
		height = 40,
		minWidth = 50,
		minHeight = 40,
		dockable = true,
		tweakDraggable = true,
		tweakResizable = true,
	})
	if not window then
		widgetHandler:RemoveWidget()
		return
	end
	WG.RmlUiMusicPlayer = true
	if WG.Music then
		WG.Music.UpdateBox()
	end
end

function widget:Shutdown()
	WG.RmlUiMusicPlayer = nil
	if window and WG.Music then
		WG.Music.UpdateBox()
	end
end
