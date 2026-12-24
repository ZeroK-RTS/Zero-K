--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- The rows of factories and queues that RmlUi FactoryPanel and RmlUi FactoryBar
-- share. Includes the call-ins of the widget that includes it, and reads its
-- options and options_path.
--
-- local factoryList = VFS.Include("LuaUI/Headers/rmlui/factory_list.lua")
-- window = factoryList.Open({...}) in Initialize
--
-- name, document              for the window helper
-- enterMessage, exitMessage   console lines of the rallypoint mode
-- isPanel     true: a queue button per block, which can be edited and dragged,
--             and the build options in a panel above the queues.
--             false: a queue button per unit type, and the build options in the row.
-- facColor, selectedFacColor, queueColor, buttonColor   tints of the buttons

include("Widgets/COFCTools/ExportUtilities.lua")
VFS.Include("LuaRules/Configs/customcmds.h.lua")

local RmlWindow = VFS.Include("LuaUI/Headers/rmlui/window.lua")

local WhiteStr   = "\255\255\255\255"
local GreenStr   = "\255\092\255\092"
local OrangeStr  = "\255\255\150\0"

local QUEUE_PERIOD = 0.25
local PROGRESS_PERIOD = 0.1
local TWEAK_ROWS = 5
local DRAG_WIDTH, DRAG_HEIGHT = 65, 45 -- as in facpanel.rml

local EMPTY_TABLE = {}

local sound_waypoint    = LUAUI_DIRNAME .. 'Sounds/buildbar_waypoint.wav'
local sound_click       = LUAUI_DIRNAME .. 'Sounds/buildbar_click.wav'
local sound_queue_add   = LUAUI_DIRNAME .. 'Sounds/buildbar_add.wav'
local sound_queue_rem   = LUAUI_DIRNAME .. 'Sounds/buildbar_rem.wav'
local sound_queue_clear = LUAUI_DIRNAME .. 'Sounds/buildbar_hover.wav'

local GetUnitDefID         = Spring.GetUnitDefID
local GetUnitHealth        = Spring.GetUnitHealth
local GetFullBuildQueue    = Spring.GetFullBuildQueue
local GetFactoryCommands   = Spring.GetFactoryCommands
local GetUnitIsBuilding    = Spring.GetUnitIsBuilding
local GiveOrderToUnit      = Spring.GiveOrderToUnit

local config, window

local facs = {} -- {unitID, unitDefID, teamID, allyTeamID, id = of the row, queue = buttons, removedTags}
local rows = {} -- ids of all rows, also those with player names
local buildFac  -- the factory whose build options are shown
local buildButtons = {}
local waypointFac -- unitID, only in rallypoint mode
local dragged -- the queue button

local myTeamID
local showAllPlayers = false
local inTweak = false
local buttonsMade = 0

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Queue

local function GetOrderOptions(opt)
	local alt, ctrl, meta, shift = Spring.GetModKeyState()
	if alt   then opt = opt + CMD.OPT_ALT   end
	if ctrl  then opt = opt + CMD.OPT_CTRL  end
	if meta  then opt = opt + CMD.OPT_META  end
	if shift then opt = opt + CMD.OPT_SHIFT end
	return opt
end

local function GetBuildQueue(unitID)
	local result = {}
	for _, buildPair in ipairs(GetFullBuildQueue(unitID) or EMPTY_TABLE) do
		local unitDefID, count = next(buildPair)
		result[unitDefID] = (result[unitDefID] or 0) + count
	end
	return result
end

