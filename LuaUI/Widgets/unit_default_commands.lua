function widget:GetInfo() return {
	name = "Misc default command replacements",
	desc = "Implements some right-click behaviour options",
	license = "Public Domain",
	layer = 0,
	enabled = Script.IsEngineMinVersion(104, 0, 53), -- 53 on maintenance branch, 211 on develob
} end

VFS.Include("LuaRules/Configs/customcmds.h.lua") -- for CMD_RAW_MOVE

options_path = 'Settings/Unit Behaviour'
options = {
	guard_facs = {
		name = "Right click guards factories",
		type = "bool",
		value = true,
		desc = "If enabled, rightclicking a factory will always Guard it.\nIf disabled, the command can be Repair.",
		noHotkey = true,
	},
	guard_cons = {
		name = "Right click guards constructors",
		type = "bool",
		value = true,
		desc = "If enabled, rightclicking a constructor will always Guard it.\nIf disabled, the command can be Repair.",
		noHotkey = true,
	},
	set_target_instead_of_attack = {
		name = "Right click sets target instead of attacking",
		type = "bool",
		value = false,
		desc = "If enabled, rightclicking an enemy will give the Set Target command.\nIf disabled, the command is Attack.",
		noHotkey = true,
	},
}

local spGetSelectedUnitsSorted = Spring.GetSelectedUnitsSorted
local spFindUnitCmdDesc        = Spring.FindUnitCmdDesc

local cons, facs = {}, {}
for unitDefID, unitDef in pairs(UnitDefs) do
	if unitDef.isMobileBuilder then
		cons[unitDefID] = true
	end
	if unitDef.isFactory then
		facs[unitDefID] = true
	end
end

local function AnySelectedUnitCanSetTarget()
	local selectedByDef = spGetSelectedUnitsSorted()
	for unitDefID, unitList in pairs(selectedByDef) do
		if type(unitDefID) == "number" and (not facs[unitDefID]) and unitList[1] then
			if spFindUnitCmdDesc(unitList[1], CMD_UNIT_SET_TARGET) then
				return true
			end
		end
	end
	return false
end

local handlers = {
	[CMD.RECLAIM] = function (unitID)
		if (select(5, Spring.GetUnitHealth(unitID)) or 1) < 1 then
			return
		end

		return CMD_RAW_MOVE
	end,

	[CMD.REPAIR] = function (unitID)
		if select(5, Spring.GetUnitHealth(unitID)) < 1 then
			return
		end

		local unitDefID = Spring.GetUnitDefID(unitID)
		if cons[unitDefID] and options.guard_cons.value
		or facs[unitDefID] and options.guard_facs.value
		then
			return CMD.GUARD
		end
	end,

	[CMD.ATTACK] = function (unitID)
		if options.set_target_instead_of_attack.value and AnySelectedUnitCanSetTarget() then
			return CMD_UNIT_SET_TARGET
		end
	end,
}

function widget:DefaultCommand(targetType, targetID, engineCmd)
	if targetType ~= "unit" then
		return
	end

	if handlers[engineCmd] then
		return handlers[engineCmd](targetID)
	end
end
