# In-game verification checklist (case by case)

Run on `rmlui-all` with Recoil >= 2026.06. Enable a widget in the console:

    /luaui enablewidget "RmlUi <Name>"

Disable again with `disablewidget`. All ports are off by default, so the chili
originals still run — disable the chili twin first when both draw in the same
place. The RmlUi debugger (`RmlUi.SetDebugContext('shared')`) shows the live DOM.

---

## A. Any game (sp or mp, as player)

| Widget (console name) | What to check |
|---|---|
| **RmlUi Resource Bars Classic** | Bars MOVE during play (metal/energy fill, stored text, incomes change). This was the frozen-flagship bug — if numbers sit at 0% it failed. Tooltips on hover show full eco breakdown. Blink colors pulse on stall/excess. Reserve bars appear when enabled (options: Settings/HUD Panels/Resource Bars). |
| **RmlUi Economy Panel 2** | Team eco rows update each slow-update; opacity option changes panel background. |
| **RmlUi Minimap** | Map renders, rect tracking follows the view (drag in world, minimap rect moves), click-to-jump, camera drag on minimap works. |
| **RmlUi Global Commands** | All buttons appear; "Simplified Team Colors" button cycles LocalColor states (was a no-op); ON/OFF toggles fire their commands; opacity option changes background. |
| **RmlUi EPIC Menu** | Opens via keybind/menu; navigate folders, flip a bool option (persists after game restart), change a NUMBER springsetting option (writes the real value, not 1 — was the clobber bug), list/valuelist options step correctly. |
| **RmlUi FactoryBar** | Per-factory rows with build queues; left-click queues a unit; build progress fills; selection swap moves the queue row. Known gap: right-click queue removal NOT ported yet. |
| **RmlUi FactoryPanel** | Factory panel rows/clicks mirror chili behavior. |
| **RmlUi Crude Player List** | Player rows with status prefixes (<Dead>/<Lagging>/<AFK>), ping/CPU update per second; share-units button. Known gaps: teams show one row per team; spectators NOT listed. |
| **RmlUi Deluxe Player List** | Rows for name/status/ping/cpu render and update. |
| **RmlUi Automatic Tip Dispenser** | Tips cycle every interval and on build actions — if the box stays empty it failed (was frozen). |
| **RmlUi Clippy Comments** | With a new player account (help level high enough): speech bubbles appear at units, stay a few seconds and EXPIRE (was: stuck forever), positioned correctly (top-of-screen unit = bubble at top, not mirrored). |
| **RmlUi Attrition Counter** | Kill/loss counters and rate% update on kills (was frozen at initial values). Toggle button works. |
| **RmlUi Share** | Eco rows update; +M/+E quick-share buttons transfer resources. |
| **RmlUi Core Selector** | Comms/facs/cons/bombers buttons appear as units are built; clicking selects the unit. |
| **RmlUi Vote Display** | Start a vote (`/vote`); vote counts update; resign-vote ally logic. |
| **RmlUi Chat Console** | Chat colors, dedupe counter on repeated lines, clickable map points, autohide, ally-chat on first Enter. |
| **RmlUi Pro Console** | Chat stream + backlog toggle (F9 also toggles the debug console pane — newly wired); messages fade after ~20s + 4s fade. |
| **RmlUi Chat Bubbles** | Bubbles appear above talking units, dedupe, map-point handling. |
| **RmlUi News Ticker** | Ticker text SCROLLS continuously (was frozen); unit lost/built events appear; player-quit events report. |
| **RmlUi Music Player** | Tracks play in war/peace situations, progress bar advances, panel shows/hides per option. |
| **RmlUi Chicken Panel** | (chicken maps) "The Hive is angered!" banner shows and disappears after ~5 SECONDS (was ~83 min); anger/chicken counts update. |
| **RmlUi Nuke Warning** | (with a nuke flying) warning text visible ON SCREEN (was rendered off-screen), flashes, huge-variant centers. |
| **RmlUi Nubtron 2.0** | (singleplayer tutorial) text/blurb/portrait render (was blank); Next button visible when the step wants a click. |
| **RmlUi Commander Upgrade** | (commander upgrade games) upgrade slots list, cost/time update, selecting a slot works. |
| **RmlUi Field Factory Selector** | With a field factory: options window appears on command, build orders send, cancel works. |
| **RmlUi Map Draw Blocker** | Map drawing blocked while panel open. |

## B. Game end / rejoin / spectating

