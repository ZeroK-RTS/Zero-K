--------------------------------------------------------------------------------
-- RmlUi Nubtron - logic core
--
-- Task/step state machine extracted from nubtron.lua. Config-driven (the
-- nubtron_config tables are injected), no engine calls: conditions, step
-- transitions and unit tracking are pure, so this file tests standalone.
--------------------------------------------------------------------------------

local function CreateCore(config)
	config = config or {}
	local unitClasses = config.unitClasses or {}
	local mClasses = config.mClasses or {}
	local steps = config.steps or {}
	local tasks = config.tasks or {}
	local taskOrder = config.taskOrder or {}
	local tempConditions = config.tempConditions or { clickedNubtron = 1, rotatedBuilding = 1 }

	-- state
	local conditions = {}
	local curTaskNum = 1
	local curStepNum = 1
	local wantClickNubtron = true

	local finishedUnits = {}
	local unfinishedUnits = {}
	local finishedUnitCount = {}
	local unfinishedUnitCount = {}

	--------------------------------------------------------------------------------
	-- Condition tests
	--------------------------------------------------------------------------------

	local function testForAnyConditions(conditionsToTest)
		if conditionsToTest then
			for _, condition in pairs(conditionsToTest) do
				if conditions[condition] then
					return true
				end
			end
		end
		return false
	end

	local function testForAllConditions(conditionsToTest)
		if conditionsToTest then
			for _, condition in pairs(conditionsToTest) do
				if not conditions[condition] then
					return false
				end
			end
		else
			return false
		end
		return true
	end

	local function testForAnyNotConditions(conditionsToTest)
		if conditionsToTest then
			for _, condition in pairs(conditionsToTest) do
				if not conditions[condition] then
					return true
				end
			end
		end
		return false
	end

	local function resetTempConditions()
		for condition, _ in pairs(conditions) do
			if tempConditions[condition] then
				conditions[condition] = nil
			end
		end
	end

	--------------------------------------------------------------------------------
	-- State transitions
	--------------------------------------------------------------------------------

	local CheckState

	local function GetCurTask()
		return tasks[taskOrder[curTaskNum]]
	end

	local function GetCurStepName()
		local curTask = GetCurTask()
		return curTask and curTask.states[curStepNum]
	end

	local analyticsHook = config.onTaskAdvanced

	CheckState = function()
		local curTask = GetCurTask()
		if not curTask then
			return
		end
		local curStep = steps[curTask.states[curStepNum]]
		local taskStates = curTask.states

		---- Next button visibility ----
		local stepWantsClick = curStep and curStep.passIfAny and curStep.passIfAny[1] == 'clickedNubtron'
		wantClickNubtron = (stepWantsClick and true) or false

		---- Task Error ----
		local taskErr = testForAllConditions(curTask.errIfAll)
				or testForAnyConditions(curTask.errIfAny)
				or testForAnyNotConditions(curTask.errIfAnyNot)

		---- Task Pass ----
		local taskPass = testForAllConditions(curTask.passIfAll)
				or testForAnyConditions(curTask.passIfAny)
				or testForAnyNotConditions(curTask.passIfAnyNot)

		if taskErr then
			resetTempConditions()
			curTaskNum = 2
			curStepNum = 1
			CheckState()
			return
		elseif taskPass then
			resetTempConditions()
			curStepNum = 1
			curTaskNum = curTaskNum + 1
			if curTaskNum > #taskOrder then
				curTaskNum = 1
			end
			if analyticsHook then analyticsHook(curTaskNum, curStepNum) end
			CheckState()
			return
		end

		if not curStep then
			return
		end

		---- Step Error ----
		local stepErr = testForAllConditions(curStep.errIfAll)
				or testForAnyConditions(curStep.errIfAny)
				or testForAnyNotConditions(curStep.errIfAnyNot)

		---- Step Pass ----
		local stepPass = testForAllConditions(curStep.passIfAll)
				or testForAnyConditions(curStep.passIfAny)
				or testForAnyNotConditions(curStep.passIfAnyNot)

		if stepPass then
			resetTempConditions()
			if curStepNum < #taskStates then
				curStepNum = curStepNum + 1
			else
				curStepNum = 1
				curTaskNum = curTaskNum + 1
				if curTaskNum > #taskOrder then
					curTaskNum = 1
				end
			end
			if analyticsHook then analyticsHook(curTaskNum, curStepNum) end
			CheckState()
		elseif stepErr then
			resetTempConditions()
			curStepNum = 1
			CheckState()
		end
	end

	--------------------------------------------------------------------------------
	-- Unit tracking
	--------------------------------------------------------------------------------

	local function addFinishedUnit(unitClass, unitID)
		finishedUnits[unitClass] = finishedUnits[unitClass] or {}
		finishedUnitCount[unitClass] = finishedUnitCount[unitClass] or 0
		if not finishedUnits[unitClass][unitID] then
			finishedUnits[unitClass][unitID] = unitID
			finishedUnitCount[unitClass] = finishedUnitCount[unitClass] + 1
			conditions['have' .. unitClass] = true
		end
	end

	local function remFinishedUnit(unitClass, unitID)
		if finishedUnits[unitClass] and finishedUnits[unitClass][unitID] then
			finishedUnits[unitClass][unitID] = nil
			finishedUnitCount[unitClass] = finishedUnitCount[unitClass] - 1
			if finishedUnitCount[unitClass] == 0 then
				conditions['have' .. unitClass] = nil
			end
		end
	end

	local function addUnfinishedUnit(unitClass, unitID)
		unfinishedUnits[unitClass] = unfinishedUnits[unitClass] or {}
		unfinishedUnitCount[unitClass] = unfinishedUnitCount[unitClass] or 0
		if not unfinishedUnits[unitClass][unitID] then
			unfinishedUnits[unitClass][unitID] = unitID
			unfinishedUnitCount[unitClass] = unfinishedUnitCount[unitClass] + 1
			conditions['unf' .. unitClass] = true
		end
	end

	local function remUnfinishedUnit(unitClass, unitID)
		if unfinishedUnits[unitClass] and unfinishedUnits[unitClass][unitID] then
			unfinishedUnits[unitClass][unitID] = nil
			unfinishedUnitCount[unitClass] = unfinishedUnitCount[unitClass] - 1
			if unfinishedUnitCount[unitClass] == 0 then
				conditions['unf' .. unitClass] = nil
			end
		end
	end

	--------------------------------------------------------------------------------
	-- Core API
	--------------------------------------------------------------------------------

	local core = {}

	function core.SetCondition(condition)
		if not conditions[condition] then
			conditions[condition] = true
			CheckState()
		end
	end

	function core.RemCondition(condition)
		if conditions[condition] then
			conditions[condition] = nil
			CheckState()
		end
	end

	function core.HasCondition(condition)
		return (conditions[condition] and true) or false
	end

	function core.ClickNubtron()
		core.SetCondition('clickedNubtron')
	end

	function core.AddFinishedUnit(unitClass, unitID)
		addFinishedUnit(unitClass, unitID)
		CheckState()
	end

	function core.RemFinishedUnit(unitClass, unitID)
		remFinishedUnit(unitClass, unitID)
		CheckState()
	end

	function core.AddUnfinishedUnit(unitClass, unitID)
		addUnfinishedUnit(unitClass, unitID)
		CheckState()
	end

	function core.RemUnfinishedUnit(unitClass, unitID)
		remUnfinishedUnit(unitClass, unitID)
		CheckState()
	end

	function core.GetCurTaskNum()
		return curTaskNum
	end

	function core.GetCurStepNum()
		return curStepNum
	end

	function core.GetTaskOrder()
		return taskOrder
	end

	function core.GetCurTask()
		return GetCurTask()
	end

	function core.GetCurStepName()
		return GetCurStepName()
	end

	function core.GetWantClick()
		return wantClickNubtron
	end

	function core.GetFinishedCount(unitClass)
		return finishedUnitCount[unitClass] or 0
	end

	function core.GetUnfinishedCount(unitClass)
		return unfinishedUnitCount[unitClass] or 0
	end

	function core.SetConditionRaw(condition, value)
		conditions[condition] = value
	end

	return core
end

return CreateCore
