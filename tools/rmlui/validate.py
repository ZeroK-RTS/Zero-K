#!/usr/bin/env python3
"""Validation for the chili -> RmlUi widget ports.

Run:  python3 tools/rmlui/validate.py [--skip-runtime]

Static stage:
  - widget Lua files parse; structural conventions hold
  - RML documents are well-formed XML; @import targets exist
  - data-model scopes: every binding lives inside a data-model subtree
  - bound keys ({{key}}, data-style-*, data-visible, data-class-*, data-attr-*)
    and event functions (data-click="fn()") exist in the widget's data model

Runtime stage (needs the `lupa` package):
  - each ported widget is executed in a real Lua VM against a mock of the
    engine API (RmlUi / Spring / VFS / WG / gl / widgetHandler)
  - per-widget scenarios drive callins (Initialize, messages, Update, keys)
    and assert the data model mutations the real UI would render
"""

import argparse
import glob
import os
import re
import sys

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

WIDGET_GLOB = 'LuaUI/Widgets/gui_rmlui_*.lua'
DOC_GLOB = 'LuaUI/Widgets/rmlui/*.rml'
THEME = 'LuaUI/Configs/rmlui/zk_theme.rcss'

problems = []


def fail(msg):
    problems.append(msg)


# ---------------------------------------------------------------------------
# static checks
# ---------------------------------------------------------------------------

def extract_table_keys(src, table_start):
    keys = set()
    depth = 0
    i = table_start
    n = len(src)
    line_key = re.compile(r'^(?:\[\s*"([^"]+)"\s*\]|([A-Za-z_][A-Za-z0-9_]*))\s*=')
    prev = ''
    while i < n:
        c = src[i]
        if c == '{':
            depth += 1
        elif c == '}':
            depth -= 1
            if depth == 0:
                return keys, i
        elif depth == 1 and prev in ('{', ','):
            rest = src[i:i + 200]
            m = line_key.match(rest.lstrip())
            if m:
                keys.add(m.group(1) or m.group(2))
        prev = c
        i += 1
    return keys, i


def _model_scope(widget_models, model_name):
    entry = widget_models.get(model_name)
    if entry is None:
        return set(), set()
    if isinstance(entry, tuple):
        keys, funcs = entry
        return keys, funcs
    return entry, set()


def model_keys_from_lua(src):
    keys = set()
    m = re.search(r'OpenDataModel\([^,]+,\s*\{', src)
    if m:
        start = m.end() - 1
        k, _ = extract_table_keys(src, start)
        keys |= k
    for var_m in re.finditer(r'OpenDataModel\([^,]+,\s*([A-Za-z_][A-Za-z0-9_]*)\)', src):
        var = var_m.group(1)
        for def_m in re.finditer(r'(?:local\s+)?' + re.escape(var) + r'\s*=\s*\{', src):
            k, _ = extract_table_keys(src, def_m.end() - 1)
            keys |= k
    return keys


def walk_dom(node, model_stack, loop_vars, widget_models, doc_path, issues):
    if node.nodeType == node.ELEMENT_NODE:
        model = None
        if node.hasAttribute('data-model'):
            model = node.getAttribute('data-model')
            model_stack.append(model)
            if model not in widget_models:
                issues.append(f'{doc_path}: data-model "{model}" not opened by any widget')

        child_loop_vars = set(loop_vars)
        if node.hasAttribute('data-for'):
            decl = node.getAttribute('data-for')
            m = re.match(r'\s*([A-Za-z_][A-Za-z0-9_]*)', decl)
            if m:
                child_loop_vars.add(m.group(1))
                child_loop_vars.add('i')
            m2 = re.search(r':\s*([A-Za-z_][A-Za-z0-9_.]*)\s*$', decl)
            if m2 and model_stack:
                # collection may be a path into a loop variable (nested loops):
                # validate its root against model keys and in-scope loop vars
                source_root = m2.group(1).split('.')[0]
                entry = widget_models.get(model_stack[-1])
                scope_keys = entry[0] if isinstance(entry, tuple) else (entry or set())
                allowed = set(scope_keys) | child_loop_vars
                if source_root not in allowed:
                    issues.append(f'{doc_path}: data-for source "{m2.group(1)}" not in model "{model_stack[-1]}"')

        attrs = node.attributes
        if attrs:
            if hasattr(attrs, 'length'):
                attr_list = [attrs.item(i) for i in range(attrs.length)]
            else:
                attr_list = list(attrs.values())
        else:
            attr_list = []
        for attr in attr_list:
            name, value = attr.name, attr.value

            if name in ('data-click', 'data-mousedown', 'data-mousemove', 'data-mouseup', 'data-mousewheel'):
                if not model_stack:
                    issues.append(f'{doc_path}: event binding "{name}" outside any data-model scope')
                else:
                    scope, funcs = _model_scope(widget_models, model_stack[-1])
                    fn = re.match(r'\s*([A-Za-z_][A-Za-z0-9_]*)', value)
                    if fn and fn.group(1) not in funcs and fn.group(1) not in scope:
                        issues.append(f'{doc_path}: event binding "{name}"="{value}" function "{fn.group(1)}" not in model "{model_stack[-1]}"')

            bound_keys = []
            if name.startswith('data-style-') or name in ('data-visible',) or name.startswith('data-attr-'):
                bound_keys.append(value.strip())
            if name.startswith('data-class-'):
                bound_keys.append(value.strip())

            for k in bound_keys:
                # values may be predicate expressions (e.g. "flag == false"):
                # validate the first referenced identifier
                ident = re.search(r'[A-Za-z_][A-Za-z0-9_]*', k)
                root = (ident.group(0) if ident else k).split('.')[0].strip()
                if not model_stack:
                    issues.append(f'{doc_path}: binding "{name}" outside any data-model scope')
                    continue
                scope, funcs = _model_scope(widget_models, model_stack[-1])
                if root not in scope and root not in child_loop_vars:
                    issues.append(f'{doc_path}: binding "{name}"="{k}" key "{root}" not in model "{model_stack[-1]}"')

            for var in re.findall(r'\{\{\s*([A-Za-z_][A-Za-z0-9_.]*)\s*\}\}', value):
                root = var.split('.')[0]
                if not model_stack:
                    issues.append(f'{doc_path}: attribute {name} uses {{{{{var}}}}} outside any data-model scope')
                    continue
                entry = widget_models.get(model_stack[-1], set())
                scope = entry[0] if isinstance(entry, tuple) else entry
                if root not in scope and root not in child_loop_vars:
                    issues.append(f'{doc_path}: attribute {name} uses {{{{{var}}}}} key "{root}" not in model "{model_stack[-1]}"')

        for child in node.childNodes:
            if child.nodeType == child.TEXT_NODE:
                for var in re.findall(r'\{\{\s*([A-Za-z_][A-Za-z0-9_.]*)\s*\}\}', child.data):
                    root = var.split('.')[0]
                    if not model_stack:
                        issues.append(f'{doc_path}: text {{{{{var}}}}} outside any data-model scope')
                        continue
                    entry = widget_models.get(model_stack[-1], set())
                    scope = entry[0] if isinstance(entry, tuple) else entry
                    if root not in scope and root not in child_loop_vars:
                        issues.append(f'{doc_path}: text {{{{{var}}}}} key "{root}" not in model "{model_stack[-1]}"')

        for child in node.childNodes:
            walk_dom(child, model_stack, child_loop_vars, widget_models, doc_path, issues)

        if model is not None:
            model_stack.pop()


def static_checks():
    import xml.dom.minidom

    widget_files = sorted(glob.glob(os.path.join(REPO, WIDGET_GLOB)))
    doc_files = sorted(glob.glob(os.path.join(REPO, DOC_GLOB)))

    widget_names = {}
    widget_models = {}
    for path in widget_files:
        rel = os.path.relpath(path, REPO)
        src = open(path, encoding='utf-8', errors='replace').read()
        gi = re.search(r'function widget:GetInfo\s*\(\s*\)\s*(.*?)\nend', src, re.S)
        if not gi:
            fail(f'{rel}: missing widget:GetInfo()')
            continue
        m = re.search(r'name\s*=\s*"([^"]+)"', gi.group(1))
        if not m:
            fail(f'{rel}: no widget name literal in GetInfo')
            continue
        name = m.group(1)
        if name in widget_names:
            fail(f'{rel}: duplicate widget name {name}')
        widget_names[name] = rel
        if re.search(r'enabled\s*=\s*true', src):
            fail(f'{rel}: port enabled by default (ports must be opt-in)')
        if 'WG.Chili' in src:
            fail(f'{rel}: references WG.Chili')
        if 'function widget:Shutdown()' not in src:
            fail(f'{rel}: missing Shutdown callin')

        keys = model_keys_from_lua(src)
        model_functions = set()
        for fn_m in re.finditer(r'function\s+model\.([A-Za-z_][A-Za-z0-9_]*)\s*\(', src):
            model_functions.add(fn_m.group(1))
        for tbl_m in re.finditer(r'(\w+)\.(\w+)\s*=\s*function\s*\(', src):
            if tbl_m.group(1) == 'model':
                model_functions.add(tbl_m.group(2))
        model_refs = []
        for d in re.findall(r'OpenDataModel\(\s*"([^"]+)"', src):
            model_refs.append(d)
        for const in re.findall(r'OpenDataModel\(\s*([A-Za-z_][A-Za-z0-9_]*)\s*[,)]', src):
            cm = (re.search(r'local\s+' + re.escape(const) + r'\s*=\s*"([^"]+)"', src)
                  or re.search(r'\b' + re.escape(const) + r'\s*=\s*"([^"]+)"', src))
            if cm:
                model_refs.append(cm.group(1))
        for model_name in model_refs:
            if model_name in widget_models:
                fail(f'{rel}: duplicate data model "{model_name}"')
            widget_models[model_name] = (keys, model_functions)

    for path in doc_files:
        rel = os.path.relpath(path, REPO)
        src = open(path, encoding='utf-8', errors='replace').read()
        try:
            dom = xml.dom.minidom.parseString(src)
        except Exception as e:
            fail(f'{rel}: not well-formed XML: {e}')
            continue
        for imp in re.findall(r'@import url\("([^"]+)"\)', src):
            if not os.path.exists(os.path.join(REPO, imp)):
                fail(f'{rel}: @import target missing: {imp}')
        for bad in ('border-style', 'list-style'):
            if bad in src:
                fail(f'{rel}: unsupported RCSS property "{bad}"')
        issues = []
        walk_dom(dom.documentElement, [], set(), widget_models, rel, issues)
        for issue in issues:
            fail(issue)

    theme_path = os.path.join(REPO, THEME)
    if os.path.exists(theme_path):
        css = open(theme_path, encoding='utf-8').read()
        if css.count('{') != css.count('}'):
            fail(f'{THEME}: unbalanced braces')
        for bad in ('border-style', 'list-style'):
            if bad in css:
                fail(f'{THEME}: unsupported RCSS property "{bad}"')
    else:
        fail(f'{THEME}: missing (foundation file)')

    return len(widget_files), len(doc_files)


def reactivity_checks(widget_files):
    """Dirty-contract: RmlUi data models are dirty-driven, so every field a
    widget mutates through its plain Lua model table must be re-marked via
    __SetDirty/MarkDirty, or the binding never re-evaluates (frozen UI).
    Also: a document that is Hide()n must have a reachable Show() path."""
    for path in widget_files:
        rel = os.path.relpath(path, REPO)
        src = open(path, encoding='utf-8', errors='replace').read()
        if 'OpenDataModel' not in src:
            continue
        written = set()
        for m in re.finditer(r'\bmodel\.(\w+)\s*=\s*([^\n]+)', src):
            if m.group(2).lstrip().startswith('function'):
                continue
            written.add(m.group(1))
        marked = set(re.findall(r'__SetDirty\(\s*[\'"](\w+)[\'"]', src))
        for m in re.finditer(r'MarkDirty\(([^)]*)\)', src):
            marked.update(re.findall(r'[\'"](\w+)[\'"]', m.group(1)))
        for field in sorted(written - marked):
            fail(f'{rel}: model field "{field}" written without a matching __SetDirty/MarkDirty')
        if ':Hide()' in src and ':Show()' not in src:
            fail(f'{rel}: document hidden with no reachable Show() path')


# ---------------------------------------------------------------------------
# runtime harness (lupa)
# ---------------------------------------------------------------------------

