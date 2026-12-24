#!/usr/bin/env python3
"""Standalone tests for api_rmlui_integral_menu_core.lua."""
import sys
from lupa import LuaRuntime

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
    factory = lua.execute("return dofile('LuaUI/Widgets/api_rmlui_integral_menu_core.lua')")
    core = factory(lua.eval("{ cmdPosDef = {}, commandDisplayConfig = {} }"))
    check("factory returns core", core is not None)

    pos, pri = core.GetCmdPosParameters(100)
    check("unknown cmd fallback", pos == 1 and pri == 100, f"{pos}/{pri}")

    print()
    if failures:
        print(f"FAILED: {len(failures)} checks")
        return 1
    print("ALL PASSED")
    return 0

sys.exit(run_tests())
