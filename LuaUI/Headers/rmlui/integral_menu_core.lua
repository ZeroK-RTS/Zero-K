--------------------------------------------------------------------------------
-- RmlUi Integral Menu - logic core
--
-- Pure logic extracted from gui_chili_integral_menu.lua: command display
-- config resolution and grid position parameters. No engine calls.
--------------------------------------------------------------------------------

local CMD_MORPH = 32290
local CMD_MORPH_STOP = 32299

local function CreateIntegralMenuCore(config)
	config = config or {}
	local cmdPosDef = config.cmdPosDef or {}
	local commandDisplayConfig = config.commandDisplayConfig or {}
	local simpleModeEnabled = config.simpleModeEnabled or false

	-- Resolves the display config for a command, handling morph fallbacks
	-- and dynamic display functions.
	local function GetDisplayConfig(cmdID, command)
		local displayConfig = commandDisplayConfig[cmdID]
		if cmdID >= CMD_MORPH_STOP and cmdID < CMD_MORPH_STOP + 1000 then
			displayConfig = commandDisplayConfig[CMD_MORPH_STOP]
		end
		if not displayConfig then
			return
		end
		if displayConfig.DynamicDisplayFunc then
			displayConfig = displayConfig.DynamicDisplayFunc(cmdID, command)
		end
		if displayConfig and displayConfig.useAltConfig then
			return displayConfig.altConfig
		end
		return displayConfig
	end

	-- Resolves the grid position parameters (pos + priority) for a command.
	local function GetCmdPosParameters(cmdID)
		local def = cmdPosDef[cmdID]
		if not def then
			if cmdID >= CMD_MORPH and cmdID < CMD_MORPH + 2000 then
				def = cmdPosDef[CMD_MORPH]
			end
			if cmdID < 0 then
				def = cmdPosDef[CMD_MISC_BUILD]
			end
		end

		if def then
			if simpleModeEnabled and def.posSimple then
				return def.posSimple, def.priority
			end
			return def.pos, def.priority
		end
		return 1, 100
	end

	return {
		GetDisplayConfig = GetDisplayConfig,
		GetCmdPosParameters = GetCmdPosParameters,
	}
end

return CreateIntegralMenuCore