MOCK_LUA = r"""
local function noop() end

local function make_env(cfg)
    cfg = cfg or {}
    local state = {
        removed = {},
        sent_commands = {},
        sent_messages = {},
        sent_menu_messages = {},
        docs = {},
        models = {},
        removed_models = {},
    }

    local function make_doc(path)
        local d = { path = path, shown = false, hidden = false, closed = false }
        state.docs[path] = d
        return setmetatable({}, {
            __index = function(_, k)
                if k == 'Show' then return function() d.shown = true; d.hidden = false end end
                if k == 'Hide' then return function() d.hidden = true; d.shown = false end end
                if k == 'Close' then return function() d.closed = true end end
                if k == 'ReloadStyleSheet' then return noop end
                return noop
            end,
        })
    end

    local function make_model_handle(tbl)
        return setmetatable({}, {
            __index = function(_, k)
                if k == '__GetTable' then return function() return tbl end end
                if k == '__SetDirty' then return function() end end
                return tbl[k]
            end,
            __newindex = function(_, k, v) tbl[k] = v end,
        })
    end

    local context = {
        OpenDataModel = function(_, name, tbl)
            state.models[name] = tbl
            return make_model_handle(tbl)
        end,
        RemoveDataModel = function(_, name) state.removed_models[name] = true end,
        LoadDocument = function(_, path, tbl) return make_doc(path) end,
    }

    local rmlui = {
        CreateContext = function() return context end,
        GetContext = function() return context end,
        LoadFontFace = noop,
        SetMouseCursorAlias = noop,
        ClearResourcesForWidget = noop,
        WidgetDocumentPaths = {},
    }

    local spring = {
        Echo = noop,
        Log = noop,
        GetViewGeometry = function() return 1920, 1080 end,
        GetViewSizes = function() return 1920, 1080 end,
        GetConfigFloat = function(k, d)
            local c = state.config
            if c and c[k] ~= nil then return c[k] end
            return d
        end,
        GetConfigInt = function(k, d)
            local c = state.config
            if c and c[k] ~= nil then return c[k] end
            return d
        end,
        SetConfigInt = function(k, v)
            state.config = state.config or {}
            state.config[k] = v
        end,
        SetConfigFloat = function(k, v)
            state.config = state.config or {}
            state.config[k] = v
        end,
        GetModOptions = function() return cfg.modoptions or {} end,
        GetGameRulesParam = function(k) return (cfg.rules or {})[k] end,
        GetPlayerRulesParam = function() return cfg.playerrules_param end,
        GetSpectatingState = function() return cfg.spectating or false end,
        IsReplay = function() return cfg.replay or false end,
        IsGameOver = function() return false end,
        GetMyAllyTeamID = function() return 0 end,
        GetLocalAllyTeamID = function() return 0 end,
        GetLocalPlayerID = function() return 0 end,
        GetMyPlayerID = function() return 0 end,
        GetMyTeamID = function() return 0 end,
        GetGaiaTeamID = function() return 9 end,
        GetDrawFrame = function() return 1000 end,
        GetTimer = function()
            state.timer = (state.timer or 0) + 250
            return state.timer
        end,
        DiffTimers = function(a, b) return a - b end,
        GetGameFrame = function() return cfg.gameframe or 0 end,
        GetGameSpeed = function() return 2, 0, false end,
        GetTeamList = function() return cfg.teamlist or {0, 1} end,
        GetTeamInfo = function(teamID, _)
            local ally = (cfg.team_ally or {})[teamID]
            if ally == nil then ally = teamID end
            local isAI = (cfg.ai_teams or {})[teamID] or false
            local isDead = (cfg.dead_teams or {})[teamID] or false
            return "Team" .. teamID, (cfg.team_leaders or {})[teamID] or teamID, isDead, isAI, false, ally, false
        end,
        GetTeamColor = function() return 1, 0, 0, 1 end,
        GetTeamRulesParam = function(_, k) return (cfg.teamrules or {})[k] end,
        GetUnitRulesParam = function(unitID, k) return (cfg.unitrules or {})[k] end,
        GetUnitHealth = function(unitID)
            local hp = cfg.unit_health or 100
            return hp, hp, hp, hp, cfg.build_progress or 1
        end,
        GetUnitIsBuilding = function(unitID) return cfg.building_id end,
        GetFullBuildQueue = function(unitID, count) return cfg.build_queue or {} end,
        GetUnitDefID = function(unitID) return unitID end,
        GetUnitPosition = function(unitID) return 100, 200, 300 end,
        GetUnitLastAttacker = function(unitID) return cfg.last_attacker or 1 end,
        GetUnitTeam = function(unitID) return cfg.unit_team or 0 end,
        IsUnitInView = function(unitID) return cfg.in_view or false end,
        AreTeamsAllied = function(a, b) return a == b end,
        GetTeamUnitsByDefs = function(teamID, defs) return (cfg.team_units or {})[teamID] or {} end,
        GetTeamUnitCount = function(teamID)
            local units = (cfg.team_units or {})[teamID] or {}
            return #units
        end,
        IsUnitSelected = function(unitID) return cfg.unit_selected or false end,
        WorldToScreenCoords = function(x, y, z) return 500, 500, 0 end,
        GetAllyTeamList = function() return cfg.allyteams or {0} end,
        GetCameraState = function() return { mode = 0, px = 100, py = 50, pz = 100 } end,
        GetCameraPosition = function() return 100, 500, 100 end,
        SetCameraState = function() end,
        SetMouseCursor = function() end,
        SetDrawSelectionInfo = function() end,
        AssignMouseCursor = function() end,
        GetGroundHeight = function() return 0 end,
        GetUnitsInCylinder = function() return {} end,
        GetUnitVelocity = function() return 0, 0, 0 end,
        GetUnitNoDraw = function() return false end,
        GetUnitHeight = function(unitID) return cfg.unit_height or 30 end,
        GetUnitIsDead = function(unitID) return cfg.unit_dead or false end,
        GetUnitIsStunned = function(unitID) return cfg.unit_stunned or false, false, false end,
        GetUnitResources = function(unitID) return 0, 0, 0, 0 end,
        GetSelectedUnitsSorted = function()
            local sorted = {}
            for defID, units in pairs(cfg.selected_sorted or {}) do
                sorted[defID] = units
            end
            return sorted
        end,
        SelectUnitArray = function(units) state.selected_array = units end,
        GetUnitCurrentBuildPower = function(unitID) return cfg.build_power or 0 end,
        GetUnitShieldState = function(unitID) return false, cfg.shield_power or 0 end,
        GiveOrderToUnit = function(unitID, cmdID, params, options)
            state.orders = state.orders or {}
            state.orders[#state.orders + 1] = {unitID = unitID, cmdID = cmdID, params = params, options = options}
            return true
        end,
        SelectUnit = function(unitID) state.selected_units = state.selected_units or {}; state.selected_units[#state.selected_units + 1] = unitID end,
        TraceScreenRay = function(x, y, withCoords) return cfg.ray_type or 'ground', cfg.ray_param or {100, 50, 100} end,
        DrawUnitCommands = noop,
        GetReplayLength = function() return cfg.replay_length or 0 end,
        GetTeamStatsHistory = function(teamID, from, to)
            local out = {}
            local fromB = from or 0
            local toB = to or 40
            for b = fromB, toB do
                out[b] = {
                    time = b * 2,
                    metal_income = 5 + (b % 7),
                    energy_income = 3 + (b % 5),
                    unit_value = 100 + b * 5,
                    damage_dealt = b * 7,
                    damage_received = b * 5,
                    unit_value_killed = b * 6,
                    unit_value_lost = b * 4,
                }
            end
            return out
        end,
        ValidUnitID = function(unitID) return true end,
        GetActiveCommand = function() return 0 end,
        GetSelectedUnits = function() return cfg.selected_units or {} end,
        GetTeamUnits = function(teamID) return (cfg.team_units or {})[teamID] or {} end,
        ScaledGetMouseState = function() return 960, 540 end,
        GiveOrderToUnitArray = function(unitIDs, cmdID, params, options)
            state.orders = state.orders or {}
            for _, uid in ipairs(unitIDs) do
                state.orders[#state.orders + 1] = {unitID = uid, cmdID = cmdID, params = params, options = options}
            end
            return true
        end,
        GiveOrder = function(cmdID, params, options)
            state.orders = state.orders or {}
            state.orders[#state.orders + 1] = {cmdID = cmdID, params = params}
            return true
        end,
        GetPlayerInfo = function(pid, _)
            return "Player" .. tostring(pid), true, false, pid, 0, 0, 0, "XX", 0, {}
        end,
        GetPlayerList = function() return {0, 1} end,
        GetAIInfo = function()
            return 1, "MockAI", 0, "MOCK", "1", {}
        end,
        GetMapDrawMode = function() return cfg.mapdrawmode or 'normal' end,
        GetLocalTeamID = function() return cfg.local_team_id or 0 end,
        GetTeamResources = function(teamID, kind)
            local res = (cfg.teamresources or {})[kind] or {}
            return res.curr or 0, res.stor or 0, res.pull or 0, res.inco or 0, res.expe or 0, res.shar or 0, res.sent or 0, res.reci or 0
        end,
        SetSoundStreamVolume = noop,
        GetGameSeconds = function() return cfg.game_seconds or 0 end,
        SetSoundStreamVolume = noop,
        Utilities = {
            GetHumanName = function(def) return (def and def.humanName) or 'UnknownUnit' end,
            GetUnitCost = function(unitID, unitDefID) return cfg.unit_cost or 100 end,
            GetUnitRepeat = function(unitID) return cfg.unit_repeat or false end,
            FilterOutBit = function(coded, bit) if coded % (2 * bit) >= bit then return coded - bit end return coded end,
            CopyTable = function(t)
                local c = {}
                for k, v in pairs(t) do c[k] = v end
                return c
            end,
            GetEngineVersion = function() return 'mock' end,
            CMD = {ABANDON_PW = 40062, FIELD_FAC_SELECT = 38693, FIELD_FAC_UNIT_TYPE = 38694, RAW_MOVE = 31100, GUARD = 21,
            RETREAT_ZONE = 31460,
            OPT_ALT = 4, OPT_CTRL = 8, OPT_META = 16, OPT_SHIFT = 32, OPT_RIGHT = 64,
            INSERT = 30, REMOVE = 20, WANT_ONOFF = 40000, UNIT_AI = 40001, AIR_MANUALFIRE = 40002, AIR_STRAFE = 40003, AP_FLY_STATE = 40004, AREA_GUARD = 40005, AREA_MEX = 40006, AREA_TERRA_MEX = 40007, AUTO_CALL_TRANSPORT = 40008, BUILD = 40009, BUILD_PLATE = 40010, BUMPY = 40011, CHEAT_GIVE = 40012, CLOAK_SHIELD = 40013, DISABLE_ATTACK = 40014, DISEMBARK = 40015, DONT_FIRE_AT_RADAR = 40016, EMBARK = 40017, EXCLUDE_PAD = 40018, FACTORY_GUARD = 40019, FIND_PAD = 40020, FIRE_AT_SHIELD = 40021, FIRE_TOWARDS_ENEMY = 40022, FORMATION_RANK = 40023, GBCANCEL = 40024, GLOBAL_BUILD = 40025, GOO_GATHER = 40026, JUMP = 40027, LEVEL = 40028, LOADUNITS_SELECTED = 40029, LOOP_ATTACK = 40030, MISC_PRIORITY = 40031, MORPH_STOP = 40032, MORPH_UPGRADE_INTERNAL = 40033, ONECLICK_WEAPON = 40034, PLACE_BEACON = 40035, PREVENT_BAIT = 40036, PREVENT_OVERKILL = 40037, PRIORITY = 40038, PUSH_PULL = 40039, RAISE = 40040, RAMP = 40041, RECALL_DRONES = 40042, RESETFIRE = 40043, RESETMOVE = 40044, RESTORE = 40045, RETREAT = 40046, SELECTION_RANK = 40047, SET_AI_START = 40048, SET_FERRY = 40049, SETHAVEN = 40050, SMOOTH = 40051, STOP_NEWTON_FIREZONE = 40052, STOP_PRODUCTION = 40053, TOGGLE_DRONES = 40054, UNIT_BOMBER_DIVE_STATE = 40055, UNIT_CANCEL_TARGET = 40056, UNIT_FLOAT_STATE = 40057, UNIT_KILL_SUBORDINATES = 40058, UNIT_SET_TARGET_CIRCLE = 40059, UPGRADE_STOP = 40060, WANT_CLOAK = 40061, MISC_BUILD = 25612},
            GetDescription = function() return 'mock description' end,
            getMovetype = function() return 2 end,
            TableEcho = noop,
            CustomKeyToUsefulTable = function(s) return (cfg.customkeys or {})[s] or {needInit = true} end,
            UsefulTableToCustomKey = function(t) return 'encoded' end,
            tobool = function(v) return v == '1' or v == true end,
            IsNanOrInf = function(v) return v ~= v end,
            Gametype = {
                IsSinglePlayer = function() return (cfg.singleplayer ~= false) end,
                isFFA = function() return cfg.is_ffa or false end,
                isSandbox = function() return cfg.is_sandbox or false end,
            },
        },
        GetModKeyState = function() return false, false, false, false end,
        GetMouseState = function() return 0, 0, false, false, false end,
        SendCommands = function(cmds)
            if type(cmds) == 'table' then
                for _, c in ipairs(cmds) do state.sent_commands[#state.sent_commands + 1] = c end
            else
                state.sent_commands[#state.sent_commands + 1] = cmds
            end
        end,
        SendLuaRulesMsg = function(m) state.sent_messages[#state.sent_messages + 1] = m end,
        SendLuaMenuMsg = function(m) state.sent_menu_messages[#state.sent_menu_messages + 1] = m end,
        PlaySoundFile = function(filepath, vol, channel)
            state.sounds = state.sounds or {}
            state.sounds[#state.sounds + 1] = filepath
        end,
        GetAllUnits = function() return cfg.all_units or (cfg.team_units or {})[cfg.local_team_id or 0] or {} end,
        GetUnitAllyTeam = function(unitID) return cfg.unit_ally or 0 end,
        GetFactoryCommands = function(unitID, count)
            return cfg.factory_commands or {}
        end,
        GetRealBuildQueue = function(unitID) return (cfg.real_build_queue or {})[unitID] end,
        PlaySoundStream = function(track, vol) state.played_streams = state.played_streams or {}; state.played_streams[#state.played_streams + 1] = track end,
        StopSoundStream = noop,
        PauseSoundStream = noop,
        GetSoundStreamTime = function() return cfg.stream_time or 5, cfg.stream_total or 200 end,
        GetSelectedUnitsCount = function() return cfg.selected_count or 0 end,
        ShareResources = function(teamID, kind)
            state.shared = state.shared or {}
            state.shared[#state.shared + 1] = { teamID = teamID, kind = kind }
        end,
        GetCmdDescIndex = function() return 1 end,
        SetActiveCommand = function(index, mouse, left, right, alt, ctrl, meta, shift)
            state.set_active = state.set_active or {}
            state.set_active[#state.set_active + 1] = index
        end,
        Reload = function(script) state.reload_script = script end,
        CreateDir = noop,
        GetMenuName = function() return "" end,
        SetLogSectionFilterLevel = noop,
    }

    local callable_empty = setmetatable({}, { __call = function() return {} end })
    local vfs = {
        Include = function(path) return (cfg.includes or {})[path] or callable_empty end,
        DirList = function(path, filter) return cfg.dirlist or {} end,
        SubDirs = function(path, pattern, mode, flag) return cfg.subdirs or {} end,
        FileExists = function(p) return ((cfg.file_exists or {})[p]) or false end,
        RAW = 0, ZIP = 4, DEF_MODE = 0,
    }

    local wg = {
        GetFont = function() return {} end,
        Translate = function(_, k) return k end,
        InitializeTranslation = function(fn, name) if type(fn) == 'function' then pcall(fn) end end,
        ShutdownTranslation = noop,
        uiScale = 1,
        TextToSpeech = { SetEnabled = noop },
        GetWidgetOption = function() return nil end,
        SetWidgetOption = noop,
        SetMinimapVisibility = noop,
        GetSquareBuildTexture = function(ud) return 'unitpics/' .. (ud.name or 'x') .. '.png' end,
        GetBuildIconFrame = function(ud) return '' end,
        MinimapPosition = nil,
        GlobalCommandBar = nil,
        alliedCursorsPos = nil,
        Avatar = nil,
        PauseScreen_SetEnabled = noop,
        crude = {
            GetHotkey = function(action) return (cfg.hotkeys or {})[action] or '' end,
            GetHotkeyRaw = function(action) return (cfg.raw_hotkeys or {})[action] end,
            OpenPath = function(path) state.opened_paths = state.opened_paths or {}; state.opened_paths[#state.opened_paths + 1] = path end,
            ShowMenu = function() end,
        },
        LocalColor = nil,
        ToggleShoweco = nil,
    }

    local gl_mt = {
        __index = function(_, k)
            if k == 'CreateList' then return function() return 1 end end
            if k == 'DeleteList' then return noop end
            if k == 'GetTextWidth' then return function() return 0.5 end end
            if k == 'GetTextHeight' then return function() return 1, 0, 1 end end
            return noop
        end,
    }

    local widget_handler = {
        RemoveWidget = function(_, w) state.removed[#state.removed + 1] = w or true end,
        EnableWidget = function(_, name)
            state.widget_toggles = state.widget_toggles or {}
            state.widget_toggles[name] = true
        end,
        DisableWidget = function(_, name)
            state.widget_toggles = state.widget_toggles or {}
            state.widget_toggles[name] = false
        end,
        RegisterGlobal = function(_, name, fn) state.globals = state.globals or {}; state.globals[name] = fn end,
        DeregisterGlobal = function(_, name)
            if state.globals then state.globals[name] = nil end
        end,
        UpdateCallIn = noop,
        RemoveCallIn = noop,
        RemoveWidgetCallIn = function(_, name) state.removed_callins = state.removed_callins or {}; state.removed_callins[name] = true end,
        InTweakMode = function() return cfg.in_tweak or false end,
        customCommands = {},
        commands = cfg.commands or {},
        orderList = {},
        knownWidgets = {},
        actionHandler = {
            AddAction = function(_, name, fn, data, types)
                state.actions = state.actions or {}
                state.actions[name] = fn
                return true
            end,
            RemoveAction = function(_, name)
                if state.actions then state.actions[name] = nil end
            end,
        },
        AddAction = function(_, name, fn, data, types)
            state.actions = state.actions or {}
            state.actions[name] = fn
            return true
        end,
        RemoveAction = function(_, name)
            if state.actions then state.actions[name] = nil end
        end,
        GetViewSizes = function() return 1920, 1080 end,
        widgets = {},
    }

    local env
    env = {
        widget = {},
        widgetHandler = widget_handler,
        Spring = spring,
        VFS = vfs,
        string = string,
        table = table,
        os = os,
        GL = {
            FRONT_AND_BACK = 1, FILL = 2, LINE_LOOP = 3, TRIANGLE_FAN = 4,
            LINE_STIPPLE = 5, LINES = 6, QUADS = 7, POINTS = 8,
        },
        WG = wg,
        gl = setmetatable({}, gl_mt),
        RmlUi = rmlui,
        Script = { GetName = function() return "LuaUI" end, IsEngineMinVersion = function() return false end },
        LUAUI_DIRNAME = "LuaUI/",
        Game = { gameSpeed = 30, modDesc = "", version = "mock", gameName = "Zero-K", gameVersion = "1.0", gameID = "mockid", mapName = "SmallDivide", mapSizeX = 8192, mapSizeZ = 8192, mapX = 8192, mapY = 8192 },
        CMD = { SET_FERRY = 31459, RETREAT_ZONE = 31460, ATTACK = 21, GUARD = 21,
            OPT_ALT = 4, OPT_CTRL = 8, OPT_META = 16, OPT_SHIFT = 32, OPT_RIGHT = 64,
            MOVE = 10, FIGHT = 16, INSERT = 30, REMOVE = 20,
            ABANDON_PW = 40062, SETHAVEN = 40063, SET_AI_START = 40064, CHEAT_GIVE = 40065,
            STOP = 12, PATROL = 17, WAIT = 20, REPAIR = 30, RECLAIM = 31, RESURRECT = 32,
            MANUALFIRE = 20, AIR_MANUALFIRE = 23, AREA_ATTACK = 25, LOAD_UNITS = 75,
            UNLOAD_UNITS = 76, REPEAT = 65, STOCKPILE = 75, SELFD = 21, PAGES = 32256,
            MISC_BUILD = 25612, FIRE_STATE = 70, MOVE_STATE = 71, IDLEMODE = 73,
            TRAJECTORY = 74, AP_FLY_STATE = 72 },
        CMDTYPE = { ICON_MAP = 10, ICON_MODE = 5 },
        LOG = { ERROR = 2, WARNING = 1, INFO = 0 },
        UnitDefNames = setmetatable(cfg.unitdefs or {}, {
            __index = function(_, k)
                if type(k) ~= 'string' then return nil end
                local sum = 0
                for i = 1, #k do sum = sum + (k:byte(i) or 0) * i end
                return {id = 20000 + (sum % 10000), humanName = k, customParams = {}, buildOptions = {}}
            end,
        }),
        UnitDefs = cfg.UnitDefs or setmetatable({}, {
            __index = function() return {customParams = {}} end,
        }),
        include = function(path) return (cfg.includes or {})[path] or {} end,
        unpack = table.unpack,
        print = print,
        ipairs = ipairs,
        next = next,
        pairs = pairs,
        select = select,
        tostring = tostring,
        tonumber = tonumber,
        type = type,
        setmetatable = setmetatable,
        rawset = rawset,
        rawget = rawget,
        rawequal = rawequal,
        SetCameraTarget = function(x, y, z, d) state.camera_target = {x, y, z} end,
        getmetatable = getmetatable,
        loadfile = loadfile,
        io = io,
        table = setmetatable({}, { __index = table }),
        os = os,
        setfenv = function(f) return f end,
        getfenv = function() return env end,
        pcall = pcall,
        error = error,
        assert = assert,
        __state = state,
    }
    env.math = setmetatable({}, { __index = math })
    env.math.round = function(v, d)
        local m = 10 ^ (d or 0)
        return math.floor(v * m + 0.5) / m
    end
    env.table.save = function() end
    setmetatable(env, {
        __index = function(_, k)
            if type(k) == 'string' and k:sub(1, 4) == 'CMD_' then
                local sum = 0
                for i = 1, #k do sum = sum + k:byte(i) * i end
                return 40000 + (sum % 20000)
            end
            return nil
        end,
    })
    env._G = env
    env.GetInfo = function() return env.widget:GetInfo() end
    env.VFS.Include = function(path, _, _)
        local fixture = (cfg.includes or {})[path]
        if fixture ~= nil then
            if type(fixture) == 'table' then return fixture end
            return fixture()
        end
        local candidates = {path, 'LuaUI/' .. path, 'LuaRules/' .. path}
        for _, cpath in ipairs(candidates) do
            local fp = io.open(cpath, 'r')
            if fp then
                local content = fp:read('*a')
                fp:close()
                local chunk = load(content, cpath, 't', env)
                if chunk then
                    local results = table.pack(pcall(chunk))
                    if results[1] then
                        if results.n >= 2 then
                            return table.unpack(results, 2, results.n)
                        end
                        return env
                    end
                    state.include_errors = state.include_errors or {}
                    state.include_errors[cpath] = tostring(results[2])
                else
                    state.include_errors = state.include_errors or {}
                    state.include_errors[cpath] = 'load failed'
                end
                return callable_empty
            end
        end
        return callable_empty
    end
    env.include = env.VFS.Include
    if cfg.widget_difficulties then env.widget.difficulties = cfg.widget_difficulties end
    env.UnitDefNames = setmetatable(cfg.unitdefs or {}, {
        __index = function(_, k)
            if type(k) ~= 'string' then return nil end
            local sum = 0
            for i = 1, #k do sum = sum + (k:byte(i) or 0) * i end
            return {id = 20000 + (sum % 10000), humanName = k, customParams = {}, buildOptions = {}}
        end,
    })
    for k, v in pairs(cfg.globals or {}) do env[k] = v end
    return env, state
end

local function load_widget(src, chunkname, env)
    local chunk, err = load(src, chunkname, 't', env)
    if not chunk then
        error('failed to load ' .. chunkname .. ': ' .. tostring(err))
    end
    chunk()
end

local function run_scenario(code, env)
    local chunk, err = load(code, 'scenario', 't', env)
    if not chunk then
        error('failed to load scenario: ' .. tostring(err))
    end
    chunk()
end

return {
    make_env = make_env,
    load_widget = load_widget,
    run_scenario = run_scenario,
}
"""


