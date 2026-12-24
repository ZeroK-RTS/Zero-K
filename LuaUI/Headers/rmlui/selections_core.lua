--------------------------------------------------------------------------------
-- RmlUi selections & cursortip - logic core
--
-- Pure logic extracted from gui_chili_selections_and_cursortip.lua:
-- number/health formatting, grouping decisions, reload-bar fractions,
-- per-unit resource aggregation, selection sorting, and the selection
-- group-stats aggregation + text assembly. No engine calls; every engine
-- read is passed in by the caller, so this file tests standalone and backs
-- any renderer.
--
-- Text builders return plain strings; tone markers ('good'/'bad') are
-- returned as {text, tone} pairs so the renderer picks colors (the chili
-- original inlined \255 colour escapes).
--------------------------------------------------------------------------------

local strFormat = string.format

local function Format(amount, displaySign, longMult)
	local formatted
	if type(amount) == "number" then
		local absAmount = math.abs(amount)
		if (amount == 0) then
			formatted = "0"
		elseif (absAmount < 20 and (amount * 10) % 10 ~= 0) then
			if displaySign then
				formatted = strFormat("%+.1f", amount)
			else
				formatted = strFormat("%.1f", amount)
			end
		elseif absAmount < 1000 * (longMult or 1) then
			if displaySign then
				formatted = strFormat("%+d", amount)
			else
				formatted = strFormat("%d", amount)
			end
		elseif absAmount < 20000 * (longMult or 1) then
			if displaySign then
				formatted = strFormat("%+.1f", amount / 1000) .. "k"
			else
				formatted = strFormat("%.1f", amount / 1000) .. "k"
			end
		else
			if displaySign then
				formatted = strFormat("%+d", amount / 1000) .. "k"
			else
				formatted = strFormat("%d", amount / 1000) .. "k"
			end
		end
	else
		formatted = amount .. ""
	end
	return formatted
end

local function FormatPlusMinus(num, fuzz)
	if fuzz == nil then
		fuzz = 0.04
	end
	if num >= fuzz then
		return { text = Format(num, true), tone = "good" }
	elseif num <= -fuzz then
		return { text = Format(num, true), tone = "bad" }
	end
	return { text = Format(num), tone = "neutral" }
end

local function SecondsToMinutesSeconds(seconds)
	if seconds % 60 < 10 then
		return math.floor(seconds / 60) .. ":0" .. math.floor(seconds % 60)
	else
		return math.floor(seconds / 60) .. ":" .. math.floor(seconds % 60)
	end
end

local function GetHealthColor(fraction)
	fraction = math.max(0, math.min(1, fraction or 0))
	local midpt = (fraction > 0.5)
	local r, g
	if midpt then
		r = (1 - fraction) * 2
		g = 1
	else
		r = 1
		g = fraction * 2
	end
	return strFormat("rgba(%d,%d,0,255)", math.floor(255 * r), math.floor(255 * g))
end

local function IsGroupingRequired(unitCount, sortOrderCount, selectionSpace, groupBehaviour)
	if groupBehaviour == 'overflow' then
		return unitCount > selectionSpace
	elseif groupBehaviour == 'multitype' then
		return not (unitCount <= selectionSpace and sortOrderCount <= 1)
	else
		return true
	end
end

local function GetReloadFraction(weaponReloadFrame, currentFrame, reloadTime)
	if weaponReloadFrame and reloadTime and reloadTime > 0 then
		local remainingTime = (weaponReloadFrame - currentFrame) / 30
		return 1 - remainingTime / reloadTime
	end
	return nil
end

local function GetRulesParamReloadStatus(specialReloadState, reloadTime)
	if specialReloadState then
		if reloadTime and reloadTime > 0 then
			return 1 - specialReloadState
		end
		return specialReloadState
	end
	return false
end

-- merges engine GetUnitResources output with the overdrive/income rule params
local function AggregateUnitResources(mm, mu, em, eu, ruleParams)
	ruleParams = ruleParams or {}
	mm = (mm or 0) + (ruleParams.current_metalIncome or 0)
	em = (em or 0) + (ruleParams.current_energyIncome or 0)
	eu = (eu or 0) + (ruleParams.overdrive_energyDrain or 0)

	if mm ~= 0 or (mu or 0) ~= 0 or em ~= 0 or eu ~= 0 then
		return mm, (mu or 0), em, eu
	end
	return nil
end

