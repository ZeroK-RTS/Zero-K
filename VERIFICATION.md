# RmlUi port verification checklist

Per-PR in-game verification items. Every port is disabled by default
(`enabled = false`); enable per-widget with `luaui enablewidget <name>`.
Requires Recoil >= 2026.06 (RmlUi in LuaUI).

---

## PR #25 — RmlUi chat console (gui_rmlui_chat)

Risks:
- Dedupe counter is now a separate color segment (raw chili `\255` bytes dropped) — mark color may differ from chili.
- Player colors resolve at message time; lobby-phase players fall back to `#o` grey.
- Initial console buffer replay is pcall-wrapped — if cawidgets hasn't injected ProcessConsoleBuffer yet, the buffer silently doesn't replay.

Checks:
1. Ally / enemy / spec chat colors match chili version
2. Identical message spam increments the dedupe counter in place
3. Highlight filters (highlight_filter_allies/enemies/specs/other) gate correctly
4. Autohide timer hides/shows the console
5. WG.chat.showConsole / hideConsole contract works from other widgets

## PR #26 — Pro Console2 (gui_rmlui_proconsole2)

Risks:
- Stream split (chat vs console) depends on MessageIsChatInfo parity — 'other' messages with hideLog=true go to the console stream only.
- Fade is data-bound opacity (life countdown) rather than per-control font fades — visual timing may differ slightly.
- Name column width is fixed (120dp) — long player names truncate.

Checks:
1. Chat messages appear in BOTH chat and backchat streams
2. Log spam ('other' type) appears only in the console stream
3. Dedupe prefix shows on repeated messages in both streams
4. Backlog toggle shows/hides the persistent panel
5. Sounds play: ally msg → talk.wav, label → label sound, highlight → cash-register

## PR #26 (stacked) — keyboard menu grid (gui_rmlui_keyboardmenu)

Risks:
- Only the grid + tab display is ported; the radial build menu navigation is deferred.
- Key labels come from keys_display config — custom local keybind overrides are not reflected.
- D-key radial build menu action is registered but the radial menu itself is deferred.

Checks:
1. Keys highlight when the matching modifier tab is active
2. Tab clicks (none/ctrl/alt/meta/unbound) reassign commands
3. Clicking an assigned key dispatches the command

## PR #26 (stacked) — deluxe player list (gui_rmlui_deluxeplayerlist)

Risks:
- Simplified columns: name / status / ping / cpu only.
- Deferred: clan/country/rank columns, win counters, share buttons, tooltips.

Checks:
1. Rows appear per player with team colors
2. Status markers (? for inactive, spec for spectators) display
3. Ping/cpu values update each second

## PR #26 (stacked) — share panel (gui_rmlui_share)

Risks:
- Quick share buttons issue Spring.ShareResources directly — no confirmation.
- Share amount is fixed by the shareAmount option (default 100).

Checks:
1. Rows show current metal/energy storage per player
2. +M / +E buttons transfer the option-configured amount
3. Team IDs resolve correctly (share goes to the right team)

## PR #26 (stacked) — core selector (gui_rmlui_core_selector)

Risks:
- Category tracking (comms/facs/cons/bombers) is event-driven — units owned at Initialize are picked up, but transports carrying cons are not (deferred).
- No health bars yet.

Checks:
1. Buttons appear for owned commanders/factories/idle cons/bombers
2. Click selects the unit
3. Destroyed units drop off the list

## PR #26 (stacked) — context menu stats window (gui_rmlui_contextmenu)

Risks:
- Simplified: shows only name/health/cost/mass/speed — weapon tables, abilities, commander modules deferred.
- Feature traces (right-click on features) fall back to the feature def name.

Checks:
1. Meta+click on a unit shows the stats window at the cursor
2. Click elsewhere hides it
3. Feature right-clicks show the feature def name

## PR #26 (stacked) — galaxy battle handler (gui_rmlui_galaxy_battle_handler)

Risks:
- Campaign-only — no-op outside singleplayercampaignbattleid modoption.
- Sends Campaign_PlanetBattleWon / Lost to the lua menu — check the menu handler receives it.

Checks:
1. Victory sustain frame (50) delays the result correctly
2. Won/lost class toggles the result window color
3. Mission result sends exactly once

## PR #26 (stacked) — docking API + demo

Risks:
- WG.crude.OpenPath / ShowMenu service API — check the epicmenu opens the right settings path.
- Docking demo drag behavior may differ from chili tweakDraggable.

## PR #26 (stacked) — epicmenu shell