def _to_lua_table(lua, obj):
    if isinstance(obj, dict):
        t = lua.table()
        for k, v in obj.items():
            t[k] = _to_lua_table(lua, v)
        return t
    if isinstance(obj, list):
        t = lua.table()
        for i, v in enumerate(obj, 1):
            t[i] = _to_lua_table(lua, v)
        return t
    return obj


SCENARIO_CONFIG = {
    'gui_rmlui_commander_upgrade': {
        'unitrules': {
            'comm_level': 2,
            'comm_chassis': 1,
            'comm_profileID': 0,
            'tech_level': 1,
            'comm_module_count': 2,
            'comm_module_1': 101,
            'comm_module_2': 102,
        },
        'selected_units': [1],
    },

    'gui_rmlui_load_errors': {'unitdefs': {'unitdefs_failed_to_load': {}}},
    'gui_rmlui_inactivity_win': {'rules': {'inactivity_win': 0}},
    'gui_rmlui_rejoin_progress': {'gameframe': 100},
    'gui_rmlui_nuke_warning': {'rules': {'recentNukeLaunch': 1}},
    'gui_rmlui_modoptions_info': {
        'modoptions': {'testkey': 'y'},
        'includes': {'ModOptions.lua': [
            {'type': 'string', 'key': 'testkey', 'name': 'Test Opt', 'def': 'x', 'desc': 'd'},
        ]},
    },
    'gui_rmlui_roi_tracker': {'teamlist': [0, 1], 'teamrules': {'OD_RoI_metalDue': 5, 'OD_base_metalDue': 3, 'OD_metalBase': 2.5, 'OD_metalOverdrive': 1.5}},
    'gui_rmlui_economy_panel2': {
        'rules': {
            'OD_allies': 1, 'OD_team_metalBase': 10, 'OD_team_metalOverdrive': 5,
            'OD_team_metalMisc': 1, 'OD_team_energyIncome': 30, 'OD_team_energyMisc': 2,
            'OD_team_energyOverdrive': 20, 'OD_team_energyWaste': 0,
            'OD_metalBase': 10, 'OD_metalOverdrive': 5, 'OD_metalMisc': 1, 'OD_metalSkim': 0,
            'OD_energyIncome': 30, 'OD_energyMisc': 2, 'OD_energyOverdrive': 20, 'OD_energyChange': 0,
            'stats_history_metal_reclaim_current': 2, 'stats_history_unit_value_current': 100,
            'stats_history_nano_partial_current': 50, 'stats_history_nano_total_current': 200,
            'WindStrength': 0.5,
        },
        'teamrules': {'extraMetalPull': 0, 'extraEnergyPull': 0},
        'teamlist': [0],
        'teamresources': {
            'metal': {'curr': 5000, 'stor': 20000, 'pull': 8, 'inco': 15, 'expe': 7, 'shar': 0, 'sent': 0, 'reci': 1},
            'energy': {'curr': 3000, 'stor': 20000, 'pull': 25, 'inco': 40, 'expe': 20, 'shar': 0, 'sent': 0, 'reci': 2},
        },
    },
    'gui_rmlui_chicken': {
        'rules': {'difficulty': 3, 'queenTime': 1800, 'humanAggro': 0.5, 'lagging': 0,
                  'techAccel': 90, 'malus': 1, 'roostCount': 4, 'roostKills': 2,
                  'chickenCount': 0, 'chickenKills': 0, 'chickensCount': 7, 'chickensKills': 3},
        'modoptions': {'eggs': '0', 'speedchicken': '0'},
        'game_seconds': 900,
        'globals': {'modes': {3: 1}},
        'widget_difficulties': {1: {
            'chickenTypes': {'chickens': {'time': 0}, 'chicken': {'time': 60}},
            'burrowRespawnChance': 0.25, 'burrowQueenTime': 30,
            'humanAggroPerBurrow': 0.02, 'humanAggroDecay': 0.1,
            'techTimeFloorFactor': 0.25, 'chickenSpawnRate': 45,
            'humanAggroQueenTimeMin': 0, 'humanAggroQueenTimeMax': 10,
            'humanAggroQueenTimeFactor': 1, 'humanAggroTechTimeRegress': 2,
            'humanAggroTechTimeProgress': 2, 'burrowSpawnRate': 40,
            'burrowRegressTime': 60, 'miniQueenTime': {0.5},
        }},
        'includes': {'LuaUI/Configs/chickengui_config.lua': {
            'roostName': 'roost',
            'difficulties': {0: 0, 1: 'Beginner', 3: 'Easy'},
            'colorSet': {
                'chicken': '\\255\\184\\100\\255',
                'chickens': '\\255\\100\\255\\100',
            },
        }},
    },
    'gui_rmlui_ai_start_pos': {'modoptions': {}},
    'gui_rmlui_attrition_counter': {
        'rules': {'allyteam_long_name_0': 'West', 'allyteam_long_name_1': 'East'},
        'teamlist': [0, 1],
    },
    'gui_rmlui_rogue_rewards': {
        'modoptions': {'rk_enabled': '1', 'rk_post_game_only': '1', 'rk_galaxy': 'galaxy_encoded',
                       'rk_battle_planet': 0, 'start_script': 'script_encoded'},
        'teamrules': {
            'rk_loadout': 'loadout_encoded',
            'rk_reward_name_1': 'unlock_mex',
            'rk_reward_display_count_1': 2,
            'rk_reward_option_1_1': 'staticmex',
            'rk_reward_option_1_2': 'energysolar',
        },
        'customkeys': {
            'galaxy_encoded': {'planets': [
                {'humanName': 'Planet A', 'map': 'MapA', 'pos': [0.2, 0.1]},
                {'humanName': 'Planet B', 'map': 'MapB', 'pos': [0.6, 0.4], 'state': 1},
            ]},
            'script_encoded': {'modoptions': {}, 'team0': {}, 'team1': {}},
        },
        'includes': {
            'LuaRules/Configs/RogueK/reward_defs.lua': {
                'flatRewards': {
                    'staticmex': {'name': 'staticmex', 'humanName': 'Metal Extractor', 'description': 'Extracts metal', 'image': 'unitpics/staticmex.png', 'structure': True},
                    'energysolar': {'name': 'energysolar', 'humanName': 'Solar Collector', 'description': 'Solar panel', 'image': 'unitpics/energysolar.png', 'structure': True},
                    'unlock_mex': {'name': 'unlock_mex', 'humanName': 'Mex Unlock', 'description': 'Unlocks mex', 'image': 'unitpics/staticmex.png', 'structure': True},
                },
                'categories': {'unlock_mex': {'humanName': 'Mex Unlock'}},
            },
            'LuaRules/Configs/RogueK/base_loadout.lua': {
                'factories': [
                    {'baseDef': 'factoryjump', 'units': {}},
                    {'baseDef': 'factorytank', 'units': {}},
                    {'baseDef': 'factoryplane', 'units': {}},
                ],
                'commander': {},
                'structures': {},
            },
        },
        'teamlist': [0],
    },
    'gui_rmlui_news_ticker': {
        'rules': {'mex_count': 5},
        'teamlist': [0],
        'gameframe': 1000,
        'unitdefs': {'terraunit': {'id': 9, 'humanName': 'Terra'}},
        'UnitDefs': {
            1: {'id': 1, 'humanName': 'Peewee', 'metalCost': 50, 'canMove': True, 'isBuilder': False,
                'canFly': False, 'isFactory': False, 'isImmobile': False, 'customParams': {}, 'modCategories': {}},
            2: {'id': 2, 'humanName': 'Bot Lab', 'metalCost': 500, 'canMove': False, 'isBuilder': True,
                'canFly': False, 'isFactory': True, 'isImmobile': True, 'customParams': {}, 'modCategories': {}},
            3: {'id': 3, 'humanName': 'Glaive', 'metalCost': 120, 'canMove': True, 'isBuilder': False,
                'canFly': False, 'isFactory': False, 'isImmobile': False, 'customParams': {}, 'modCategories': {}},
        },
        'teamresources': {
            'metal': {'curr': 19000, 'stor': 20000, 'pull': 8, 'inco': 15, 'expe': 7, 'shar': 0, 'sent': 0, 'reci': 1},
            'energy': {'curr': 19000, 'stor': 20000, 'pull': 25, 'inco': 40, 'expe': 20, 'shar': 0, 'sent': 0, 'reci': 2},
        },
    },
    'gui_rmlui_tip_dispenser': {
        'teamlist': [0, 1],
        'team_units': {0: [11, 12, 13, 14, 15]},
        'UnitDefs': {
            11: {'id': 11, 'name': 'shieldscout', 'customParams': {}},
            12: {'id': 12, 'name': 'armcom1', 'customParams': {'commtype': 1}},
            13: {'id': 13, 'name': 'staticheavyarty', 'metalCost': 900, 'customParams': {}},
            20: {'id': 20, 'name': 'fighterbomber', 'canFly': True, 'customParams': {}},
        },
        'game_seconds': 100,
    },
    'gui_rmlui_unit_clippy': {
        'teamlist': [0, 1],
        'gameframe': 100,
        'in_view': True,
        'unitdefs': {
            'staticcon': {'id': 30},
            'factoryshield': {'id': 21},
            'staticnuke': {'id': 23},
            'staticheavyarty': {'id': 26},
            'turretheavy': {'id': 27},
        },
        'UnitDefs': {
            21: {'id': 21, 'metalCost': 200, 'customParams': {}},
        },
        'teamresources': {
            'metal': {'curr': 19000, 'stor': 20000, 'pull': 8, 'inco': 15, 'expe': 7, 'shar': 0, 'sent': 0, 'reci': 1},
            'energy': {'curr': 19000, 'stor': 20000, 'pull': 25, 'inco': 40, 'expe': 20, 'shar': 0, 'sent': 0, 'reci': 2},
        },
    },
    'gui_rmlui_savegame': {
        'file_exists': {'Saves/save_test.lua': True, 'Saves/save_test.ssf': True},
        'dirlist': ['Saves/save_test.lua'],
        'includes': {'Saves/save_test.lua': {
            'description': 'test save', 'gameName': 'Zero-K', 'gameVersion': '1.0', 'map': 'SmallDivide',
            'totalGameframe': 9000,
            'date': {'day': 1, 'month': 1, 'year': 2026, 'hour': 12, 'min': 0, 'sec': 0},
            'playerName': 'Player0',
        }},
    },
    'gui_rmlui_planetwars_info': {
        'modoptions': {
            'planet': 'Talus', 'attackingfaction': 'armada', 'attackingfactionname': 'Armada',
            'attackingfactioncolor': 'FF8000', 'defendingfaction': 'gorg', 'defendingfactionname': 'Gorg',
            'defendingfactioncolor': '00FF40',
            'pw_dropshipip': '10', 'pw_baseip': '5', 'pw_defenseip': '3',
            'pw_attackerwinlosecc': '0.5', 'pw_defenderwinkillcc': '0.5',
            'pw_attackerip': '12', 'pw_neededip': '20',
        },
        'rules': {
            'pw_structureList_count': 2,
            'pw_structureList_1': 'staticmex', 'pw_structureList_2': 'turretheavy',
            'pw_evacuable_state': 1,
            'pw_teleport_charge': 450, 'pw_teleport_charge_needed': 1000,
            'pw_structureDestroyed_1': 'staticmex',
            'pw_teleport_unitname': 'turretheavy',
        },
        'file_exists': {'LuaUI/Configs/Factions/armada.png': True, 'LuaUI/Configs/Factions/gorg.png': True},
        'unitdefs': {'staticmex': {'id': 1, 'humanName': 'Metal Extractor'}, 'turretheavy': {'id': 2, 'humanName': 'Heavy Turret'}},
        'teamlist': [0],
    },
    'gui_rmlui_field_factory': {
        'unitdefs': {'factorytank': {'id': 300, 'humanName': 'Tank Plant'}},
        'UnitDefs': {
            300: {'id': 300, 'name': 'factorytank', 'humanName': 'Tank Plant', 'metalCost': 750, 'buildOptions': [301, 302], 'customParams': {}},
            301: {'id': 301, 'name': 'cortexmex', 'humanName': 'Metal Extractor', 'metalCost': 60, 'customParams': {}},
            302: {'id': 302, 'name': 'cortexsolar', 'humanName': 'Solar Collector', 'metalCost': 75, 'customParams': {}},
        },
    },
    'gui_rmlui_mission_objectives': {'file_exists': {'mission.lua': True}},
    'gui_rmlui_replay_controls': {'replay': True, 'replay_length': 300, 'gameframe': 0},
    'gui_rmlui_crudeplayerlist': {
        'teamlist': [0, 1],
        'team_ally': {0: 0, 1: 0},
        'selected_count': 2,
    },
    'gui_rmlui_spectator_panels': {
        'rules': {
            'allyteam_long_name_0': 'Team Alpha',
            'allyteam_long_name_1': 'Team Bravo',
        },
        'game_seconds': 125,
        'teamresources': {
            'metal': {'curr': 500, 'stor': 2000, 'inco': 15},
            'energy': {'curr': 900, 'stor': 3000, 'inco': 30},
        },
    },
    'gui_rmlui_mission_messagebox': {
        'file_exists': {'mission.lua': True},
    },
    'gui_rmlui_draw_blocker': {
        'playerlist': [0, 1],
    },
    'gui_rmlui_facpanel': {
        'teamlist': [0],
        'team_units': {0: [300]},
        'UnitDefs': {
            300: {'id': 300, 'name': 'factorytank', 'humanName': 'Tank Plant', 'metalCost': 750,
                  'isFactory': True, 'buildOptions': [301, 302], 'customParams': {}, 'tooltip': 'Produces tanks'},
            301: {'id': 301, 'name': 'cortexmex', 'humanName': 'Metal Extractor', 'metalCost': 60, 'customParams': {}, 'tooltip': 'Extracts metal'},
            302: {'id': 302, 'name': 'cortexsolar', 'humanName': 'Solar Collector', 'metalCost': 75, 'customParams': {}, 'tooltip': 'Makes energy'},
        },
        'build_queue': [{301: 2}, {302: 1}],
        'build_progress': 0.5,
        'building_id': 500,
        'unit_health': 50,
        'unitdefs_lookup': {500: 301},
    },
    'gui_rmlui_facbar': {
        'teamlist': [0],
        'team_units': {0: [300]},
        'UnitDefs': {
            300: {'id': 300, 'name': 'factorytank', 'humanName': 'Tank Plant', 'metalCost': 750,
                  'isFactory': True, 'buildOptions': [301, 302], 'customParams': {}, 'tooltip': 'Produces tanks'},
            301: {'id': 301, 'name': 'cortexmex', 'humanName': 'Metal Extractor', 'metalCost': 60, 'customParams': {}, 'tooltip': 'Extracts metal'},
            302: {'id': 302, 'name': 'cortexsolar', 'humanName': 'Solar Collector', 'metalCost': 75, 'customParams': {}, 'tooltip': 'Makes energy'},
        },
        'build_queue': [{301: 2}, {302: 1}],
        'build_progress': 0.5,
    },
    'gui_rmlui_music_player': {
        'subdirs': ['sounds/music/d700/peace/'],
        'dirlist': ['sounds/music/d700/peace/song1.ogg'],
        'gameframe': 0,
    },
    'gui_rmlui_replaycam': {
        'spectating': True,
        'allyteams': [0, 1],
        'teamlist': [0, 1],
        'team_ally': {0: 0, 1: 1},
        'rules': {
            'allyteam_long_name_0': 'Team Alpha',
            'allyteam_long_name_1': 'Team Bravo',
        },
    },
    'gui_rmlui_resource_bars': {
        'teamlist': [0],
        'rules': {
            'OD_allies': 1, 'OD_team_metalBase': 10, 'OD_team_metalOverdrive': 5, 'OD_team_metalMisc': 1,
            'OD_team_energyIncome': 30, 'OD_team_energyOverdrive': 20, 'OD_team_energyWaste': 0,
            'OD_metalBase': 10, 'OD_metalOverdrive': 5, 'OD_metalMisc': 1, 'OD_metalSkim': 0,
            'OD_energyIncome': 30, 'OD_energyOverdrive': 20, 'OD_energyChange': 0,
            'extraMetalPull': 0, 'extraEnergyPull': 0,
        },
        'teamresources': {
            'metal': {'curr': 5000, 'stor': 20000, 'pull': 8, 'inco': 15, 'expe': 7, 'shar': 0, 'sent': 0, 'reci': 1},
            'energy': {'curr': 3000, 'stor': 20000, 'pull': 25, 'inco': 40, 'expe': 20, 'shar': 0, 'sent': 0, 'reci': 2},
        },
    },
    'gui_rmlui_selections': {
        'selected_sorted': {
            300: [101, 102, 103],
            301: [201],
        },
        'UnitDefs': {
            300: {'id': 300, 'name': 'armpw', 'humanName': 'Pyro', 'metalCost': 90, 'buildSpeed': 0, 'customParams': {}, 'health': 450},
            301: {'id': 301, 'name': 'corak', 'humanName': 'Ak', 'metalCost': 40, 'buildSpeed': 0, 'customParams': {}, 'health': 120},
        },
        'unit_health': 90,
    },
    'gui_rmlui_integral_menu': {
        'teamlist': [0],
        'team_units': {0: [1]},
        'selected_units': [1],
        'UnitDefs': {
            1: {'id': 1, 'name': 'factorycloak', 'humanName': 'Cloaky Fabber', 'metalCost': 750,
                'isFactory': True, 'buildOptions': [5], 'customParams': {}, 'tooltip': 'Produces cloakies'},
            5: {'id': 5, 'name': 'cloakcon', 'humanName': 'Con', 'metalCost': 60, 'customParams': {}, 'tooltip': 'Constructor'},
            301: {'id': 301, 'name': 'cortexmex', 'humanName': 'Metal Extractor', 'metalCost': 60, 'customParams': {}, 'tooltip': 'Extracts metal'},
            302: {'id': 302, 'name': 'cortexsolar', 'humanName': 'Solar Collector', 'metalCost': 75, 'customParams': {}, 'tooltip': 'Makes energy'},
            400: {'id': 400, 'name': 'cortexpyro', 'humanName': 'Pyro', 'metalCost': 90, 'customParams': {}, 'tooltip': 'Flamethrower bot'},
        },
        'unitdefs': {
            'factorycloak': {'id': 1, 'humanName': 'Cloaky Fabber', 'customParams': {}, 'buildOptions': [5]},
            'staticmex': {'id': 2, 'humanName': 'Mex', 'customParams': {}},
            'energywind': {'id': 3, 'humanName': 'Wind', 'customParams': {}},
            'energysolar': {'id': 4, 'humanName': 'Solar', 'customParams': {}},
            'cloakcon': {'id': 5, 'humanName': 'Con', 'customParams': {}},
            'cloakraid': {'id': 6, 'humanName': 'Raider', 'customParams': {}},
            'factoryshield': {'id': 10, 'humanName': 'Shield', 'customParams': {}},
            'factoryveh': {'id': 11, 'humanName': 'Veh', 'customParams': {}},
            'factoryhover': {'id': 12, 'humanName': 'Hover', 'customParams': {}},
            'factorygunship': {'id': 13, 'humanName': 'Gunship', 'customParams': {}},
            'factoryplane': {'id': 14, 'humanName': 'Plane', 'customParams': {}},
            'factoryspider': {'id': 15, 'humanName': 'Spider', 'customParams': {}},
            'factoryjump': {'id': 16, 'humanName': 'Jump', 'customParams': {}},
            'factorytank': {'id': 17, 'humanName': 'Tank', 'customParams': {}},
            'factoryamph': {'id': 18, 'humanName': 'Amph', 'customParams': {}},
            'factoryship': {'id': 19, 'humanName': 'Ship', 'customParams': {}},
            'striderhub': {'id': 20, 'humanName': 'Strider Hub', 'customParams': {}},
        },
        'commands': [
            {'id': 2015, 'type': 5, 'name': 'Attack', 'action': 'attack', 'tooltip': 'Attack', 'params': []},
            {'id': 2065, 'type': 5, 'name': 'Stop', 'action': 'stop', 'tooltip': 'Stop', 'params': []},
            {'id': 2025, 'type': 5, 'name': 'On/Off', 'action': 'wantonoff', 'tooltip': 'On/Off', 'params': [1, 0]},
            {'id': -5, 'type': 5, 'name': 'Build Con', 'action': 'buildunit_cloakcon', 'tooltip': 'Build Con', 'params': []},
        ],
        'customCommands': [],
        'factory_commands': [
            {'id': -301, 'tag': 101, 'options': {'coded': 4}},
            {'id': -301, 'tag': 102, 'options': {'coded': 4}},
            {'id': -302, 'tag': 103, 'options': {'coded': 4}},
        ],
        'real_build_queue': {1: [{301: 2}, {302: 1}]},
        'building_id': 400,
        'unit_health': 50,
        'build_progress': 0.5,
        'unit_repeat': False,
        'modoptions': {},
        'gameframe': 120,
        'spectating': False,
    },
}

