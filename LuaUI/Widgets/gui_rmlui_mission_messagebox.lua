--------------------------------------------------------------------------------
-- RmlUi Mission MessageBoxes
--
-- RmlUi port of mission_messagebox_ZK.lua. Displays mission messages:
-- persistent boxes (with prev/next history) and conversation-box queue.
-- Exposes the same WG service API the mission scripts expect.
--
-- Simplified vs the chili original: no box flash animation, and the raw-GL
-- non-chili convo fallback is gone (the document always renders).
--------------------------------------------------------------------------------

function widget:GetInfo()
	return {
		name      = "RmlUi MessageBoxes ZK",
		desc      = "Displays messages from missions. (RmlUi port)",
		author    = "quantum",
		date      = "Nov 2010",
		license   = "GNU GPL, v2 or later",
		layer     = 2,
		enabled   = false,
	}
end

if not VFS.FileExists("mission.lua") then
	return
end

local MODEL_NAME = "zk_mission_msgs"
local DOC_PATH = "LuaUI/Widgets/rmlui/mission_messagebox.rml"

local rmlContext, document, dm

local TIME_TO_FLASH = 1.5 -- seconds (unused, flash dropped)
local CONVO_BOX_HEIGHT = 96

local persistentMsgHistory = {}
local persistentMsgIndex = 0
local convoQueue = {}
local convoExpireFrame = nil

local model = {
	persistent_visible = false,
	persistent_text = "",
	persistent_image = "",
	has_prev = false,
	has_next = false,
	msg_count = "",
	convo_visible = false,
	convo_text = "",
	convo_image = "",
	next_visible = false,
}

--------------------------------------------------------------------------------
-- Helpers
--------------------------------------------------------------------------------

local COLOR_CODED_PATTERN = "\\%d+\\%d+\\%d+\\%d+.-\008"

