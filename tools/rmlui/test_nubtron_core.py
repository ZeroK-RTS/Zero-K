#!/usr/bin/env python3
"""Standalone tests for api_rmlui_nubtron_core.lua (task/step state machine)."""
import sys
from lupa import LuaRuntime

CORE_PATH = "LuaUI/Widgets/api_rmlui_nubtron_core.lua"

SETUP = r"""
function MakeConfig()
    local steps = {
        intro = { passIfAny = {'clickedNubtron'} },
        intro3 = { passIfAny = {'clickedNubtron'} },
        selectComm = { passIfAny = {'commSelected'} },
        selectBuildMex = { passIfAny = {'selbuildMex', 'buildMex'} },
        startMex = { passIfAny = {'buildMex'} },
        buildMex = { errIfAnyNot = {'buildMex'} },
    }
    local tasks = {
        intro = { states = {'intro', 'intro3'} },
        buildMex = { states = {'selectComm', 'selectBuildMex', 'startMex', 'buildMex'}, passIfAll = {'haveMex'} },
        buildSolar = { states = {'selectComm'} },
    }
    local taskOrder = {'intro', 'buildMex', 'buildSolar'}
    local unitClasses = { Mex = {'cortexmex'}, Solar = {'cortexsolar'} }
    return {steps = steps, tasks = tasks, taskOrder = taskOrder, unitClasses = unitClasses}
end
"""

def run_tests():
    lua = LuaRuntime(unpack_returned_tuples=True)
    lua.execute(SETUP)
    factory = lua.execute(f"return dofile('{CORE_PATH}')")
    assert factory, "core did not return factory"

    core = lua.execute("""
        return (...)(MakeConfig())
    """, factory)

    failures = []
    def check(name, cond, detail=""):
        if cond:
            print(f"  PASS {name}")
        else:
            print(f"  FAIL {name} {detail}")
            failures.append(name)

    # task 1 step 1 wants a click
    check("starts in task 1", core.GetCurTaskNum() == 1)
    check("starts in step 'intro'", core.GetCurStepName() == 'intro')
    check("next button wanted on intro", core.GetWantClick() == True)

    # click advances to step 2
    core.ClickNubtron()
    check("click advances to 'intro3'", core.GetCurStepName() == 'intro3')
    check("next button still wanted on intro3", core.GetWantClick() == True)

    # second click passes intro3 (last step) -> task 2
    core.ClickNubtron()
    check("second click -> task 2", core.GetCurTaskNum() == 2)
    check("task 2 starts at selectComm", core.GetCurStepName() == 'selectComm')

    # comm selection advances step
    core.SetCondition('commSelected')
    check("comm select -> selectBuildMex", core.GetCurStepName() == 'selectBuildMex')

    # selbuild condition advances
    core.SetCondition('selbuildMex')
    check("selbuild -> startMex", core.GetCurStepName() == 'startMex')

    # build condition advances to the build step
    core.SetCondition('buildMex')
    check("build -> buildMex step", core.GetCurStepName() == 'buildMex')

    # comm deselects (as SelectionChanged would clear it in the widget)
    core.RemCondition('commSelected')

    # finishing the mex sets haveMex -> task pass -> task 3
    core.AddFinishedUnit('Mex', 101)
    check("haveMex set by finish", core.HasCondition('haveMex') == True)
    check("task pass -> task 3", core.GetCurTaskNum() == 3)
    check("task 3 starts at selectComm", core.GetCurStepName() == 'selectComm')

    # unit destruction clears haveMex
    core.RemFinishedUnit('Mex', 101)
    check("haveMex cleared on destroy", core.HasCondition('haveMex') == False)

    # unfinished tracking
    core.AddUnfinishedUnit('Solar', 202)
    check("unfinished tracked", core.GetUnfinishedCount('Solar') == 1)
    core.RemUnfinishedUnit('Solar', 202)
    check("unfinished cleared", core.GetUnfinishedCount('Solar') == 0)
    check("unf condition cleared", core.HasCondition('unfSolar') == False)

    print(f"\n{'FAILED: ' + str(len(failures)) + ' failures' if failures else 'ALL TESTS PASSED'}")
    return 1 if failures else 0

if __name__ == "__main__":
    sys.exit(run_tests())
