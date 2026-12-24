# Viability: replacing Chili with RmlUi in Zero-K

Analysis branch. Findings measured against `master` @ `1adc3a6` in this fork.

## TL;DR

Viable, but **not as a drop-in replacement** — it is an incremental migration
(strangler pattern). The chili framework is deeply embedded in the game HUD
(~17k LOC of framework + 86 dependent widgets), while RmlUi support depends on
the engine build. Recommendation: keep chili running, stand up a shared RmlUi
context + RCSS theme, and port widgets one at a time, starting with a
self-contained one (e.g. `gui_chili_vote.lua`) as a proof of concept.

## Current chili footprint (measured)

| Item | Size |
|---|---|
| Chili core framework (`LuaUI/Widgets/chili/`) | 15,329 LOC, 31 control classes |
| Legacy fallback (`LuaUI/Widgets/chili_old/`) | 13,423 LOC (kept for non-RTT GPUs) |
| Loader / glue (`api_chili.lua`, `api_chili_docking.lua`, `api_chili_draw_gl4.lua`) | 1,537 LOC |
| Widgets referencing the `Chili` global | 86 of 309 |
| Widgets consuming `WG.Chili` / `WG.ChiliScreen` | 71 |
| Widgets reading `Chili.Screen` (screen layout) | 67 |
| Distinct chili control types actually used | 14 |
| Total chili mentions (123 Lua files) | 1,572 lines |

Controls in active use: `Button, Checkbox, ComboBox, Font, Grid, Image, Label,
Panel, Progressbar, ScrollPanel, StackPanel, TextBox, Trackbar, Window`.

Out of scope of this repo: Zero-K's launcher menu does **not** use chili
(`LuaIntro/` has zero chili references), so the menu stack is unaffected by a
game-side migration.

## Engine prerequisite (hard gate)

The repo already ships `LuaUI/rml_setup.lua` (RmlUi bootstrapping: shared
context, `dp_ratio`/UI scaling, cursor aliases, font loading), which gates
per-widget document-resource APIs behind
`Script.IsEngineMinVersion(2026, 6, 0)`.

- On **Recoil engine ≥ 2026.06** the `RmlUi` Lua global is available in LuaUI
  today; the setup script is already wired for it.
- If the engine Zero-K actually ships is older (or a spring-105 fork without
  `rts/Rml/SolLua`), RmlUi is not reachable from Lua at all and an **engine
  migration is a prerequisite**. Verify with `Script.IsEngineMinVersion(2026,6,0)`
  inside the running game before committing to the plan.

No game widget currently references `RmlUi` — the repo is greenfield for it.

## Mapping chili → RmlUi

| Chili control | RmlUi equivalent |
|---|---|
| Window (draggable/resizable) | RML document/dialog + drag event handlers; no free equivalent |
| Panel / StackPanel / Grid | `<div>` with flex / grid RCSS layout |
| Button | `<button>` / `input[type=button]` |
| Checkbox | `input[type=checkbox]` (native, data-bound) |
| ComboBox | `<select>` or custom dropdown |
| Progressbar | `<div>` with data-bound width |
| ScrollPanel | `overflow: auto/scroll` (native scrolling) |
| Image | `<img>` or Recoil's `<texture>` element |
| Label / TextBox | `<p>` / `input[type=text]` |
| Trackbar | custom slider element (no native range input) |
| Font (per-control) | `RmlUi.LoadFontFace` + RCSS classes |
| Skins/Themes | RCSS stylesheet rewrite |
| `api_chili_docking` (dockable windows) | no equivalent — must be re-implemented |
| `api_chili_draw_gl4` (RTT/GL4 render pass) | replaced by engine RmlGui renderer |

Architectural shift: chili is imperative (`Window:New{ parent = ...,
OnClick = ... }` with per-frame update calls); RmlUi is declarative
(data models + bindings re-render automatically). Widgets that currently push
text/child state every frame (`Update()`, `SetText`) translate naturally to
data models and are a genuine perf improvement, but it is a rewrite of every
widget's UI layer, not a port.

## Risks

1. **Input routing** — chili widgets consume `MousePress` etc. per-widget;
   RmlUi consumes input at engine level with `pointer-events` semantics.
   Coexistence of chili + RmlUi HUDs needs a z-order/input arbitration layer.
2. **Render ordering** — `gui_api_draw_after_chili.lua` and the GL4 pass
   depend on chili's draw order; RmlUi renders through the engine's RmlGui
   pipeline instead.
3. **Docking API** — `api_chili_docking.lua` has no RmlUi counterpart.
4. **Screen-layout consumers** — 67 widgets read `Chili.Screen` for anchored
   layout; each needs porting to RCSS positioning or a shim.
5. **Skins** — all chili skin/theme assets must be re-expressed in RCSS
   (decorators instead of `background-*`; only solid borders; alpha 0–255).

## Recommended path

1. **Engine gate**: confirm the shipping engine exposes `RmlUi` in LuaUI.
2. **Foundation PR**: shared-context bootstrap (extend existing
   `rml_setup.lua`), a base `.rcss` theme mirroring ZK's visual language, and
   font/cursor aliases.
3. **Pilot**: port one small, self-contained widget
   (`gui_chili_vote.lua` or `gui_chili_endgamewindow.lua`) end-to-end.
4. **Incremental migration**: port widgets in waves grouped by control-type
   needs; retire `chili_old/` first (its only reason to exist, non-RTT
   fallback, disappears once RmlUi is mandatory).
5. **Shim decision**: only consider a Chili-API-on-RmlUi shim if the 86
   widgets must keep working during a long transition; it is a large,
   leaky-abstraction effort and likely not worth it — a time-boxed coexistence
   period is cheaper.

Rough effort: foundation + pilot is days; full parity across 86 widgets plus
theme is realistically a multi-month incremental effort with chili kept alive
until the final widget moves.
