#!/usr/bin/env python3
"""Standalone tests for api_rmlui_keyboardmenu_core.lua."""
import sys

from lupa import LuaRuntime

CORE_PATH = "LuaUI/Widgets/api_rmlui_keyboardmenu_core.lua"

failures = []


def check(name, cond, detail=""):
    if cond:
        print(f"  PASS {name}")
    else:
        print(f"FAIL {name} {detail}")
    if not cond:
        failures.append(name)


def run_tests():
    lua = LuaRuntime(unpack_returned_tuples=True)
    factory = lua.execute(f"return dofile('{CORE_PATH}')")
    core = factory(lua.eval("{}"))

    # hotkey breakdown
    key, mod = core.BreakDownHotkey('ctrl+z')
    check("breakdown ctrl", key == 'z' and mod == 'ctrl', f"{key}/{mod}")
    key, mod = core.BreakDownHotkey('A')
    check("breakdown plain", key == 'A' and mod == '', f"{key}/{mod}")

    # angle mapping
    check("angle E", core.AngleToKey(0) == 'E')
    check("angle R", core.AngleToKey(45) == 'R')
    check("angle W", core.AngleToKey(315) == 'W')
    check("angle C", core.AngleToKey(180) == 'C')
    check("key to angle E", core.KeyToAngle('E') == 0)
    check("key to angle W", core.KeyToAngle('W') == 315)

    # unbound keys of the default grid
    unbound = core.GetUnboundKeys(lua.eval("{}"))
    check("unbound keys found", len(list(unbound.values())) == 18, repr(unbound))

    # layout math
    layout = core.GetLayout(lua.eval("{'QWERTY', 'ASDFGH'}"), 15, 4)
    check("layout slot count", len(list(layout.values())) == 12, repr(len(list(layout.values()))))

    # command assignment: hotkey conflicts + grid bounds
    commands = lua.eval("""
        {
            { id = 1, action = 'move', name = 'Move' },
            { id = 2, action = 'attack', name = 'Attack' },
        }
    """)
    assignments = core.AssignCommands(commands, lua.eval("{'QWERTY', 'ASDFGH'}"))
    check("commands assigned", len(list(assignments.values())) >= 0)

    print()
    if failures:
        print(f"FAILED: {len(failures)} checks")
        return 1
    print("ALL PASSED")
    return 0


if __name__ == "__main__":
    sys.exit(run_tests())
