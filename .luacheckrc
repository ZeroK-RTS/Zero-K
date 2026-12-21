-- Luacheck configuration for Zero-K (Spring / Recoil Lua 5.1)
-- Keep style/whitespace checks disabled so CI focuses on syntax and logic bugs.

codes = true
self = false
unused_args = false
max_line_length = false
allow_defined_top = true -- Avoids false positives for top-level helpers across files.

ignore = {
  "131", -- Unused top-level globals (common in include()-ed config/helper files)
  "512", -- Loop can be executed at most once
  "542", -- Empty if branch
  "611", -- GF wishes to permit lines consisting entirely of whitespace
  "612", -- Trailing whitespace
  "613", -- Trailing whitespace in a string
  "614", -- Trailing whitespace in a comment
  "621", -- Inconsistent indentation
}

local function fields(names)
  local t = {}
  for i = 1, #names do
    t[names[i]] = {}
  end
  return { fields = t }
end

stds.ext = {
  globals = {
    -- Math extensions (Spring / Recoil + LuaRules/Utilities/numberfunctions.lua)
    math = fields({
      "bit_and", "bit_or", "bit_xor", "bit_inv", "bit_bits",
      "clamp", "mix", "smoothstep", "diag", "tau", "sgn",
      "round", "cross_product", "triangulate", "HSLtoRGB", "normalize",
    }),

    -- Table extensions (LuaRules/Utilities/tablefunctions*.lua)
    table = fields({
      "ifind", "iequal", "show", "save", "echo", "print",
      "pack", "copy", "shallowcopy", "deepcopy",
      "merge", "mergeInPlace", "keys", "invert",
      "contains", "isEmpty", "isNilOrEmpty", "count", "countMem", "size", "clear",
      "fold", "append", "all", "any", "map", "reduce",
      "filterArray", "filterTable", "getKeyOf", "getUniqueArray", "ensureTable",
      "removeAll", "removeFirst", "removeIf", "shuffle", "sortStable",
      "toString", "val_to_str", "sum", "valueIntersection",
      "arrayremovefirst", "arrayreduce", "arrayappend", "arrayshallowcopy", "arraymap",
      "binsearch", "bininsert",
    }),

    -- String extensions (LuaRules/Utilities/stringFunctions.lua)
    string = fields({
      "split", "trim", "partition", "formatSI", "randomString",
      "lines", "formatTime", "findlast", "GetExt",
    }),
  },
}

stds.spring = {
  read_globals = {
    "CMD", "CMDTYPE", "Script", "LOG", "Engine",
    "COB", "COBSCALE", "SFX", "GL", "KEYSYMS",
    "LUAUI_DIRNAME", "LUARULES_DIRNAME",
  },
  globals = {
    "include", "Spring", "VFS", "gl",
    "UnitDefs", "UnitDefNames",
    "FeatureDefs", "FeatureDefNames",
    "WeaponDefs", "WeaponDefNames",
    "Game", "Platform",
    "SYNCED", "SendToUnsynced", "CallAsTeam",
    "lowerkeys", "tobool", "pairsByKeys",
    "socket",
  },
}

stds.widgets = {
  globals = {
    "widget", "widgetHandler", "WG", "RmlUi", "GetInfo",
    "options", "options_path", "options_order",
    -- Chili UI globals
    "Chili", "screen0", "Checkbox", "Control", "ComboBox", "Button", "Label",
    "Line", "EditBox", "Font", "Window", "ScrollPanel", "LayoutPanel", "Panel",
    "StackPanel", "Grid", "TextBox", "Image", "TreeView", "Trackbar",
    "DetachableTabPanel", "Progressbar", "TabPanel", "Multiprogressbar", "Colorbars",
  },
}

stds.gadgets = {
  globals = { "gadget", "gadgetHandler", "GG" },
}

stds.addons = {
  globals = { "addon", "handler", "WG", "SG" },
}

stds.unitscripts = {
  globals = {
    -- Injected by engine / gamedata/unit_script_header.lua
    "piece", "script", "UnitScript", "GG",
    "unitID", "unitDefID", "UnitDef",
    "Turn", "Move", "Spin", "StopSpin", "Scale", "Hide", "Show", "Explode", "EmitSfx",
    "MultiSetPieceVisibility", "MultiMove", "MultiTurn", "MultiSpin",
    "MultiStopSpin", "MultiScale", "MultiExplode",
    "Sleep", "StartThread", "Signal", "SetSignalMask",
    "WaitForTurn", "WaitForMove", "WaitForScale",
    "GetUnitValue", "SetUnitValue", "x_axis", "y_axis", "z_axis",
    "SIG_WALK", "SIG_AIM", "SIG_AIM1", "SIG_AIM2", "SIG_AIM3", "SIG_RESTORE", "SIG_MOVE",
  },
}

-- Dynamically load legacy CMD_* globals from LuaRules/Configs/customcmds.lua
-- so this list stays in sync automatically without manual regeneration.
local custom_cmds = {
  "CMD_SETHAVEN", -- Legacy synonym defined in LuaRules/Configs/customcmds.h.lua
}
do
  local dir = ""
  if debug and debug.getinfo then
    local src = debug.getinfo(1, "S").source
    if src and src:sub(1, 1) == "@" then
      dir = src:sub(2):match("^(.*[/\\])") or ""
    end
  end
  local f = io.open(dir .. "LuaRules/Configs/customcmds.lua", "r")
  if f then
    for line in f:lines() do
      local name = line:match("^%s+([A-Z][A-Z0-9_]*)%s*=%s*%d+")
      if name then
        custom_cmds[#custom_cmds + 1] = "CMD_" .. name
      end
    end
    f:close()
  end
end

stds.customcmds = {
  globals = custom_cmds,
}

std = "lua51c+ext+spring"

files["LuaUI"].std              = "+customcmds+widgets"
files["LuaRules"].std           = "+customcmds+gadgets"
files["LuaGaia"].std            = "+customcmds+gadgets"
files["LuaIntro"].std           = "+addons"
files["scripts"].std            = "+unitscripts"
files["ModelMaterials"].std     = "+gadgets+widgets"
files["ModelMaterials_GL4"].std = "+gadgets+widgets"
files["lups"].std               = "+gadgets+widgets"