PRELOAD = {
    'gui_rmlui_docking_demo': 'LuaUI/Widgets/api_rmlui_docking.lua',
}

SCENARIOS = {
    'gui_rmlui_selections': """
        widget:Initialize()
        assert(__state.docs['LuaUI/Widgets/rmlui/selections.rml'].shown, 'doc not shown')
        local m = __state.models['zk_selections']
        assert(m.visible == false, 'window should start hidden')

        widget:CommandsChanged()
        assert(m.visible == true, 'window not visible after selection')
        assert(#m.buttons == 2, 'expected 2 group buttons, got ' .. tostring(#m.buttons))
        assert(m.buttons[1].count == 3, 'pyro count wrong: ' .. tostring(m.buttons[1].count))
        assert(m.buttons[1].name == 'Pyro', 'button name wrong')
        assert(m.buttons[2].count == 1, 'ak count wrong')
        assert(m.stats_text ~= '', 'no stats text')

        widget:Update(0.1)
        assert(m.tooltip_visible == false, 'tooltip should hide for multi selection')

        widget:Shutdown()
        assert(__state.removed_models['zk_selections'], 'model not removed')
        assert(__state.docs['LuaUI/Widgets/rmlui/selections.rml'].closed, 'doc not closed')
    """,
    'gui_rmlui_hud_presets': """
        assert(WG.HudEnableWidget and WG.HudDisableWidget and WG.IsWidgetEnabled, 'WG.Hud* API not published')

        widget:Update(0.1)
        assert(options.interfacePreset.value == 'minimapRight', 'default preset not applied: ' .. tostring(options.interfacePreset.value))
        local toggles = __state.widget_toggles or {}
        assert(toggles['RmlUi Minimap'] == true, 'minimap not enabled')
        assert(toggles['RmlUi Pro Console'] == true, 'console not enabled')
        assert(toggles['RmlUi Resource Bars Classic'] == false, 'resbars not disabled')
        assert(toggles['RmlUi Chat Console'] == false, 'chat2 not disabled')

        widget:ViewResize(1920, 1080)
        widget:Update(0.1)
        widget:Shutdown()
        assert(WG.HudEnableWidget == nil, 'WG.HudEnableWidget not cleaned up')
    """,
    'gui_rmlui_proconsole2': """
        widget:Initialize()
        local m = __state.models['zk_pro_console']
        assert(m, 'model not registered')

        -- chat message: name column + stripped text in chat and backlog
        widget:AddConsoleMessage({ msgtype = 'player_to_allies', playername = 'Player0',
            argument = 'hello team', text = '<Player0> Allies: hello', source = 'ally', priority = 0 })
        assert(#m.chat_lines == 1 and #m.backchat_lines == 1, 'chat line not added to both streams')
        local line = m.chat_lines[1]
        assert(line.name == 'Player0', 'name column wrong: ' .. tostring(line.name))
        assert(line.text == 'Allies: hello', 'player prefix not stripped: ' .. tostring(line.text))
        assert(line.name_color and line.name_color:find('rgba', 1, true), 'name color missing')

        -- dedupe keeps one line and prefixes the counter
        widget:AddConsoleMessage({ msgtype = 'player_to_allies', playername = 'Player0',
            argument = 'hello team', text = '<Player0> Allies: hello', source = 'ally', priority = 0 })
        assert(#m.chat_lines == 1, 'dedupe added a line')
        assert(m.chat_lines[1].dup == 2, 'dup not incremented')
        assert(m.chat_lines[1].text == '2x Allies: hello', 'dedupe prefix missing: ' .. tostring(m.chat_lines[1].text))

        -- log spam routes to the console stream, not chat; hidden by hideLog default
        widget:AddConsoleMessage({ msgtype = 'other', argument = 'some spam', text = 'some spam', source = 'other', priority = 0 })
        assert(#m.chat_lines == 1, 'spam wrongly went to chat')
        assert(#m.console_lines == 0, 'spam should be hidden by hideLog')
        options.hideLog.value = false
        options.hideLog.OnChange()
        assert(#m.console_lines == 1, 'spam missing from console stream after hideLog off')

        -- engine info is chat-classified
        widget:AddConsoleMessage({ msgtype = 'other', argument = 'Speed set to 10', text = 'Speed set to 10', source = 'other', priority = 0 })
        assert(#m.chat_lines == 2, 'engine info missing from chat')

        -- map label via MapDrawCmd, clickable to camera
        widget:MapDrawCmd(0, 'point', 100, 50, 200, 'mex here')
        local lab = m.chat_lines[#m.chat_lines]
        assert(lab.ispoint, 'label missing ispoint flag')
        m.lineClick(lab.id)
        assert(__state.camera_target and __state.camera_target[1] == 100, 'label click did not move camera')

        -- chat fades out, backlog persists
        for i = 1, 25 do widget:Update(1) end
        assert(#m.chat_lines == 0, 'chat lines did not fade out, got ' .. #m.chat_lines)
        assert(#m.backchat_lines >= 3, 'backlog did not persist')

        m.toggleBacklog()
        assert(m.backlog_shown == true, 'backlog toggle failed')

        widget:Shutdown()
        assert(__state.removed_models['zk_pro_console'], 'model not removed')
    """,

    'gui_rmlui_chat': """
        widget:Initialize()
        local m = __state.models['zk_chat_console']
        assert(m, 'model not registered')
        assert(type(m.messages) == 'table', 'messages missing')

        local sent = table.concat(__state.sent_commands or {}, ';')
        assert(sent:find('console 0', 1, true), 'engine console not hidden')

        -- player message renders as colored segments
        widget:AddConsoleMessage({ msgtype = 'player_to_allies', playername = 'Player0',
            argument = 'hello team', text = '<Player0> Allies: hello', source = 'ally', priority = 0 })
        assert(#m.messages == 1, 'message not displayed, got ' .. #m.messages)
        local line = m.messages[1]
        assert(#line.parts >= 2, 'segments missing')
        assert(string.find(line.parts[1].text, '<Player0>', 1, true) == 1,
            'name segment wrong: ' .. tostring(line.parts[1].text))
        assert(line.parts[#line.parts].text == 'hello team', 'argument segment wrong: ' .. tostring(line.parts[#line.parts].text))
        assert(line.parts[1].color and line.parts[1].color:find('rgba', 1, true), 'name color missing')

        -- duplicate message increments the counter instead of adding a line
        widget:AddConsoleMessage({ msgtype = 'player_to_allies', playername = 'Player0',
            argument = 'hello team', text = '<Player0> Allies: hello', source = 'ally', priority = 0 })
        assert(#m.messages == 1, 'dedupe should not add a line')
        assert(m.messages[1].dup == 2, 'dup counter not incremented')
        assert(string.find(m.messages[1].parts[1].text, '2x', 1, true) == 1,
            'dedupe prefix missing: ' .. tostring(m.messages[1].parts[1].text))

        -- second, different message appends
        widget:AddConsoleMessage({ msgtype = 'spec_to_everyone', playername = 'Player1',
            argument = 'spec says hi', text = '[Player1] spec says hi', source = 'spec', priority = 0 })
        assert(#m.messages == 2, 'second message missing')

        -- log spam hidden, engine info kept
        widget:AddConsoleMessage({ msgtype = 'other', argument = 'some spam', text = 'some spam', source = 'other', priority = 0 })
        assert(#m.messages == 2, 'hidden log spam was displayed')
        widget:AddConsoleMessage({ msgtype = 'other', argument = 'Speed set to 10', text = 'Speed set to 10', source = 'other', priority = 0 })
        assert(#m.messages == 3, 'engine info wrongly hidden')

        -- points come in via MapDrawCmd and become clickable lines
        widget:MapDrawCmd(0, 'point', 100, 50, 200, 'mex here')
        assert(#m.messages == 4, 'label not added')
        local lab = m.messages[4]
        assert(lab.ispoint, 'label missing ispoint flag')
        m.lineClick(lab.id)
        assert(__state.camera_target, 'label click did not move camera')
        assert(__state.camera_target[1] == 100 and __state.camera_target[3] == 200, 'wrong camera target')

        -- sounds: ally + label messages played sounds
        assert(__state.sounds and #__state.sounds >= 2, 'expected sounds not played')

        -- keypress: default ally chat + entering text
        widget:KeyPress(KEYSYMS.RETURN, { Shift = false, Ctrl = false }, false)
        assert(WG.enteringText == true, 'entering text not set')
        assert(table.concat(__state.sent_commands, ';'):find('chatally', 1, true), 'chatally not sent')

        -- chat service contract
        assert(type(WG.chat.showConsole) == 'function' and type(WG.chat.hideConsole) == 'function', 'WG.chat contract missing')
        WG.chat.hideConsole()

        widget:Shutdown()
        assert(__state.removed_models['zk_chat_console'], 'model not removed')
    """,

    'gui_rmlui_commander_upgrade': """
        widget:Initialize()
        local m = __state.models['zk_comm_upgrade']
        assert(m, 'model not registered')
        widget:CommandNotify(40001, {}, {})
        assert(m.visible == true, 'CommandNotify should open window')
        assert(#m.slots >= 1, 'slots not populated')
        assert(m.replacements == nil or #m.replacements >= 0, 'replacements accessible')
        m.select_slot(1)
        assert(m.active_slot == 1, 'slot selection not tracked')
        assert(#m.replacements >= 1, 'replacements not populated for slot')
        m.accept()
        assert(m.visible == false, 'accept should close window')
        local order = __state.orders and __state.orders[#__state.orders]
        assert(order and order.cmdID == 40001, 'upgrade order not sent: ' .. tostring(order and order.cmdID))
        assert(order and order.params[1] == 2 and order.params[2] == 1, 'upgrade params wrong')
        widget:Shutdown()
        assert(__state.removed_models['zk_comm_upgrade'], 'model not removed')
    """,
    'gui_rmlui_space_waster': """
        widget:Initialize()
        assert(__state.docs['LuaUI/Widgets/rmlui/space_waster.rml'].shown, 'document not shown')
        widget:Shutdown()
        assert(__state.docs['LuaUI/Widgets/rmlui/space_waster.rml'].closed, 'document not closed')
    """,
    'gui_rmlui_load_errors': """
        widget:Initialize()
        assert(__state.docs['LuaUI/Widgets/rmlui/load_errors.rml'].shown, 'error popup not shown')
        widget:Shutdown()
    """,
    'gui_rmlui_vote': """
        widget:Initialize()
        widget:AddConsoleMessage({msgtype = 'autohost', text = 'Poll: force game? !y=3/7,!n=2/7]'})
        local m = __state.models['zk_vote']
        assert(m.title == 'Vote:  force game?', 'title mismatch: ' .. tostring(m.title))
        assert(m.yes_pct == '42%', 'yes pct mismatch: ' .. tostring(m.yes_pct))
        assert(m.yes_text == '3/7', 'yes text mismatch: ' .. tostring(m.yes_text))
        assert(m.no_text == '2/7', 'no text mismatch: ' .. tostring(m.no_text))
        widget:Shutdown()
        assert(__state.removed_models['zk_vote'], 'model not removed')
    """,
    'gui_rmlui_inactivity_win': """
        widget:Initialize()
        assert(not __state.docs['LuaUI/Widgets/rmlui/inactivity_win.rml'].shown, 'should start hidden')
        widget:Update(0.3)
        assert(__state.docs['LuaUI/Widgets/rmlui/inactivity_win.rml'].shown, 'window did not activate')
        widget:Shutdown()
    """,
    'gui_rmlui_rejoin_progress': """
        widget:Initialize()
        widget:GameProgress(2000)
        widget:GameFrame(100)
        widget:Update(11)
        local m = __state.models['zk_rejoin_progress']
        assert(tostring(m.bar_caption):find('server'), 'bar caption not updated: ' .. tostring(m.bar_caption))
        widget:Shutdown()
    """,
    'gui_rmlui_nuke_warning': """
        widget:Initialize()
        widget:GameFrame(0)
        widget:Update(0.5)
        local m = __state.models['zk_nuke_warning']
        assert(m.caption ~= '', 'caption empty')
        assert(__state.docs['LuaUI/Widgets/rmlui/nuke_warning.rml'].shown, 'warning not shown')
        widget:Shutdown()
    """,
    'gui_rmlui_ai_start_pos': """
        widget:Initialize()
        assert(#__state.removed > 0, 'widget should remove itself (spawn setting disabled)')
    """,
    'gui_rmlui_modoptions_info': """
        widget:Initialize()
        local m = __state.models['zk_modoptions_info']
        assert(#m.options == 1, 'expected 1 customized option, got ' .. tostring(#m.options))
        assert(m.options[1].name == 'Test Opt', 'option name mismatch')
        assert(m.has_notes == false, 'notes should be absent')
        widget:GameStart()
        assert(#__state.removed > 0, 'widget should remove itself on game start')
    """,
    'gui_rmlui_roi_tracker': """
        widget:Initialize()
        widget:Update(0.6)
        local m = __state.models['zk_roi_tracker']
        assert(m.rows[1] and m.rows[1].roi == '5 m', 'roi not updated: ' .. tostring(m.rows[1] and m.rows[1].roi))
        widget:Shutdown()
    """,
    'gui_rmlui_display_keys': """
        options.enable.value = true
        widget:Initialize()
        widget:KeyPress(65, {meta = false, ctrl = false, alt = false, shift = false}, false)
        local m = __state.models['zk_display_keys']
        assert(tostring(m.key_text):find('A'), 'key text not shown: ' .. tostring(m.key_text))
        widget:KeyRelease(65, {meta = false, ctrl = false, alt = false, shift = false}, false)
        widget:Update(1.0)
        widget:MousePress(0, 0, 1)
        assert(m.lmb == true and m.lmb_text == 'Left', 'left click not visualised')
        widget:Shutdown()
    """,
    'gui_rmlui_chatbubbles': """
        widget:Initialize()
        widget:AddChatMessage({msgtype = 'player_to_everyone', argument = 'hello world', player = {id = 0}})
        local m = __state.models['zk_chat_bubbles']
        assert(#m.bubbles == 1, 'expected 1 bubble, got ' .. tostring(#m.bubbles))
        assert(tostring(m.bubbles[1].text):find('hello world'), 'bubble text mismatch')
        widget:AddWarning('someone died')
        assert(#m.bubbles == 2, 'warning bubble missing')
        widget:Shutdown()
    """,
    'gui_rmlui_highlight': """
        widget:Initialize()
        local called = false
        WG.RmlUiHighlight.AddControlFunc('probe', function() called = true; return {10, 10, 50, 50} end)
        widget:DrawScreen()
        assert(called, 'highlight func not invoked')
        WG.RmlUiHighlight.RemoveControl('probe')
        widget:DrawScreen()
        widget:Shutdown()
    """,
    'gui_rmlui_global_commands': """
        widget:Initialize()
        local m = __state.models['zk_global_commands']
        assert(#m.buttons == 5, 'expected 5 fixed buttons, got ' .. tostring(#m.buttons))
        assert(m.overlay_buttons[2].id == 'overlay_viewfow', 'overlay button id mismatch')
        m.toggle_overlay()
        assert(m.overlay_open == true, 'overlay did not open')
        m.press('overlay_viewfow')
        assert(m.overlay_open == false, 'overlay did not close after selection')
        local found = false
        for _, c in ipairs(__state.sent_commands) do
            if c == 'togglelos' then found = true end
        end
        assert(found, 'viewfow action not sent: ' .. tostring(__state.sent_commands))
        m.press('fixed_3')
        found = false
        for _, c in ipairs(__state.sent_commands) do
            if c == 'lastmsgpos' then found = true end
        end
        assert(found, 'lastmsgpos action not sent')
        m.press('fixed_1')
        found = false
        for _, c in ipairs(__state.sent_commands) do
            if c == 'showeco' then found = true end
        end
        assert(found, 'eco action not sent')
        widget:Update()
        widget:Update()
        assert(m.overlay_img == '', 'normal mode should clear overlay image')
        WG.GlobalCommandBar.AddCommand('LuaUI/images/x.png', 'tip')
        assert(#m.buttons == 6, 'AddCommand did not extend the bar')
        widget:Shutdown()
        assert(__state.removed_models['zk_global_commands'], 'model not removed')
    """,
    'gui_rmlui_economy_panel2': """
        widget:Initialize()
        assert(__state.docs['LuaUI/Widgets/rmlui/economy_panel.rml'].shown, 'panel not shown')
        local m = __state.models['zk_economy_panel']

        widget:GameFrame(TEAM_SLOWUPDATE_RATE and TEAM_SLOWUPDATE_RATE or 30)
        assert(m.m_fill_pct == '50%', 'metal fill wrong: ' .. tostring(m.m_fill_pct))
        assert(m.e_fill_pct == '30%', 'energy fill wrong: ' .. tostring(m.e_fill_pct))
        assert(tostring(m.m_flow_text):find('+'), 'metal flow missing: ' .. tostring(m.m_flow_text))
        assert(tostring(m.e_flow_text):find('+'), 'energy flow missing: ' .. tostring(m.e_flow_text))
        assert(m.m_income_text ~= '', 'income text empty')
        assert(m.od1_text ~= '', 'od text empty')

        -- reserve sync (ran inside GameFrame via UpdateCustomParamResourceData)
        assert(m.m_reserve_pct ~= nil, 'reserve fill missing')

        -- external contract
        WG.EconomyPanel.SetFlashEnabled(false)
        WG.EconomyPanel.SetEconomyPanelVisibility(false, false)
        assert(__state.docs['LuaUI/Widgets/rmlui/economy_panel.rml'].hidden, 'panel did not hide')
        WG.EconomyPanel.SetEconomyPanelVisibility(true, false)
        assert(__state.docs['LuaUI/Widgets/rmlui/economy_panel.rml'].shown, 'panel did not reshow')

        m.toggle_extra()
        assert(m.extra_visible == false, 'extra did not toggle')
        widget:Shutdown()
        assert(__state.removed_models['zk_economy_panel'], 'model not removed')
    """,
    'gui_rmlui_chicken': """
        modes = {[3] = 1}
        widget.difficulties = {
            [1] = {
                chickenTypes = {chickens = {time = 0}, chicken = {time = 60}},
                burrowRespawnChance = 0.25,
                burrowQueenTime = 30,
                humanAggroPerBurrow = 0.02,
                humanAggroDecay = 0.1,
                techTimeFloorFactor = 0.25,
                chickenSpawnRate = 45,
                humanAggroQueenTimeMin = 0,
                humanAggroQueenTimeMax = 10,
                humanAggroQueenTimeFactor = 1,
                humanAggroTechTimeRegress = 2,
                humanAggroTechTimeProgress = 2,
                burrowSpawnRate = 40,
                burrowRegressTime = 60,
                miniQueenTime = {0.5},
            },
        }
        widget:Initialize()
        assert(__state.globals and __state.globals['ChickenEvent'], 'ChickenEvent not registered')
        assert(__state.docs['LuaUI/Widgets/rmlui/chicken.rml'].shown, 'panel not shown')
        local m = __state.models['zk_chicken_panel']
        assert(tostring(m.anger_text):find('Hive Anger'), 'anger not set: ' .. tostring(m.anger_text))
        assert(tostring(m.chickens_text):find('7'), 'chicken count not set: ' .. tostring(m.chickens_text))
        assert(tostring(m.burrows_text):find('4/2'), 'burrow count not set: ' .. tostring(m.burrows_text))

        __state.globals['ChickenEvent']({type = 'wave', 'chicken', 'chickens', 2, 3})
        assert(m.wave_active == true, 'wave message not active')
        assert(#m.wave_lines >= 2, 'wave lines missing')

        __state.globals['ChickenEvent']({type = 'queen'})
        assert(tostring(m.wave_lines[1].text) == 'The Hive is angered!', 'queen message wrong')

        m.toggle()
        assert(__state.docs['LuaUI/Widgets/rmlui/chicken.rml'].hidden, 'toggle did not hide')
        m.toggle()
        assert(__state.docs['LuaUI/Widgets/rmlui/chicken.rml'].shown, 'toggle did not show')

        widget:GameFrame(60)
        widget:GameFrame(31)
        widget:Shutdown()
        assert(not __state.globals['ChickenEvent'], 'ChickenEvent not deregistered')
        assert(__state.docs['LuaUI/Widgets/rmlui/chicken.rml'].closed, 'doc not closed')
    """,
    'gui_rmlui_epicmenu': """
        local changeCalls = 0
        widgetHandler.widgets[1] = {
            whInfo = {name = 'TestWidget'},
            options_path = 'Settings/HUD Panels/Nuke Warning',
            options_order = {'testToggle', 'testNum', 'testList'},
            options = {
                testToggle = {name = 'Test Toggle', desc = 'Toggles testing', type = 'bool', value = false, OnChange = function(self) changeCalls = changeCalls + 1 end},
                testNum = {name = 'Test Num', desc = 'Number', type = 'number', value = 5, min = 0, max = 10, step = 1, OnChange = function(self) end},
                testList = {name = 'Test List', desc = 'List', type = 'list', value = 'a', items = {{key = 'a', name = 'Alpha'}, {key = 'b', name = 'Beta'}}, OnChange = function(self) end},
            },
        }
        widget:Initialize()
        local m = __state.models['zk_epicmenu']
        assert(m, 'epic menu model missing')

        WG.crude.OpenPath('Settings/HUD Panels/Nuke Warning')
        assert(__state.docs['LuaUI/Widgets/rmlui/epicmenu.rml'].shown, 'menu not shown')
        assert(#m.options == 3, 'expected 3 options, got ' .. tostring(#m.options))
        assert(m.title == 'Nuke Warning', 'title mismatch: ' .. tostring(m.title))
        assert(m.has_back == true, 'back should be available')

        m.click_option(m.options[1].id)
        assert(m.options[1].checked == true, 'bool toggle failed')
        assert(m.options[1].value_text == 'On', 'bool text failed: ' .. tostring(m.options[1].value_text))
        assert(changeCalls == 1, 'OnChange not called')

        m.option_step(m.options[2].id, 1)
        assert(m.options[2].value_text == '6', 'number step failed: ' .. tostring(m.options[2].value_text))
        for _ = 1, 6 do m.option_step(m.options[2].id, 1) end
        assert(m.options[2].value_text == '10', 'number clamp failed: ' .. tostring(m.options[2].value_text))

        m.option_step(m.options[3].id, 1)
        assert(m.options[3].value_text == 'Beta', 'list cycle failed: ' .. tostring(m.options[3].value_text))

        m.back()
        m.close()
        assert(not __state.docs['LuaUI/Widgets/rmlui/epicmenu.rml'].shown, 'menu not closed')
        widget:Shutdown()
        assert(__state.removed_models['zk_epicmenu'], 'model not removed')
    """,
    'gui_rmlui_docking_demo': """
        widget:Initialize()
        assert(__state.docs['LuaUI/Widgets/rmlui/docking_demo.rml'].shown, 'demo doc not shown')
        assert(__state.models['zk_docking_demo'], 'demo model missing')

        local lastSet = {}
        WG.RmlUiDocking.Register('probe_win', {
            GetPosition = function() return lastSet.x or 100, lastSet.y or 100 end,
            SetPosition = function(x, y) lastSet.x, lastSet.y = x, y end,
            GetSize = function() return 300, 200 end,
            SetSize = function() end,
            snap = true,
            persist = 'probe_win',
        })
        local x, y, w, h = WG.RmlUiDocking.GetWindowPosAndSize('probe_win')
        assert(x == 100 and y == 100 and w == 300 and h == 200, 'position roundtrip failed')

        WG.RmlUiDocking.BeginDrag('probe_win', 110, 110)
        WG.RmlUiDocking.DragMove('probe_win', 160, 130)
        assert(lastSet.x == 150 and lastSet.y == 120, 'drag position wrong: ' .. tostring(lastSet.x) .. ',' .. tostring(lastSet.y))

        WG.RmlUiDocking.BeginDrag('probe_win', 10, 10)
        WG.RmlUiDocking.DragMove('probe_win', -200, 5)
        assert(lastSet.x == 0, 'clamp to left edge failed: ' .. tostring(lastSet.x))

        WG.RmlUiDocking.EndDrag('probe_win')
        WG.RmlUiDocking.SaveLayout()
        lastSet = {}
        WG.RmlUiDocking.RestoreLayout()
        assert(lastSet.x == 0 and lastSet.y == 115, 'restore mismatch: ' .. tostring(lastSet.x) .. ',' .. tostring(lastSet.y))

        WG.RmlUiDocking.Minimize('probe_win')
        assert(WG.RmlUiDocking.IsMinimized('probe_win'), 'minimize failed')
        WG.RmlUiDocking.Restore('probe_win')
        assert(not WG.RmlUiDocking.IsMinimized('probe_win'), 'restore failed')

        widget:Shutdown()
        assert(__state.docs['LuaUI/Widgets/rmlui/docking_demo.rml'].closed, 'demo doc not closed')
    """,
    'gui_rmlui_attrition_counter': """
        WG.GlobalCommandBar = { AddCommand = function(icon, tip, fn)
            __state.gc_toggle = fn
            return {tooltip = ''}
        end }
        widget:Initialize()
        assert(__state.docs['LuaUI/Widgets/rmlui/attrition_counter.rml'].shown, 'panel not shown')
        local m = __state.models['zk_attrition_counter']
        assert(m.self_name == 'West', 'self name mismatch: ' .. tostring(m.self_name))
        assert(m.other_name == 'East', 'other name mismatch: ' .. tostring(m.other_name))
        assert(m.rate_text == '---', 'initial rate wrong: ' .. tostring(m.rate_text))

        widget:UnitDestroyed(1, 1, 1)
        widget:GameFrame(1)
        assert(m.own_units == 1, 'own kills not counted: ' .. tostring(m.own_units))
        assert(m.other_units == 0, 'other kills should be 0: ' .. tostring(m.other_units))
        assert(m.rate_text == 'PWN!', 'rate wrong: ' .. tostring(m.rate_text))
        assert(m.own_metal == '/ 100', 'metal wrong: ' .. tostring(m.own_metal))
        assert(tostring(m.self_tip):find('Units Lost'), 'tooltip missing')

        assert(__state.gc_toggle, 'global command toggle missing')
        __state.gc_toggle()
        assert(__state.docs['LuaUI/Widgets/rmlui/attrition_counter.rml'].hidden, 'toggle did not hide')
        __state.gc_toggle()
        assert(__state.docs['LuaUI/Widgets/rmlui/attrition_counter.rml'].shown, 'toggle did not show')

        widget:Shutdown()
        assert(__state.removed_models['zk_attrition_counter'], 'model not removed')
        assert(__state.docs['LuaUI/Widgets/rmlui/attrition_counter.rml'].closed, 'doc not closed')
    """,
    'gui_rmlui_rogue_rewards': """
        widget:Initialize()
        assert(__state.docs['LuaUI/Widgets/rmlui/rogue_rewards.rml'].shown, 'panel not shown')
        local m = __state.models['zk_rogue_rewards']
        assert(#m.categories == 2, 'expected 2 categories, got ' .. tostring(#m.categories))
        assert(m.categories[1].name == 'Mex Unlock', 'category name mismatch: ' .. tostring(m.categories[1].name))
        assert(m.categories[1].selected == true, 'first category not auto-selected')
        assert(m.options_visible == true, 'reward options not shown')
        assert(m.options[1].name == 'Metal Extractor', 'option name mismatch: ' .. tostring(m.options[1] and m.options[1].name))
        assert(m.galaxy_visible == false, 'galaxy should start hidden')

        m.click_option(1)
        local found = false
        for _, msg in ipairs(__state.sent_messages) do
            if msg == 'rk_selected_reward 1' then found = true end
        end
        assert(found, 'reward selection not sent')
        assert(m.categories[1].disabled == true, 'category not disabled after selection')
        assert(m.galaxy_visible == true, 'galaxy map not shown after last selection')
        assert(#m.loadout_sections[1].items == 1, 'loadout should hold the reward: ' .. tostring(#m.loadout_sections[1].items))
        found = false
        for _, msg in ipairs(__state.sent_messages) do
            if msg == 'rk_loadout encoded' then found = true end
        end
        assert(found, 'loadout not sent')

        m.click_planet(1)
        assert(m.planets[1].selected == true, 'planet not selected')
        assert(m.planets[2].selected ~= true, 'disabled planet should not be selectable')

        m.start_battle()
        found = false
        for _, msg in ipairs(__state.sent_menu_messages) do
            if tostring(msg):find('startFromScript_') then found = true end
        end
        assert(found, 'start script not sent')

        widget:Shutdown()
        assert(__state.removed_models['zk_rogue_rewards'], 'model not removed')
        assert(__state.docs['LuaUI/Widgets/rmlui/rogue_rewards.rml'].closed, 'doc not closed')
    """,
    'gui_rmlui_news_ticker': """
        widget:Initialize()
        assert(__state.docs['LuaUI/Widgets/rmlui/news_ticker.rml'].shown, 'ticker not shown')
        local m = __state.models['zk_news_ticker']

        widget:UnitFinished(1, 1, 0)
        assert(#m.events == 1, 'unit complete event missing, got ' .. tostring(#m.events))
        assert(tostring(m.events[1].text):find('unit operational'), 'text mismatch: ' .. tostring(m.events[1].text))
        assert(tostring(m.events[1].color):find('0,255,0'), 'color should be green')
        assert(m.events[1].x == 430, 'event should start at right edge')

        widget:UnitIdle(2, 2, 0)
        assert(#m.events == 2, 'factory idle event missing')

        widget:UnitDestroyed(3, 3, 0)
        assert(#m.events == 3, 'unit lost event missing')
        assert(tostring(m.events[3].text):find('unit lost'), 'lost text mismatch: ' .. tostring(m.events[3].text))

        widget:TeamDied(0)
        widget:PlayerChanged(0)
        assert(#m.events == 5, 'player events missing: ' .. tostring(#m.events))

        m.click_event(1)
        assert(__state.camera_target and __state.camera_target[1] == 100, 'camera target not set')

        widget:GameFrame(990)
        assert(#m.events == 6, 'excess metal warning missing: ' .. tostring(#m.events))

        widget:Update(0.05)
        assert(m.events[1].x < 430, 'ticker did not scroll')

        widget:Shutdown()
        assert(__state.removed_models['zk_news_ticker'], 'model not removed')
        assert(__state.docs['LuaUI/Widgets/rmlui/news_ticker.rml'].closed, 'doc not closed')
    """,
    'gui_rmlui_tip_dispenser': """
        widget:Initialize()
        assert(__state.docs['LuaUI/Widgets/rmlui/tip_dispenser.rml'].shown, 'tip window not shown')
        local m = __state.models['zk_tip_dispenser']
        assert(m.tip_text ~= '', 'no initial tip')

        widget:UnitCreated(11, 11, 0)
        widget:Update(9)
        assert(m.tip_text ~= '', 'no regenerated tip')

        superweapon = {[13] = true}
        widget:UnitCommand(13, 13, 0, -13, {}, {})
        assert(tostring(m.tip_text):find('Superweapons'), 'superweapon tip not shown: ' .. tostring(m.tip_text))
        assert(not tostring(m.tip_text):find('<name>'), 'name placeholder not substituted')

        widget:UnitEnteredLos(20, 1)
        assert(tostring(m.tip_text):find('Enemy aircraft spotted'), 'air spotted tip not shown')
        assert(string.byte(m.tip_text, 1) ~= 255, 'color escape leaked into tip text')

        m.close()
        local found = false
        for _, c in ipairs(__state.sent_commands) do
            if c == 'luaui disablewidget RmlUi Automatic Tip Dispenser' then found = true end
        end
        assert(found, 'close command not sent')

        widget:Shutdown()
        assert(__state.removed_models['zk_tip_dispenser'], 'model not removed')
        assert(__state.docs['LuaUI/Widgets/rmlui/tip_dispenser.rml'].closed, 'doc not closed')
    """,
    'gui_rmlui_unit_clippy': """
        widget:Initialize()
        assert(__state.docs['LuaUI/Widgets/rmlui/unit_clippy.rml'].shown, 'clippy doc not shown')
        local m = __state.models['zk_unit_clippy']

        widget:UnitFinished(100, 21, 0)
        widget:GameFrame(2000)
        widget:UnitCommand(200, 21, 0, -21, {}, {})
        assert(#m.tips == 1, 'factory duplicate tip missing: ' .. tostring(#m.tips))
        assert(tostring(m.tips[1].text):find('already have one'), 'tip text mismatch: ' .. tostring(m.tips[1].text))
        assert(m.tips[1].visible == true, 'tip should be visible while in view')
        assert(tostring(m.tips[1].x):find('px'), 'x should be pixel-styled')

        widget:Update(0.3)
        assert(#m.tips == 1, 'tip should persist after update')

        widget:UnitDestroyed(200, 21, 0)
        assert(#m.tips == 0, 'tip should be disposed when its unit dies')

        widget:Shutdown()
        assert(__state.removed_models['zk_unit_clippy'], 'model not removed')
        assert(__state.docs['LuaUI/Widgets/rmlui/unit_clippy.rml'].closed, 'doc not closed')
    """,
    'gui_rmlui_savegame': """
        widget:Initialize()
        assert(WG.SaveGame and WG.SaveGame.CreateSaveWindow, 'WG.SaveGame not published')
        assert(not __state.docs['LuaUI/Widgets/rmlui/savegame.rml'].shown, 'window should start hidden')

        WG.SaveGame.CreateSaveWindow()
        local m = __state.models['zk_savegame']
        assert(m.visible == true, 'save window not visible')
        assert(m.save_mode == true, 'should be save mode')
        assert(#m.saves == 1, 'expected 1 save, got ' .. tostring(#m.saves))
        assert(m.saves[1].filename == 'save_test', 'save name mismatch: ' .. tostring(m.saves[1].filename))
        assert(tostring(m.saves[1].desc):find('test save'), 'desc missing')

        m.filename = 'save_test'
        m.click_save()
        assert(m.confirm_visible == true, 'overwrite confirm not shown')
        m.confirm_yes()
        local found = false
        for _, c in ipairs(__state.sent_commands) do
            if c == 'save save_test -y' then found = true end
        end
        assert(found, 'overwrite save command not sent')
        assert(m.visible == false, 'window should close after save')

        WG.SaveGame.CreateLoadWindow()
        assert(m.load_mode == true, 'should be load mode')
        m.click_entry('save_test')
        assert(m.confirm_visible == true, 'load confirm not shown')
        m.confirm_yes()
        local found = false
        for _, msg in ipairs(__state.sent_menu_messages) do
            if msg == 'loadFilename save_test' then found = true end
        end
        assert(found, 'load message not sent')

        widget:RecvLuaMsg('MatchmakerAutosaveRequired', 0)
        found = false
        for _, msg in ipairs(__state.sent_menu_messages) do
            if msg == 'autosaveComplete_SaveMM00000' then found = true end
        end
        assert(found, 'matchmaker autosave not completed: ' .. tostring(__state.sent_menu_messages[1] or ''))

        options.enableautosave.value = true
        widget:GameFrame(18000)
        found = false
        for _, c in ipairs(__state.sent_commands) do
            if c == 'save autosave -y' then found = true end
        end
        assert(found, 'autosave command not sent')

        widget:Shutdown()
        assert(__state.removed_models['zk_savegame'], 'model not removed')
        assert(__state.docs['LuaUI/Widgets/rmlui/savegame.rml'].closed, 'doc not closed')
    """,
    'gui_rmlui_planetwars_info': """
        widget:Initialize()
        assert(__state.docs['LuaUI/Widgets/rmlui/planetwars_info.rml'].shown, 'document not shown')
        local m = __state.models['zk_planetwars']

        assert(m.attacker_visible == true, 'attacker row missing')
        assert(m.attacker_name == 'Armada', 'attacker name mismatch: ' .. tostring(m.attacker_name))
        assert(m.attacker_icon_visible == true, 'attacker icon missing')
        assert(m.defender_visible == true and m.defender_name == 'Gorg', 'defender mismatch')
        assert(tostring(m.instructions_text):find('pw_instruction_who_pvp_defender'), 'instructions text missing')

        widget:GamePreload()
        assert(m.teleport_visible == true, 'teleport window not created')
        assert(#m.structures == 2, 'expected 2 structures, got ' .. tostring(#m.structures))
        assert(m.progress_pct == '45%', 'progress wrong: ' .. tostring(m.progress_pct))
        assert(tostring(m.teleport_label):find('evac_charging'), 'label should be charging: ' .. tostring(m.teleport_label))

        widget:GameFrame(13)
        assert(tostring(m.structures[1].text):find('x Metal Extractor'), 'destroyed marker missing: ' .. tostring(m.structures[1].text))
        assert(tostring(m.structures[1].color):find('255,0,0'), 'destroyed color wrong')
        local c1 = m.structures[2].color
        widget:GameFrame(23)
        assert(m.structures[2].color ~= c1, 'teleport flash did not toggle')

        widget:GameFrame(121)
        assert(m.faction_visible == false, 'faction window should hide after game start')

        m.toggle_teleport()
        assert(m.teleport_visible == false, 'teleport toggle failed')
        m.toggle_teleport()
        assert(m.teleport_visible == true, 'teleport toggle failed')
        m.close_instructions()
        assert(m.instructions_visible == false, 'instructions close failed')

        widget:Shutdown()
        assert(__state.removed_models['zk_planetwars'], 'model not removed')
        assert(__state.docs['LuaUI/Widgets/rmlui/planetwars_info.rml'].closed, 'doc not closed')
    """,
    'gui_rmlui_field_factory': """
        widget:Initialize()
        assert(not __state.models['zk_field_factory'].visible, 'window should start hidden')

        widget:CommandNotify(38693, {300}, {})
        local m = __state.models['zk_field_factory']
        assert(m.visible == true, 'options window not shown')
        assert(#m.buttons == 3, 'expected 2 build options + cancel, got ' .. tostring(#m.buttons))
        assert(m.buttons[1].uid == 301, 'first button should be build option')
        assert(m.buttons[3].is_cancel == true, 'last button should be cancel')
        assert(tostring(m.buttons[1].x):find('%%'), 'button should be percentage-positioned')

        m.click_button(1)
        local order = __state.orders and __state.orders[#__state.orders]
        assert(order and order.cmdID == 38694 and order.params[1] == 301, 'build order not sent')
        assert(m.visible == false, 'window should close after selection')

        widget:CommandNotify(38693, {300}, {})
        assert(m.visible == true, 'window should reopen')
        widget:MousePress(5, 5, 1)
        assert(m.visible == false, 'click outside should close window')
        local order = __state.orders and __state.orders[#__state.orders]
        assert(order and order.params[1] == -1, 'cancel order not sent')

        widget:Shutdown()
        assert(__state.removed_models['zk_field_factory'], 'model not removed')
        assert(__state.docs['LuaUI/Widgets/rmlui/field_factory.rml'].closed, 'doc not closed')
    """,
    'gui_rmlui_crudeplayerlist': """
        widget:Initialize()
        assert(__state.docs['LuaUI/Widgets/rmlui/crudeplayerlist.rml'].shown, 'playerlist not shown')
        assert(__state.sent_commands[#__state.sent_commands] == 'info 0', 'info 0 not sent')
        local m = __state.models['zk_crude_playerlist']

        widget:Update(2)
        assert(#m.entries == 2, 'expected 2 team entries, got ' .. tostring(#m.entries))
        assert(m.entries[1].is_me == true, 'own team should sort first')
        assert(m.entries[1].teamID == 0, 'own team should be team 0')
        assert(m.entries[1].allyteam_num == 1, 'allyteam number wrong')
        assert(m.entries[1].name == 'Player0', 'own name wrong: ' .. tostring(m.entries[1].name))
        assert(m.entries[1].share_visible == false, 'own team should not offer share')
        assert(m.entries[2].share_visible == true, 'allied teammate should offer share')
        assert(m.entries[2].color == m.entries[1].color, 'same allyteam should share ally color')
        assert(tostring(m.entries[2].ping_color):find('rgb'), 'ping color missing')

        m.share(1)
        local shared = __state.shared and __state.shared[#__state.shared]
        assert(shared and shared.teamID == 1 and shared.kind == 'units', 'units not shared')

        m.share(nil)
        widget:Shutdown()
        assert(__state.removed_models['zk_crude_playerlist'], 'model not removed')
        assert(__state.docs['LuaUI/Widgets/rmlui/crudeplayerlist.rml'].closed, 'doc not closed')
    """,
    'gui_rmlui_replaycam': """
        widget:Initialize()
        assert(__state.docs['LuaUI/Widgets/rmlui/replaycam.rml'].shown, 'commentary doc not shown')
        local m = __state.models['zk_replaycam']
        assert(m.commentary and m.commentary ~= '', 'no initial commentary')
        widget:GameFrame(120)
        widget:Shutdown()
        assert(__state.removed_models['zk_replaycam'], 'model not removed')
        assert(__state.docs['LuaUI/Widgets/rmlui/replaycam.rml'].closed, 'doc not closed')
    """,
    'gui_rmlui_spectator_panels': """
        widget:Initialize()
        assert(__state.docs['LuaUI/Widgets/rmlui/spectator_panels.rml'].shown, 'spec panels not shown')
        local m = __state.models['zk_spec_panels']
        assert(m.visible == false, 'should start hidden')
        widget:GameFrame(1)
        assert(m.visible == true, 'panels should show once allyteams detected')
        assert(m.time_text == '02:05', 'clock wrong: ' .. tostring(m.time_text))
        assert(m.left_name == 'Team Alpha', 'left name wrong: ' .. tostring(m.left_name))
        assert(m.right_name == 'Team Bravo', 'right name wrong: ' .. tostring(m.right_name))
        assert(tostring(m.left_income):find('15'), 'metal income wrong: ' .. tostring(m.left_income))
        assert(tostring(m.right_income):find('30'), 'energy income wrong: ' .. tostring(m.right_income))
        widget:Shutdown()
        assert(__state.removed_models['zk_spec_panels'], 'model not removed')
        assert(__state.docs['LuaUI/Widgets/rmlui/spectator_panels.rml'].closed, 'doc not closed')
    """,
    'gui_rmlui_mission_messagebox': """
        widget:Initialize()
        assert(__state.docs['LuaUI/Widgets/rmlui/mission_messagebox.rml'].shown, 'msgbox doc not shown')
        local m = __state.models['zk_mission_msgs']
        assert(__state.globals['MissionPersistentMessagesFromSynced'], 'synced bridge not registered')

        WG.AddConvo('Hello commander', 14, 'LuaUI/Images/advisor2.jpg', nil, 150)
        assert(m.convo_visible == true, 'convo should show')
        assert(m.convo_text == 'Hello commander', 'convo text wrong: ' .. tostring(m.convo_text))
        widget:GameFrame(200)
        assert(m.convo_visible == false, 'convo should expire')

        WG.ShowPersistentMessageBox('objective one', 320, 100, 12, nil)
        assert(m.persistent_visible == true, 'persistent should show')
        assert(m.persistent_text == 'objective one', 'persistent text wrong')
        WG.ShowPersistentMessageBox('objective two', 320, 100, 12, nil)
        assert(m.has_prev == true, 'second msg should enable prev')
        assert(m.has_next == false, 'last msg should disable next')
        m.show_prev()
        assert(m.has_next == true, 'after prev, next should enable')
        assert(m.persistent_text == 'objective one', 'prev should show first msg')

        WG.HidePersistentMessageBox()
        assert(m.persistent_visible == false, 'hide should clear persistent')

        widget:Shutdown()
        assert(WG.ShowPersistentMessageBox == nil, 'WG service not cleaned up')
        assert(__state.removed_models['zk_mission_msgs'], 'model not removed')
    """,
    'gui_rmlui_draw_blocker': """
        widget:Initialize()
        assert(not __state.docs['LuaUI/Widgets/rmlui/draw_blocker.rml'].shown, 'gui should start hidden')
        assert(widget:MapDrawCmd(0, 'point', 1, 2, 3) ~= true, 'should start unblocked')
        for i = 1, 60 do widget:MapDrawCmd(0, 'point', 1, 2, 3) end
        widget:Update(2)
        assert(widget:MapDrawCmd(0, 'point', 1, 2, 3) == true, 'spamming should block the player')
        local toggle = __state.actions['mapdrawgui']
        assert(toggle, 'mapdrawgui action not registered')
        toggle()
        assert(__state.docs['LuaUI/Widgets/rmlui/draw_blocker.rml'].shown, 'gui should show')
        local m = __state.models['zk_draw_blocker']
        assert(#m.rows >= 1, 'rows not populated')
        assert(tostring(m.rows[1].name) == 'Player0', 'row name wrong: ' .. tostring(m.rows[1].name))
        toggle()
        assert(__state.docs['LuaUI/Widgets/rmlui/draw_blocker.rml'].hidden, 'gui should hide')
        widget:Shutdown()
        assert(__state.removed_models['zk_draw_blocker'], 'model not removed')
    """,
    'gui_rmlui_facpanel': """
        widget:Initialize()
        assert(__state.docs['LuaUI/Widgets/rmlui/facpanel.rml'].shown, 'facpanel not shown')
        local m = __state.models['zk_facpanel']
        assert(#m.rows == 1, 'expected 1 fac row, got ' .. tostring(#m.rows))
        local row = m.rows[1]
        assert(row.is_separator == false, 'first row should not be a separator')
        assert(row.icon == '#300', 'fac icon wrong: ' .. tostring(row.icon))
        assert(row.show_q == true, 'queue row should show when unselected')
        assert(#row.buttons == 2, 'expected 2 build options')
        assert(row.buttons[1].count == '2', 'queue count wrong: ' .. tostring(row.buttons[1].count))
        assert(#row.qbuttons == 2, 'expected 2 queue buttons')
        assert(row.eta_text ~= nil, 'eta text missing')

        widget:SelectionChanged({300})
        assert(m.rows[1].show_bo == true, 'selection should show build options')
        assert(m.rows[1].selected == true, 'selected flag missing')

        m.click_build(1, 1)
        local order = __state.orders and __state.orders[#__state.orders]
        assert(order and order.unitID == 300 and order.cmdID == -301, 'build order not sent: ' .. tostring(order and order.cmdID))

        m.click_clear(1)
        widget:UnitDestroyed(300, 300, 0)
        assert(#m.rows == 0, 'factory not removed')

        widget:Shutdown()
        assert(__state.removed_models['zk_facpanel'], 'model not removed')
        assert(__state.docs['LuaUI/Widgets/rmlui/facpanel.rml'].closed, 'doc not closed')
    """,
    'gui_rmlui_facbar': """
        widget:Initialize()
        assert(__state.docs['LuaUI/Widgets/rmlui/facbar.rml'].shown, 'facbar not shown')
        local m = __state.models['zk_facbar']
        assert(#m.facs == 1, 'expected 1 factory, got ' .. tostring(#m.facs))
        local fac = m.facs[1]
        assert(fac.icon == '#300', 'fac icon wrong: ' .. tostring(fac.icon))
        assert(fac.show_q == true, 'queue row should show when unselected')
        assert(#fac.buttons == 2, 'expected 2 build options')
        assert(fac.buttons[1].cost == '60 m', 'cost text wrong: ' .. tostring(fac.buttons[1].cost))
        assert(fac.buttons[1].count == '2', 'queue count wrong: ' .. tostring(fac.buttons[1].count))
        assert(fac.buttons[1].queued == true, 'queued state wrong')
        assert(#fac.qbuttons == 2, 'expected 2 queue buttons')

        widget:SelectionChanged({300})
        assert(m.facs[1].show_bo == true, 'selection should show build options')

        m.click_build(1, 1)
        local order = __state.orders and __state.orders[#__state.orders]
        assert(order and order.unitID == 300 and order.cmdID == -301, 'build order not sent: ' .. tostring(order and order.cmdID))

        m.click_fac(1)
        assert(__state.selected_units and __state.selected_units[1] == 300, 'fac not selected')

        m.click_waypoint(1)
        widget:MouseRelease(400, 400, 3)
        local order = __state.orders and __state.orders[#__state.orders]
        assert(order and order.cmdID == 31100, 'waypoint move order not sent: ' .. tostring(order and order.cmdID))

        widget:UnitDestroyed(300, 300, 0)
        assert(#m.facs == 0, 'factory not removed')

        widget:Shutdown()
        assert(__state.removed_models['zk_facbar'], 'model not removed')
    """,
    'gui_rmlui_music_player': """
        widget:Initialize()
        assert(WG.Music and WG.Music.StartTrack and WG.Music.PlayGameOverMusic, 'WG.Music service missing')
        local m = __state.models['zk_music_player']
        widget:Update(0.05)
        assert(m.progress_text ~= '', 'progress text empty')

        WG.Music.StartTrack('custom_track.ogg')
        assert(m.track_name == 'custom_track.ogg', 'track name not updated: ' .. tostring(m.track_name))
        assert(#__state.played_streams >= 1, 'stream not played')

        widget:GameOver()
        assert(m.track_name == 'sounds/music/d700/peace/song1.ogg', 'victory track not played: ' .. tostring(m.track_name))
        assert(WG.Music.GetMusicType() == 'victory', 'music type wrong: ' .. tostring(WG.Music.GetMusicType()))

        options.show_music.value = true
        options.show_music.OnChange(options.show_music)
        assert(m.panel_visible == true, 'panel did not show')

        widget:Shutdown()
        assert(WG.Music == nil, 'WG.Music not cleared')
        assert(__state.removed_models['zk_music_player'], 'model not removed')
    """,
    'gui_rmlui_replay_controls': """
        widget:Initialize()
        assert(__state.docs['LuaUI/Widgets/rmlui/replay_controls.rml'].shown, 'replay controls not shown')
        local m = __state.models['zk_replay_controls']
        assert(#m.speed_buttons == 6, 'expected 6 speed buttons, got ' .. tostring(#m.speed_buttons))
        assert(m.skip_visible == true, 'skip button should show at frame 0')
        assert(m.play_label == 'pause', 'initial play label wrong: ' .. tostring(m.play_label))

        m.click_speed(3)
        local cmds = __state.sent_commands
        assert(cmds[#cmds] == 'setmaxspeed 50', 'max speed reset missing: ' .. tostring(cmds[#cmds]))
        assert(m.speed_buttons[3].selected == true, 'speed button not selected')

        m.click_playpause()
        assert(m.play_label == 'play', 'pause label wrong')
        local found = false
        for _, c in ipairs(cmds) do
            if c == 'pause 1' then found = true end
        end
        assert(found, 'pause command not sent')

        m.click_skip()
        found = false
        for _, c in ipairs(cmds) do
            if c == 'forcestart' then found = true end
        end
        assert(found, 'forcestart not sent')

        widget:AddConsoleMessage({text = 'Beginning demo playback'})
        widget:GameFrame(1)
        assert(m.skip_visible == false, 'skip button should hide after frame 1')
        widget:GameFrame(100)
        assert(m.speed_fill == '1%', 'speed fill wrong: ' .. tostring(m.speed_fill))

        widget:Shutdown()
        assert(__state.removed_models['zk_replay_controls'], 'model not removed')
    """,
    'gui_rmlui_resource_bars': """
        widget:Initialize()
        assert(__state.docs['LuaUI/Widgets/rmlui/resource_bars.rml'].shown, 'resbars not shown')
        local m = __state.models['zk_resource_bars']
        widget:GameFrame(30)
        assert(m.m_fill == '50%', 'metal fill wrong: ' .. tostring(m.m_fill))
        assert(m.m_stored_text == '5000/10000', 'metal stored wrong: ' .. tostring(m.m_stored_text))
        assert(m.e_fill == '30%', 'energy fill wrong: ' .. tostring(m.e_fill))
        assert(m.e_stored_text == '3000/10000', 'energy stored wrong: ' .. tostring(m.e_stored_text))
        assert(tonumber(m.m_income) ~= nil, 'metal income missing: ' .. tostring(m.m_income))
        assert(tostring(m.m_tooltip):find('Team Metal Economy'), 'metal tooltip missing')
        assert(tostring(m.e_tooltip):find('Team Energy Economy'), 'energy tooltip missing')
        assert(#__state.sent_messages >= 2, 'default reserves not sent')
        widget:Update(0.5)
        widget:Shutdown()
        assert(__state.removed_models['zk_resource_bars'], 'model not removed')
    """,
    'gui_rmlui_mission_objectives': """
        widget:Initialize()
        assert(__state.docs['LuaUI/Widgets/rmlui/mission_objectives.rml'].shown, 'document not shown')
        local m = __state.models['zk_mission_objectives']
        assert(__state.globals['MissionObjectivesFromSynced'], 'synced global not registered')

        __state.globals['MissionObjectivesFromSynced']({
            {id = 'a', title = 'Kill Picasso', description = 'desc a', status = 'incomplete', unitsOrPositions = {100}},
            {id = 'b', title = 'Start the Game', description = 'desc b', status = 'complete'},
        })
        assert(#m.objectives == 2, 'expected 2 objectives, got ' .. tostring(#m.objectives))
        assert(m.objectives[1].title == 'Kill Picasso', 'title mismatch: ' .. tostring(m.objectives[1].title))
        assert(m.unread == true, 'objectives should be unread')

        m.click_objective(1)
        assert(__state.camera_target and __state.camera_target[1] == 100, 'camera not moved to objective unit')

        WG.ModifyObjective('a', nil, '', nil, 'failed')
        assert(tostring(m.objectives[1].status_img):find('fire_hold'), 'failed icon not applied: ' .. tostring(m.objectives[1].status_img))

        WG.AddObjective('c', 'Third', 'desc c', {100, 200}, 'incomplete')
        assert(#m.objectives == 3, 'add objective failed')

        m.toggle_open()
        assert(m.open == true and m.unread == false, 'open should clear unread')
        m.minimize()
        assert(m.open == false, 'minimize failed')

        WG.RemoveObjective('b')
        assert(#m.objectives == 2, 'remove objective failed')

        widget:UnitDestroyed(100)
        widget:Shutdown()
        assert(__state.removed_models['zk_mission_objectives'], 'model not removed')
        assert(__state.docs['LuaUI/Widgets/rmlui/mission_objectives.rml'].closed, 'doc not closed')
    """,
    'gui_rmlui_endgamewindow': """ 
        widget:Initialize()
        assert(not __state.docs['LuaUI/Widgets/rmlui/endgame_window.rml'].shown, 'window should start hidden')
        local m = __state.models['zk_endgame_window']
        widget:GameOver({0})
        widget:Update(3.5)
        assert(m.caption_text == 'Victory!', 'caption wrong: ' .. tostring(m.caption_text))
        assert(m.tab == 'stats', 'stats tab expected when no awardList')
        assert(#m.chart_points >= 1, 'chart has no series')
        assert(#m.chart_points[1].bars == 40, 'expected 40 bars, got ' .. tostring(#m.chart_points[1].bars))
        m.select_stat('unit_value')
        assert(m.chart_points[1].bars[40].h ~= nil, 'bars missing after stat change')
        WG.awardList = {[0] = {mex = '55%'}}
        widget:Update(0.1)
        assert(m.tab == 'awards', 'awardList should switch tab to awards')
        assert(#m.awards == 1, 'expected 1 award row')
        assert(#m.awards[1].awards == 1, 'expected 1 award entry')
        assert(tostring(m.awards[1].awards[1].trophy):find('trophy_mex'), 'trophy path wrong: ' .. tostring(m.awards[1].awards[1].trophy))
        m.show_tab('apm')
        AddPlayerStatsToPanel({teamID = 0, MPS = '100', MCM = '30', KPM = '12', APM = '60'})
        assert(#m.apm == 1 and m.apm[1].apm == '60', 'apm row missing')
        widget:Shutdown()
        assert(__state.removed_models['zk_endgame_window'], 'model not removed')
    """,
    'gui_rmlui_integral_menu': """
        local KEYSYMS_Q = KEYSYMS.Q
        local dockRegistered = {}
        WG.RmlUiDocking = {
            Register = function(name, def)
                assert(name == 'integralwindow', 'unexpected docking name: ' .. tostring(name))
                assert(def.GetPosition and def.SetPosition and def.GetSize, 'docking registration incomplete')
                dockRegistered[name] = def
                return true
            end,
            Unregister = function(name) dockRegistered[name] = nil end,
        }
        widget:Initialize()
        assert(__state.docs['LuaUI/Widgets/rmlui/integral_menu.rml'].shown, 'doc not shown')
        local m = __state.models['zk_integral_menu']
        assert(m, 'model not opened')
        assert(m.visible == false, 'window should start hidden')

        widget:CommandsChanged()
        assert(m.visible == true, 'window should show with commands present')
        assert(#m.tabs >= 2, 'expected at least orders + factory tabs, got ' .. tostring(m.tabs and #m.tabs))
        local has_units_factory, has_orders = false, false
        for i = 1, #m.tabs do
            if m.tabs[i].name == 'units_factory' then has_units_factory = true end
            if m.tabs[i].name == 'orders' then has_orders = true end
        end
        assert(has_units_factory, 'units_factory tab missing for factory selection')
        assert(has_orders, 'orders tab missing')
        assert(m.queue_visible == true, 'queue row not visible')
        assert(#m.queue_buttons == 2, 'expected 2 queue buttons, got ' .. tostring(#m.queue_buttons))
        assert(m.queue_buttons[1].count == 2, 'queue count wrong: ' .. tostring(m.queue_buttons[1].count))
        assert(m.queue_buttons[1].cmd_id == -301, 'queue cmdID wrong: ' .. tostring(m.queue_buttons[1].cmd_id))
        assert(m.queue_buttons[1].progress == 0.5, 'build progress wrong: ' .. tostring(m.queue_buttons[1].progress))
        assert(#m.buttons >= 1 and m.buttons[1].cmd_id == -5, 'factory build button missing from units_factory page')
        assert(m.state_visible == true, 'state panel not visible')
        assert(#m.state_buttons >= 1, 'expected state buttons')
        assert(m.state_buttons[1].cmd_id == 2025, 'state cmdID wrong: ' .. tostring(m.state_buttons[1].cmd_id))
        assert(m.grid_visible == true, 'grid not visible for current page')

        -- state button click routes through SetActiveCommand
        local before = __state.set_active and #__state.set_active or 0
        m.click_state(m.state_buttons[1].cmd_id)
        local after = __state.set_active and #__state.set_active or 0
        assert(after == before + 1, 'state click did not call SetActiveCommand')

        -- queue button click inserts into the factory queue
        local orders = __state.orders and #__state.orders or 0
        m.click_queue_button(m.queue_buttons[1].cmd_id, m.queue_buttons[1].queue_block)
        assert(__state.orders and #__state.orders == orders + 1, 'queue click did not insert order')
        local order = __state.orders[#__state.orders]
        assert(order.unitID == 1, 'queue insert to wrong factory')
        assert(order.cmdID == 30, 'queue insert cmdID wrong: ' .. tostring(order.cmdID))

        -- tab switching rebuilds the grid for the selected page
        m.set_page('orders')
        assert(m.grid_visible == true, 'orders page grid not visible')
        assert(#m.buttons >= 2, 'expected order buttons on orders page')

        -- build button click activates the build command
        local before2 = __state.set_active and #__state.set_active or 0
        m.click_button(-5)
        assert(__state.set_active and #__state.set_active == before2 + 1, 'build click did not activate command')

        -- grid hotkey: click the button at grid position (1,1) via Q
        local keyed = false
        for i = 1, #m.buttons do
            if m.buttons[i].x == 1 and m.buttons[i].y == 1 then keyed = true end
        end
        if keyed then
            local setActiveBefore = __state.set_active and #__state.set_active or after
            widget:KeyPress(KEYSYMS_Q, {ctrl = false}, false)
            assert(__state.set_active and #__state.set_active > setActiveBefore, 'grid hotkey did not activate a command')
        end

        widget:Shutdown()
        assert(__state.removed_models['zk_integral_menu'], 'model not removed')
        assert(__state.docs['LuaUI/Widgets/rmlui/integral_menu.rml'].closed, 'doc not closed')
        assert(not dockRegistered['integralwindow'], 'docking registration not removed')
    """,
}


