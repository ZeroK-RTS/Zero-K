function widget:GetInfo()
  return {
    name     = "RmlUi Local Widgets Config",
    desc     = "GUI to enable/disable local widgets (RmlUi version of Local Widgets Config)",
    author   = "SirMaverick, moss-orbit-9f339e",
    date     = "2009",
    license  = "GNU GPL, v2 or later",
    layer    = 0,
    enabled  = false,
    handler  = true,
    replaces = "Local Widgets Config",
  }
end

local RmlWindow = VFS.Include("LuaUI/Headers/rmlui/window.lua")

local window

-- The widget handler reads the settings from this entry before it loads widgets.
local CONFIG_NAME = "Local Widgets Config"
local settings

local localWidgetsAction = "localwidgetsconfig"
local sizex, sizey = 276, 326

local useLocalWidgets, useLocalWidgetsFirst

local function SetChecked(id, checked)
  local box = window:GetElement(id)
  if checked then
    box:SetAttribute("checked", "")
  else
    box:RemoveAttribute("checked")
  end
end

local function CreateWindow()

  if window.visible then return end

  useLocalWidgets = settings.useLocalWidgets
  useLocalWidgetsFirst = settings.useLocalWidgetsFirst
  SetChecked("enable-box", useLocalWidgets)
  SetChecked("first-box", useLocalWidgetsFirst)

  local vsx, vsy = Spring.GetViewGeometry()
  window:SetPos((vsx - 250)/2, (vsy - 300)/2)
  window:Show()

end

local function Close()

  if window.visible then

    settings.useLocalWidgets = useLocalWidgets
    settings.useLocalWidgetsFirst = useLocalWidgetsFirst

    window:Hide()
  end
end

function widget:Initialize()

  window = RmlWindow.New(widget, {
    name = "localwidgetsconfig",
    document = "LuaUI/Widgets/rmlui/localwidgets.rml",
    width = sizex,
    height = sizey,
    dockable = false,
    draggable = true,
  })
  if not window then
    widgetHandler:RemoveWidget(widget)
    return
  end

  settings = widgetHandler.configData[CONFIG_NAME] or {}
  if settings.useLocalWidgets == nil then
    settings.useLocalWidgets = true
  end
  if settings.useLocalWidgetsFirst == nil then
    settings.useLocalWidgetsFirst = true
  end

  window:OnClick("enable", function()
    useLocalWidgets = not useLocalWidgets
    SetChecked("enable-box", useLocalWidgets)
  end)
  window:OnClick("first", function()
    useLocalWidgetsFirst = not useLocalWidgetsFirst
    SetChecked("first-box", useLocalWidgetsFirst)
  end)
  window:OnClick("close", Close)

  widgetHandler.actionHandler:AddAction(widget, localWidgetsAction, CreateWindow, nil, "t")

end

function widget:Shutdown()
  if window then
    Close()
  end
end

-- Saves under the original's name. Returns nothing, so that there is no second copy.
function widget:GetConfigData()
  if settings then
    widgetHandler.configData[CONFIG_NAME] = settings
  end
end
