function widget:GetInfo()
	return {
		name      = "RmlUi Field Factory Selector",
		desc      = "Selects construction option from a factory (RmlUi version of Field Factory Selector)",
		author    = "GoogleFrog, Sparkezel",
		date      = "2 April 2024",
		license   = "GNU GPL, v2 or later",
		layer     = 0,
		enabled   = false,
		replaces  = "Field Factory Selector",
	}
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local RmlWindow = VFS.Include("LuaUI/Headers/rmlui/window.lua")

local CMD_FIELD_FAC_SELECT    = Spring.Utilities.CMD.FIELD_FAC_SELECT
local CMD_FIELD_FAC_UNIT_TYPE = Spring.Utilities.CMD.FIELD_FAC_UNIT_TYPE

local screenWidth, screenHeight = Spring.GetViewGeometry()

local OPT_WIDTH = 380
local OPT_HEIGHT = 148

local ROWS = 2
local COLUMNS = 6

local optionsWindow

local _, factoryUnitPosDef = include("Configs/integral_menu_commands.lua", nil, VFS.RAW_FIRST)

local factoryDefs = {}
do
	local factories = {
		[[factoryshield]],
		[[factorycloak]],
		[[factoryveh]],
		[[factoryplane]],
		[[factorygunship]],
		[[factoryhover]],
		[[factoryamph]],
		[[factoryspider]],
		[[factoryjump]],
		[[factorytank]],
		[[factoryship]],
		[[striderhub]],
		[[plateshield]],
		[[platecloak]],
		[[plateveh]],
		[[plateplane]],
		[[plategunship]],
		[[platehover]],
		[[plateamph]],
		[[platespider]],
		[[platejump]],
		[[platetank]],
		[[plateship]],
	}

	for i = 1, #factories do
		local factoryName = factories[i]
		factoryDefs[UnitDefNames[factoryName].id] = true
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------


local function GetOptionsPosition(width, height)
	local x, y = Spring.ScaledGetMouseState()
	y = screenHeight - y
	x = x - width / 2
	y = y - height - 20
	
	if x + width > screenWidth - 2 then
		x = screenWidth - width - 2
	end
	if y + height > screenHeight - 2 then
		y = screenHeight - height - 2
	end
	
	local map = WG.MinimapPosition
	if map then
		-- Only move tooltip up and/or left if it overlaps the minimap. This is because the
		-- minimap does not have tooltips.
		if x < map[1] + map[3] and y < map[2] + map[4] then
			local inX = x + width - map[1] + 2
			local inY = y + height - map[2] + 2
			if inX > 0 and inY > 0 then
				if inX > inY then
					y = y - inY
				else
					x = x - inX
				end
			end
		end
		
		if x < 2 then
			x = 2
		end
		if y < 2 then
			y = 2
		end
		if x + width > screenWidth - 2 then
			x = screenWidth - width - 2
		end
		if y + height > screenHeight - 2 then
			y = screenHeight - height - 2
		end
	end
	
	return math.floor(x), math.floor(y)
end

local UNIT_RML = [[
<div class="picture"><texture src="FRAME"/></div>
<div class="picture"><texture src="PICTURE"/></div>
<div class="cost">COST</div>
]]

local function AddButton(x, y, unitDefID, ud, unitName)
	local id = "options-" .. (unitDefID or "cancel")
	local rml
	if unitDefID then
		rml = UNIT_RML:gsub("FRAME", WG.GetBuildIconFrame(ud)):gsub("PICTURE", WG.GetSquareBuildTexture(ud)):gsub("COST", ud.metalCost)
	else
		rml = '<texture class="cancel" src="LuaUI/Images/commands/Bold/cancel.png"/>'
	end
	
	optionsWindow:AddElement("options", id, "zk-button", rml)
	optionsWindow:SetStyle(id, "left", (x - 1)*100/COLUMNS .. "%")
	optionsWindow:SetStyle(id, "top", (y - 1)*100/ROWS .. "%")
	optionsWindow:SetTooltip(id, (unitName and "BuildUnit" .. unitName) or "Cancel")
	optionsWindow:OnClick(id, function()
		Spring.GiveOrder(CMD_FIELD_FAC_UNIT_TYPE, {unitDefID or -1}, 0)
		optionsWindow:Hide()
	end)
end

local function GenerateOptionsSelector(factoryID)
	optionsWindow:Hide()
	
	local unitDefID = Spring.ValidUnitID(factoryID) and Spring.GetUnitDefID(factoryID)
	if not unitDefID then
		return
	end
	if not Spring.AreTeamsAllied(Spring.GetUnitTeam(factoryID), Spring.GetMyTeamID()) then
		return
	end
	if not factoryDefs[unitDefID] then
		return
	end
	local ud = UnitDefs[unitDefID]
	if not ud then
		return
	end
	local name = ud.name
	local buildList = ud.buildOptions
	local layoutData = factoryUnitPosDef[name]
	if not buildList then
		return
	end
	
	local width, height, bottomGap = OPT_WIDTH, OPT_HEIGHT, 0
	local bottom
	local stunned, _, inbuild = Spring.GetUnitIsStunned(factoryID)
	stunned = stunned or ((Spring.GetUnitRulesParam(factoryID, "totalEconomyChange") or 1) <= 0)
	if stunned then
		bottomGap = 24
		height = height + bottomGap
	end
	
	local x, y = GetOptionsPosition(width, height)
	
	optionsWindow:SetPos(x, y, width, height)
	optionsWindow:SetRml("options", "")
	optionsWindow:SetStyle("options", "bottom", 10 + bottomGap .. "dp")
	optionsWindow:SetStyle("warning", "display", (stunned and "block") or "none")
	optionsWindow:SetText("warning", (inbuild and "Warning: Factory must be complete") or "Warning: Factory must be functional")
	
	for i = 1, #buildList do
		local buildDefID = buildList[i]
		local bud = UnitDefs[buildDefID]
		local buildName = bud.name
		local position = buildName and layoutData and layoutData[buildName]
		if position then
			AddButton(position.col, position.row, buildDefID, bud, buildName)
		else
			local row = (i > 6) and 2 or 1
			local col = (i - 1)%6 + row
			AddButton(col, row, buildDefID, bud, buildName)
		end
	end
	
	AddButton(1, 2)
	
	optionsWindow:Show()
end

function widget:CommandNotify(cmdID, params, options)
	if (cmdID == CMD_FIELD_FAC_SELECT) and params and params[1] then
		GenerateOptionsSelector(params[1])
		return false
	end
end

function widget:MousePress(x,y,button)
	if optionsWindow.visible then
		if WG.uiScale and WG.uiScale ~= 1 then
			x, y = x/WG.uiScale, y/WG.uiScale
		end
		if not (WG.Chili and WG.Chili.Screen0:IsAbove(x,y)) then
			optionsWindow:Hide()
			Spring.GiveOrder(CMD_FIELD_FAC_UNIT_TYPE, {-1}, 0)
		end
	end
end

function widget:ViewResize(vsx, vsy)
	screenWidth = vsx/(WG.uiScale or 1)
	screenHeight = vsy/(WG.uiScale or 1)
end

function widget:Initialize()
	optionsWindow = RmlWindow.New(widget, {
		name = "FieldFactoryWindow",
		document = "LuaUI/Widgets/rmlui/field_factory.rml",
		width = OPT_WIDTH,
		height = OPT_HEIGHT,
		dockable = false,
		draggable = true,
	})
	if not optionsWindow then
		widgetHandler:RemoveWidget()
	end
end
