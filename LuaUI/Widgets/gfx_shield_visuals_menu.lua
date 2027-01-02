--------------------------------------------------------------------------------
-- Shield Visuals — Advanced Settings Menu Bridge
--
-- Exposes all visual tuning constants of ShieldSphereColorHQHex as advanced
-- live-updating sliders under Settings -> Graphics -> Effects -> Shield Visuals,
-- matching the pattern of Color Grading (advanced = true) and Energy Grid Wire
-- Settings (/luarules chat bridge to LuaRules unsynced).
--------------------------------------------------------------------------------

function widget:GetInfo()
	return {
		name      = "Shield Visuals Settings",
		desc      = "Advanced live-tuning sliders for HQ linked shield visuals under Settings -> Graphics -> Effects -> Shield Visuals.",
		author    = "Zero-K",
		date      = "2026",
		license   = "GNU GPL, v2 or later",
		layer     = 0,
		enabled   = true,
	}
end

local paramDefs = VFS.Include("LuaRules/Configs/shield_hex_params.lua", nil, VFS.GAME)
if not (paramDefs and paramDefs.PARAMS) then
	return
end

local PARAMS = paramDefs.PARAMS
local spSendCommands = Spring.SendCommands

local function Clamp(v, lo, hi)
	if v < lo then return lo end
	if v > hi then return hi end
	return v
end

local function FormatVal(spec, v)
	if spec.isInt then
		return string.format("%d", math.floor(v + 0.5))
	elseif spec.step < 0.005 then
		return string.format("%.4f", v)
	elseif spec.step < 0.05 then
		return string.format("%.3f", v)
	else
		return string.format("%.2f", v)
	end
end

local resetting = false

local function PushParam(spec, value)
	local v = Clamp(tonumber(value) or spec.default, spec.min, spec.max)
	if spec.isInt then
		v = math.floor(v + 0.5)
	end
	spSendCommands(string.format("luarules shieldhex set %s %.6f", spec.key, v))
end

local function ResetAllDefaults()
	resetting = true
	for i = 1, #PARAMS do
		local spec = PARAMS[i]
		local opt = options[spec.optKey]
		if opt then
			opt.value = spec.default
		end
	end
	resetting = false
	spSendCommands("luarules shieldhex reset")
	if WG.crude and WG.crude.OpenPath then
		WG.crude.OpenPath(options_path, false)
	end
end

--------------------------------------------------------------------------------
-- Menu Options (Settings -> Graphics -> Effects -> Shield Visuals)
--------------------------------------------------------------------------------
options_path = 'Settings/Graphics/Effects/Shield Visuals'
options_order = { 'shield_reset_defaults', 'shield_dump_params' }
options = {
	shield_reset_defaults = {
		name     = 'Reset Shield Visuals to Defaults',
		desc     = 'Restores all HQ shield visual constants to their default values.',
		type     = 'button',
		advanced = true,
		noHotkey = true,
		OnChange = ResetAllDefaults,
	},
	shield_dump_params = {
		name     = 'Print Current Values to Infolog',
		desc     = 'Writes the current HQ shield visual constants to infolog.txt for easy copying.',
		type     = 'button',
		advanced = true,
		noHotkey = true,
		OnChange = function()
			spSendCommands("luarules shieldhex dump")
		end,
	},
}

local lastGroup = nil
for i = 1, #PARAMS do
	local spec = PARAMS[i]
	if spec.group ~= lastGroup then
		lastGroup = spec.group
		local lblKey = 'lbl_group_' .. tostring(i)
		options_order[#options_order + 1] = lblKey
		options[lblKey] = {
			name     = spec.group,
			type     = 'label',
			advanced = true,
			noHotkey = true,
		}
	end

	options_order[#options_order + 1] = spec.optKey
	options[spec.optKey] = {
		name              = spec.label,
		desc              = spec.desc,
		type              = 'number',
		value             = spec.default,
		min               = spec.min,
		max               = spec.max,
		step              = spec.step,
		advanced          = true,
		noHotkey          = true,
		update_on_the_fly = true,
		tooltipFunction   = function(self)
			return string.format("Current: %s (default: %s)\n%s",
				FormatVal(spec, self.value), FormatVal(spec, spec.default), spec.desc)
		end,
		OnChange = function(self)
			if resetting then return end
			PushParam(spec, self.value)
		end,
	}
end

function widget:Initialize()
	-- Sync any saved custom EpicMenu slider values to the LuaRules shield shader on startup.
	for i = 1, #PARAMS do
		local spec = PARAMS[i]
		local opt = options[spec.optKey]
		if opt and type(opt.value) == "number" then
			local v = Clamp(opt.value, spec.min, spec.max)
			if spec.isInt then
				v = math.floor(v + 0.5)
			end
			if math.abs(v - spec.default) > 1e-6 then
				PushParam(spec, v)
			end
		end
	end
end