-- Sorts a selection in place. Sub-selections of a previously health-sorted
-- selection keep their previous order; fresh selections sort by health desc.
local function SortSelectionByHealth(units, getHealth, prevOrder)
	if prevOrder then
		local subSelection = true
		for i = 1, #units do
			if not prevOrder[units[i]] then
				subSelection = false
				break
			end
		end
		if subSelection then
			table.sort(units, function(a, b)
				return prevOrder[a] < prevOrder[b]
			end)
			return units
		end
	end
	local health = {}
	for i = 1, #units do
		local unitID = units[i]
		health[unitID] = (unitID and getHealth(unitID)) or 0
	end
	table.sort(units, function(a, b)
		return health[a] > health[b]
	end)
	return units
end

-- Groups a selection by unitDefID, preserving first-seen order.
-- Returns { defIDs = {defID...}, counts = {[defID] = n}, firstUnits = {[defID] = unitID} }
local function GroupUnitsByDef(units, getUnitDefID)
	local defIDs, counts, firstUnits = {}, {}, {}
	for i = 1, #units do
		local unitID = units[i]
		local defID = getUnitDefID(unitID, units.defIDs and units.defIDs[unitID] or nil)
		if defID then
			if not counts[defID] then
				defIDs[#defIDs + 1] = defID
				counts[defID] = 0
				firstUnits[defID] = unitID
			end
			counts[defID] = counts[defID] + 1
		end
	end
	return { defIDs = defIDs, counts = counts, firstUnits = firstUnits }
end

--------------------------------------------------------------------------------
-- Selection group stats
--------------------------------------------------------------------------------

-- Static (per-selection) totals. helpers:
--   getUnitDefID(unitID) -> defID (or nil to skip)
--   getUnitHealth(unitID) -> hp, maxHp, ...
--   getUnitBuildSpeed(unitID, defID) -> buildSpeed
--   getRuleParam(unitID, key) -> value
--   getUnitCost(unitID, defID) -> cost
--   maxShield = {[defID] = shield}
--   burstDamages = {[defID] = {damage, class, unreliable}}
--   filterUnitDefIDs = {[defID] = true} to exclude
local function ComputeStaticGroupStats(units, helpers)
	local total_count = #units
	local total_finishedcost = 0
	local total_totalbp = 0
	local total_maxhp = 0
	local total_maxShield = 0
	local total_totalburst = 0
	local unreliableBurst = false
	local burstClass = 0

	local defIDMap = units.defIDs or {}
	for i = 1, total_count do
		local unitID = units[i]
		local unitDefID = defIDMap[unitID] or helpers.getUnitDefID(unitID)
		if unitDefID and not (helpers.filterUnitDefIDs and helpers.filterUnitDefIDs[unitDefID]) then
			total_totalbp = total_totalbp + (helpers.getUnitBuildSpeed(unitID, unitDefID) or 0)
			total_maxhp = total_maxhp + (select(2, helpers.getUnitHealth(unitID)) or 0)
			total_maxShield = total_maxShield + (helpers.maxShield[unitDefID] or 0) * (helpers.getRuleParam(unitID, "totalShieldMaxMult") or 1)
			total_finishedcost = total_finishedcost + (helpers.getUnitCost(unitID, unitDefID) or 0)
			local burstData = helpers.burstDamages and helpers.burstDamages[unitDefID]
			if burstData and burstClass then
				if burstClass == 0 then
					burstClass = burstData.class
				end
				if burstClass == burstData.class then
					total_totalburst = total_totalburst + burstData.damage * (helpers.getRuleParam(unitID, "projectilesMult") or 1)
					unreliableBurst = unreliableBurst or burstData.unreliable
				else
					burstClass = false
				end
			end
		end
	end

	total_totalburst = math.floor(total_totalburst / 10) * 10 -- round numbers are easier to parse and compare

	return {
		count = total_count,
		finishedcost = total_finishedcost,
		totalbp = total_totalbp,
		maxhp = total_maxhp,
		maxShield = total_maxShield,
		totalburst = total_totalburst,
		unreliableBurst = unreliableBurst,
		burstClass = burstClass,
	}
end

-- Dynamic (per-update) totals. helpers as above plus:
--   getUnitDef(defID) -> def table
--   getUnitShieldState(unitID) -> _, power
--   getUnitIsStunned(unitID) -> stunned
--   getUnitResources(unitID) -> mm, mu, em, eu (or nil)
--   getCurrentBuildSpeed(unitID, buildSpeed) -> speed
local function ComputeDynamicGroupStats(units, unitDefIDs, helpers)
	local total_cost = 0
	local total_hp = 0
	local total_shield = 0
	local total_metalincome = 0
	local total_metaldrain = 0
	local total_energyincome = 0
	local total_energydrain = 0
	local total_usedbp = 0

	for i = 1, #units do
		local unitID = units[i]
		local unitDefID = unitDefIDs[i]
		local ud = unitDefID and helpers.getUnitDef(unitDefID)
		if ud then
			local hp, _, _, _, build = helpers.getUnitHealth(unitID)
			local mm, mu, em, eu = helpers.getUnitResources(unitID)

			if hp then
				total_cost = total_cost + helpers.getUnitCost(unitID, unitDefID) * build
				total_hp = total_hp + hp
			end

			if helpers.maxShield[unitDefID] then
				local _, power = helpers.getUnitShieldState(unitID)
				total_shield = total_shield + (power or 0)
			end

			local stunned_or_inbuild = helpers.getUnitIsStunned(unitID)
			if not stunned_or_inbuild then
				if mm then
					total_metalincome = total_metalincome + mm
					total_metaldrain = total_metaldrain + mu
					total_energyincome = total_energyincome + em
					total_energydrain = total_energydrain + eu
				end

				if ud.buildSpeed ~= 0 then
					local _, unhandicappedSpeed = helpers.getUnitBuildSpeed(unitID, unitDefID)
					total_usedbp = total_usedbp + (helpers.getCurrentBuildSpeed(unitID, unhandicappedSpeed) or 0)
				end
			end
		end
	end

	return {
		cost = total_cost,
		hp = total_hp,
		shield = total_shield,
		metalincome = total_metalincome,
		metaldrain = total_metaldrain,
		energyincome = total_energyincome,
		energydrain = total_energydrain,
		usedbp = total_usedbp,
	}
end

-- Assembles the group stats text. `stats` = dynamic stats, `staticStats` =
-- static stats, `translate(key)` = i18n lookup.
local function BuildGroupStatsString(stats, staticStats, translate)
	local out = translate("selected_units") .. ": " .. Format(staticStats.count, false, 100) .. "\n" ..
		translate("value") .. ": " .. Format(stats.cost, false, 100) .. " / " .. Format(staticStats.finishedcost, false, 100) .. "\n" ..
		translate("health") .. ": " .. Format(stats.hp, false, 100) .. " / " .. Format(staticStats.maxhp, false, 100) .. "\n"

	if staticStats.maxShield ~= 0 then
		out = out .. translate("shield") .. ": " .. Format(stats.shield, false, 100) .. " / " .. Format(staticStats.maxShield, false, 100) .. "\n"
	end
	if staticStats.totalbp ~= 0 then
		out = out .. translate("buildpower") .. ": " .. Format(stats.usedbp, false, 100) .. " / " .. Format(staticStats.totalbp, false, 100) .. "\n"
	end
	if stats.metalincome ~= 0 or stats.metaldrain ~= 0 or stats.energyincome ~= 0 or stats.energydrain ~= 0 then
		out = out .. translate("metal") .. ": " .. FormatPlusMinus(stats.metalincome).text .. " / " .. FormatPlusMinus(-stats.metaldrain).text .. "\n" ..
			translate("energy") .. ": " .. FormatPlusMinus(stats.energyincome).text .. " / " .. FormatPlusMinus(-stats.energydrain).text .. "\n"
	end
	if staticStats.burstClass and staticStats.totalburst ~= 0 then
		out = out .. translate("burst_damage") .. ": " .. ((staticStats.unreliableBurst and "~") or "") .. Format(staticStats.totalburst, false, 100) .. "\n"
	end

	return out
end

--------------------------------------------------------------------------------

local function CreateSelectionsCore()
	return {
		Format = Format,
		FormatPlusMinus = FormatPlusMinus,
		SecondsToMinutesSeconds = SecondsToMinutesSeconds,
		GetHealthColor = GetHealthColor,
		IsGroupingRequired = IsGroupingRequired,
		GetReloadFraction = GetReloadFraction,
		GetRulesParamReloadStatus = GetRulesParamReloadStatus,
		AggregateUnitResources = AggregateUnitResources,
		SortSelectionByHealth = SortSelectionByHealth,
		GroupUnitsByDef = GroupUnitsByDef,
		ComputeStaticGroupStats = ComputeStaticGroupStats,
		ComputeDynamicGroupStats = ComputeDynamicGroupStats,
		BuildGroupStatsString = BuildGroupStatsString,
	}
end

return CreateSelectionsCore
