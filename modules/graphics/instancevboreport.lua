-- Error reporting for the InstanceVBOTable files, both the ones in this folder and the
-- older copies in LuaUI/Widgets/Include. It is only called on their failure paths.
--
-- Usage: local vboReport = VFS.Include("modules/graphics/instancevboreport.lua")
--        vboReport(iT, "pushElementInstance", "invalidObject", instanceID, unitID, objectType, detail, outcome)
-- For "zombies", detail is iT.zombies and the object argument is the instanceID being moved.
--
-- Each report is one line: table name, what went wrong, instanceID, the state of the
-- unit or feature, table fill, game frame, the widget or gadget code that made the call,
-- and the usual cause. Repeats from the same place are printed for the 2nd and 3rd time
-- and then for the 10th, 100th, 1000th and so on, each with its running count.

local MAX_CALLERS = 2
local MAX_LISTED = 8

local includedBy = widget or gadget -- set when a widget or gadget includes the table code itself

local hints = {
	invalidObject = "Usual cause: the caller kept an ID after the unit or feature died or left view, or handles an event for something it cannot see. Check Spring.ValidUnitID or Spring.ValidFeatureID just before the push, and pop in UnitDestroyed, UnitLeftLos or FeatureDestroyed.",
	wrongSize = "The data array must hold exactly one value per layout component. A nil inside the array shortens it.",
	duplicate = "Usual cause: the same unit is added twice, for example by UnitCreated and UnitEnteredLos, or after a reload that did not clear the table. Pass updateExisting = true to overwrite, or pop first.",
	nilInstanceID = "The caller passed nil as the instanceID. Check the variable that should hold the key returned by the push.",
	notFound = "Usual cause: the instance was already popped, for example by UnitDestroyed and UnitLeftLos, the table was cleared in between, or the push failed earlier. Check iT.instanceIDtoIndex[instanceID] before the call.",
	empty = "The index still lists this instanceID, so the bookkeeping is broken. Look for an earlier Lua error inside a push or pop, or code that edits usedElements directly.",
	brokenTail = "The bookkeeping is broken. Look for an earlier Lua error inside a push or pop, or code that edits usedElements directly.",
	zombies = "These instances were still in the table after their unit or feature became invalid, and were not popped in that game frame. Pop them in UnitDestroyed, UnitLeftLos or FeatureDestroyed, and recheck the table when the player changes team or starts spectating.",
	missingObject = "This table binds every instance to a unit or feature, but this one was pushed without an ID. Pass the unitID to pushElementInstance.",
	staleObject = "This instance was not popped when its unit or feature died or left view. Pop it in UnitDestroyed, UnitLeftLos or FeatureDestroyed, and recheck the table when the player changes team or starts spectating.",
}

local problems = {
	invalidObject = "the unit or feature is not valid",
	wrongSize = "wrong number of values in the instance data",
	duplicate = "instanceID is already in the table and updateExisting is not set",
	nilInstanceID = "instanceID is nil",
	notFound = "instanceID is not in the table",
	empty = "the table has no elements",
	brokenTail = "the last element has no instanceID",
	zombies = "instances are left over from units or features that are gone",
	missingObject = "the last element has no unit or feature ID",
	staleObject = "an instance is bound to a unit or feature that is not valid",
}

local counts = {}

local function OwnerName(owner)
	if type(owner) ~= "table" then
		return nil
	end
	local info = rawget(owner, "whInfo") or rawget(owner, "ghInfo")
	local kind = (rawget(owner, "ghInfo") or rawget(owner, "gadgetHandler")) and "gadget" or "widget"
	local name = info and info.name
	if not name and type(rawget(owner, "GetInfo")) == "function" then
		local ok, result = pcall(owner.GetInfo, owner)
		name = ok and type(result) == "table" and result.name
	end
	return name and (kind .. " '" .. tostring(name) .. "'") or nil
end

