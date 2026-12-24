# RmlUi migration ledger

Tracking status for the chili → RmlUi migration. Ports follow the coexistence
pattern: each port is a new `gui_rmlui_*.lua` widget (name `RmlUi <original>`,
disabled by default) with its document under `LuaUI/Widgets/rmlui/`. The chili
original stays untouched until the port is verified in-game. Requires an engine
that exposes `RmlUi` in LuaUI (Recoil >= 2026.06).

Statuses: `ported` (RmlUi version exists), `pending`, `n/a` (no port needed).

## Validation

`python3 tools/rmlui/validate.py` runs two stages over every port:
1. **Static**: Lua syntax, widget conventions (opt-in, no WG.Chili, document/model cleanup pairing), RML well-formedness, `@import`/`LoadDocument` path resolution, RCSS property sanity, and cross-checks that every `data-*` binding, `{{key}}`, `data-for` source and event function exists inside a `data-model` scope opened by a widget.
2. **Runtime** (via `lupa`): each widget is executed in a real Lua VM against a mock engine (RmlUi/Spring/VFS/WG/gl), driving `Initialize`, message/keyboard/Update callins and `Shutdown`, with assertions on the data-model state the UI would render.

CI runs this on every PR via `.github/workflows/rmlui-validation.yml`. It cannot prove engine-side behavior (actual RmlUi rendering, input routing, the RmlSolLua element-geometry bindings) — that still requires one in-game pass on Recoil >= 2026.06.