local function SplitString(str, sep)
	local sep, fields = sep or ":", {}
	local pattern = string.format("([^%s]+)", sep)
	string.gsub(str, pattern, function(c) fields[#fields + 1] = c end)
	return fields
end

-- Chili color codes (\R\G\B\A text \008) carry no meaning in RmlUi; strip them.
local function ProcessColorCodes(text)
	if text == nil then
		return
	end
	return string.gsub(text, COLOR_CODED_PATTERN, function(str)
		local fields = SplitString(str, "\\")
		local out = ""
		for j = 5, #fields - 1 do
			out = out .. fields[j]
			if j ~= #fields - 1 then
				out = out .. "\\"
			end
		end
		return out
	end)
end

local function GetHaveNextButton()
	return Spring.GetGameRulesParam("tutorial_has_next_button") == 1
end

--------------------------------------------------------------------------------
-- Persistent message box
--------------------------------------------------------------------------------

local function SyncPersistent()
	local msg = persistentMsgHistory[persistentMsgIndex]
	model.persistent_visible = (msg ~= nil)
	model.persistent_text = msg and msg.text or ""
	model.persistent_image = msg and msg.image or ""
	if dm then dm:__SetDirty("persistent_image") end
	model.has_prev = persistentMsgIndex > 1
	if dm then dm:__SetDirty("has_prev") end
	model.has_next = persistentMsgIndex < #persistentMsgHistory
	if dm then dm:__SetDirty("has_next") end
	model.msg_count = (#persistentMsgHistory > 1) and (persistentMsgIndex .. "/" .. #persistentMsgHistory) or ""
	if dm then dm:__SetDirty("msg_count") end
	if dm then
		dm:__SetDirty("persistent_visible")
		dm:__SetDirty("persistent_text")
	end
end

local function _ShowPersistentMessageBox(text, width, height, fontsize, imagePath)
	persistentMsgIndex = #persistentMsgHistory + 1
	persistentMsgHistory[persistentMsgIndex] = {
		text = text,
		width = width,
		height = height,
		fontsize = fontsize,
		image = imagePath,
	}
	SyncPersistent()
end

local function ShowPersistentMessageBox(text, width, height, fontsize, imagePath)
	text = ProcessColorCodes(text)
	Spring.PlaySoundFile("sounds/message_team.wav", 1, "ui")
	_ShowPersistentMessageBox(text, width, height, fontsize, imagePath)
end

local function HidePersistentMessageBox()
	persistentMsgHistory = {}
	persistentMsgIndex = 0
	SyncPersistent()
end

model.show_prev = function()
	if persistentMsgIndex > 1 then
		persistentMsgIndex = persistentMsgIndex - 1
		SyncPersistent()
	end
end

model.show_next = function()
	if persistentMsgIndex < #persistentMsgHistory then
		persistentMsgIndex = persistentMsgIndex + 1
		SyncPersistent()
	end
end

model.dismiss = function()
	HidePersistentMessageBox()
end

--------------------------------------------------------------------------------
-- Conversation queue
--------------------------------------------------------------------------------

local function SyncConvo()
	local data = convoQueue[1]
	model.convo_visible = (data ~= nil)
	if dm then dm:__SetDirty("convo_visible") end
	model.convo_text = data and data.text or ""
	if dm then dm:__SetDirty("convo_text") end
	model.convo_image = data and data.image or ""
	if dm then dm:__SetDirty("convo_image") end
end

local function ShowConvoBox(data)
	if data.sound then
		Spring.PlaySoundFile(data.sound, 1, 'ui')
	else
		Spring.PlaySoundFile("sounds/message_team.wav", 1, "ui")
	end
	convoExpireFrame = Spring.GetGameFrame() + (data.time or 150)
	SyncConvo()
end

local function ClearConvoBox(noContinue)
	table.remove(convoQueue, 1)
	SyncConvo()
	if (not noContinue) and convoQueue[1] then
		ShowConvoBox(convoQueue[1])
	end
end

model.convo_continue = function()
	ClearConvoBox(false)
end

local function AddConvo(text, fontsize, image, sound, time)
	text = ProcessColorCodes(text)
	convoQueue[#convoQueue + 1] = {text = text, fontsize = fontsize, image = image, sound = sound, time = time}
	if #convoQueue == 1 then
		ShowConvoBox(convoQueue[1])
	end
end

local function ClearConvoQueue()
	convoQueue = {}
	SyncConvo()
end

--------------------------------------------------------------------------------
-- Simple one-shot message box
--------------------------------------------------------------------------------

local function ShowMessageBox(text, width, height, fontsize, pause)
	ShowPersistentMessageBox(text, width, height, fontsize, nil)
end

--------------------------------------------------------------------------------
-- Synced message bridge
--------------------------------------------------------------------------------

function ReceivePersistentMessages(newMessages)
	if #newMessages == #persistentMsgHistory then
		return
	end
	HidePersistentMessageBox()
	for index, msg in pairs(newMessages) do
		local image = msg.image and ((msg.imageFromArchive and "" or "LuaUI/Images/") .. msg.image) or nil
		ShowPersistentMessageBox(msg.message, msg.width, msg.height, msg.fontSize, image)
	end
end

--------------------------------------------------------------------------------
-- Callins
--------------------------------------------------------------------------------

function widget:GameFrame(n)
	if convoExpireFrame and convoExpireFrame <= n then
		convoExpireFrame = nil
		ClearConvoBox(false)
	end
	model.next_visible = GetHaveNextButton() and Spring.GetGameRulesParam("tutorial_show_next_button") == 1
	if dm then dm:__SetDirty("next_visible") end
end

function widget:Initialize()
	if not RmlUi then
		widgetHandler:RemoveWidget(self)
		return
	end
	rmlContext = RmlUi.GetContext("shared")
	dm = rmlContext:OpenDataModel(MODEL_NAME, model)
	if not dm then
		widgetHandler:RemoveWidget(self)
		return
	end
	document = rmlContext:LoadDocument(DOC_PATH, self)
	if document then
		document:Show()
	end

	WG.ShowMessageBox = ShowMessageBox
	WG.ShowPersistentMessageBox = ShowPersistentMessageBox
	WG.HidePersistentMessageBox = HidePersistentMessageBox
	WG.AddConvo = AddConvo
	WG.ClearConvoQueue = ClearConvoQueue

	if WG.AddNoHideWidget then
		WG.AddNoHideWidget(self)
	end

	widgetHandler:RegisterGlobal("MissionPersistentMessagesFromSynced", ReceivePersistentMessages)
	Spring.SendLuaRulesMsg("sendMissionPersistentMessages")
end

function widget:Shutdown()
	if WG.RemoveNoHideWidget then
		WG.RemoveNoHideWidget(self)
	end
	WG.ShowMessageBox = nil
	WG.ShowPersistentMessageBox = nil
	WG.HidePersistentMessageBox = nil
	WG.AddConvo = nil
	WG.ClearConvoQueue = nil
	widgetHandler:DeregisterGlobal("MissionPersistentMessagesFromSynced")

	if rmlContext and dm then
		rmlContext:RemoveDataModel(MODEL_NAME)
		dm = nil
	end
	if document then
		document:Close()
		document = nil
	end
end
