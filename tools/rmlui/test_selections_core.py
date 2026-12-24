#!/usr/bin/env python3
"""Standalone tests for api_rmlui_selections_core.lua (selection stats + formatting).

Run from the repository root: python3 tools/rmlui/test_selections_core.py
"""
import sys

from lupa import LuaRuntime

CORE_PATH = "LuaUI/Widgets/api_rmlui_selections_core.lua"

failures = []


def check(name, cond, detail=""):
    if cond:
        print(f"  PASS {name}")
    else:
        print(f"FAIL {name} {detail}")
        failures.append(name)


def run_tests():
    lua = LuaRuntime(unpack_returned_tuples=True)
    factory = lua.execute(f"return dofile('{CORE_PATH}')")
    assert factory is not None, "core did not return a factory"

    core = factory(lua.eval("{}"))

    # ---- Format ----
    check("Format zero", core.Format(0) == "0")
    check("Format integer under 1000", core.Format(999) == "999")
    check("Format 1234 = 1.2k (chili behavior)", core.Format(1234) == "1.2k")
    check("Format decimal small", core.Format(5.55) == "5.5")
    check("Format sign", core.Format(-5, True) == "-5")
    check("Format sign decimal", core.Format(-5.55, True) == "-5.5")
    check("Format thousands", core.Format(1500) == "1.5k")
    check("Format thousands sign", core.Format(1500, True) == "+1.5k")
    check("Format k under longMult", core.Format(500, False, 2) == "500")
    check("Format big k", core.Format(25000) == "25k")
    check("Format string passthrough", core.Format("abc") == "abc")

    # ---- FormatPlusMinus ----
    pm = core.FormatPlusMinus(5)
    check("PlusMinus good tone", pm.tone == "good" and pm.text == "+5")
    pm = core.FormatPlusMinus(-5)
    check("PlusMinus bad tone", pm.tone == "bad" and pm.text == "-5")
    pm = core.FormatPlusMinus(0.001)
    check("PlusMinus neutral tone", pm.tone == "neutral" and pm.text == "0.0")
    pm = core.FormatPlusMinus(0.05)
    check("PlusMinus fuzz threshold", pm.tone == "good")

    # ---- SecondsToMinutesSeconds ----
    check("MMSS zero-pad", core.SecondsToMinutesSeconds(65) == "1:05")
    check("MMSS no pad", core.SecondsToMinutesSeconds(75) == "1:15")
    check("MMSS exact minute", core.SecondsToMinutesSeconds(600) == "10:00")

    # ---- GetHealthColor ----
    c = core.GetHealthColor(1.0)
    check("HealthColor full = green", c == "rgba(0,255,0,255)")
    c = core.GetHealthColor(0.0)
    check("HealthColor empty = red", c == "rgba(255,0,0,255)")
    c = core.GetHealthColor(0.5)
    check("HealthColor mid = yellow-ish", c == "rgba(255,255,0,255)")
    c = core.GetHealthColor(None)
    check("HealthColor nil clamps", c == "rgba(255,0,0,255)")
    c = core.GetHealthColor(1.5)
    check("HealthColor >1 clamps", c == "rgba(0,255,0,255)")

    # ---- IsGroupingRequired ----
    check("Grouping overflow true", core.IsGroupingRequired(30, 1, 24, "overflow") is True)
    check("Grouping overflow false", core.IsGroupingRequired(10, 1, 24, "overflow") is False)
    check("Grouping multitype true", core.IsGroupingRequired(5, 3, 24, "multitype") is True)
    check("Grouping multitype false", core.IsGroupingRequired(5, 1, 24, "multitype") is False)
    check("Grouping always", core.IsGroupingRequired(1, 1, 24, "anything") is True)

    # ---- GetReloadFraction ----
    check("Reload nil weapon", core.GetReloadFraction(None, 100, 2) is None)
    check("Reload zero time", core.GetReloadFraction(160, 100, 0) is None)
    f = core.GetReloadFraction(160, 100, 2)
    check("Reload fraction", abs(f - 0.0) < 1e-9, f"got {f}")
    f = core.GetReloadFraction(190, 100, 3)
    check("Reload fraction mid", abs(f - (1 - 90 / 90 + 1)) < 1e-9 or abs(f - (1 - (90) / 90)) < 1e-9, f"got {f}")

    # ---- GetRulesParamReloadStatus ----
    check("RulesReload nil", core.GetRulesParamReloadStatus(None, 2) is False)
    check("RulesReload raw", core.GetRulesParamReloadStatus(0.3, None) == 0.3)
    check("RulesReload inverted", abs(core.GetRulesParamReloadStatus(0.3, 5) - 0.7) < 1e-9)

    # ---- AggregateUnitResources ----
    r = lua.eval("{}")
    r["current_metalIncome"] = 2
    r["overdrive_energyDrain"] = 3
    mm, mu, em, eu = core.AggregateUnitResources(1, 2, 3, 4, r)
    check("Aggregate metal income", mm == 3)
    check("Aggregate metal use", mu == 2)
    check("Aggregate energy income", em == 3)
    check("Aggregate energy drain", eu == 7)
    check("Aggregate all-zero = nil", core.AggregateUnitResources(0, 0, 0, 0, lua.eval("{}")) is None)

    # ---- SortSelectionByHealth ----
    def make_tbl(lst):
        t = lua.table()
        for i, v in enumerate(lst, 1):
            t[i] = v
        return t

    health = {11: 50, 22: 100, 33: 75}

    def get_health(uid):
        return health.get(uid, 0)

    units = make_tbl([11, 22, 33])
    core.SortSelectionByHealth(units, get_health, None)
    check("Health sort desc", [units[i] for i in (1, 2, 3)] == [22, 33, 11])

    prev = lua.eval("{}")
    prev[22] = 1
    prev[33] = 2
    units = make_tbl([33, 22])
    units.defIDs = lua.eval("{}")
    core.SortSelectionByHealth(units, get_health, prev)
    check("Sub-selection keeps order", [units[i] for i in (1, 2)] == [22, 33])

    # ---- GroupUnitsByDef ----
    units = make_tbl([101, 102, 103])
    units.defIDs = lua.eval("{}")
    units.defIDs[101] = 1
    units.defIDs[102] = 1
    units.defIDs[103] = 2

    def get_def(unitID, fromMap):
        return fromMap

    grouped = core.GroupUnitsByDef(units, get_def)
    check("Group defIDs order", [grouped.defIDs[i] for i in (1, 2)] == [1, 2])
    check("Group counts", grouped.counts[1] == 2 and grouped.counts[2] == 1)
    check("Group first units", grouped.firstUnits[1] == 101 and grouped.firstUnits[2] == 103)

    # ---- ComputeStaticGroupStats ----
    units = make_tbl([201, 202, 203, 204])
    units.defIDs = lua.eval("{}")
    units.defIDs[201] = 10
    units.defIDs[202] = 10
    units.defIDs[203] = 20
    units.defIDs[204] = 30  # filtered out

    helpers = lua.eval("{}")
    helpers.getUnitDefID = lambda uid: units.defIDs[uid]
    helpers.getUnitHealth = lambda uid: (100, 200, 0, 0, 1)
    helpers.getUnitBuildSpeed = lambda uid, did: (10, 10) if did == 10 else (0, 0)
    helpers.getRuleParam = lambda uid, k: 1
    helpers.getUnitCost = lambda uid, did: 100
    helpers.maxShield = lua.eval("{}")
    helpers.maxShield[10] = 50
    helpers.burstDamages = lua.eval("{}")
    helpers.burstDamages[10] = lua.eval('{damage = 120, class = 1, unreliable = false}')
    helpers.burstDamages[20] = lua.eval('{damage = 55, class = 1, unreliable = true}')
    helpers.filterUnitDefIDs = lua.eval("{}")
    helpers.filterUnitDefIDs[30] = True

    s = core.ComputeStaticGroupStats(units, helpers)
    check("Static count", s.count == 4)
    check("Static bp (filtered)", s.totalbp == 20)
    check("Static maxhp (filtered)", s.maxhp == 600)
    check("Static maxshield", s.maxShield == 100)
    check("Static cost (filtered)", s.finishedcost == 300)
    check("Static burst same class", s.totalburst == 290)
    check("Static burst unreliable", s.unreliableBurst is True)
    check("Static burst class", s.burstClass == 1)

    # ---- ComputeDynamicGroupStats ----
    helpers.getUnitDef = lambda did: lua.eval('{buildSpeed = 10}') if did == 10 else lua.eval('{buildSpeed = 0}')
    helpers.getUnitShieldState = lambda uid: (0, 30)
    helpers.getUnitIsStunned = lambda uid: uid == 202
    helpers.getUnitResources = lambda uid: (5, 3, 8, 2) if uid == 201 else None
    helpers.getCurrentBuildSpeed = lambda uid, speed: speed * 0.5

    d = core.ComputeDynamicGroupStats(units, {1: 10, 2: 10, 3: 20, 4: 30}, helpers)
    check("Dynamic hp", d.hp == 400)
    check("Dynamic cost (no filter)", abs(d.cost - 400) < 1e-6, f"got {d.cost}")
    check("Dynamic shield", d.shield == 60)
    check("Dynamic metal income", d.metalincome == 5)
    check("Dynamic metal drain", d.metaldrain == 3)
    check("Dynamic usedbp (stunned skipped)", abs(d.usedbp - 5) < 1e-6, f"got {d.usedbp}")

    # ---- BuildGroupStatsString ----
    translations = {
        "selected_units": "Selected Units",
        "value": "Value",
        "health": "Health",
        "shield": "Shield",
        "buildpower": "Build Power",
        "metal": "Metal",
        "energy": "Energy",
        "burst_damage": "Burst",
    }
    text = core.BuildGroupStatsString(d, s, lambda k: translations[k])
    check("Stats: header", "Selected Units: 4" in text)
    check("Stats: value", "Value: 400 / 300" in text)
    check("Stats: health", "Health: 400 / 600" in text)
    check("Stats: shield", "Shield: 60 / 100" in text)
    check("Stats: buildpower", "Build Power: 5 / 20" in text)
    check("Stats: metal", "Metal: +5 / -3" in text)
    check("Stats: burst with unreliable marker", "Burst: ~290" in text)

    # minimal stats: no shield/bp/burst rows
    s2 = lua.eval("{}")
    s2.count = 2
    s2.finishedcost = 10
    s2.maxhp = 20
    s2.maxShield = 0
    s2.totalbp = 0
    s2.totalburst = 0
    s2.burstClass = 0
    d2 = lua.eval("{}")
    d2.cost = 5
    d2.hp = 10
    d2.metalincome = 0
    d2.metaldrain = 0
    d2.energyincome = 0
    d2.energydrain = 0
    text2 = core.BuildGroupStatsString(d2, s2, lambda k: translations[k])
    check("Stats minimal: no shield row", "Shield" not in text2)
    check("Stats minimal: no econ row", "Metal" not in text2)
    check("Stats minimal: no burst row", "Burst" not in text2)
    lines = text2.strip().split("\n")
    check("Stats minimal: 3 lines", len(lines) == 3, f"got {len(lines)}")

    print()
    if failures:
        print(f"{len(failures)} FAILURES")
        return 1
    print("ALL CHECKS PASSED")
    return 0


if __name__ == "__main__":
    sys.exit(run_tests())