Deferred: keybind capture UI, search, widget list, main-panel button grid, exit-confirm window, i18n, skins.
Check that the shell opens and the options registry lists bool/number/list/button entries.

## PR #26 (stacked) — endgame window

Deferred: full line-graph stats rendering (blocked on canvas/polyline in Recoil's RmlUi bindings) — grouped bar chart renders instead.
Check: Awards/Statistics/APM tabs populate, exit-to-lobby works.

## PR #26 (stacked) — spectator panels

Deferred: flash animation, win counters.
Check: per-side income/storage summaries update each second.

---

# Merged PRs (#2–#24)

## Foundation (PR #2)

Risks:
- `zk_theme.rcss` is `@import`-ed by every port — a broken property there breaks ALL ports at once.
- Engine gate `Script.IsEngineMinVersion(2026, 6, 0)` — ports silently no-op on older engines.

Checks:
1. Load any port on Recoil >= 2026.06 — theme applies (fonts, colors)
2. Load on an older engine — ports disable gracefully (no error spam)

## Vote window (gui_rmlui_vote)

Risks:
- Vote percentages are data-bound; autohost vote messages parse via cawidgets — a parser change upstream breaks the binding keys.
- Vote buttons issue `!voter` commands — verify the exact command string goes through.

Checks:
1. Trigger a vote — window shows title, yes/no counts
2. Click yes/no — vote registers
3. Vote end — window closes

## Chat bubbles (gui_rmlui_chatbubbles)

Risks:
- Avatar images resolve via LuaUI/Configs/Avatars — missing files break rendering silently.
- Bubble timeout is Update-driven; heavy chat spam can pile bubbles if Update stalls.

Checks:
1. Bubbles appear near the speaker's position
2. Bubbles fade after the timeout
3. Click-to-camera on a bubble goes to the right spot

## Global command bar (gui_rmlui_global_commands)

Risks:
- Team-color combobox approximated as a cycle button — cycle order may differ from chili.
- WG.GlobalCommandBar.AddCommand contract — widgets registering commands later than Initialize must still appear.

Checks:
1. Register a global command from another widget — button appears
2. Click dispatches the right command id
3. Cycle button iterates team colors

## Docking API + demo (gui_rmlui_docking, docking_demo)

Risks:
- Drag-vs-click threshold — slow drags may register as clicks.
- Docked panels restore position after ViewResize — check resize doesn't orphan a panel off-screen.

Checks:
1. Drag a docked panel to another edge — it snaps and stays after resize
2. Drag back to center — panel floats freely
3. Demo panel shows all four edge snap targets

## Chicken (gui_rmlui_chicken)

Risks:
- Rules params (`difficulty`, `queenTime`, etc.) come from game rules — a rules-param rename breaks the data bindings silently (nil falls back to defaults).
- Wave messages parse from engine console lines.

Checks:
1. Difficulty changes reflect in wave timing display
2. Anger/aggression colors shift as the queen progresses
3. Wave messages parse and display

## Economy panel (gui_rmlui_economy_panel2)

Risks:
- Overdrive math (OD_* rules params) — a param rename breaks the aggregation silently (nil → 0).
- Reserve overlays use the WG.*StorageReserve contract — check reserve keys match.

Checks:
1. Metal/energy income, pull, storage bars fill and match resource bars
2. Stall/excess blink triggers on waste
3. Ally-team aggregation sums correctly in team games
4. Reserve overlay appears when mreserve:/ereserve: is set

## Attrition counter (gui_rmlui_attrition_counter)

Checks:
1. Kill/loss counters increment on kills
2. Counter colors shift with attrition balance

## Replay controls (gui_rmlui_replay_controls)

Risks:
- Click-to-seek was dropped (chili mouse-position math) — the progress bar is display-only for seek; verify skip buttons still work.

Checks:
1. Speed buttons (pause/play/skip) dispatch the right commands in a replay
2. Demo-start detection: auto-pause at game start in replays only
3. Progress bar reflects replay position

## Savegame (gui_rmlui_savegame)

Risks:
- Autosave triggers via GameFrame timer — check it doesn't fire during pre-game.
- Delete/overwrite confirmations use a built-in overlay (WG.crude.MakeExitConfirmWindow is stubbed) — verify the confirm overlay appears before destructive action.

Checks:
1. Save window opens with existing saves listed
2. Save/load/delete each confirm first
3. Autosave fires at the configured interval

## Planetwars info (gui_rmlui_planetwars_info)

Risks:
- Instructions color codes are stripped for plain text — check no raw escape bytes leak into RML (validator guards this, but check rendering).
- Battle-instructions windows parse from sendLuaMenuMsg.

Checks:
1. Faction display renders with correct colors
2. Evac/teleport meter fills and marks destroyed/evacuated structures
3. Battle instructions parse and display

## Mission objectives (gui_rmlui_mission_objectives)

Risks:
- WG.AddObjective/ModifyObjective/AddUnitOrPosToObjective/RemoveObjective contract — check add/modify/remove cycles reflect in the list.
- Original UnitDestroyed removal bug was fixed in the port (reverse loop + remove by value) — verify removal doesn't skip the next objective.

Checks:
1. Objectives appear with status icons
2. Camera-cycle click goes to the right objective
3. Objective completion updates the status icon

## Mission messageboxes (gui_rmlui_mission_messagebox)

Risks:
- Flash animation was dropped — verify the message box is still noticeable without it.
- WG service API (show/hide) contract — check other widgets can drive it.

Checks:
1. MessageBox shows/hides via the WG service
2. Button callbacks fire
3. Message text renders with the expected formatting

## Commander upgrade (gui_rmlui_commander_upgrade)

Risks:
- Slot tracking and morph cost math are core-tested (api_rmlui_commander_upgrade_core), but the dynamic comm defs fixture is test-only — check real LuaRules/dynamic_comm_defs.lua loads.
- Replacement-set logic for dual-wield (cremcom) had a limit hack — verify the cremcom limit in-game.

Checks:
1. Open the upgrade window from a selected commander
2. Module lists populate per slot
3. Morph cost calculation matches expected values
4. Accept sends the right upgrade order

## Crude player list (gui_rmlui_crudeplayerlist)

Risks:
- Entry rebuild is once per second — team changes lag up to 1s.
- Status prefix (dead/waiting/lagging) may overlap with name truncation for long names.

Checks:
1. Rows appear per player with ally-team numbers
2. Dead/AFK/lagging prefixes show
3. Ping/cpu columns update each second

## Spectator panels (gui_rmlui_spectator_panels)

Risks:
- Per-side income/storage summaries are simplified — no flash animation or win counters (deferred).
- Ally-team aggregation assumes standard team counts; FFA edge cases may mislabel sides.

Checks:
1. Per-side income/storage summaries update each second
2. Spectator join/leave updates the roster

## Endgame window (gui_rmlui_endgamewindow)

Risks:
- Grouped bar chart replaces the line graph — verify readability with many stats.
- Exit-to-lobby must work — a broken handler here strands the player.

Checks:
1. Awards/Statistics/APM tabs populate
2. Exit-to-lobby works
3. Stat values match the engine's team stats

## Keyboard menu (gui_rmlui_keyboardmenu)

Risks:
- Radial build menu navigation is deferred — D-key registers the action but the menu itself is a stub.
- Key labels come from keys_display config — custom local keybind overrides are not reflected.
- Modifier tabs (none/ctrl/alt/meta/unbound) reassign commands — verify modifier key events reach KeyPress/KeyRelease.

Checks:
1. Keys highlight when the matching modifier tab is active
2. Tab clicks reassign commands
3. Clicking an assigned key dispatches the command
4. Verify the modifier key events switch tabs in-game

## Pro console (gui_rmlui_proconsole2)

Risks:
- Stream split (chat vs console) depends on MessageIsChatInfo parity — 'other' messages with hideLog=true go to the console stream only.
- Fade is data-bound opacity (life countdown) rather than per-control font fades — visual timing may differ slightly.
- Name column width is fixed (120dp) — long player names truncate.

Checks:
1. Chat messages appear in BOTH chat and backchat streams
2. Log spam ('other' type) appears only in the console stream
3. Dedupe prefix shows on repeated messages in both streams
4. Backlog toggle shows/hides the persistent panel
5. Sounds play: ally msg → talk.wav, label → label sound, highlight → cash-register

## Cross-cutting checks (all ports)

1. **Option paths** — each port's options live under its own path (e.g. `Settings/HUD Panels/RmlUi <name>`); verify no clashes with chili originals.
2. **Opt-in** — all ports are `enabled = false` by default; verify nothing auto-enables.
3. **Data model cleanup** — on Shutdown each port removes its data model; check for leaks (model count should drop after disabling).
4. **Chili coexistence** — run with chili originals enabled alongside; verify no input stealing on shared screen regions.
5. **UTF-8 safety** — the validator guards raw `\255` bytes; verify no rendering artifacts in message text.
