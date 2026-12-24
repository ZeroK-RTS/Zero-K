--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:GetInfo()
  return {
    name      = "RmlUi MessageBoxes ZK",
    desc      = "Displays messages from missions (RmlUi version of MessageBoxes ZK).",
    author    = "quantum, Sparkezel",
    date      = "Nov 2010",
    license   = "GNU GPL, v2 or later",
    layer     = 2,
    enabled   = false,
    replaces  = "MessageBoxes ZK",
  }
end

if not VFS.FileExists("mission.lua") then
	return
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
local RmlWindow = VFS.Include("LuaUI/Headers/rmlui/window.lua")

local msgBoxPersistent
local hasNextButton = false

local convoQueue = {}
local persistentMsgHistory = {}	-- {text = text, width = width, height = height, fontsize = fontsize, image = imagePath}
local persistentMsgIndex = {}

local font
--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
local TIME_TO_FLASH = 1.5	-- seconds
local CONVO_BOX_HEIGHT = 96
local CONVO_BOX_WIDTH_MIN = 400
local PERSISTENT_SUBBAR_HEIGHT = 24
local PERSISTENT_IMAGE_HEIGHT = 96
local POPUP_PADDING = 13

local convoString 	-- stores the current string to display
local convoFontsize = 14
local flashTime
local convoExpireFrame

local nextButtonLocked = false

local vsx, vsy = gl.GetViewSizes()
--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
local COLOR_CODED_PATTERN = "\\%d+\\%d+\\%d+\\%d+\\.-\\008"

