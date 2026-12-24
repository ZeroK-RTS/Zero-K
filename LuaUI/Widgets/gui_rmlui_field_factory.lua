--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:GetInfo()
	return {
		name      = "RmlUi Field Factory Selector",
		desc      = "Selects construction option from a factory (RmlUi port of Field Factory Selector)",
		author    = "GoogleFrog",
		date      = "2 April 2024",
		license   = "GNU GPL, v2 or later",
		layer     = 0,
		enabled   = false
	}
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local CMD_FIELD_FAC_SELECT    = Spring.Utilities.CMD.FIELD_FAC_SELECT
local CMD_FIELD_FAC_UNIT_TYPE = Spring.Utilities.CMD.FIELD_FAC_UNIT_TYPE

local screenWidth, screenHeight = Spring.GetViewGeometry()

local OPT_WIDTH = 380
local OPT_HEIGHT = 148

local ROWS = 2
local COLUMNS = 6

local MODEL_NAME = "zk_field_factory"
local DOC_PATH = "LuaUI/Widgets/rmlui/field_factory.rml"

local rmlContext, document, dm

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

local model
model = {
	visible = false,
	has_warning = false,
	x = '0px',
	y = '0px',
	warning_text = '',
	buttons = {},
	click_button = function(ev, i)
		local btn = model.buttons[i]
		if not btn then
			return
		end
		if btn.uid then
			Spring.GiveOrder(CMD_FIELD_FAC_UNIT_TYPE, {btn.uid}, 0)
		else
			Spring.GiveOrder(CMD_FIELD_FAC_UNIT_TYPE, {-1}, 0)
		end
		model.visible = false
		if dm then dm:__SetDirty("visible") end
	end,
}

local winX, winY, winW, winH

local function IsAboveWindow(x, y)
	if not winX then
		return false
	end
	return x >= winX and x <= winX + winW and y >= winY and y <= winY + winH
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

local function GetButton(x, y, unitDefID, ud, unitName)
	local xStr = tostring((x - 1)*100/COLUMNS) .. "%"
	local yStr = tostring((y - 1)*100/ROWS) .. "%"

	model.buttons[#model.buttons + 1] = {
		x = xStr,
		y = yStr,
		uid = unitDefID,
		img = (unitDefID and ud and 'unitpics/' .. ud.buildpicname) or '',
		img_visible = (unitDefID ~= nil),
		is_cancel = (unitDefID == nil),
		cost = (unitDefID and ud and tostring(ud.metalCost)) or '',
		tooltip = (unitName and "BuildUnit" .. unitName) or "Cancel",
	}
end

local function GenerateOptionsSelector(factoryID)
	model.visible = false
	if dm then dm:__SetDirty("visible") end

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
	local layoutData = factoryUnitPosDef and factoryUnitPosDef[name]
	if not buildList then
		return
	end

	local width, height, bottomGap = OPT_WIDTH, OPT_HEIGHT, 0
	local stunned, _, inbuild = Spring.GetUnitIsStunned(factoryID)
	stunned = stunned or ((Spring.GetUnitRulesParam(factoryID, "totalEconomyChange") or 1) <= 0)
	if stunned then
		bottomGap = 24
		height = height + bottomGap
	end

	local x, y = GetOptionsPosition(width, height)

	model.buttons = {}
	model.has_warning = stunned
	if dm then dm:__SetDirty("has_warning") end
	model.warning_text = (stunned and ((inbuild and "Warning: Factory must be complete") or "Warning: Factory must be functional")) or ''
	if dm then dm:__SetDirty("warning_text") end

	for i = 1, #buildList do
		local buildDefID = buildList[i]
		local bud = UnitDefs[buildDefID]
		local buildName = bud and bud.name
		local position = buildName and layoutData and layoutData[buildName]
		if position then
			GetButton(position.col, position.row, buildDefID, bud, buildName)
		else
			local row = (i > 6) and 2 or 1
			local col = (i - 1)%6 + row
			GetButton(col, row, buildDefID, bud, buildName)
		end
	end

	GetButton(1, 2)

	local t = dm:__GetTable()
	t.buttons = model.buttons
	dm:__SetDirty("buttons")

	winX, winY, winW, winH = x, y, width, height
	model.x = x .. "px"
	if dm then dm:__SetDirty("x") end
	model.y = y .. "px"
	if dm then dm:__SetDirty("y") end
	model.visible = true
	if dm then dm:__SetDirty("visible") end
end

function widget:CommandNotify(cmdID, params, options)
	if (cmdID == CMD_FIELD_FAC_SELECT) and params and params[1] then
		GenerateOptionsSelector(params[1])
		return false
	end
end

function widget:MousePress(x, y, button)
	if model.visible then
		if WG.uiScale and WG.uiScale ~= 1 then
			x, y = x/WG.uiScale, y/WG.uiScale
		end
		if not IsAboveWindow(x, y) then
			model.visible = false
			if dm then dm:__SetDirty("visible") end
			Spring.GiveOrder(CMD_FIELD_FAC_UNIT_TYPE, {-1}, 0)
		end
	end
end

function widget:ViewResize(vsx, vsy)
	screenWidth = vsx/(WG.uiScale or 1)
	screenHeight = vsy/(WG.uiScale or 1)
end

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
	document:Show()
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
