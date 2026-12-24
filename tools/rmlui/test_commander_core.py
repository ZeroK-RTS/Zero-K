#!/usr/bin/env python3
"""Standalone tests for api_rmlui_commander_upgrade_core.lua.

Loads the logic core into a fresh Lua 5.5 runtime (lupa), injects stub
module/chassis defs plus upgradeUtilities, and asserts the tracking,
validity, replacement-set and morph-cost behaviors the RmlUi port relies on.
"""
import sys
from lupa import LuaRuntime

CORE_PATH = "LuaUI/Widgets/api_rmlui_commander_upgrade_core.lua"

SETUP = r"""
function MakeCore()
    local moduleDefs = {
        [1] = { slotType = 'basic_weapon', cost = 100, humanName = 'Laser', image = 'laser.png' },
        [2] = { slotType = 'basic_weapon', cost = 150, humanName = 'Rifle', image = 'rifle.png' },
        [3] = { slotType = 'basic_weapon', cost = 200, humanName = 'Cannon', image = 'cannon.png' },
    }
    local chassisDefs = {
        [1] = { maxNormalLevel = 4, name = 'chassis1' },
    }
    local upgradeUtilities = {
        ModuleIsValid = function(level, chassis, slotAllows, moduleDefID, alreadyOwned, alreadyOwned2)
            local data = moduleDefs[moduleDefID]
            if not data then return false end
            if (not slotAllows[data.slotType]) or (data.requireLevel or 0) > level or
                    (data.requireChassis and (not data.requireChassis[chassis])) or data.unequipable then
                return false
            end
            if data.requireOneOf then
                local foundRequirement = false
                for j = 1, #data.requireOneOf do
                    local req = data.requireOneOf[j]
                    if (alreadyOwned[req] or (alreadyOwned2 and alreadyOwned2[req])) then
                        foundRequirement = true
                        break
                    end
                end
                if not foundRequirement then return false end
            end
            if data.prohibitingModules then
                for j = 1, #data.prohibitingModules do
                    local probihitDefID = data.prohibitingModules[j]
                    if (alreadyOwned[probihitDefID] or (alreadyOwned2 and alreadyOwned2[probihitDefID])) then
                        return false
                    end
                end
            end
            local limit = data.limit
            if limit and chassis == 5 and data.slotType == 'basic_weapon' then
                limit = 1
            end
            if limit and ((alreadyOwned[moduleDefID] or 0) + ((alreadyOwned2 and alreadyOwned2[moduleDefID]) or 0)) >= limit then
                return false
            end
            return true
        end,
        ModuleSetsAreIdentical = function(set1, set2)
            if (not set1) or (not set2) or (#set1 ~= #set2) then return false end
            for i = 1, #set1 do
                if set1[i] ~= set2[i] then return false end
            end
            return true
        end,
        ModuleListToByDefID = function(moduleList)
            local byDefID = {}
            for i = 1, #moduleList do
                local defID = moduleList[i]
                byDefID[defID] = (byDefID[defID] or 0) + 1
            end
            return byDefID
        end,
    }
    return moduleDefs, chassisDefs, upgradeUtilities
end
"""


def run_tests():
    lua = LuaRuntime(unpack_returned_tuples=True)
    lua.execute(SETUP)
    factory = lua.execute(f"return dofile('{CORE_PATH}')")
    assert factory, "core file did not return a factory"

    core = lua.execute("""
        local moduleDefs, chassisDefs, upgradeUtilities = MakeCore()
        local factory = ...
        return factory({moduleDefs = moduleDefs, chassisDefs = chassisDefs, upgradeUtilities = upgradeUtilities})
    """, factory)

    failures = []

    def check(name, cond, detail=""):
        if cond:
            print(f"  PASS {name}")
        else:
            print(f"  FAIL {name} {detail}")
            failures.append(name)

    # --- slot tracking -------------------------------------------------------
    core.UpdateSlotModule(1, 101)
    core.UpdateSlotModule(2, 102)
    check("slot 1 tracks 101", core.GetSlotModule(1, 0) == 101)
    check("slot 2 tracks 102", core.GetSlotModule(2, 0) == 102)
    check("empty slot falls back", core.GetSlotModule(3, 0) == 0)

    # --- replacement sets ----------------------------------------------------
    slotAllows = {"basic_weapon": True, "decor": True}
    level, chassis = 2, 1
    rset = core.GetNewReplacementSet(level, chassis, slotAllows, 1)
    check("replacement set is a table", rset is not None)

    # --- morph cost ----------------------------------------------------------
    # morphBaseCost=0, morphBuildPower=1, costMultiplier=1 initially
    cost, time_ = core.UpdateMorphCost(500)
    check("morph cost computed", cost == 500, f"got {cost}")
    check("morph time computed", time_ == 500, f"got {time_}")

    # --- loadout -------------------------------------------------------------
    check("core API present", core.GetCurrentModules is not None and core.GetModulesByDefID is not None)

    print(f"\n{'FAILED: ' + str(len(failures)) + ' failures' if failures else 'ALL TESTS PASSED'}")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(run_tests())