local function SplitString(str, sep)
  local sep, fields = sep or ":", {}
  local pattern = string.format("([^%s]+)", sep)
  string.gsub(str, pattern, function(c) fields[#fields+1] = c end)
  return fields
end

local function ProcessColorCodes(text)
  if text == nil then
    return
  end
  
  local coloredStrs = string.gmatch(text, COLOR_CODED_PATTERN)
  for str in coloredStrs do
    local fields = SplitString(str, "\\")
    -- fields 1-4 are our color codes, the last field is the \008
    --Spring.Echo(#fields)
    --for i, v in ipairs(fields) do
    --  Spring.Echo(i, v)
    --end
    if (#fields >= 6) then
      local a, r, g, b = tonumber(fields[1]), tonumber(fields[2]), tonumber(fields[3]), tonumber(fields[4])
      local newStr = string.char(a,r,g,b)
      for j=5,#fields-1 do
        newStr = newStr .. fields[j]
        if j ~= #fields-1 then
          newStr = newStr .. "\\"
        end
      end
      newStr = newStr .. "\255\255\255\255"
      text = string.gsub(text, str, newStr)
    end
  end

  return text
end

local function GetHaveNextButton()
	return Spring.GetGameRulesParam("tutorial_has_next_button") == 1
end
--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local function ShowMessageBox(text, width, height, fontsize, pause)
  text = ProcessColorCodes(text)
  
  local vsx, vsy = Spring.GetViewGeometry()
  
  -- reverse compatibility
  if height == 0 or height == nil or type(height) ~= "number" then height = 300 end
  if fontsize == 0 or fontsize == nil or type(fontsize) ~= "number" then fontsize = 14 end

  local window = RmlWindow.New(widget, {
    name = "mission_popup",
    document = "LuaUI/Widgets/rmlui/mission_popup.rml",
    x = math.floor((vsx - width)/2),
    y = math.floor((vsy - height)/2),
    width = width + 2*POPUP_PADDING,
    height = height + 2*POPUP_PADDING,
    minWidth = 50,
    minHeight = 50,
    dockable = false,
    draggable = true,
    resizable = true,
  })
  if not window then
    return
  end
  if pause then
    Spring.SendCommands("pause 1")
  end
  window:SetText("text", text or "", true)
  window:SetStyle("text", "font-size", fontsize .. "dp")
  window:OnClick("close", function()
    window:Dispose()
    if pause then
      Spring.SendCommands("pause 0")
    end
  end)
  window:Show()
end

-- Fits the image into its square and keeps its proportions.
local function SetPersistentImage(imagePath)
	local window = msgBoxPersistent
	window:SetImage("image", imagePath)
	window:SetClass("scroll", "with-image", imagePath)
	if imagePath then
		local info = gl.TextureInfo(imagePath) or {xsize = 1, ysize = 1}
		local scale = PERSISTENT_IMAGE_HEIGHT/math.max(info.xsize, info.ysize)
		window:SetStyle("image", "width", info.xsize*scale .. "dp")
		window:SetStyle("image", "height", info.ysize*scale .. "dp")
	end
end

local function _ShowPersistentMessageBox(text, width, height, fontsize, imagePath)
	local vsx, vsy = Spring.GetViewGeometry()
	local window = msgBoxPersistent
	
	width = width or 360
	height = height or 160
	
	local x, y
	if not window.visible then
		-- until a position was saved
		x, y = vsx - width, math.floor((vsy - height)/2)
	elseif window.x + width/2 > vsx/2 then
		-- on the right side the right edge stays
		x = window.x + window.width - width
	end
	window:SetPos(x, y, width, height + PERSISTENT_SUBBAR_HEIGHT)
	
	SetPersistentImage(imagePath)
	window:SetText("text", text or "", true)
	window:SetStyle("text", "font-size", (fontsize or 12) .. "dp")
	window:GetElement("scroll").scroll_top = 0
	window:SetText("count", persistentMsgIndex .. " / " .. #persistentMsgHistory)
	
	hasNextButton = hasNextButton or GetHaveNextButton()
	window:SetClass("bar", "with-next", hasNextButton)
	window:Show()
end

-- offset is -1 for the previous message and 1 for the next one
local function ShowOtherMessage(offset)
	local data = persistentMsgHistory[persistentMsgIndex + offset]
	if not data then
		return
	end
	persistentMsgIndex = persistentMsgIndex + offset
	_ShowPersistentMessageBox(data.text, data.width, data.height, data.fontsize, data.image)
end

local function ShowPersistentMessageBox(text, width, height, fontsize, imagePath)
	text = ProcessColorCodes(text)
	persistentMsgIndex = #persistentMsgHistory + 1
	persistentMsgHistory[persistentMsgIndex] = {text = text, width = width, height = height, fontsize = fontsize, image = imagePath}
	flashTime = TIME_TO_FLASH
	Spring.PlaySoundFile("sounds/message_team.wav", 1, "ui")
	_ShowPersistentMessageBox(text, width, height, fontsize, imagePath)
end

local function HidePersistentMessageBox()
	msgBoxPersistent:Hide()
	hasNextButton = false
end

local function ClearPersistentMessageHistory()
	HidePersistentMessageBox()
	persistentMsgHistory = {}
end

local function ShowConvoBox(data)
  convoString = ProcessColorCodes(data.text)
  convoSize = data.fontsize
  if data.image then
    convoImage = data.image
  end
  if data.sound then
    Spring.PlaySoundFile(data.sound, 1, 'ui')
  else
    Spring.PlaySoundFile("sounds/message_team.wav", 1, "ui")
  end
  convoExpireFrame = Spring.GetGameFrame() + (data.time or 150)
end

local function ClearConvoBox(noContinue)
  if convoString then
    convoString = nil
    font = nil
    table.remove(convoQueue, 1)
  end
  
  if (not noContinue) and convoQueue[1] then
    ShowConvoBox(convoQueue[1])
  end
end

local function AddConvo(text, fontsize, image, sound, time)
  text = ProcessColorCodes(text)
  convoQueue[#convoQueue+1] = {text = text, fontsize = fontsize, image = image, sound = sound, time = time}
  if #convoQueue == 1 then ShowConvoBox(convoQueue[1]) end
end

local function ClearConvoQueue()
  ClearConvoBox(true)
  convoQueue = {}
end

function ReceivePersistentMessages(newMessages)
  if #newMessages == #persistentMsgHistory then
    return
  end
  
  ClearPersistentMessageHistory()
  for index, msg in pairs(newMessages) do
    local image = msg.image and ((msg.imageFromArchive and "" or "LuaUI/Images/") .. msg.image) or nil
    ShowPersistentMessageBox(msg.message, msg.width, msg.height, msg.fontSize, image)
  end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
function widget:GameFrame(n)
	if convoExpireFrame and convoExpireFrame <= n then
		ClearConvoBox(false)
	end
	nextButtonLocked = false
end

-- the following code handles box flashing
local UPDATE_FREQUENCY = 0.2
local timer = 0
local flashPhase = false


function widget:Update(dt)
	local showNext = hasNextButton and Spring.GetGameRulesParam("tutorial_show_next_button") == 1
	msgBoxPersistent:SetStyle("next", "display", showNext and "block" or "none")
	
	timer = timer + dt
	if timer < UPDATE_FREQUENCY then
		return
	end
	
	flashPhase = not flashPhase
	if msgBoxPersistent.visible and flashTime then
		msgBoxPersistent:SetClass("background", "flash", flashPhase and flashTime > 0)
		flashTime = (flashTime > 0) and flashTime - timer or nil
	end
	
	-- Clicks on the text go to the game, but the mouse wheel has to reach it when it scrolls.
	local scroll = msgBoxPersistent:GetElement("scroll")
	msgBoxPersistent:SetStyle("scroll", "pointer-events", (scroll.scroll_height > scroll.client_height) and "auto" or "none")
	timer = 0
end

function widget:DrawScreen()
  if convoString then
  
    local width, height = math.max(vsx*0.4, CONVO_BOX_WIDTH_MIN), CONVO_BOX_HEIGHT
  
    local x = math.floor((vsx - width)/2)
    local y = vsy * 0.8	-- fits under chatbox
    if WG.Cutscene and WG.Cutscene.IsInCutscene() then
      x = vsx*0.1
      width = vsx*0.8
      y = vsy-16
    end

    if font == nil then
      --font = FontHandler.LoadFont("FreeSansBold.otf",convoFontsize,3,3)
      font = gl.LoadFont("FreeSansBold.otf", convoFontSize,3,3)
      convoString = font:WrapText(convoString, width-(convoImage and height or 0), height, convoFontSize)
    end
    
    gl.Color(0,0,0,0.6)
    gl.Rect(x-2, y+2, x + width + 2, y - height - 2)
    gl.Color(1,1,1,1)
    
    if convoImage then
      gl.Texture(convoImage)
      gl.TexRect(x, y - height, x + height, y)
      gl.Texture(false)
    end
    
    local textHeight, _, numLines = gl.GetTextHeight(convoString)
    textHeight = textHeight*convoFontsize*numLines
    local textWidth = gl.GetTextWidth(convoString)*convoFontsize
    
    local xt = x + (convoImage and height or 0) + 4
    local yt = y - textHeight/numLines - 8
    font:Begin()
    --font:SetTextColor({1,1,1,1})
    --font:SetOutlineColor({0,0,0,1})
    font:SetAutoOutlineColor(true)
    font:Print(convoString, xt, yt,  convoFontSize, "o")
    font:End()
  end
end

function widget:Initialize()
  msgBoxPersistent = RmlWindow.New(widget, {
    name = "msgPersistentWindow",
    document = "LuaUI/Widgets/rmlui/mission_messagebox.rml",
    width = 360,
    height = 160 + PERSISTENT_SUBBAR_HEIGHT,
    minWidth = 50,
    minHeight = 50,
    dockable = true,
    tweakDraggable = true,
  })
  if not msgBoxPersistent then
    widgetHandler:RemoveWidget()
    return
  end
  msgBoxPersistent:OnClick("prev", function(button)
    if button == 1 then
      ShowOtherMessage(-1)
    end
  end)
  msgBoxPersistent:OnClick("following", function(button)
    if button == 1 then
      ShowOtherMessage(1)
    end
  end)
  msgBoxPersistent:OnClick("next", function(button)
    if button == 1 and not nextButtonLocked then
      Spring.SendLuaRulesMsg("tutorial_next")
      nextButtonLocked = true -- only allow one click per gameframe, so it doesn't super increment when paused
    end
  end)
  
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
end

function widget:ViewResize(viewSizeX, viewSizeY)
  vsx, vsy = viewSizeX, viewSizeY
end