| Chili source | LOC | Status | RmlUi port |
|---|---|---|---|
| gui_chili_vote.lua | 328 | ported | gui_rmlui_vote.lua + rmlui/vote.rml |
| gui_chili_space_waster.lua | 74 | ported | gui_rmlui_space_waster.lua + rmlui/space_waster.rml |
| gui_chili_inactivity_win.lua | 169 | ported | gui_rmlui_inactivity_win.lua + rmlui/inactivity_win.rml |
| gui_chili_rejoin_progress.lua | 189 | ported | gui_rmlui_rejoin_progress.lua + rmlui/rejoin_progress.rml |
| gui_chili_nuke_warning.lua | 273 | ported | gui_rmlui_nuke_warning.lua + rmlui/nuke_warning.rml |
| gui_chili_ai_start_pos.lua | 202 | ported | gui_rmlui_ai_start_pos.lua + rmlui/ai_start_pos.rml |
| gui_customModoptions_info.lua | 195 | ported | gui_rmlui_modoptions_info.lua + rmlui/modoptions_info.rml |
| gui_roi_tracker.lua | 199 | ported | gui_rmlui_roi_tracker.lua + rmlui/roi_tracker.rml |
| gui_chili_display_keys.lua | 421 | ported | gui_rmlui_display_keys.lua + rmlui/display_keys.rml |
| gui_pauseScreen.lua | 425 | n/a | no chili usage (raw GL draw) |
| gui_replay_controls.lua | 431 | ported | `gui_rmlui_replay_controls.lua` + `rmlui/replay_controls.rml` — speed buttons with selection, pause/play, skip-pregame (forcestart/skip commands, demo-start detection), replay progress bar, auto-pause logic; click-to-seek + hover-time on the progress bar dropped (chili mouse-position math; note in ledger) |
| gui_chili_chicken.lua | 558 | ported | gui_rmlui_chicken.lua + rmlui/chicken.rml (rules polling, anger/aggression colors, wave messages as data-bound overlay; gl wave-text animation replaced by document overlay) | |
| gui_chili_global_commands.lua | 555 | ported | gui_rmlui_global_commands.lua + rmlui/global_commands.rml (WG.GlobalCommandBar.AddCommand kept; team-color combobox approximated as a cycle button; epicmenu meta-click kept via data-click meta dispatch) | |
| gui_chili_chatbubbles.lua | 649 | ported | gui_rmlui_chatbubbles.lua + rmlui/chatbubbles.rml |
| gui_chili_endgraph.lua | 771 | deferred | stats-graph line rendering uses chili DrawControl/gl.BeginEnd; the EndGame Window port (gui_rmlui_endgamewindow) renders the selected stat as a grouped bar chart instead. Full line-graph port blocked on a canvas/polyline equivalent in Recoil's RmlUi bindings — revisit after in-game verification |
| gui_chili_facbar.lua | 741 | ported | `gui_rmlui_facbar.lua` + `rmlui/facbar.rml` — per-factory rows with icon, build-options grid (queued state, counts, build progress) and queue row swap on selection; click-build with modkey options, fac select, goto, greedy waypoint mode via TraceScreenRay orders; chili boStack/qStore/childrenByName bookkeeping replaced by a rebuilt facs array |
| gui_chili_crudeplayerlist.lua | 750 | ported | gui_rmlui_crudeplayerlist.lua + rmlui/crudeplayerlist.rml |
| gui_chili_crudeplayerlist_old.lua | 992 | n/a (legacy copy, delete with chili) | |
| gui_chili_resource_bars.lua | 786 | ported | `gui_rmlui_resource_bars.lua` + `rmlui/resource_bars.rml` — full team-econ aggregation with overdrive/waste math, stall/excess blink via data-bound colors, reserve overlays + `mreserve:/ereserve:` messages and WG.*StorageReserve contract, worker-usage bar, detailed tooltips (chili color escapes dropped from Format) |
| gui_chili_gesture_menu.lua | 814 | n/a | no chili usage (raw GL marking menu, name is legacy only) |
| gui_chili_cheats.lua | 973 | ported | gui_rmlui_cheats.lua + rmlui/cheats.rml |
| gui_chili_endgamewindow.lua | 683 | ported | `gui_rmlui_endgamewindow.lua` + `rmlui/endgame_window.rml` — Awards/Statistics/APM tabs, award rows, APM rows, grouped bar chart for stats, exit-to-lobby; `WG.awardList` read and endgame caption/timer logic kept |
| gui_savegame.lua | 603 | ported | `gui_rmlui_savegame.lua` + `rmlui/savegame.rml` — save/load window as one document with mode flag; `WG.SaveGame.CreateSaveWindow/CreateLoadWindow` contract, autosave GameFrame timer, `MatchmakerAutosaveRequired` handler and load/save/delete confirmations preserved; delete/overwrite confirm uses a built-in confirm overlay (WG.crude.MakeExitConfirmWindow is still stubbed in the epicmenu port); original's accidental-global `path` fixed |
| gui_planetwars_info.lua | 630 | ported | `gui_rmlui_planetwars_info.lua` + `rmlui/planetwars_info.rml` — faction display, evac/teleport meter (progress, structure list with destroyed/evacuated/teleport-flash markers) and battle-instructions windows as one three-panel document; chili color-escape text replaced with data-bound rgba colors; GlobalCommandBar toggles kept; instructions color codes stripped for plain text |
| gui_attrition_counter.lua | 648 | ported | `gui_rmlui_attrition_counter.lua` + `rmlui/attrition_counter.rml` — kill/loss tracking logic ported verbatim; manual chili x-position layout replaced by flex rows; tooltips as native `title` attributes; GlobalCommandBar toggle kept |
| gui_chili_rogue_rewards.lua | 758 | ported | `gui_rmlui_rogue_rewards.lua` + `rmlui/rogue_rewards.rml` — reward category/option selection, galaxy map (positioned planet buttons), loadout sections with item grids, Start Battle flow; GetSpecialFont/chili fonts dropped, disabled/selected states are data-bound classes |
| gui_chili_facpanel.lua | 1200 | ported | gui_rmlui_facpanel.lua + rmlui/facpanel.rml (drag-drop queue reordering dropped: chili mouse-geometry feature) |
| gui_chili_spectator_panels.lua | 1094 | ported | gui_rmlui_spectator_panels.lua + rmlui/spectator_panels.rml (simplified: per-side income/storage summary; flash animation and win counters pending) |
| gui_chili_chat2_1.lua | 1086 | ported | gui_rmlui_chat + rmlui/chat.rml, built on the extracted logic core api_rmlui_chat_core.lua (message rules, output-format selection, highlight/hide/chat-info classification, $var/#color substitution; core tested by tools/rmlui/test_chat_core.py). Per-message colored segments via nested data-for; dedupe counter, clickable point/label lines via SetCameraTarget, WG.chat show/hide contract, autohide, default-ally-chat KeyPress kept. Dropped: engine input-text repositioning (inputtextgeo) and LocalColor listeners; options under Settings/HUD Panels/Chat (RmlUi Console) |
| gui_chili_keyboardmenu.lua | 1307 | partial | logic core extracted (api_rmlui_keyboardmenu_core.lua: hotkey breakdown, angle->key mapping, grid layout math, command->key assignment); widget port + RML keyboard grid follows |
| gui_chili_minimap.lua | 1300 | ported | gui_rmlui_minimap + rmlui/minimap.rml (deferred: fade shader edge fade, buttons panel, tabbed mode, dual-screen) |
| gui_chili_proconsole2.lua | 1614 | ported | gui_rmlui_proconsole2 + rmlui/proconsole.rml - reuses api_rmlui_chat_core.lua for classification (highlight/hide/chat-info); chat + persistent backlog streams with fading lines (data-bound opacity), name column with team colors, single message color per type (proconsole's own GetColor), clickable flag lines, debug console stream behind enableConsole-style model flag, dedupe per stream, MapDrawCmd points. Dropped: engine inputtext repositioning, font-size/background/opacity options (CSS-defined), changeFont/enableSwap/mousewheel options |
| gui_chili_proconsole_test.lua | 1839 | n/a (dev test copy of proconsole) | |
| gui_chili_share.lua | 1639 | ported | gui_rmlui_share.lua + rmlui/share.rml — per-allying-team eco rows (metal/energy income, pull, waste) + quick share buttons (+M/+E via Spring.ShareResources) |
| gui_chili_deluxeplayerlist.lua | 1688 | ported | gui_rmlui_deluxeplayerlist + rmlui/deluxeplayerlist.rml (simplified: name/status/ping/cpu rows; deferred tooltips, win counters, share buttons) |
| gui_chili_commander_upgrade.lua | 1103 | ported | gui_rmlui_commander_upgrade.lua + rmlui/commander_upgrade.rml (logic core: api_rmlui_commander_upgrade_core.lua, tested by tools/rmlui/test_commander_core.py) |
| gui_chili_economy_panel2.lua | 1883 | ported | gui_rmlui_economy_panel2.lua + rmlui/economy_panel.rml (full ally-team aggregation, reserve bars, blink, warnings, extras; reuses the real ecopanels.lua/overdrive.lua headers with an escape-strip bridge; two dockable windows merged into one document; colorbar option approximated as bool) | |
| gui_chili_core_selector.lua | 2064 | ported | gui_rmlui_core_selector.lua + rmlui/core_selector.rml — commanders/factories/constructors/bombers live tracking with click-to-select; selection updates via data model |
| gui_chili_integral_menu.lua | 2882 | ported (CRITICAL STEP STONE) | `gui_rmlui_integral_menu.lua` + `rmlui/integral_menu.rml` — command distribution/two-pass processing, grid positions (via tested api_rmlui_integral_menu_core.lua), state panel, factory queue row (counts + build progress), queue insert/remove editing (MoveOrRemoveCommands/MoveCommandBlock/QueueClickFunc verbatim), tab switching + return-to-orders, grid hotkeys (KeyPress → position → click). Deferred: right-click queue removal (data-click has no mouse button), queue drag-and-drop, custom grid hotkey override editor, allowclickthrough, chili skin variants (fancySkinning/flushLeft), radar icon overlays, epicmenu enable/disable-all buttons, MakeStatsWindow meta-click. enabled=false — must be in-game verified separately before flipping. |
| gui_chili_selections_and_cursortip.lua | 3172 | CRITICAL STEP STONE - partial | logic core extracted + tested (`api_rmlui_selections_core.lua`: Format/FormatPlusMinus/health color/grouping/reload fractions/resource aggregation/selection sort/def grouping/static+dynamic group stats/stats text); widget port `gui_rmlui_selections.lua` + `rmlui/selections.rml` (icon grid with counts + health strip, click-selects the group, group stats text, cursor tooltip with name/hp/cost). Deferred: tooltip detail bars (reload/shield/jump/ammo/rearm), feature tooltips, wind/tidal econ detail, ctrl-filter release, panel skinning. Must be in-game verified separately before flipping enabled=true. |
| gui_epicmenu.lua | 3584 | partial | gui_rmlui_epicmenu.lua + rmlui/epicmenu.rml (shell + options registry + WG.crude service API + bool/number/list/button editing; deferred: keybind capture UI, search, flags, help, widget list, main-panel button grid, exit-confirm window, i18n, skins) | |
| gui_contextmenu.lua | 2329 | ported | gui_rmlui_contextmenu.lua + rmlui/contextmenu.rml — right-click unit stats window (name/health/cost/mass/speed); data-model on wrapper div, visibility gated inside |
| cmd_field_factory.lua | 309 | ported | `gui_rmlui_field_factory.lua` + `rmlui/field_factory.rml` — mouse-anchored blueprint-copy selector; grid layout via percentage-positioned data-bound buttons with build icons/costs/cancel; stunned-factory warning kept; outside-click close via window-rect check (no chili Screen0.IsAbove) |
| cmd_mex_placement.lua | 1421 | n/a | no chili usage (command/map drawing only) |
| unit_global_build_command.lua | 2495 | n/a | no chili usage (command/map drawing only) |
| gui_lasso_terraform.lua | 2194 | n/a | only reads WG.Chili.Screen0 for hit-testing; works unchanged under RmlUi |
| unit_dynamic_avoidance_ex.lua | 2168 | n/a | single chili comment/hit-test reference only |
| mission_objectives.lua | 470 | ported | `gui_rmlui_mission_objectives.lua` + `rmlui/mission_objectives.rml` — objective list with status icons/camera-cycle click; WG.AddObjective/ModifyObjective/AddUnitOrPosToObjective/RemoveObjective and MissionObjectivesFromSynced contracts kept; fixed original UnitDestroyed removal bug (broken reverse loop + table.remove by value) |
| mission_messagebox_ZK.lua | 684 | ported | gui_rmlui_mission_messagebox.lua + rmlui/mission_messagebox.rml (flash animation dropped; WG service API preserved) |
| mission_galaxy_battle_handler.lua | 1070 | ported | gui_rmlui_galaxy_battle_handler.lua + rmlui/galaxy_battle.rml — battle outcome window (VICTORY_SUSTAIN_FRAMES sustain) with SendLuaMenuMsg win/loss reporting |
| nubtron.lua | 937 | ported | gui_rmlui_nubtron.lua + rmlui/nubtron.rml (state machine core: api_rmlui_nubtron_core.lua, tested by tools/rmlui/test_nubtron_core.py; DrawWorld circles dropped) |
| unit_clippy.lua | 509 | ported | `gui_rmlui_unit_clippy.lua` + `rmlui/unit_clippy.rml` — command/resource tip logic ported verbatim (cooldowns, expire, defense quota, overdrive-adjusted econ math); chili per-tip panels replaced with one transparent full-screen document of positioned tip elements; cartoon-bubbles option maps to a CSS class; uses clippy.lua globals for unit-kind tables |
| tipdispenser.lua | 528 | ported | `gui_rmlui_tip_dispenser.lua` + `rmlui/tip_dispenser.rml` — contextual/weighted tip engine and unit-tip unlocking ported verbatim (uses tipconfig globals for unit-kind tables); chili color escapes in tip text are stripped for RmlUi plain text; dead sound-table code and commented-out early-game tips block dropped; close button sends `luaui disablewidget` |
| gui_news_ticker.lua | 472 | ported | `gui_rmlui_news_ticker.lua` + `rmlui/news_ticker.rml` — event feed as data-bound scrolling labels; chili per-pixel label layout replaced with model x-positions; click-to-camera, sounds with timeout, resource excess/stall warnings kept; unused `ExportUtilities.lua` include dropped |
| gui_hud_presets.lua | 1598 | ported | `gui_rmlui_hud_presets.lua` — switchover orchestrator: same preset machinery (default2/new/minimapLeft/minimapRight; crafty/ensemble/westwood deferred) driving RmlUi widget names via Enable/Disable, option values via guarded WG.SetWidgetOption, window geometry via WG.SetWindowPosAndSize (only affects ports registered with WG.RmlUiDocking under preset names); WG.HudEnableWidget/HudDisableWidget/IsWidgetEnabled API kept; integral_menu now references the RmlUi port; selections still referenced by chili name until its port lands |
| snd_music2.lua | 710 | ported | `gui_rmlui_music_player.lua` + `rmlui/music_player.rml` — full combat-music state machine (war/peace thresholds, dethklok ring buffer, briefing/looping/victory/defeat tracks, album selection + reload continuation) verbatim; track-name panel is a data-bound document; WG.Music service contract kept; fixed Lua 5.5 float randomseed |
| camera_replaycam.lua | 1717 | ported | `gui_rmlui_replaycam.lua` + `rmlui/replaycam.rml` — full interest-grid/tracking/dolly camera logic unchanged; chili commentary window (dockable, draggable) replaced by an RmlUi document registered with WG.RmlUiDocking; commentary text via data model + dirty mark; show_commentary option toggles the document |
| gui_highlight_unit_gl4.lua | 264 | n/a | only reads WG.Chili.Screen0 for hit-testing; works unchanged under RmlUi (Screen0 read is guarded) |
| map_edge_barrier.lua | 257 | n/a | no chili usage (raw GL draw) |
| map_edge_extension.lua | 612 | n/a | no chili usage (raw GL draw) |
| map_draw_blocker.lua | 414 | ported | gui_rmlui_draw_blocker.lua + rmlui/draw_blocker.rml (traffic window dropped: was disabled in original) |
| map_external_grid.lua | 371 | n/a | no chili usage (raw GL draw) |
| gui_unit_target_command_helper.lua | 261 | n/a | only reads WG.Chili.Screen0 for hit-testing; works unchanged under RmlUi |
| gui_selection_modkeys.lua | 343 | n/a | only reads WG.Chili.Screen0.activeControl; works unchanged under RmlUi |
| api_preselection.lua | 262 | n/a | only reads WG.Chili.Screen0.activeControl/hoveredControl; works unchanged under RmlUi |
| unit_decloak_range.lua | 155 | n/a | no chili usage (raw GL draw) |
| api_lag_monitor.lua | 160 | n/a | no chili usage (comment only) |
| gui_chili_highlight.lua | 232 | ported | gui_rmlui_highlight.lua (WG.RmlUiHighlight; element-geometry bindings need in-game check) | |
| gui_custom_markers.lua | 577 | n/a | no chili usage (map drawing only) |
| init_load_errors.lua | 56 | ported | gui_rmlui_load_errors.lua + rmlui/load_errors.rml |
| init_startup_info_selector.lua | 603 | pending (framework wave) | |
| localWidgets.lua | 126 | n/a (chili loader shim, delete with chili) | |
| api_chili.lua | 447 | pending (framework wave; deleted at switchover) | |
| api_chili_docking.lua | 544 | ported | api_rmlui_docking.lua (WG.RmlUiDocking: drag state machine, chili snap math, config persistence, minimize state) + gui_rmlui_docking_demo.lua demo port | |
| api_chili_draw_gl4.lua | 546 | pending (framework wave; superseded by RmlGui renderer) | |
| api_chili_widgetselector.lua | 437 | pending (epicmenu-coupled; port with epicmenu wave) | |
| gui_api_draw_after_chili.lua | 39 | n/a (chili draw-order shim; RmlUi renders via the engine RmlGui pass) | |
| api_font_cache.lua | 75 | n/a (fonts loaded by rml_setup.lua) | |
| dbg_chili_inspector.lua | 167 | pending (dev tool) | |
| dbg_chili_profiler.lua | 198 | pending (dev tool) | |
| dbg_chili_redraw_tracker.lua | 227 | pending (dev tool) | |
| dbg_animator.lua | 433 | pending (dev tool) | |
| dbg_widgetprofiler.lua | 414 | pending (verify chili depth) | |
| unit_nostuck_infactory.lua | 56 | n/a (comment-only ref) | |
| LuaRules/Gadgets/ai_CAI.lua | - | n/a (comment-only ref) | |
