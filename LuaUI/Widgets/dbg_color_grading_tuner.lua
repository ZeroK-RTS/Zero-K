--------------------------------------------------------------------------------
-- Color Grading Tuner (dev/calibration widget)
--
-- Disabled by default. Enable in-game via:
--   /luaui enablewidget Color Grading Tuner
--
-- Provides top-level Off / Balanced / Strong preset buttons, live sliders for
-- every Color Grading shader constant, and a Copy Lua button for sharing tuned
-- preset tables.
--------------------------------------------------------------------------------

function widget:GetInfo()
	return {
		name      = "Color Grading Tuner",
		desc      = "In-game calibration overlay for Color Grading (Off/Balanced/Strong + live sliders). Enable via /luaui enablewidget Color Grading Tuner.",
		author    = "Zero-K",
		date      = "2026",
		license   = "GNU GPL, v2 or later",
		layer     = 50,
		enabled   = false,
	}
end

local Chili
local window
local titleLabel
local copyButton
local presetButtons = {}
local sliderControls = {}
local valueLabels = {}
local syncing = false

local COL_ACTIVE   = { 0.28, 0.55, 0.85, 0.92 }
local COL_INACTIVE = { 0.20, 0.22, 0.26, 0.85 }

local function UpdatePresetHighlights(activePreset)
	for key, btn in pairs(presetButtons) do
		local isAct = (key == activePreset)
		btn.backgroundColor = isAct and COL_ACTIVE or COL_INACTIVE
		btn:Invalidate()
	end
	if titleLabel then
		local CG = WG.ColorGrading
		local suffix = ""
		if CG and activePreset == CG.PRESET_CUSTOM then
			suffix = " (Custom)"
		elseif CG and activePreset == CG.PRESET_OFF then
			suffix = " (Off)"
		end
		titleLabel:SetCaption("Color Grading Tuner" .. suffix)
	end
end

local function SyncControlsFromState()
	local CG = WG.ColorGrading
	if not CG then return end
	local st = CG.GetState()
	syncing = true
	for i = 1, #CG.PARAM_SPECS do
		local spec = CG.PARAM_SPECS[i]
		local val = st.params[spec.key] or spec.min
		if sliderControls[spec.key] then
			sliderControls[spec.key]:SetValue(val)
		end
		if valueLabels[spec.key] then
			valueLabels[spec.key]:SetCaption(string.format("%.2f", val))
		end
	end
	UpdatePresetHighlights(st.preset)
	if copyButton then
		copyButton:SetCaption("Copy Lua")
	end
	syncing = false
end