-- The positions of the units of each block. Commands like Wait have a position too.
local function GetBlocks(fac)
	local commands = GetFactoryCommands(fac.unitID, -1) or EMPTY_TABLE
	local blocks = {}
	local block
	for i = 1, #commands do
		local cmdID = commands[i].id
		if cmdID < 0 then
			if not (block and block.cmdID == cmdID) then
				block = {cmdID = cmdID}
				blocks[#blocks + 1] = block
			end
			block[#block + 1] = i
		end
	end
	return blocks, commands
end

-- Blocks may have been finished since the buttons were updated.
local function FindBlock(blocks, button)
	for i = button.index, 1, -1 do
		if blocks[i] and blocks[i].cmdID == -button.unitDefID then
			return i
		end
	end
end

-- From the end, so that a unit under construction goes last.
local function RemoveFromBlock(fac, commands, block, count)
	for i = #block, 1, -1 do
		local tag = commands[block[i]].tag
		if count > 0 and not fac.removedTags[tag] then
			GiveOrderToUnit(fac.unitID, CMD.REMOVE, {tag}, CMD.OPT_CTRL)
			fac.removedTags[tag] = true
			count = count - 1
		end
	end
end

local function EditBlock(fac, button, right)
	local blocks, commands = GetBlocks(fac)
	local block = blocks[FindBlock(blocks, button)]
	if not block then
		return
	end
	local _, ctrl, _, shift = Spring.GetModKeyState()
	local count = (shift and 5 or 1)*(ctrl and 20 or 1)
	if right then
		RemoveFromBlock(fac, commands, block, count)
		return
	end
	-- After the first unit, which may be under construction.
	for i = 1, count do
		GiveOrderToUnit(fac.unitID, CMD.INSERT, {block[1], block.cmdID, 0}, CMD.OPT_ALT + CMD.OPT_CTRL)
	end
end

local function MoveBlock(fac, button, target)
	local blocks, commands = GetBlocks(fac)
	local index = FindBlock(blocks, button)
	if not index or target == button.index then
		return
	end
	target = math.max(1, math.min(target + index - button.index, #blocks))
	if target == index then
		return
	end
	local block, targetBlock = blocks[index], blocks[target]
	local position
	if target > index then
		position = targetBlock[#targetBlock]
	elseif targetBlock.cmdID == block.cmdID then
		position = targetBlock[1]
	else
		position = targetBlock[1] - 1
	end
	
	-- Units which are already being removed stay out of it.
	local moved = {}
	for i = 1, #block do
		local command = commands[block[i]]
		if not fac.removedTags[command.tag] then
			moved[#moved + 1] = command.options
		end
	end
	
	-- The rear change goes first, so that the other one finds its positions unchanged.
	if target < index then
		RemoveFromBlock(fac, commands, block, #block)
	end
	for i = #moved, 1, -1 do
		local opts = moved[i]
		local coded = opts.coded - (opts.shift and CMD.OPT_SHIFT or 0) - (opts.ctrl and CMD.OPT_CTRL or 0)
		GiveOrderToUnit(fac.unitID, CMD.INSERT, {position, block.cmdID, coded}, CMD.OPT_ALT + CMD.OPT_CTRL)
	end
	if target > index then
		RemoveFromBlock(fac, commands, block, #block)
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Buttons

local UNIT_RML = [[
<div class="zk-tint-bk" id="ID-tint"></div>
<div class="content">
	<div class="picture">
		<texture class="fill" id="ID-image"/>
		<div class="progress"><div id="ID-progress"></div></div>
	</div>
	<div class="cost" id="ID-cost"></div>
	<div class="count" id="ID-count"></div>
</div>
]]

local FAC_RML = [[
<div class="zk-tint-bk" id="ID-tint"></div>
<div class="content">
	<div class="picture">
		<texture class="fill" id="ID-image"/>
		<div class="eta" id="ID-eta"></div>
	</div>
</div>
]]

local CLEAR_RML = [[
<div class="zk-tint-bk"></div>
<div class="content">
	<texture class="eraser" src="LuaUI/Images/drawingcursors/eraser.png"/>
	<div class="cost" id="ID-text"></div>
</div>
]]

local function AddButton(parentID, id, class, rml, width)
	window:AddElement(parentID, id, "zk-button zk-tint " .. class, (rml:gsub("ID", id)))
	window:SetStyle(id, "width", width .. "dp")
	window:SetStyle(id, "height", options.buttonsize.value .. "dp")
end

local function SetPicture(id, unitDefID)
	window:SetImage(id .. "-image", "#" .. unitDefID, WG.GetBuildIconFrame(UnitDefs[unitDefID]))
end

local function SetTint(id, color)
	window:SetStyle(id .. "-tint", "image-color", RmlWindow.ToColor(color))
end

local function SetProgress(button, progress)
	window:SetStyle(button.id .. "-progress", "width", math.floor(100*progress + 0.5) .. "%")
end

local function AddUnitButton(parentID, fac, unitDefID, editBlock)
	local ud = UnitDefs[unitDefID]
	buttonsMade = buttonsMade + 1
	local id = parentID .. "-" .. buttonsMade
	local button = {id = id, unitDefID = unitDefID, fac = fac}
	AddButton(parentID, id, editBlock and "unit movable" or "unit", UNIT_RML, options.buttonsize.value)
	SetPicture(id, unitDefID)
	SetTint(id, config.queueColor)
	window:SetText(id .. "-cost", ud.metalCost .. " m")
	window:SetTooltip(id, "Build Unit: " .. ud.humanName .. " - " .. ud.tooltip)
	window:OnClick(id, function(mouse)
		if mouse ~= 1 and mouse ~= 3 then
			return
		end
		local right = (mouse == 3)
		local alt = Spring.GetModKeyState()
		if editBlock and not alt then
			EditBlock(fac, button, right)
		else
			GiveOrderToUnit(fac.unitID, -unitDefID, EMPTY_TABLE, GetOrderOptions(right and CMD.OPT_RIGHT or 0))
		end
		if right then
			Spring.PlaySoundFile(sound_queue_rem, 0.97, 'ui')
		else
			Spring.PlaySoundFile(sound_queue_add, 0.95, 'ui')
		end
	end)
	return button
end

local function AddClearButton(parentID, unitID)
	local id = parentID .. "-clear"
	AddButton(parentID, id, "unit", CLEAR_RML, options.buttonsize.value)
	window:SetText(id .. "-text", WG.Translate("interface", "clear"))
	window:SetTooltip(id, WG.Translate("interface", "clear_factory_queue"))
	window:OnClick(id, function()
		for _, buildCommand in ipairs(GetFactoryCommands(unitID, -1) or EMPTY_TABLE) do
			GiveOrderToUnit(unitID, CMD.REMOVE, {buildCommand.tag}, CMD.OPT_CTRL)
		end
		Spring.PlaySoundFile(sound_queue_clear, 0.97, 'ui')
	end)
end

local function AddFacButton(fac)
	local id = fac.id .. "-button"
	AddButton(fac.id, id, "factory", FAC_RML, options.buttonsize.value*1.2)
	SetPicture(id, fac.unitDefID)
	SetTint(id, config.facColor)
	window:SetTooltip(id, WG.Translate("interface", "lmb") .. ' - ' .. GreenStr .. WG.Translate("interface", "select") .. '\n'
		.. WhiteStr .. WG.Translate("interface", "mmb") .. ' - ' .. GreenStr .. WG.Translate("interface", "go_to") .. '\n'
		.. WhiteStr .. WG.Translate("interface", "rmb") .. ' - ' .. GreenStr .. WG.Translate("interface", "quick_rallypoint_mode"))
	window:OnClick(id, function(mouse)
		if mouse == 2 then
			local x, y, z = Spring.GetUnitPosition(fac.unitID)
			SetCameraTarget(x, y, z)
		elseif mouse == 3 then
			Spring.Echo(config.enterMessage)
			Spring.PlaySoundFile(sound_waypoint, 1, 'ui')
			waypointFac = fac.unitID
		else
			Spring.PlaySoundFile(sound_click, 1, 'ui')
			Spring.SelectUnit(fac.unitID)
		end
	end)
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Dragging a block to another place in its queue

local function StopDrag()
	dragged = nil
	window:SetStyle("drag-icon", "display", "none")
end

local function OnDragStart(_, ev)
	local id = ev.target_element.id
	for _, fac in ipairs(facs) do
		for _, button in ipairs(fac.queue) do
			if button.id == id then
				dragged = button
				SetPicture("drag-icon", button.unitDefID)
				window:SetStyle("drag-icon", "display", "block")
			end
		end
	end
end

local function OnDrag(_, ev)
	if dragged then
		local icon = window:GetElement("drag-icon")
		local scale = window.context.dp_ratio
		icon.style.left = (ev.parameters.mouse_x - window.document.absolute_left - DRAG_WIDTH*scale/2) .. "px"
		icon.style.top = (ev.parameters.mouse_y - window.document.absolute_top - DRAG_HEIGHT*scale/2) .. "px"
	end
end

local function OnDragEnd(_, ev)
	local button = dragged
	if not button then
		return
	end
	StopDrag()
	local strip = window:GetElement(button.fac.id .. "-queue")
	local x = ev.parameters.mouse_x - strip.absolute_left
	local y = ev.parameters.mouse_y - strip.absolute_top
	if x > 0 and x < strip.offset_width and y > 0 and y < strip.offset_height then
		MoveBlock(button.fac, button, math.ceil(x/window:GetElement(button.id).offset_width))
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Updates

-- Units ordered with Alt are built first and not repeated. Only the first block tells them apart.
local function GetCountText(unitID, count)
	local altCount, seen = 0, 0
	for _, command in ipairs(GetFactoryCommands(unitID, -1) or EMPTY_TABLE) do
		if command.id < 0 and seen < count then
			seen = seen + 1
			altCount = altCount + (command.options.alt and 1 or 0)
		end
	end
	count = count - altCount
	if altCount > 0 then
		return (count > 0 and (count .. OrangeStr .. "|") or OrangeStr) .. altCount
	end
	return count > 1 and count or ""
end

local function GetQueueButtons(fac)
	local wanted = {}
	if config.isPanel then
		for i, block in ipairs(GetFullBuildQueue(fac.unitID) or EMPTY_TABLE) do
			local unitDefID, count = next(block)
			wanted[i] = {unitDefID = unitDefID, text = (i == 1 and GetCountText(fac.unitID, count)) or (count > 1 and count) or ""}
		end
		return wanted
	end
	local counts = GetBuildQueue(fac.unitID)
	local queue = GetFullBuildQueue(fac.unitID, options.maxVisibleBuilds.value + 1) or EMPTY_TABLE
	for i = 1, math.min(#queue, options.maxVisibleBuilds.value) do
		local unitDefID = next(queue[i])
		if counts[unitDefID] then
			wanted[#wanted + 1] = {unitDefID = unitDefID, text = counts[unitDefID]}
			counts[unitDefID] = nil
		end
	end
	return wanted
end

local function RemoveQueueButton(fac, index)
	local button = table.remove(fac.queue, index)
	if button == dragged then
		StopDrag()
	end
	window:RemoveElement(button.id)
end

local function UpdateQueue(fac)
	local wanted = GetQueueButtons(fac)
	local queue = fac.queue
	-- The front of the queue gets finished. The buttons behind it stay the same, also while one is pressed.
	while queue[1] and not (wanted[1] and wanted[1].unitDefID == queue[1].unitDefID) do
		RemoveQueueButton(fac, 1)
	end
	for i = 1, math.max(#wanted, #queue) do
		if queue[i] and not (wanted[i] and wanted[i].unitDefID == queue[i].unitDefID) then
			for j = #queue, i, -1 do
				RemoveQueueButton(fac, j)
			end
		end
		if wanted[i] then
			queue[i] = queue[i] or AddUnitButton(fac.id .. "-queue", fac, wanted[i].unitDefID, config.isPanel)
			queue[i].index = i
			window:SetText(queue[i].id .. "-count", wanted[i].text)
		end
	end
end

local function UpdateBuildOptions()
	if not buildFac then
		return
	end
	local buildQueue = GetBuildQueue(buildFac.unitID)
	for _, button in ipairs(buildButtons) do
		local amount = buildQueue[button.unitDefID]
		SetTint(button.id, amount and config.queueColor or config.buttonColor)
		window:SetText(button.id .. "-count", amount or "")
	end
end

local function ShowProgress(buttons, unitDefID, progress)
	for _, button in ipairs(buttons) do
		if button.unitDefID == unitDefID then
			SetProgress(button, progress)
			unitDefID = nil
		else
			SetProgress(button, 0)
		end
	end
end

local function GetEtaText(unitBuildID)
	if not (unitBuildID and options.showETA and options.showETA.value) then
		return ""
	end
	local eta = WG.etaTable and WG.etaTable[unitBuildID]
	local timeLeft = eta and eta.timeLeft
	if not timeLeft then
		return "\255\255\255\0?:??"
	end
	return string.format('%s%d:%02d', eta.negative and '\255\255\1\1' or '\255\1\255\1', timeLeft / 60, timeLeft % 60)
end

local function UpdateProgress(fac)
	local unitBuildID = GetUnitIsBuilding(fac.unitID)
	local unitDefID = unitBuildID and GetUnitDefID(unitBuildID)
	local progress = unitBuildID and select(5, GetUnitHealth(unitBuildID)) or 0
	window:SetText(fac.id .. "-button-eta", GetEtaText(unitBuildID))
	ShowProgress(fac.queue, unitDefID, progress)
	if fac == buildFac then
		ShowProgress(buildButtons, unitDefID, progress)
	end
end

local function UpdateAll()
	for _, fac in ipairs(facs) do
		UpdateQueue(fac)
		UpdateProgress(fac)
	end
	UpdateBuildOptions()
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Selection

local function GetBuildID(fac)
	return config.isPanel and "build" or (fac.id .. "-build")
end

local function SetBuildFac(newBuildFac)
	if newBuildFac == buildFac then
		return
	end
	if buildFac then
		window:SetRml(GetBuildID(buildFac), "")
		window:SetStyle(GetBuildID(buildFac), "display", "none")
		window:SetStyle(buildFac.id .. "-queue", "display", "flex")
	end
	buildFac = newBuildFac
	buildButtons = {}
	if not buildFac then
		return
	end
	
	local id = GetBuildID(buildFac)
	for i, unitDefID in ipairs(UnitDefs[buildFac.unitDefID].buildOptions) do
		buildButtons[i] = AddUnitButton(id, buildFac, unitDefID)
	end
	window:SetStyle(id, "display", "flex")
	if config.isPanel then
		AddClearButton(id, buildFac.unitID)
		window:SetStyle(id, "left", (options.buttonsize.value*1.2 + 3) .. "dp")
	else
		window:SetStyle(buildFac.id .. "-queue", "display", "none")
	end
	UpdateBuildOptions()
	UpdateProgress(buildFac)
end

local function UpdateSelection(selectedUnits)
	if inTweak then
		return
	end
	local selectedFac
	for _, fac in ipairs(facs) do
		local selected = (#selectedUnits == 1 and selectedUnits[1] == fac.unitID)
		if selected then
			selectedFac = fac
		end
		SetTint(fac.id .. "-button", selected and config.selectedFacColor or config.facColor)
	end
	local show = options.showBuildPanel and options.showBuildPanel.value or "always"
	if show == "never" or (show == "playerOnly" and Spring.GetSpectatingState()) then
		selectedFac = nil
	end
	SetBuildFac(selectedFac)
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Rows

local function LeaveWaypointMode()
	Spring.Echo(config.exitMessage)
	Spring.PlaySoundFile(sound_waypoint, 1, 'ui')
	waypointFac = nil
end

local function AddRow(id, class)
	window:AddElement("rows", id, class)
	rows[#rows + 1] = id
end

local function AddPlayerName(teamID)
	local _, player, _, isAI = Spring.GetTeamInfo(teamID, false)
	local playerName
	if isAI then
		local _, aiName, _, shortName = Spring.GetAIInfo(teamID)
		playerName = aiName .. ' (' .. shortName .. ')'
	else
		playerName = player and Spring.GetPlayerInfo(player, false) or 'noname'
	end
	local id = "name" .. teamID
	AddRow(id, "player zk-outline")
	window:SetText(id, playerName)
	window:SetStyle(id, "color", RmlWindow.ToColor({Spring.GetTeamColor(teamID)}))
end

local function RecreateFacbar()
	window:SetText("caption", WG.Translate("interface", "factories"))
	SetBuildFac(nil)
	for i = 1, #rows do
		window:RemoveElement(rows[i])
	end
	rows = {}
	if dragged then
		StopDrag()
	end
	
	if inTweak then
		for i = 1, TWEAK_ROWS do
			local id = "tweak" .. i
			AddRow(id, "row")
			AddButton(id, id .. "-button", "factory", [[<div class="zk-tint-bk" id="ID-tint"></div><div id="ID-text"></div>]], options.buttonsize.value*1.2)
			SetTint(id .. "-button", config.facColor)
			window:SetStyle(id .. "-button", "line-height", options.buttonsize.value .. "dp")
			window:SetText(id .. "-button-text", WG.Translate("interface", "button"))
		end
		return
	end
	
	if config.isPanel then
		table.sort(facs, function(t1, t2)
			if t1.allyTeamID ~= t2.allyTeamID then return t1.allyTeamID < t2.allyTeamID end
			if t1.teamID ~= t2.teamID then return t1.teamID < t2.teamID end
			return t1.unitID < t2.unitID
		end)
	end
	
	local curTeam, waypointFacExists
	for _, fac in ipairs(facs) do
		if showAllPlayers and fac.teamID ~= curTeam then
			curTeam = fac.teamID
			AddPlayerName(curTeam)
		end
		fac.id = "fac" .. fac.unitID
		fac.queue = {}
		AddRow(fac.id, "row")
		AddFacButton(fac)
		window:AddElement(fac.id, fac.id .. "-queue", "strip")
		if not config.isPanel then
			window:AddElement(fac.id, fac.id .. "-build", "strip")
			window:SetStyle(fac.id .. "-build", "display", "none")
		end
		waypointFacExists = waypointFacExists or fac.unitID == waypointFac
	end
	if waypointFac and not waypointFacExists then
		LeaveWaypointMode()
	end
	
	UpdateAll()
	UpdateSelection(Spring.GetSelectedUnits())
end

local function AddFactory(unitID, unitDefID, teamID)
	local ud = UnitDefs[unitDefID] -- nil without full view
	if ud and ud.isFactory and #ud.buildOptions > 0 then
		facs[#facs + 1] = {
			unitID = unitID,
			unitDefID = unitDefID,
			teamID = teamID,
			allyTeamID = Spring.GetUnitAllyTeam(unitID),
			removedTags = {},
		}
		return true
	end
end

local function UpdateFactoryList()
	facs = {}
	showAllPlayers = options.showAllPlayers and options.showAllPlayers.value and Spring.GetSpectatingState()
	for _, unitID in ipairs(showAllPlayers and Spring.GetAllUnits() or Spring.GetTeamUnits(myTeamID)) do
		AddFactory(unitID, GetUnitDefID(unitID), Spring.GetUnitTeam(unitID))
	end
	RecreateFacbar()
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Call-ins

function widget:DrawWorld()
	if waypointFac then
		Spring.DrawUnitCommands(waypointFac)
	end
end

function widget:UnitCreated(unitID, unitDefID, unitTeam)
	if (unitTeam == myTeamID or showAllPlayers) and AddFactory(unitID, unitDefID, unitTeam) then
		RecreateFacbar()
	end
end

function widget:UnitGiven(unitID, unitDefID, unitTeam)
	widget:UnitCreated(unitID, unitDefID, unitTeam)
end

function widget:UnitDestroyed(unitID)
	for i, fac in ipairs(facs) do
		if fac.unitID == unitID then
			table.remove(facs, i)
			RecreateFacbar()
			return
		end
	end
end

function widget:UnitTaken(unitID)
	widget:UnitDestroyed(unitID)
end

local queueTime, progressTime = 0, 0
function widget:Update(dt)
	local tweak = widgetHandler:InTweakMode()
	if tweak ~= inTweak then
		inTweak = tweak
		RecreateFacbar()
	end
	if myTeamID ~= Spring.GetMyTeamID() then
		myTeamID = Spring.GetMyTeamID()
		UpdateFactoryList()
	end
	if inTweak then
		return
	end
	
	queueTime = queueTime - dt
	progressTime = progressTime - dt
	if queueTime < 0 then
		queueTime = QUEUE_PERIOD
		progressTime = PROGRESS_PERIOD
		UpdateAll()
	elseif progressTime < 0 then
		progressTime = PROGRESS_PERIOD
		for _, fac in ipairs(facs) do
			UpdateProgress(fac)
		end
	end
end

function widget:SelectionChanged(selectedUnits)
	UpdateSelection(selectedUnits)
end

function widget:MousePress(x, y, button)
	return waypointFac and button ~= 2 -- we allow middle click scrolling
end

function widget:MouseRelease(x, y, button)
	if not waypointFac or inTweak then
		return -1
	end
	if button == 1 or button > 3 then
		LeaveWaypointMode()
		return -1
	end
	
	local opt = GetOrderOptions(CMD.OPT_RIGHT)
	local targetType, param = Spring.TraceScreenRay(x, y)
	if targetType == 'unit' then
		GiveOrderToUnit(waypointFac, CMD.GUARD, {param}, opt)
		return -1
	end
	if targetType == 'feature' then
		targetType, param = Spring.TraceScreenRay(x, y, true)
	end
	if targetType == 'ground' then
		GiveOrderToUnit(waypointFac, CMD_RAW_MOVE, param, opt)
	end
	return -1
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local function OpenFactoryList(newConfig)
	config = newConfig
	window = RmlWindow.New(widget, {
		name = config.name,
		document = config.document,
		x = 0,
		y = "30%",
		width = 600,
		height = 200,
		minWidth = 56,
		minHeight = 56,
		dockable = true,
		tweakDraggable = true,
		tweakResizable = true,
		optionsPath = options_path,
		translations = EMPTY_TABLE,
		OnTranslate = RecreateFacbar,
	})
	if not window then
		return
	end
	if config.isPanel then
		window:Listen("dragstart", OnDragStart)
		window:Listen("drag", OnDrag)
		window:Listen("dragend", OnDragEnd)
	end
	myTeamID = Spring.GetMyTeamID()
	UpdateFactoryList()
	window:Show()
	return window
end

return {
	Open = OpenFactoryList,
	Recreate = RecreateFacbar,
	UpdateList = UpdateFactoryList,
	UpdateSelection = UpdateSelection,
}
