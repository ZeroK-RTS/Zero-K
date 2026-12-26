--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:GetInfo()
  return {
    name      = "Selection Send",
    desc      = "v0.02 Sends and Receives IDs of selected units to allies to be used by other widgets.",
    author    = "CarRepairer",
    date      = "2009-4-27",
    license   = "GNU GPL, v2 or later",
    layer     = 5,
    enabled   = true,  --  loaded by default?
    alwaysStart = true,
	hidden    = true,
  }
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local selUnitsSend = {}
local timeSinceBroadcast = 0
local timeSinceTimeout = 0
local BROADCAST_PERIOD = 10
local selchanged = false

local allySelData = {}
local allyActiveTx = {}
WG.allySelUnits = {}
WG.allySelStaleCheck = 0

local echo = Spring.Echo
--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:Initialize()
	WG.allySelUnits = {}
	WG.allySelStaleCheck = (WG.allySelStaleCheck + 1)%1000
end


function widget:Shutdown()
	WG.allySelUnits = {}
	WG.allySelStaleCheck = (WG.allySelStaleCheck + 1)%1000
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

--
-- Speed-ups
--
local spGetMyPlayerID    = Spring.GetMyPlayerID
local spGetPlayerInfo    = Spring.GetPlayerInfo
local spGetSelectedUnits = Spring.GetSelectedUnits
local SendLuaUIMsg       = Spring.SendLuaUIMsg

local function IsSpec()
	local _, _, spec = spGetPlayerInfo(spGetMyPlayerID(), false)
	return spec
	--[[
	if spec then
		Spring.Echo("<SelectionSend> Spectator mode. Widget removed.")
		widgetHandler:RemoveWidget()
	end
	--]]
end


local function SendSelUnits(selUnitsToSend)
	if IsSpec() then return end
	
	numSelUnits = #selUnitsToSend
	numSelUnits = numSelUnits < 10 and numSelUnits or 10
	local uStr = '@'
	for i = 1, numSelUnits do
		--Spring.Echo ("pack to", selUnitsToSend[i], VFS.PackU16(selUnitsToSend[i]))
		uStr = uStr .. VFS.PackU16(selUnitsToSend[i])
	end
	SendLuaUIMsg(uStr,"allies")
end


local function UpdateAllySelUnits()
	local allSelStr = ''
	for pid,dataStr in pairs(allySelData) do
		allSelStr = allSelStr .. dataStr
	end

	local allySelUnits2 = {}
	local num_units = allSelStr:len() / 2
	for i = 1, num_units do
		local code = allSelStr:sub(i*2-1,i*2)
		local unitID = VFS.UnpackU16(code)
		if Spring.ValidUnitID(unitID) then
			allySelUnits2[unitID] = true
		end
	end
	WG.allySelUnits = allySelUnits2
	WG.allySelStaleCheck = (WG.allySelStaleCheck + 1)%1000
end

function widget:Update(dt)
	timeSinceBroadcast = timeSinceBroadcast + dt
	-- Local selection broadcasts must not postpone expiry of remote senders.
	timeSinceTimeout = timeSinceTimeout + dt
	if timeSinceTimeout >= BROADCAST_PERIOD then
		local periods = math.floor(timeSinceTimeout / BROADCAST_PERIOD)
		timeSinceTimeout = timeSinceTimeout - periods * BROADCAST_PERIOD
		local expired = false
		for pid,dataStr in pairs(allySelData) do
			allyActiveTx[pid] = allyActiveTx[pid] - periods
			if allyActiveTx[pid] <= 0 then
				allySelData[pid] = nil
				allyActiveTx[pid] = nil
				expired = true
			end
		end
		if expired then
			UpdateAllySelUnits()
		end
	end

	if timeSinceBroadcast > BROADCAST_PERIOD then
		timeSinceBroadcast = 0
		
		SendSelUnits(spGetSelectedUnits())
	elseif timeSinceBroadcast > 1 and selchanged then
		timeSinceBroadcast = 0
		selchanged = false
		SendSelUnits(spGetSelectedUnits())
	end
end

function widget:UnitDestroyed(unitID)
	if WG.allySelUnits and WG.allySelUnits[unitID] then
		WG.allySelUnits[unitID] = nil
		WG.allySelStaleCheck = (WG.allySelStaleCheck + 1)%1000
	end
end

function widget:SelectionChanged(selectedUnits)
	selchanged = true
end

function widget:RecvLuaMsg(msg, playerID)
	if (msg:sub(1,1)=="@") then
		local _, _, spec = spGetPlayerInfo(playerID, false)
		if spec or (playerID==Spring.GetMyPlayerID()) then return true; end
		if msg == '@' then
			allySelData[playerID] = ''
		else
			allySelData[playerID] = msg:sub(2)
		end
		-- Senders repeat every BROADCAST_PERIOD plus a frame, and the count drops on
		-- this widget's own clock: 3 keeps a sender for at least two periods.
		allyActiveTx[playerID] = 3
		
		UpdateAllySelUnits()
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