| Widget | What to check |
|---|---|
| **RmlUi EndGame Window** | At game over: caption (Victory!/Defeat!) shows, awards tab lists awards, stats tab shows the grouped bar chart, APM rows fill, TAB SWITCHING works (was frozen). `/luaui reload` after game end restores the window. |
| **RmlUi Spectator Panels** | (spectate a live game) Left/right ally panels with names, clock, incomes; win counters; flash animation. |
| **RmlUi Rejoining Progress Bar** | Rejoin a game in progress: bar advances to 100%. |
| **RmlUi Inactivity Win** | (test game, idle) inactivity warning appears at threshold and counts down. |
| **RmlUi Action Tracking Camera** | (spectate/replay) enable from Settings/Spectating; commentary window appears, drag it by the title bar, commentary updates with battle events; disabling the show_commentary option removes it. |
| **RmlUi Replay control buttons** | (watch a replay) play/pause, speed buttons with selection state, skip-pregame, progress bar. |

## C. Missions / PlanetWars (situational)

| Widget | What to check |
|---|---|
| **RmlUi Objectives** | (load a mission) objectives window toggle button shows unread marker, opens panel (was permanently closed), objective list, click-to-jump camera. |
| **RmlUi MessageBoxes ZK** | (mission) conversation messages appear/dismiss, Next/Prev paging, persistent message boxes. |
| **RmlUi Galaxy Battle Handler** | (galaxy campaign battle) outcome window shows on victory/defeat after sustain frames; reports win/loss to menu. |
| **RmlUi Rogue-K Rewards** | (rogue-K galaxy) reward selection UI, loadout reading, battle start. |
| **RmlUi PlanetWars Info** | (PW battle) planet/faction header text shows (was frozen), attacker/defender icons+names, teleport progress %, evac window appears, instruction toggles work. |
| **RmlUi AI Set Start** | (vs AI, setup phase) with setaispawns: AI team buttons visible, clicking selects a placement, placement works (was dead button). |
| **RmlUi Custom Modoptions Info** | (game with modoptions) options list and notes render. |
| **RmlUi Loading failure pop-up** | (force a load error) failure popup shows. |
| **RmlUi Space Waster** | (large team game) warnings show. |

## D2. Command panel (CRITICAL STEP STONE — verify in a dedicated session)

| Widget | What to check |
|---|---|
| **RmlUi Integral Menu** (disabled by default — enable via `/luaui enablewidget RmlUi Integral Menu`, chili twin must be disabled first) | Selecting a unit shows the Orders tab with command buttons; selecting a constructor adds Economy/Defence/Special/Units tabs; selecting a factory switches to the factory Units tab with queue row (counts + build progress bar); state buttons (On/Off, Repeat, Fire State) render with correct state icons; left-click issues the command (active command highlights); grid hotkeys (Q/W/E... on QWERTY) activate buttons; tab hotkeys switch tabs; issuing a build command returns to Orders (Construction Closes Tab); factory queue left-click inserts, alt-click moves (right-click removal is DEFERRED — not a bug). Deferred here, do not report as bugs: custom grid hotkey editor, allowclickthrough, fancySkinning variants, radar icon overlays. |

## D. Utilities / setup phase

| Widget | What to check |
|---|---|
| **RmlUi Display Keys 2** | Enable: key list VISIBLE on screen (was never shown); press keys/mouse buttons — display updates; disable hides. |
| **RmlUi Docking Demo** | Window drags by title bar with edge snapping; after drag + /luaui reload, position restored (persistence). |
| **RmlUi Keyboard Menu** | Key grid renders; tab switching highlights; (deferred: radial build menu nav). |
| **RmlUi RoI Tracker** | RoI overlay data updates. |
| **RmlUi Highlight** | Trigger a highlight ( WG.RmlUiHighlight ); pulsing alpha draws. |
| **RmlUi Cheat Sheet** | Toggle window; each row: Cheat/Godmode/Nocost/GlobalLOS/AllowFPS — clicking sends the command AND flips the checkbox (buttons were dead); state syncs when toggled from console instead. |
| **RmlUi Save Game Menu** | WG.SaveGame.CreateSaveWindow() (or the menu entry): window APPEARS (was never shown); save list fills; save/load/delete flows incl. overwrite confirm. |

## E. Cross-cutting (once per session)

1. Window resize / alt-tab: panels keep sane positions; `%`-anchored panels follow; docking-saved windows re-clamp on screen.
2. `ui_scale` config change: dp-sized text/buttons scale (this will FAIL for the px-based docking demo/replaycam windows — known, tracked).
3. `/luaui reload`: documents/models dispose and re-create without errors; layouts restore.
4. Console errors: watch infolog for `RmlUi`/data-model errors on every widget you enabled.
5. Performance: with ALL ports enabled simultaneously, check FPS vs chili baseline.