def runtime_checks(widget_files):
    try:
        from lupa import LuaRuntime
    except ImportError:
        print('runtime stage skipped: lupa not installed')
        return 0
    lua = LuaRuntime(unpack_returned_tuples=True)
    harness = lua.execute(MOCK_LUA)

    executed = 0
    for path in widget_files:
        base = os.path.basename(path)[:-4]
        src = open(path, encoding='utf-8', errors='replace').read()
        cfg = SCENARIO_CONFIG.get(base, {})
        if base == 'gui_rmlui_commander_upgrade':
            def comm_defs_fixture():
                moduleDefs = _to_lua_table(lua, [
                    {'slotType': 'basic_weapon', 'cost': 100, 'humanName': 'Laser', 'image': 'laser.png'},
                    {'slotType': 'basic_weapon', 'cost': 150, 'humanName': 'Rifle', 'image': 'rifle.png'},
                ])
                chassisDefs = _to_lua_table(lua, [
                    {'maxNormalLevel': 4, 'levelDefs': {
                        3: {'upgradeSlots': [
                            {'slotAllows': {'basic_weapon': True}, 'defaultModule': 1},
                        ], 'morphBaseCost': 500, 'morphBuildPower': 10},
                    }},
                ])
                upgradeUtilities = _to_lua_table(lua, {})
                return moduleDefs, chassisDefs, upgradeUtilities, 20
            cfg = dict(cfg)
            cfg['includes'] = dict(cfg.get('includes') or {})
            cfg['includes']['LuaRules/Configs/dynamic_comm_defs.lua'] = comm_defs_fixture
        env, state = harness.make_env(_to_lua_table(lua, cfg))
        try:
            pre = PRELOAD.get(base)
            if pre:
                harness.load_widget(open(os.path.join(REPO, pre), encoding='utf-8').read(), os.path.basename(pre), env)
            harness.load_widget(src, base, env)
            scenario = SCENARIOS.get(base)
            if scenario is None:
                print(f'  RUNTIME {base}: loaded, no scenario')
                executed += 1
                continue
            harness.run_scenario(scenario, env)
            print(f'  RUNTIME {base}: OK')
            executed += 1
        except Exception as e:
            fail(f'{os.path.relpath(path, REPO)}: runtime scenario failed: {e}')
    return executed


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--skip-runtime', action='store_true')
    args = ap.parse_args()

    n_widgets, n_docs = static_checks()
    print(f'static stage: {n_widgets} widgets, {n_docs} documents checked')

    widget_files = sorted(glob.glob(os.path.join(REPO, WIDGET_GLOB)))
    reactivity_checks(widget_files)

    if not args.skip_runtime:
        n = runtime_checks(widget_files)
        print(f'runtime stage: {n} widgets executed')

    print()
    if problems:
        print(f'VALIDATION FAILED ({len(problems)} problems):')
        for p in problems:
            print(' -', p)
        return 1
    print('VALIDATION PASSED')
    return 0


if __name__ == '__main__':
    sys.exit(main())
