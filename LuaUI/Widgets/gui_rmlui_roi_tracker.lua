function widget:GetInfo() return {
	name      = "RmlUi RoI Tracker",
	desc      = "Shows ally RoI (RmlUi version of RoI Tracker)",
	author    = "Anarchid, Sparkezel",
	date      = "Dec 2012",
	license   = "GPL",
	layer     = -10,
	enabled   = false,
	replaces  = "RoI Tracker",
} end

local RmlWindow = VFS.Include("LuaUI/Headers/rmlui/window.lua")

local spectating = Spring.GetSpectatingState()
local allied_teams

local is_RoI = (Spring.GetModOptions().overdrivesharingscheme ~= "0")

local window

local CreateWindow

function widget:Initialize()
	if not is_RoI then
		Spring.Echo ("RoI Counter: No need to track capital under Communism, comrade!")
		widgetHandler:RemoveWidget()
		return
	end

	if spectating then
		allied_teams = Spring.GetTeamList()
		allied_teams[#allied_teams] = nil -- Gaia
		local allyTeamIDs = {}
		for i = 1, #allied_teams do
			allyTeamIDs[allied_teams[i]] = select(6, Spring.GetTeamInfo(allied_teams[i]))
		end
		local function SortFunc(a, b)
			return allyTeamIDs[a] < allyTeamIDs[b]
		end
		table.sort(allied_teams, SortFunc)
	else
		allied_teams = Spring.GetTeamList (Spring.GetMyAllyTeamID())
		for i = 1, #allied_teams do -- put self first on the list
			if (allied_teams[i] == Spring.GetMyTeamID()) then
				allied_teams[i] = allied_teams[1]
				allied_teams[1] = Spring.GetMyTeamID()
				break
			end
		end
	end

	if ((#allied_teams < 2) or ((#allied_teams == 2) and spectating)) then
		Spring.Echo ('RoI Counter: Silly duelizt, RoI is for team games!')
		widgetHandler:RemoveWidget()
		return
	end

	CreateWindow()
end

local timer = 0
function widget:Update(s)
	timer = timer + s
	if timer > 0.5 then
		timer = 0
		for i = 1, #allied_teams do
			window:SetText("roi" .. i, string.format("%d m", Spring.GetTeamRulesParam(allied_teams[i], "OD_RoI_metalDue") or 0))
			window:SetText("base" .. i, string.format("%d m", Spring.GetTeamRulesParam(allied_teams[i], "OD_base_metalDue") or 0))
			window:SetText("base_income" .. i, string.format("+%.1f m", Spring.GetTeamRulesParam(allied_teams[i], "OD_metalBase") or 0))
			window:SetText("od_income" .. i, string.format("+%.1f m", Spring.GetTeamRulesParam(allied_teams[i], "OD_metalOverdrive") or 0))
		end
	end
end

local function GetTeamName(teamID)
	local _, leader, _, isAI = Spring.GetTeamInfo(teamID, false)
	if isAI then
		return select(2, Spring.GetAIInfo(teamID)) or "Unknown"
	end
	return Spring.GetPlayerInfo(leader, false) or "Unknown"
end

local ROW_RML = [[
<div class="name" id="nameN"></div>
<div class="roi" id="roiN">0 m</div>
<div class="base" id="baseN">0 m</div>
<div class="od-income" id="od_incomeN">0 m</div>
<div class="base-income" id="base_incomeN">0 m</div>
]]

function CreateWindow()
	window = RmlWindow.New(widget, {
		name = "RoI Tracker",
		document = "LuaUI/Widgets/rmlui/roi_tracker.rml",
		right = 0,
		y = 150,
		width = 380,
		minWidth = 380,
		height = 110,
		minHeight = 50,
		dockable = true,
		draggable = true,
		resizable = true,
		tweakDraggable = true,
		tweakResizable = true,
	})
	if not window then
		widgetHandler:RemoveWidget()
		return
	end

	for i = 1, #allied_teams do
		local tID = allied_teams[i]
		window:AddElement("rows", "row" .. i, "row", (ROW_RML:gsub("N", i)))
		window:SetText("name" .. i, GetTeamName(tID))
		window:SetStyle("name" .. i, "color", RmlWindow.ToColor({Spring.GetTeamColor(tID)}))
	end
	window:Show()
end