-- Returns "file:line < file:line" for the nearest callers outside the table code, and the
-- name of the widget or gadget those callers belong to.
local function FindCaller()
	local owner = OwnerName(includedBy)
	local getinfo = debug and debug.getinfo
	if not getinfo then
		return "unknown (no debug library)", owner
	end
	local sites = {}
	for level = 3, 16 do
		local info = getinfo(level, "Slf")
		if not info then
			break
		end
		local source = info.source or ""
		local lower = source:lower()
		local isHandler = lower:find("cawidgets.lua", 1, true) or lower:find("/widgets.lua", 1, true) or lower:find("/gadgets.lua", 1, true)
		local isLuaCode = info.what ~= "C" and (info.currentline or -1) > 0 -- skips C functions and tail calls
		if isLuaCode and not isHandler and not lower:find("instancevbo", 1, true) then
			source = source:gsub("^[@=]", "")
			if #source > 80 then
				source = "..." .. source:sub(-77)
			end
			sites[#sites + 1] = source .. ":" .. tostring(info.currentline)
			if not owner and getfenv and info.func then
				local env = getfenv(info.func)
				owner = type(env) == "table" and OwnerName(rawget(env, "widget") or rawget(env, "gadget")) or nil
			end
			if #sites >= MAX_CALLERS then
				break
			end
		end
	end
	if #sites == 0 then
		return "unknown", owner
	end
	return table.concat(sites, " < "), owner
end

-- ValidUnitID is false in LuaUI for a living unit the local player has no LOS or radar on.
local function LimitedView()
	if not (Script and Script.GetName and Script.GetName() == "LuaUI") then
		return false
	end
	local _, fullView = Spring.GetSpectatingState()
	return not fullView
end

local function DescribeObject(objectID, objectType)
	if objectID == nil then
		return nil
	end
	objectType = objectType or "unitID"
	local label = objectType .. "=" .. tostring(objectID)
	if type(objectID) ~= "number" then
		return label .. " (a " .. type(objectID) .. ", not a number)"
	end
	if objectType == "unitDefID" or objectType == "featureDefID" then
		local def = (objectType == "unitDefID" and UnitDefs or FeatureDefs)[objectID]
		return label .. (def and (" (" .. tostring(def.name) .. ")") or " (no such def)")
	end
	local isFeature = (objectType == "featureID")
	local valid, defID
	if isFeature then
		valid, defID = Spring.ValidFeatureID(objectID), Spring.GetFeatureDefID(objectID)
	else
		valid, defID = Spring.ValidUnitID(objectID), Spring.GetUnitDefID(objectID)
	end
	local def = defID and (isFeature and FeatureDefs or UnitDefs)[defID]
	local parts = {}
	if valid then
		parts[#parts + 1] = "valid"
		parts[#parts + 1] = def and tostring(def.name) or "type unknown, radar dot"
		if not isFeature then
			local team = Spring.GetUnitTeam(objectID)
			if team then
				parts[#parts + 1] = "team " .. tostring(team)
			end
			if Spring.GetUnitIsDead(objectID) then
				parts[#parts + 1] = "dying"
			end
			if LimitedView() and Spring.GetUnitLosState and Spring.GetMyAllyTeamID then
				local los = Spring.GetUnitLosState(objectID, Spring.GetMyAllyTeamID())
				if type(los) == "table" and not los.los then
					parts[#parts + 1] = los.radar and "radar only" or "not visible"
				end
			end
		end
	elseif LimitedView() then
		parts[#parts + 1] = "NOT VALID here: dead, never existed, or not visible to this player"
	else
		parts[#parts + 1] = "NOT VALID: dead or never existed"
	end
	return label .. " (" .. table.concat(parts, ", ") .. ")"
end

-- Called from the middle of a pop: the last element (movingID) already has its new index,
-- but its unit ID is still stored at the old end of the table.
local function DescribeZombies(iT, zombies, movingID)
	if type(zombies) ~= "table" then
		return nil
	end
	local listed, total = {}, 0
	for zombieID, markedFrame in pairs(zombies) do
		total = total + 1
		if total <= MAX_LISTED then
			local index = (zombieID == movingID) and iT.usedElements or iT.instanceIDtoIndex[zombieID]
			local object = index and iT.indextoUnitID and DescribeObject(iT.indextoUnitID[index], iT.indextoObjectType and iT.indextoObjectType[index] or (iT.featureIDs and "featureID"))
			listed[total] = "instanceID=" .. tostring(zombieID) .. " since frame " .. tostring(markedFrame) .. (object and (" with " .. object) or "")
		end
	end
	local text = "left over: " .. table.concat(listed, "; ")
	if total > MAX_LISTED then
		text = text .. "; and " .. (total - MAX_LISTED) .. " more"
	end
	return text
end

local function ShouldPrint(count)
	if count <= 3 then
		return true
	end
	while count >= 10 and count % 10 == 0 do
		count = count / 10
	end
	return count == 1
end

local function BuildReport(iT, operation, problem, instanceID, objectID, objectType, detail, outcome)
	local tableName = tostring(type(iT) == "table" and iT.myName or "unnamed table")
	local caller, owner = FindCaller()
	local key = tableName .. "|" .. tostring(operation) .. "|" .. tostring(problem) .. "|" .. caller
	local count = (counts[key] or 0) + 1
	counts[key] = count
	if type(iT) == "table" then
		iT.reportedErrors = (iT.reportedErrors or 0) + 1
	end
	if not ShouldPrint(count) then
		return nil
	end

	local parts = {}
	if problem == "zombies" then
		parts[1] = "found while removing instanceID=" .. tostring(instanceID)
		parts[2] = DescribeZombies(iT, detail, objectID)
	else
		parts[1] = "instanceID=" .. tostring(instanceID)
		if objectType == nil and type(iT) == "table" and iT.featureIDs then
			objectType = "featureID"
		end
		parts[#parts + 1] = DescribeObject(objectID, objectType)
		if detail ~= nil then
			parts[#parts + 1] = tostring(detail)
		end
	end
	if type(iT) == "table" then
		parts[#parts + 1] = "used=" .. tostring(iT.usedElements) .. "/" .. tostring(iT.maxElements)
	end
	parts[#parts + 1] = "frame=" .. tostring(Spring.GetGameFrame())
	parts[#parts + 1] = "called from " .. caller .. (owner and (" in " .. owner) or "")

	local text = "[InstanceVBOTable] Error in " .. tostring(operation) .. " on '" .. tableName .. "': "
		.. (problems[problem] or tostring(problem)) .. ". " .. table.concat(parts, ", ") .. "."
	if outcome then
		text = text .. " " .. tostring(outcome)
	end
	if count == 1 then
		if hints[problem] then
			text = text .. " " .. hints[problem]
		end
	else
		text = text .. " [seen " .. count .. " times from this caller"
			.. (count >= 3 and ", next report at " .. (count == 3 and 10 or count * 10) or "") .. "]"
	end
	return text
end

-- Never raises: the table code goes on exactly as it does without the report.
local function Report(...)
	local ok, text = pcall(BuildReport, ...)
	if not ok then
		Spring.Echo("[InstanceVBOTable] Error (the report itself failed: " .. tostring(text) .. ")", ...)
	elseif text then
		Spring.Echo(text)
	end
end

return Report