local function BuildWindow()
	local CG = WG.ColorGrading
	local st = CG.GetState()
	local specs = CG.PARAM_SPECS

	local rowH = 34
	local winW = 330
	local headerY = 10
	local presetY = 34
	local slidersTop = 70
	local slidersH = #specs * rowH
	local footerY = slidersTop + slidersH + 8
	local winH = footerY + 46

	window = Chili.Window:New{
		parent = Chili.Screen0,
		name = "ColorGradingTunerWindow",
		width = winW,
		height = winH,
		right = 20,
		y = 110,
		dockable = false,
		draggable = true,
		resizable = false,
		padding = { 12, 8, 12, 8 },
		color = { 0.10, 0.12, 0.15, 0.86 },
	}

	titleLabel = Chili.Label:New{
		parent = window,
		x = 0,
		y = headerY,
		width = "100%",
		height = 20,
		caption = "Color Grading Tuner",
		fontSize = 14,
		textColor = { 0.95, 0.97, 1.0, 1.0 },
		align = "center",
	}

	-- Top preset row: Off | Balanced | Strong
	local presetDefs = {
		{ key = CG.PRESET_OFF,      label = "Off" },
		{ key = CG.PRESET_BALANCED, label = "Balanced" },
		{ key = CG.PRESET_STRONG,   label = "Strong" },
	}
	local gap = 6
	local innerW = winW - 24
	local btnW = math.floor((innerW - gap * 2) / 3)
	for i = 1, #presetDefs do
		local pd = presetDefs[i]
		local bx = (i - 1) * (btnW + gap)
		presetButtons[pd.key] = Chili.Button:New{
			parent = window,
			x = bx,
			y = presetY,
			width = btnW,
			height = 26,
			caption = pd.label,
			fontSize = 12,
			backgroundColor = COL_INACTIVE,
			OnClick = {
				function()
					if WG.ColorGrading then
						WG.ColorGrading.ApplyPreset(pd.key)
						SyncControlsFromState()
					end
				end
			},
		}
	end

	-- Live slider rows
	for i = 1, #specs do
		local spec = specs[i]
		local ry = slidersTop + (i - 1) * rowH
		local curVal = st.params[spec.key] or spec.min

		Chili.Label:New{
			parent = window,
			x = 0,
			y = ry,
			width = innerW - 56,
			height = 15,
			caption = spec.label,
			fontSize = 12,
			textColor = { 0.88, 0.90, 0.94, 1.0 },
		}

		valueLabels[spec.key] = Chili.Label:New{
			parent = window,
			right = 0,
			y = ry,
			width = 52,
			height = 15,
			caption = string.format("%.2f", curVal),
			fontSize = 12,
			align = "right",
			textColor = { 0.72, 0.85, 1.0, 1.0 },
		}

		sliderControls[spec.key] = Chili.Trackbar:New{
			parent = window,
			x = 0,
			y = ry + 15,
			width = "100%",
			height = 14,
			min = spec.min,
			max = spec.max,
			step = spec.step,
			value = curVal,
			useValueTooltip = false,
			OnChange = {
				function(self, val)
					if syncing or not WG.ColorGrading then return end
					WG.ColorGrading.SetParam(spec.key, val)
					if valueLabels[spec.key] then
						valueLabels[spec.key]:SetCaption(string.format("%.2f", val))
					end
					if copyButton then
						copyButton:SetCaption("Copy Lua")
					end
					UpdatePresetHighlights(WG.ColorGrading.GetState().preset)
				end
			},
		}
	end

	-- Bottom action row: Copy Lua | Close
	local actionBtnW = math.floor((innerW - gap) / 2)
	copyButton = Chili.Button:New{
		parent = window,
		x = 0,
		y = footerY,
		width = actionBtnW,
		height = 28,
		caption = "Copy Lua",
		fontSize = 12,
		OnClick = {
			function()
				if not WG.ColorGrading then return end
				local snippet = WG.ColorGrading.FormatLuaSnippet()
				if Spring.SetClipboard then
					Spring.SetClipboard(snippet)
				end
				Spring.Echo("Color Grading Tuner preset:\n" .. snippet)
				copyButton:SetCaption("Copied!")
			end
		},
	}

	Chili.Button:New{
		parent = window,
		x = actionBtnW + gap,
		y = footerY,
		width = actionBtnW,
		height = 28,
		caption = "Close",
		fontSize = 12,
		OnClick = {
			function()
				widgetHandler:RemoveWidget()
			end
		},
	}

	UpdatePresetHighlights(st.preset)
end

function widget:Initialize()
	Chili = WG.Chili
	if not Chili or not Chili.Screen0 then
		Spring.Echo("Color Grading Tuner: Chili UI is not available; disabling.")
		widgetHandler:RemoveWidget()
		return
	end
	if not WG.ColorGrading then
		Spring.Echo("Color Grading Tuner: Color Grading widget (WG.ColorGrading) is not active; disabling.")
		widgetHandler:RemoveWidget()
		return
	end
	BuildWindow()
end

function widget:Shutdown()
	if window then
		window:Dispose()
		window = nil
	end
	titleLabel = nil
	copyButton = nil
	presetButtons = {}
	sliderControls = {}
	valueLabels = {}
end
