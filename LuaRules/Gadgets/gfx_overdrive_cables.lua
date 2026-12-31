-------------------------------------------------------------------------------------
-------------------------------------------------------------------------------------
-- Overdrive Cable Tree Visualization
-- Synced: maintains topology + per-edge capacity, sends Full/Delta to unsynced.
-- Unsynced: organic-tree geometry, gameframe-based grow/wither animation in shader.
-------------------------------------------------------------------------------------
-------------------------------------------------------------------------------------

function gadget:GetInfo()
	return {
		name      = "Overdrive Cable Tree",
		desc      = "Visualizes overdrive grid as cables drawn on ground texture",
		author    = "Licho",
		date      = "2026",
		license   = "GNU GPL, v2 or later",
		layer     = -3,
		enabled   = true,
	}
end

-- Pure-visualization gadget: nothing here affects simulation, so we skip the
-- synced sandbox entirely. Unsynced gadgets still receive UnitCreated /
-- UnitDestroyed / UnitGiven for ALL units regardless of LOS (unlike widgets),
-- which is what we need to keep ghost cables alive after enemy pylons leave
-- LOS. Since each client's unsynced sandbox sees the same engine state and
-- runs the same code, every client independently reaches the same topology
-- without any synced→unsynced channel.
if gadgetHandler:IsSyncedCode() then return false end

-- Forward declaration: SendAll (topology side, defined below) hands its
-- per-ally snapshot directly to OnCableTreeFull (rendering side, defined
-- much further down). Both are file-scope locals; the body assignment for
-- OnCableTreeFull happens in the rendering section.
local OnCableTreeFull

-------------------------------------------------------------------------------------
-- Topology + flow computation (was previously the synced half).
-- Reads gridNumber from unit_mex_overdrive as source of truth.
-- Periodically computes desired spanning tree edges per grid; OnCableTreeFull
-- below consumes the result directly (no sandbox crossover).
-------------------------------------------------------------------------------------

local spGetUnitPosition   = Spring.GetUnitPosition
local spGetUnitAllyTeam   = Spring.GetUnitAllyTeam
local spGetUnitDefID      = Spring.GetUnitDefID
local spGetUnitRulesParam = Spring.GetUnitRulesParam
local spGetUnitIsStunned  = Spring.GetUnitIsStunned
local spValidUnitID       = Spring.ValidUnitID
local spGetUnitResources  = Spring.GetUnitResources

-- Mirrors the "currentlyActive" check in unit_mex_overdrive.lua so we only
-- show cables for pylons actually contributing to the grid. GetUnitIsStunned
-- covers under-construction, EMP'd, and transported units.
local function IsActiveForGrid(unitID)
	if spGetUnitIsStunned(unitID) then return false end
	if spGetUnitRulesParam(unitID, "disarmed") == 1 then return false end
	if spGetUnitRulesParam(unitID, "morphDisable") == 1 then return false end
	return true
end

local max   = math.max
local floor = math.floor

-------------------------------------------------------------------------------------
-- Config
-------------------------------------------------------------------------------------

local SYNC_PERIOD       = 30    -- frames between grid sync (~1/s); also send cadence
local DEBUG_FLOW        = false -- echo per-edge capacity table on every Send (chatty)
-- Spanning-tree topology mode:
--   "euclidean"  visually-pleasing layout — every pair of pylons in the same
--                grid is a candidate edge (subject to MST_CANDIDATE_R), so
--                co-linear chains form naturally and long-range pylons don't
--                fan into stars. Cables may not match actual pylon-to-pylon
--                links the engine uses internally.
--   "realistic"  cables only between pylons whose pylon ranges actually reach
--                each other (the engine's own connectivity graph). Faithful
--                to physical wiring; can produce hub-fan stars and miss
--                trunk-sharing opportunities.
local MST_MODE          = "realistic"

local CABLE_TEXTURE = "Luarules/Images/cables/cableTexture.png"

-------------------------------------------------------------------------------------
-- Unit definitions
-------------------------------------------------------------------------------------

local pylonDefs = {}
local mexDefs = {}
local pmaxByDef = {}      -- [defID] = nameplate production for non-wind generators
local isWindgenByDef = {} -- [defID] = true (production resolved via WindMax at runtime)
local voltageByDef = {}   -- [defID] = neededlink value (counts as static Dmax)
-- Per-tick consumer set: only nodes whose def could plausibly draw current
-- get hit with Spring.GetUnitResources / overdrive_energyDrain reads each
-- ComputeMaxPotentials cycle. Pure generators (windmill, solar, fusion) and
-- range-only pylons are skipped — at 1500+ pylons that read alone took the
-- bulk of the 1Hz hitch.
local consumerByDef = {}

for i = 1, #UnitDefs do
	local udef = UnitDefs[i]
	local cp = udef.customParams
	local pylonRange = tonumber(cp.pylonrange) or 0
	if pylonRange > 0 then
		pylonDefs[i] = pylonRange
	end
	if cp.metal_extractor_mult then
		mexDefs[i] = true
	end
	local energyIncome = tonumber(cp.income_energy) or 0
	local isWind = (cp.windgen and true) or false
	if energyIncome > 0 then
		pmaxByDef[i] = energyIncome
	end
	if isWind then
		isWindgenByDef[i] = true
	end
	local nl = tonumber(cp.neededlink)
	if nl and nl > 0 then
		voltageByDef[i] = nl
	end
	-- Mex / voltage unit / anything that builds (factory, strider hub,
	-- builder commander, etc.) can draw energy on the cable.
	local hasBuildPower = (udef.buildSpeed and udef.buildSpeed > 0) or
		(udef.buildPower and udef.buildPower > 0)
	if mexDefs[i] or voltageByDef[i] or hasBuildPower then
		consumerByDef[i] = true
	end
end

-- Mex draw treated as effectively unbounded for max-potential math. Large
-- enough that min(Pmax, INF_DRAW) collapses to Pmax cleanly, small enough to
-- survive float subtraction (totalDmax - subtreeDmax) without precision loss.
local INF_DRAW = 1e9

-- WindMax is set by unit_windmill_control.lua at game start; resolve lazily.
local cachedWindMax
local function GetWindMax()
	if cachedWindMax then return cachedWindMax end
	local v = Spring.GetGameRulesParam("WindMax")
	if v then cachedWindMax = v end
	return v or 2.5
end

-------------------------------------------------------------------------------------
-- State
-------------------------------------------------------------------------------------

-- All tracked pylons per allyTeam: nodes[allyTeamID][unitID] = {x, z, range, unitDefID}
local nodes = {}

-- Reverse index: unitID -> allyTeamID, for O(1) edge->ally lookup during send
local allyOfUnit = {}

-- Edges: edges[edgeKey] = {parentID, childID, px, pz, cx, cz}
-- Visual progress (grow/wither) is unsynced-only, gameframe-driven.
local edges = {}

-- Change detection
local lastGridNum = {} -- [unitID] = gridNumber
local topologyDirty = false -- set true when SyncWithGrid actually adds or removes an edge
local alliesWithEdges = {}  -- [ally] = true if last send had edges (for empty-clear)

-- Cached MSTs per (ally, gridID): only rebuilt when membership of that grid
-- actually changes. SyncWithGrid composes the desired edge set from this cache.
local mstByGrid = {}                -- [gridKey] = { ally, gridID, edges = {ek = einfo} }

-- Grids that need a rebuild on the next SyncWithGrid call. Sync also adds
-- entries it discovers itself by diffing rules-params against lastGridNum.
local pendingGridDirty = {}         -- [gridKey] = { ally, gridID }

-- Flat unitID -> unitDefID map; saves the per-call ally scan in
-- ComputeMaxPotentials' nodeUnitDefID (which used to walk every ally's nodes
-- table per node per tick).
local nodeDefByUID = {}             -- [unitID] = unitDefID

-- Per-unit static cache: minWind (set once by unit_windmill_control at unit
-- creation, never changes thereafter). Without this, BuildMpCache re-reads
-- Spring.GetUnitRulesParam("minWind") for every windmill on every topology
-- change — at 3500 windmills that's ~3.5ms of cross-boundary calls, fired on
-- every cascade tick during destruction events. Cache on first read; drop
-- on UnitDestroyed (handled where nodeDefByUID is cleared).
local minWindByUID = {}             -- [unitID] = cached minWind value (E/s)
local function GetCachedMinWind(uid)
	local v = minWindByUID[uid]
	if v ~= nil then return v end
	v = spGetUnitRulesParam(uid, "minWind") or 0
	minWindByUID[uid] = v
	return v
end

-- Index of pylon-eligible CONSUMER units only (mexes, voltage units, builders).
-- Maintained on UnitCreated / SyncWithGrid death-sweep / UnitGiven so SendAll
-- can do a cheap O(consumers) pre-check (~50 reads at 4000 nodes) instead of
-- always running the O(N) ComputeMaxPotentials. Generators (windmills/solar/
-- fusion) never appear here; only nodes whose defs publish a non-zero draw.
local consumerNodeIndex = {}        -- [unitID] = unitDefID
local lastConsumerDcur  = {}        -- [unitID] = last-seen Dcurrent reading
local lastWindFrac      = -1        -- last-tick windFrac for change detection

local function GetCurWindFrac()
	local f = Spring.GetGameRulesParam("WindStrength") or 0
	if f < 0 then return 0 elseif f > 1 then return 1 end
	return f
end

-- Spatial-hash and candidate-cap constants. Declared early so the pylon-
-- neighbour helpers below capture them as upvalues. Re-referenced (without
-- redeclaration) by BuildGridMSTFromScratch and the incremental MST ops.
local SPATIAL_CELL       = 2000   -- cell size; 3x3 covers ~4000-elmo pairs
local MST_CANDIDATE_R    = 4000   -- hard cap on candidate-pair distance
local MST_CANDIDATE_R_SQ = MST_CANDIDATE_R * MST_CANDIDATE_R
local MST_EUCLIDEAN_MODE = MST_MODE == "euclidean"

-- Global precomputed neighbour index. The MST candidate-set for any pylon is
-- a function ONLY of (positions, ranges) of nearby same-ally pylons — all
-- static once a pylon exists. So we compute it once on UnitCreated and reuse
-- on every MST build/update.
--
-- Without this, BuildGridMSTFromScratch was rebuilding neighbour lists from
-- the spatial hash on every call: 3×3 cells × cellsize candidates × N pylons.
-- In dense scenes (4000 windmills @ 110 elmo spacing → ~325 pylons per
-- 2000-elmo cell → 3000 candidates per pylon) that's 12M iterations per
-- rebuild — the dominant cost. With cached neighbours, MST builders just
-- iterate `pylonNeighbours[uid]` (typical degree 20-50) and filter by grid
-- membership.
--
-- Bidirectional: pylonNeighbours[a][b] and pylonNeighbours[b][a] are both
-- set, both with the same distSq. Same-ally only.
local pylonNeighbours = {}          -- [uid] = { [otherUid] = distSq }

-- Per-ally spatial hash maintained alongside `nodes`. Used to find neighbour
-- candidates when a pylon is created — ONE 3×3-cell scan against the live
-- ally hash, then bidirectional add. Subsequent MST work consumes
-- pylonNeighbours directly without ever touching the hash.
local pylonSpatialHash = {}         -- [allyID] = { [cellKey] = { uid1, ... } }

local function PylonCellKey(x, z)
	return floor(x / SPATIAL_CELL) * 100000 + floor(z / SPATIAL_CELL)
end

local function PylonAddSpatial(allyID, uid, x, z)
	local hash = pylonSpatialHash[allyID]
	if not hash then hash = {}; pylonSpatialHash[allyID] = hash end
	local ck = PylonCellKey(x, z)
	local cell = hash[ck]
	if not cell then cell = {}; hash[ck] = cell end
	cell[#cell + 1] = uid
end

local function PylonRemoveSpatial(allyID, uid, x, z)
	local hash = pylonSpatialHash[allyID]
	if not hash then return end
	local cell = hash[PylonCellKey(x, z)]
	if not cell then return end
	for i = 1, #cell do
		if cell[i] == uid then
			cell[i] = cell[#cell]
			cell[#cell] = nil
			return
		end
	end
end

-- Walk the 3×3 spatial-hash neighbourhood of `uid`'s ally; for every other
-- pylon within candidate cap, write a bidirectional pylonNeighbours entry.
local function PylonBuildNeighbours(allyID, uid)
	local allyNodes = nodes[allyID]
	if not allyNodes then return end
	local node = allyNodes[uid]
	if not node then return end
	local hash = pylonSpatialHash[allyID]
	if not hash then return end
	local nb = pylonNeighbours[uid]
	if not nb then nb = {}; pylonNeighbours[uid] = nb end
	local px, pz, pr = node.x, node.z, node.range
	local cx = floor(px / SPATIAL_CELL)
	local cz = floor(pz / SPATIAL_CELL)
	local euclidean = MST_EUCLIDEAN_MODE
	local rSq = MST_CANDIDATE_R_SQ
	for dcx = -1, 1 do
		for dcz = -1, 1 do
			local cell = hash[(cx + dcx) * 100000 + (cz + dcz)]
			if cell then
				for ci = 1, #cell do
					local j = cell[ci]
					if j ~= uid then
						local jnode = allyNodes[j]
						if jnode then
							local dx = px - jnode.x
							local dz = pz - jnode.z
							local distSq = dx * dx + dz * dz
							local cap = euclidean and rSq
								or ((pr + jnode.range) * (pr + jnode.range))
							if distSq < cap then
								nb[j] = distSq
								local other = pylonNeighbours[j]
								if not other then other = {}; pylonNeighbours[j] = other end
								other[uid] = distSq
							end
						end
					end
				end
			end
		end
	end
end

local function PylonClearNeighbours(uid)
	local nb = pylonNeighbours[uid]
	if not nb then return end
	for n in pairs(nb) do
		local other = pylonNeighbours[n]
		if other then other[uid] = nil end
	end
	pylonNeighbours[uid] = nil
end

-- mpCache: topology-stable cache used by ComputeMaxPotentials. Adjacency,
-- DFS visit order, parentInTree, per-component root, and *static* per-subtree
-- aggregates (Pmax, Dmax, plus wind-decomposed terms) are computed once per
-- topology and reused every tick. Per-tick the only work is: re-fetch live
-- draw rules-params, post-order accumulate subDcur, compute subPcur via the
-- wind formula, run min-cut math.
local mpCache = {
	valid = false,
}

do
	local allyTeamList = Spring.GetAllyTeamList()
	for i = 1, #allyTeamList do
		nodes[allyTeamList[i]] = {}
	end
end

-- Detail level — three states, persisted under OverdriveCableDetail:
--   0 = off    (no cables drawn at all; clears geometry)
--   1 = noflow (static lines; skips per-tick flow reads + FS bubble pass)
--   2 = full   (default: animated bubbles, per-tick flow updates)
-- The two derived flags (cableEnabled / cableFlowMode) drive existing code
-- paths unchanged; only the chat command + widget settings menu speak in
-- terms of the unified detail level.
local DETAIL_OFF, DETAIL_NOFLOW, DETAIL_FULL = 0, 1, 2

local function readDetailFromConfig()
	local v = Spring.GetConfigInt("OverdriveCableDetail", DETAIL_FULL) or DETAIL_FULL
	if v < DETAIL_OFF or v > DETAIL_FULL then v = DETAIL_FULL end
	return v
end
local cableDetail = readDetailFromConfig()

-- Runtime toggles, driven by the /cabletree chat command (see CableTreeCmd).
local cableEnabled  = cableDetail ~= DETAIL_OFF
local cablePerf     = false
local cableFlowMode = cableDetail == DETAIL_FULL
-- Ghost rendering toggle. When on: GS samples LOS at each cable segment and
-- atomicOr's bits into the per-edge coverage SSBO; FS gates the ghost branch
-- on those bits; a separate ghost VBO carries orphaned enemy edges as a
-- translucent overlay. When off: every code path short-circuits, restoring
-- pre-ghosts perf for live-only rendering.
local cableGhosts = (Spring.GetConfigInt("OverdriveCableGhosts", 1) or 1) ~= 0

-- Forward-declared ghost state. The actual table lives further down with the
-- rest of the orphaned-enemy snapshotting code, but CableTreeCmd (defined
-- above that block at line ~1879) needs to clear ghostEdges + flip
-- ghostNeedsRebuild when the user toggles ghosts off. Declaring `local` only
-- at the later definition site would shadow these as globals from the
-- function's POV — which is what caused the
-- "bad argument #1 to '(for generator)' (table expected, got nil)" errors
-- in callin=GotChatMsg when toggling /cabletree ghosts off.
local ghostEdges = {}
local ghostNeedsRebuild = false

-- ---------------------------------------------------------------------------
-- Per-edge coverage SSBO
-- ---------------------------------------------------------------------------
-- Each cable owns one slot in `coverageSSBO`. The GS atomicOr's bit `i`
-- whenever segment `i` is currently in LOS during the live pass; for ghost
-- edges it atomicAnd's the bit off when the player re-scouts. The slot index
-- is allocated per-edgeKey and freed when the edge has no live presence and
-- the cleanup pass confirms the area is empty.
--
-- Slot numbering is decoupled from edge identity (which is `EdgeKey =
-- min(uidA,uidB):max(uidA,uidB)`, persistent across topology rerouting):
-- the unitID-pair stays the same logical cable, and slotByKey maps that
-- string to a small numeric SSBO index suitable for shader array lookup.
--
-- Layout note: Spring's VBO API requires vec4-aligned attributes for SSBO
-- definition. We declare a single 4-float column and only use .x as the
-- coverage uint (re-interpreted via uvec4 in the shader). The remaining 3
-- floats per slot are unused — total cost ~64KB at COVERAGE_MAX_SLOTS=4096,
-- still trivial.
local COVERAGE_MAX_SLOTS = 4096
local coverageSSBO       -- gl.GetVBO(GL.SHADER_STORAGE_BUFFER); allocated in Initialize
local slotByKey      = {}    -- edgeKey -> slot
local freeSlots      = {}    -- stack of recycled slot IDs
local nextSlot       = 0     -- next never-allocated slot

local function AllocSlot(edgeKey)
	local s = slotByKey[edgeKey]
	if s then return s end
	local n = #freeSlots
	if n > 0 then
		s = freeSlots[n]; freeSlots[n] = nil
	else
		if nextSlot >= COVERAGE_MAX_SLOTS then return nil end
		s = nextSlot
		nextSlot = nextSlot + 1
	end
	slotByKey[edgeKey] = s
	-- Recycled slots get zeroed at FreeSlot time, so AllocSlot doesn't need
	-- to upload here. Initial allocation works too because the SSBO is
	-- zero-initialised at gadget:Initialize.
	return s
end

local function FreeSlot(edgeKey)
	local s = slotByKey[edgeKey]
	if not s then return end
	slotByKey[edgeKey] = nil
	freeSlots[#freeSlots + 1] = s
	-- Wipe the slot before it can be re-handed-out to a different edge.
	-- Upload one vec4 of zeros at element offset s. Spring's Upload signature:
	-- (data, attribIdx, elemOffset, luaStart, luaFinish). attribIdx=nil =
	-- "all attribs" (we have one), elemOffset=s.
	if coverageSSBO then
		coverageSSBO:Upload({0, 0, 0, 0}, nil, s, 1, 4)
	end
end

-- Per-tick perf stats. Filled by SyncWithGrid / ComputeMaxPotentials /
-- SendAll only when cablePerf is on; RunSyncTick reads them and emits one
-- summary line per tick. Module-scope for zero-cost write paths when perf
-- is off (the writers gate on cablePerf themselves).
local perfStats = {
	dropMs = 0, refreshMs = 0, mstMs = 0, mstRebuilds = 0, mstIncrements = 0,
	composeMs = 0, diffMs = 0,
	mpBuildMs = 0, mpComputeMs = 0,
	binMs = 0, dispatchMs = 0,
	skipped = 0,
	-- Slowest single MST rebuild this tick: ms, member count, and a
	-- breakdown of what the heap-Prim spent its time on.
	worstRebuildMs = 0, worstRebuildN = 0,
	worstRebuildHashMs = 0, worstRebuildNeighMs = 0, worstRebuildPrimMs = 0,
	-- Slowest single incremental this tick: ms, members removed/added.
	worstIncrMs = 0, worstIncrRem = 0, worstIncrAdd = 0,
}

-- Last-sent snapshot of per-edge (flow, eff) so SendAll can short-circuit
-- when nothing meaningfully changed. Quiet ticks (settled grid, no draw
-- spikes) become near-zero on the topology side.
local lastSentFlow = {}   -- [edgeKey] = flow (E/s)
-- A send is forced if max relative flow change exceeds this. The threshold is
-- loose because visual-flow only needs ballpark accuracy: bubble speed ∝
-- sqrt(flow), so a 10% flow change is ~5% bubble-speed change — well below
-- perception. Eff changes alone do NOT force a send; the eff hue refreshes on
-- the FORCE_SEND_TICKS cadence below.
local FLOW_REL_EPSILON = 0.10
local FLOW_ABS_EPSILON = 0.5    -- E/s, for tiny flows where relative is noisy
-- Force a refresh at least this often even when stable, so slow-moving state
-- (eff hue, small flow drift under the epsilons) still reaches the renderer.
local FORCE_SEND_TICKS = 5      -- ~5 seconds at SYNC_PERIOD=30 / 30fps
local ticksSinceSend   = 0

-------------------------------------------------------------------------------------
-- Helpers
-------------------------------------------------------------------------------------

local function EdgeKey(id1, id2)
	if id1 < id2 then return id1 .. ":" .. id2
	else return id2 .. ":" .. id1 end
end

local function GridKey(allyTeamID, gridID)
	return allyTeamID .. ":" .. gridID
end

-- Track per-tick membership changes per grid. SyncWithGrid then applies them
-- incrementally on top of the cached MST instead of rebuilding the whole grid
-- from scratch — Prim's full rebuild on a 4000-node grid is ~800ms; the
-- incremental path stays in the local-neighborhood of the affected nodes.
--
-- pendingGridDirty[gk] = { ally, gridID, adds = { uid1, uid2, ... }, removes = { uid1, ... } }
-- The same uid never appears in both adds and removes for the same grid in
-- a single tick (membership flip is observed once in step 2 of SyncWithGrid).
local function GetPendingEntry(ally, gridID)
	if not gridID or gridID <= 0 or not ally then return nil end
	local gk = GridKey(ally, gridID)
	local entry = pendingGridDirty[gk]
	if not entry then
		entry = { ally = ally, gridID = gridID, adds = {}, removes = {} }
		pendingGridDirty[gk] = entry
	end
	return entry
end

local function MarkGridAdd(ally, gridID, uid)
	local entry = GetPendingEntry(ally, gridID)
	if entry then entry.adds[#entry.adds + 1] = uid end
end

local function MarkGridRemove(ally, gridID, uid)
	local entry = GetPendingEntry(ally, gridID)
	if entry then entry.removes[#entry.removes + 1] = uid end
end

-- Stable nameplate production: solar/fusion/sing fixed; windgen = current WindMax.
local function GetNodePmax(unitDefID)
	if isWindgenByDef[unitDefID] then return GetWindMax() end
	return pmaxByDef[unitDefID] or 0
end

-- Static draw: mex = effectively infinite (any flow saturates it),
-- voltage units contribute their neededlink threshold.
local function GetNodeDmax(unitID, unitDefID)
	if mexDefs[unitDefID] then
		return spGetUnitRulesParam(unitID, "max_energy_drain") or INF_DRAW
	end
	return voltageByDef[unitDefID] or 0
end

-- Current real draw. Mexes consume via the overdrive system, which the
-- mex_overdrive gadget reports per-unit as "overdrive_energyDrain". Every
-- *other* pylon-tracked unit (strider hubs building units, factories,
-- firing turrets, charging weapons, …) reports its live consumption via
-- Spring.GetUnitResources().energyUse — so that's the right quantity to
-- treat as cable draw at the consumer end.
--
-- The two are mutually exclusive: mexes don't have direct energyUse for the
-- OD spend (the mex_overdrive gadget allocates from the team pool, not via
-- the mex's own use), and non-mex consumers don't have an
-- "overdrive_energyDrain" rules-param.
local function GetNodeDcurrent(unitID, unitDefID)
	if mexDefs[unitDefID] then
		return spGetUnitRulesParam(unitID, "overdrive_energyDrain") or 0
	end
	local _, _, _, eUse = spGetUnitResources(unitID)
	return eUse or 0
end

-------------------------------------------------------------------------------------
-- Per-grid MST. The MST cache is *incremental*: when a single pylon joins/
-- leaves a grid we patch the local neighbourhood instead of rebuilding the
-- whole tree (Prim's full rebuild on a 4000-node grid is ~800ms; an
-- incremental remove-and-reconnect of one node is ~ms).
--
-- Algorithm:
--  - Add: cheapest cross-edge from new node to current tree (Prim cut prop).
--  - Remove: cut all incident tree edges, identify the resulting components,
--            Borůvka-merge them back via cheapest cross-edges (using the
--            spatial hash so each merge is local-neighborhood-bounded).
--  - From scratch (new grid): Prim's expanding from the highest-production
--    seed; same code path as a "single batch add" into an empty MST.
--
-- Spatial hashing gates candidate pairs to a generous radius so even huge
-- grids stay sub-quadratic; cell size is set so any realistic MST edge
-- falls within a 3x3 cell neighbourhood.
--
-- mstByGrid[gk] = { ally, gridID, members = {[uid]=true}, edges = {[ek]=einfo}, adj = {[uid]={[neighbor]=true}} }
-- `adj` is the persistent undirected adjacency derived from `edges`, kept up
-- to date by MstAddEdge / MstRemoveEdge so incremental ops don't have to
-- rebuild it per call.
-------------------------------------------------------------------------------------

-- (SPATIAL_CELL / MST_CANDIDATE_R_SQ / MST_EUCLIDEAN_MODE are declared near
-- the top of the file so the pylon-neighbour helpers can see them as upvalues.)

-- Build a spatial hash over EVERY pylon in an ally team (not just the ones
-- in a particular grid). Reused across all dirty grids of that ally inside
-- a single SyncWithGrid call. cells[ck] = {uid, ...}, allyNodes[uid] = node.
local function BuildAllySpatialHash(allyTeamID)
	local cells = {}
	local allyNodes = nodes[allyTeamID]
	if not allyNodes then return cells, nil end
	for uid, node in pairs(allyNodes) do
		local cx = floor(node.x / SPATIAL_CELL)
		local cz = floor(node.z / SPATIAL_CELL)
		local ck = cx * 100000 + cz
		local cell = cells[ck]
		if not cell then cell = {}; cells[ck] = cell end
		cell[#cell + 1] = uid
	end
	return cells, allyNodes
end

-- Distance² between two pylons; returns nil if the pair exceeds the candidate
-- cap (so the caller treats them as non-candidates).
local function CandidateDistSq(p, o)
	local dx = p.x - o.x
	local dz = p.z - o.z
	local distSq = dx * dx + dz * dz
	local cap = MST_EUCLIDEAN_MODE and MST_CANDIDATE_R_SQ
		or ((p.range + o.range) * (p.range + o.range))
	if distSq >= cap then return nil end
	return distSq
end

-- Edge add/remove primitives that keep `mst.edges` and `mst.adj` in lock-step.
local function MstAddEdge(mst, fromUid, toUid, einfo)
	mst.edges[EdgeKey(fromUid, toUid)] = einfo
	local af = mst.adj[fromUid]; if not af then af = {}; mst.adj[fromUid] = af end
	local at = mst.adj[toUid];   if not at then at = {}; mst.adj[toUid]   = at end
	af[toUid] = true
	at[fromUid] = true
end

local function MstRemoveEdge(mst, fromUid, toUid)
	mst.edges[EdgeKey(fromUid, toUid)] = nil
	local af = mst.adj[fromUid]; if af then af[toUid] = nil; if not next(af) then mst.adj[fromUid] = nil end end
	local at = mst.adj[toUid];   if at then at[fromUid] = nil; if not next(at) then mst.adj[toUid]   = nil end end
end

-- Mint a fresh edge info record (the einfo shape that downstream consumers expect).
local function MakeEdgeInfo(fromUid, toUid, allyNodes)
	local p1 = allyNodes[fromUid]
	local p2 = allyNodes[toUid]
	return {
		parentID = fromUid, childID = toUid,
		px = p1.x, pz = p1.z, cx = p2.x, cz = p2.z,
	}
end

-- Spatial-hash neighbour iteration: walks the 3×3 cell block around `uid`
-- and invokes `cb(j, distSq)` for every other pylon within candidate cap.
local function ForEachCandidate(uid, allyNodes, cells, cb)
	local p = allyNodes[uid]
	if not p then return end
	local cx = floor(p.x / SPATIAL_CELL)
	local cz = floor(p.z / SPATIAL_CELL)
	for dcx = -1, 1 do
		for dcz = -1, 1 do
			local ck = (cx + dcx) * 100000 + (cz + dcz)
			local cell = cells[ck]
			if cell then
				for ci = 1, #cell do
					local j = cell[ci]
					if j ~= uid then
						local o = allyNodes[j]
						if o then
							local distSq = CandidateDistSq(p, o)
							if distSq then cb(j, distSq) end
						end
					end
				end
			end
		end
	end
end

-- Add a batch of new nodes to the MST via Prim's expansion. The current
-- members form the starting "tree"; pending adds are attached one at a
-- time by cheapest cross-edge. With existing tree as the frontier, this is
-- Prim correct for the merged member set (Cut Property: the cheapest edge
-- crossing any cut is in some MST, so picking cheapest pending↔tree at each
-- step yields an MST).
local function MstAddNodes(mst, addUids, allyNodes, cells)
	if not allyNodes then return end

	local pending = {}    -- [uid] = true
	local toAddCount = 0
	for i = 1, #addUids do
		local uid = addUids[i]
		if not mst.members[uid] and allyNodes[uid] then
			pending[uid] = true
			toAddCount = toAddCount + 1
		end
	end
	if toAddCount == 0 then return end

	-- bestEdge[uid] = { distSq, fromUid } — uid is pending, fromUid is in tree.
	local bestEdge = {}
	-- Seed bestEdge for each pending against current members.
	-- For each pending uid, walk its 3×3 cells and check existing members.
	-- (If tree is currently empty, no seeding happens; we'll bootstrap below.)
	if next(mst.members) then
		for uid in pairs(pending) do
			ForEachCandidate(uid, allyNodes, cells, function(j, distSq)
				if mst.members[j] then
					local cur = bestEdge[uid]
					if not cur or distSq < cur.distSq then
						bestEdge[uid] = { distSq = distSq, fromUid = j }
					end
				end
			end)
		end
	end

	-- Prim expansion loop.
	while toAddCount > 0 do
		-- Pick cheapest pending uid that has a candidate edge.
		local pickUid, pickDistSq = nil, math.huge
		for uid in pairs(pending) do
			local be = bestEdge[uid]
			if be and be.distSq < pickDistSq then
				pickUid, pickDistSq = uid, be.distSq
			end
		end

		if not pickUid then
			-- No reachable pending. Either tree is empty (bootstrap) OR the
			-- remaining pending are unreachable from the tree. In both cases
			-- seed an arbitrary pending as a new member without an edge; the
			-- next iterations will discover edges to it from the rest of the
			-- pending pool via ForEachCandidate's neighbour update below.
			local seed = next(pending)
			mst.members[seed] = true
			pending[seed] = nil
			bestEdge[seed] = nil
			toAddCount = toAddCount - 1

			ForEachCandidate(seed, allyNodes, cells, function(j, distSq)
				if pending[j] then
					local cur = bestEdge[j]
					if not cur or distSq < cur.distSq then
						bestEdge[j] = { distSq = distSq, fromUid = seed }
					end
				end
			end)
		else
			local fromUid = bestEdge[pickUid].fromUid
			mst.members[pickUid] = true
			pending[pickUid] = nil
			bestEdge[pickUid] = nil
			toAddCount = toAddCount - 1
			MstAddEdge(mst, fromUid, pickUid, MakeEdgeInfo(fromUid, pickUid, allyNodes))

			-- Update bestEdge for any pending node whose nearest tree member
			-- might now be the just-added pickUid.
			ForEachCandidate(pickUid, allyNodes, cells, function(j, distSq)
				if pending[j] then
					local cur = bestEdge[j]
					if not cur or distSq < cur.distSq then
						bestEdge[j] = { distSq = distSq, fromUid = pickUid }
					end
				end
			end)
		end
	end
end

-- Remove a batch of nodes from the MST. Cut all incident edges, then
-- identify the components left behind by BFS over `mst.adj` (seeded by
-- the surviving neighbours of the removed nodes). Reconnect components
-- pairwise by cheapest cross-edge until all collapse back into one.
local function MstRemoveNodes(mst, removeUids, allyNodes, cells)
	-- Snapshot the set of removed uids and their surviving neighbours.
	local removedSet = {}
	local seeds = {}
	for i = 1, #removeUids do
		local uid = removeUids[i]
		if mst.members[uid] then
			removedSet[uid] = true
			local nb = mst.adj[uid]
			if nb then
				for n in pairs(nb) do seeds[n] = true end
			end
		end
	end
	if not next(removedSet) then return end
	-- A removed node's neighbours might also be in removedSet; filter them.
	for uid in pairs(removedSet) do seeds[uid] = nil end

	-- Cut all edges incident to any removed uid, then drop the removed members.
	for uid in pairs(removedSet) do
		local nb = mst.adj[uid]
		if nb then
			local toCut = {}
			for n in pairs(nb) do toCut[#toCut + 1] = n end
			for k = 1, #toCut do
				MstRemoveEdge(mst, uid, toCut[k])
			end
		end
		mst.members[uid] = nil
	end

	if not next(seeds) then return end  -- nothing to reconnect (all removed leaves)

	-- Identify components remaining in the cut graph by BFS over mst.adj
	-- seeded at each surviving neighbour of a removed node.
	local componentOf = {}
	local components = {}    -- [seedUid] = { [memberUid] = true }
	local compIds = {}
	for seed in pairs(seeds) do
		if not componentOf[seed] then
			local mem = { [seed] = true }
			componentOf[seed] = seed
			local stack = { seed }
			while #stack > 0 do
				local u = stack[#stack]; stack[#stack] = nil
				local nb = mst.adj[u]
				if nb then
					for n in pairs(nb) do
						if not mem[n] then
							mem[n] = true
							componentOf[n] = seed
							stack[#stack + 1] = n
						end
					end
				end
			end
			components[seed] = mem
			compIds[#compIds + 1] = seed
		end
	end

	if #compIds <= 1 then return end  -- all neighbours converged into one component

	-- Borůvka reconnect: find the globally cheapest cross-edge between any
	-- two components, add it, merge, repeat until one component remains.
	while #compIds > 1 do
		local bestDistSq = math.huge
		local bestFrom, bestTo, bestFromComp, bestToComp = nil, nil, nil, nil
		for ci = 1, #compIds do
			local cid = compIds[ci]
			local mem = components[cid]
			for uid in pairs(mem) do
				ForEachCandidate(uid, allyNodes, cells, function(j, distSq)
					local jcid = componentOf[j]
					if jcid and jcid ~= cid and distSq < bestDistSq then
						bestDistSq = distSq
						bestFrom, bestTo = uid, j
						bestFromComp, bestToComp = cid, jcid
					end
				end)
			end
		end
		if not bestFrom then break end  -- truly disconnected (engine should split gridID first)

		MstAddEdge(mst, bestFrom, bestTo, MakeEdgeInfo(bestFrom, bestTo, allyNodes))

		-- Merge components: union toComp into fromComp.
		local fc = components[bestFromComp]
		local tc = components[bestToComp]
		for u in pairs(tc) do
			fc[u] = true
			componentOf[u] = bestFromComp
		end
		components[bestToComp] = nil
		for i = 1, #compIds do
			if compIds[i] == bestToComp then
				table.remove(compIds, i)
				break
			end
		end
	end
end

-- Mint a fresh, empty MST record for a grid.
local function MakeEmptyMst(allyTeamID, gridID)
	return {
		ally = allyTeamID, gridID = gridID,
		members = {}, edges = {}, adj = {},
	}
end

-- From-scratch build for grids with no cached MST. Uses inline Prim's over
-- a per-grid spatial hash (the same algorithm as the original BuildGridMST
-- before incremental was introduced); fast at large N because the inner
-- loops avoid closures and table lookups stay tight. MstAddNodes is reserved
-- for SMALL incremental add batches into an existing tree where the closure
-- overhead is negligible relative to the savings vs full rebuild.
local function BuildGridMSTFromScratch(allyTeamID, gridID, allyNodes, allyCells)
	local perf = cablePerf
	local tStart = perf and Spring.GetTimer()
	local mst = MakeEmptyMst(allyTeamID, gridID)
	if not allyNodes then return mst end

	-- Collect this grid's pylons + per-pylon positions in arrays.
	local px, pz, puid = {}, {}, {}
	for uid, node in pairs(allyNodes) do
		if lastGridNum[uid] == gridID then
			local idx = #puid + 1
			puid[idx] = uid
			px[idx] = node.x
			pz[idx] = node.z
		end
	end
	local n = #puid
	if n == 0 then return mst end
	-- Single-member grid: just register the lone pylon, no edges.
	if n == 1 then mst.members[puid[1]] = true; return mst end

	-- (No per-grid spatial hash needed — pylonNeighbours is the precomputed
	-- bidirectional global neighbour index, maintained on UnitCreated.)
	local tHash = perf and Spring.GetTimer()

	-- Per-pylon neighbour list (indices into px/pz/etc) sourced from the
	-- global pylonNeighbours cache, filtered down to pylons in this grid.
	-- Replaces an O(N × cellsize) spatial-hash scan with O(sum of degrees).
	local uidToIdx = {}
	for i = 1, n do uidToIdx[puid[i]] = i end
	local neighbors = {}
	for i = 1, n do
		local nlist = {}
		local nb = pylonNeighbours[puid[i]]
		if nb then
			for nuid in pairs(nb) do
				local idx = uidToIdx[nuid]
				if idx then nlist[#nlist + 1] = idx end
			end
		end
		neighbors[i] = nlist
	end
	local tNeigh = perf and Spring.GetTimer()

	-- Pick highest-Pmax pylon as the seed (stable across wind/load).
	local bestRoot = 1
	local bestProd = -1
	for i = 1, n do
		local prod = GetNodePmax(allyNodes[puid[i]].unitDefID)
		if prod > bestProd then bestProd = prod; bestRoot = i end
	end

	-- Prim with a binary min-heap on the frontier. The previous version did
	-- a linear scan over `bestEdge` per pick → O(N²) overall, which dominated
	-- runtime once N ≳ 1000. The heap pushes each frontier-update in O(log N)
	-- and the pick is O(log N), making the whole MST construction O(E log V).
	-- We use lazy invalidation: when we update a node's bestEdge to a cheaper
	-- distance, we just push a new heap entry; older entries get skipped on
	-- pop because they no longer match `bestEdge[pickJ].distSq`.
	-- Heap is a flat array: entries are integer-packed `distSq * MAX_N + idx`
	-- to avoid per-entry table allocation. (Lua sin sin sin: math, not tables.)
	local inTree = { [bestRoot] = true }
	mst.members[puid[bestRoot]] = true
	local treeSize = 1
	local bestEdge = {}    -- [idx] = { distSq, fromIdx }
	local heapD = {}       -- distSq values; heap[1..#] is the heap
	local heapI = {}       -- frontier idx, parallel array to heapD
	local heapN = 0

	local function heapPush(d, i)
		heapN = heapN + 1
		heapD[heapN] = d
		heapI[heapN] = i
		local ci = heapN
		while ci > 1 do
			local p = floor(ci / 2)
			if heapD[p] > heapD[ci] then
				heapD[ci], heapD[p] = heapD[p], heapD[ci]
				heapI[ci], heapI[p] = heapI[p], heapI[ci]
				ci = p
			else
				break
			end
		end
	end

	local function heapPop()
		if heapN == 0 then return nil, nil end
		local d, i = heapD[1], heapI[1]
		heapD[1], heapI[1] = heapD[heapN], heapI[heapN]
		heapD[heapN], heapI[heapN] = nil, nil
		heapN = heapN - 1
		local ci = 1
		while true do
			local l = ci * 2
			local r = l + 1
			local s = ci
			if l <= heapN and heapD[l] < heapD[s] then s = l end
			if r <= heapN and heapD[r] < heapD[s] then s = r end
			if s == ci then break end
			heapD[ci], heapD[s] = heapD[s], heapD[ci]
			heapI[ci], heapI[s] = heapI[s], heapI[ci]
			ci = s
		end
		return d, i
	end

	do
		local pxi, pzi = px[bestRoot], pz[bestRoot]
		for _, j in ipairs(neighbors[bestRoot]) do
			local dx = pxi - px[j]
			local dz = pzi - pz[j]
			local distSq = dx * dx + dz * dz
			bestEdge[j] = { distSq = distSq, from = bestRoot }
			heapPush(distSq, j)
		end
	end

	while treeSize < n do
		-- Pop cheapest; skip stale entries (already in tree, or superseded
		-- by a cheaper bestEdge update since this entry was pushed).
		local pickD, pickJ
		while true do
			pickD, pickJ = heapPop()
			if not pickJ then break end
			local be = bestEdge[pickJ]
			if be and not inTree[pickJ] and be.distSq == pickD then break end
		end
		if not pickJ then break end
		inTree[pickJ] = true
		treeSize = treeSize + 1
		local fromIdx = bestEdge[pickJ].from
		bestEdge[pickJ] = nil

		local fromUid, toUid = puid[fromIdx], puid[pickJ]
		mst.members[toUid] = true
		MstAddEdge(mst, fromUid, toUid, {
			parentID = fromUid, childID = toUid,
			px = px[fromIdx], pz = pz[fromIdx],
			cx = px[pickJ],   cz = pz[pickJ],
		})

		local pxj, pzj = px[pickJ], pz[pickJ]
		for _, k in ipairs(neighbors[pickJ]) do
			if not inTree[k] then
				local dx = pxj - px[k]
				local dz = pzj - pz[k]
				local distSq = dx * dx + dz * dz
				local cur = bestEdge[k]
				if not cur or distSq < cur.distSq then
					bestEdge[k] = { distSq = distSq, from = pickJ }
					-- Push the new (cheaper) entry; the old heap slot for k
					-- will be skipped on pop because its stored distSq won't
					-- match bestEdge[k].distSq anymore (lazy invalidation).
					heapPush(distSq, k)
				end
			end
		end
	end

	if perf then
		local tEnd = Spring.GetTimer()
		local totalMs  = Spring.DiffTimers(tEnd, tStart) * 1000
		if totalMs > perfStats.worstRebuildMs then
			perfStats.worstRebuildMs    = totalMs
			perfStats.worstRebuildN     = n
			perfStats.worstRebuildHashMs  = Spring.DiffTimers(tHash, tStart) * 1000
			perfStats.worstRebuildNeighMs = Spring.DiffTimers(tNeigh, tHash) * 1000
			perfStats.worstRebuildPrimMs  = Spring.DiffTimers(tEnd, tNeigh) * 1000
		end
	end

	return mst
end

-------------------------------------------------------------------------------------
-- Grid sync: snapshot every pylon's current gridNumber, rebuild every grid in
-- the snapshot, diff resulting edge set against `edges` so survivors keep
-- their stable identity (and unsynced animation state) while drops/adds flip
-- topologyDirty. Stateless w.r.t. previous gridIDs — robust against gridID
-- reuse, merges, splits, and rules-param resets we can't observe.
-------------------------------------------------------------------------------------

local function SyncWithGrid()
	local perf = cablePerf
	local t0 = perf and Spring.GetTimer()

	-- 1) Drop dead units; mark their last-known grid as losing the dying uid.
	for allyTeamID, allyNodes in pairs(nodes) do
		local toRemove
		for unitID, _ in pairs(allyNodes) do
			if not spValidUnitID(unitID) then
				toRemove = toRemove or {}
				toRemove[#toRemove + 1] = unitID
			end
		end
		if toRemove then
			for i = 1, #toRemove do
				local uid = toRemove[i]
				local node = allyNodes[uid]
				if node then
					PylonRemoveSpatial(allyTeamID, uid, node.x, node.z)
				end
				PylonClearNeighbours(uid)
				MarkGridRemove(allyTeamID, lastGridNum[uid], uid)
				allyNodes[uid] = nil
				lastGridNum[uid] = nil
				allyOfUnit[uid] = nil
				nodeDefByUID[uid] = nil
				consumerNodeIndex[uid] = nil
				lastConsumerDcur[uid] = nil
				minWindByUID[uid] = nil
			end
		end
	end
	local t1 = perf and Spring.GetTimer()

	-- 2) Refresh lastGridNum from rules-params and detect membership changes.
	--    Any pylon whose effective gridID flipped is "removed" from the old
	--    grid AND "added" to the new grid (gridID 0 = inactive, no-op).
	--    Track each migrating uid's source gridID so step 2.5 can transfer
	--    the cached MST when a grid is just being renumbered (engine
	--    reassigns gridIDs on topology shifts → 1000s of pylons going
	--    gridA→gridB in one tick → without rename detection we'd full-
	--    rebuild gridB from scratch).
	local unitFromGrid = {}    -- [uid] = oldG (only for uids that flipped to a non-zero newG)
	for allyTeamID, allyNodes in pairs(nodes) do
		for unitID, _ in pairs(allyNodes) do
			local newG = (IsActiveForGrid(unitID) and (spGetUnitRulesParam(unitID, "gridNumber") or 0)) or 0
			local oldG = lastGridNum[unitID]
			if oldG ~= newG then
				if oldG and oldG > 0 then MarkGridRemove(allyTeamID, oldG, unitID) end
				if newG > 0 then MarkGridAdd(allyTeamID, newG, unitID) end
				lastGridNum[unitID] = newG
				if oldG and oldG > 0 and newG > 0 then
					unitFromGrid[unitID] = oldG
				end
			end
		end
	end

	-- 2.5) MST transfer when a new grid's add-set substantially overlaps an
	--      existing cached MST's members (i.e. the engine just renumbered
	--      most of the grid). Transfer the cache under the new key, then
	--      derive minimal "effective" remove/add lists so the post-transfer
	--      tree converges on the actual new membership in O(diff) instead
	--      of O(N).
	local renames = 0
	for newGk, newInfo in pairs(pendingGridDirty) do
		if not mstByGrid[newGk] and #newInfo.adds > 0 then
			-- Look up source grid via the migration record of any add.
			local sampleUid = newInfo.adds[1]
			local sourceOldG = unitFromGrid[sampleUid]
			if sourceOldG then
				local oldGk = GridKey(newInfo.ally, sourceOldG)
				local oldMst = mstByGrid[oldGk]
				if oldMst then
					-- Count overlap between new adds and old MST members.
					local addsSet = {}
					for _, u in ipairs(newInfo.adds) do addsSet[u] = true end
					local oldMemCount = 0
					local kept = 0
					for u in pairs(oldMst.members) do
						oldMemCount = oldMemCount + 1
						if addsSet[u] then kept = kept + 1 end
					end
					-- Worth transferring only if this is a near-rename (≥75%
					-- retained AND ≤200 cleanup removes). For split scenarios
					-- (e.g. grid cut in half) the cleanup-remove cost on the
					-- larger side dominates; full Prim from scratch on each
					-- piece is cheaper than transfer-then-prune-half.
					local needRemove = oldMemCount - kept
					if oldMemCount > 0 and kept * 4 >= oldMemCount * 3 and needRemove <= 200 then
						oldMst.gridID = newInfo.gridID
						mstByGrid[newGk] = oldMst
						mstByGrid[oldGk] = nil
						-- Build effective remove/add lists relative to the
						-- transferred MST's current members:
						--   remove = oldMembers \ adds (dead or migrated elsewhere)
						--   add    = adds \ oldMembers (genuinely new pylons)
						local effRemoves = {}
						for u in pairs(oldMst.members) do
							if not addsSet[u] then
								effRemoves[#effRemoves + 1] = u
							end
						end
						local effAdds = {}
						for _, u in ipairs(newInfo.adds) do
							if not oldMst.members[u] then
								effAdds[#effAdds + 1] = u
							end
						end
						newInfo.removes = effRemoves
						newInfo.adds = effAdds
						-- Leave the old grid's pending entry: any pylons that
						-- still have the old gridID just lost their MST, so
						-- step 3 has to rebuild it.
						renames = renames + 1
					end
				end
			end
		end
	end
	local t2 = perf and Spring.GetTimer()

	-- 3) Apply per-grid changes. Strategy gating:
	--    a) New grid (no cached MST) → full rebuild via fast Prim's.
	--    b) Big cached MST → full rebuild on any change. The Borůvka
	--       reconnect inside MstRemoveNodes scans every member of every
	--       cut-component looking for cheapest cross-edges; on large dense
	--       grids that's O(N²) and can blow up to seconds. Full Prim is
	--       O(N log N) with much tighter inner loops, so above the size
	--       threshold rebuild is cheaper than incremental.
	--    c) Small cached MST + small diff → incremental.
	--    d) Cached MST + big diff (>50 changes) → also rebuild.
	local INCR_GRID_SIZE_LIMIT = 200  -- skip incremental on grids bigger than this
	local INCR_DIFF_LIMIT      = 50   -- skip incremental on diffs bigger than this
	local rebuilds = 0
	local incrementals = 0
	local allyHashCache = {}  -- [allyTeamID] = { cells, allyNodes }
	local function getAllyHash(allyTeamID)
		local h = allyHashCache[allyTeamID]
		if not h then
			local cells, allyNodesRef = BuildAllySpatialHash(allyTeamID)
			h = { cells = cells, allyNodes = allyNodesRef }
			allyHashCache[allyTeamID] = h
		end
		return h.cells, h.allyNodes
	end
	for gk, info in pairs(pendingGridDirty) do
		local cells, allyNodesRef = getAllyHash(info.ally)
		local mst = mstByGrid[gk]
		local memCount = 0
		if mst then
			for _ in pairs(mst.members) do memCount = memCount + 1 end
		end
		local rebuildFromScratch = (not mst)
			or memCount > INCR_GRID_SIZE_LIMIT
			or #info.removes > INCR_DIFF_LIMIT
			or #info.adds    > INCR_DIFF_LIMIT
		if rebuildFromScratch then
			mst = BuildGridMSTFromScratch(info.ally, info.gridID, allyNodesRef, cells)
			rebuilds = rebuilds + 1
		else
			if #info.removes > 0 then
				MstRemoveNodes(mst, info.removes, allyNodesRef, cells)
			end
			if #info.adds > 0 then
				MstAddNodes(mst, info.adds, allyNodesRef, cells)
			end
			incrementals = incrementals + 1
		end
		if next(mst.members) then
			mstByGrid[gk] = mst
		else
			mstByGrid[gk] = nil
		end
		pendingGridDirty[gk] = nil
	end
	local t3 = perf and Spring.GetTimer()

	-- 4) Compose the desired edge set from cached MSTs.
	local newEdges = {}
	for _, mst in pairs(mstByGrid) do
		for ek, einfo in pairs(mst.edges) do
			newEdges[ek] = einfo
		end
	end
	local t4 = perf and Spring.GetTimer()

	-- 5) Diff: drop missing, add new. Survivors keep their entry (and
	--    ComputeMaxPotentials reorientation) untouched. Topology change here
	--    invalidates the mpCache so its DFS / aggregates get rebuilt next call.
	for ek, _ in pairs(edges) do
		if not newEdges[ek] then
			edges[ek] = nil
			topologyDirty = true
			mpCache.valid = false
		end
	end
	for ek, einfo in pairs(newEdges) do
		if not edges[ek] then
			edges[ek] = {
				parentID = einfo.parentID, childID = einfo.childID,
				px = einfo.px, pz = einfo.pz, cx = einfo.cx, cz = einfo.cz,
			}
			topologyDirty = true
			mpCache.valid = false
		end
	end
	if perf then
		local t5 = Spring.GetTimer()
		perfStats.dropMs    = Spring.DiffTimers(t1, t0) * 1000
		perfStats.refreshMs = Spring.DiffTimers(t2, t1) * 1000
		perfStats.mstMs     = Spring.DiffTimers(t3, t2) * 1000
		perfStats.mstRebuilds   = rebuilds
		perfStats.mstIncrements = incrementals
		perfStats.composeMs = Spring.DiffTimers(t4, t3) * 1000
		perfStats.diffMs    = Spring.DiffTimers(t5, t4) * 1000
	end
end

-------------------------------------------------------------------------------------
-- Max-potential per edge: max flow that could ever cross the cable, given the
-- nameplate production and static draw (mex = ∞, voltage units = neededlink)
-- on each side of the cut. Two passes per tree:
--   1. Post-order DFS aggregates subtreePmax / subtreeDmax per child edge.
--   2. Per edge, otherSide = total − subtreeSide; capacity is symmetric:
--        max( min(sP, oDmax), min(oP, sDmax) )
-- With ∞ mex draw this collapses: when both sides have a mex, capacity becomes
-- max(sP, oP) (= the larger producer half feeds the smaller). When only one
-- side has a mex, capacity = the producer-side Pmax. Voltage-only cuts use
-- the (finite) sum of neededlink thresholds.
-------------------------------------------------------------------------------------

-- Build the topology-stable mpCache: adjacency, DFS order, parentInTree,
-- per-component root, and *static* per-subtree aggregates.
--
-- Static aggregates per subtree (recomputed only on topology change):
--   subPmax        Σ nameplate production (windmill counts as windMax)
--   subDmax        Σ nameplate draw     (mexes = INF_DRAW, voltage units = neededlink)
--   subPmaxNonWind Σ nameplate production over non-wind generators only.
--                  Wind contribution to Pcur is computed per tick from
--                  subWindCount + subWindBase via the aggregate formula.
--   subWindCount   number of windmills in the subtree
--   subWindBase    Σ minWind (per-windmill rules-param, in absolute E/s).
--                  Combined with current wind strength to produce subPcur:
--                    windPcur = subWindBase + (curr/windMax) *
--                               (windMax * subWindCount - subWindBase)
--                  This eliminates per-windmill rules-param reads on the hot
--                  path: one Spring.GetWind() suffices for the whole tick.
local function BuildMpCache()
	local adj = {}
	local nodeSet = {}
	for key, edge in pairs(edges) do
		local a, b = edge.parentID, edge.childID
		adj[a] = adj[a] or {}; adj[a][#adj[a] + 1] = { neigh = b, key = key }
		adj[b] = adj[b] or {}; adj[b][#adj[b] + 1] = { neigh = a, key = key }
		nodeSet[a] = true
		nodeSet[b] = true
	end

	local parentInTree = {}
	local order = {}
	local visited = {}

	local function dfsRoot(rootID)
		visited[rootID] = true
		order[#order + 1] = rootID
		local stack = { rootID }
		while #stack > 0 do
			local u = stack[#stack]; stack[#stack] = nil
			local ns = adj[u]
			if ns then
				for i = 1, #ns do
					local nb, ek = ns[i].neigh, ns[i].key
					if not visited[nb] then
						visited[nb] = true
						parentInTree[nb] = { parent = u, key = ek }
						order[#order + 1] = nb
						stack[#stack + 1] = nb
					end
				end
			end
		end
	end

	for uid in pairs(nodeSet) do
		if not visited[uid] then
			local componentNodes = {}
			local stk = { uid }
			local seen = { [uid] = true }
			while #stk > 0 do
				local v = stk[#stk]; stk[#stk] = nil
				componentNodes[#componentNodes + 1] = v
				local ns = adj[v]
				if ns then
					for i = 1, #ns do
						local nb = ns[i].neigh
						if not seen[nb] then seen[nb] = true; stk[#stk + 1] = nb end
					end
				end
			end
			local bestID, bestP = uid, -1
			for i = 1, #componentNodes do
				local v = componentNodes[i]
				local did = nodeDefByUID[v]
				local p = did and GetNodePmax(did) or 0
				if p > bestP then bestP = p; bestID = v end
			end
			dfsRoot(bestID)
		end
	end

	-- componentRoot is computable in one forward pass over `order` because
	-- each parent appears earlier than its child in DFS order.
	local componentRoot = {}
	for i = 1, #order do
		local u = order[i]
		local pi = parentInTree[u]
		if not pi then
			componentRoot[u] = u
		else
			componentRoot[u] = componentRoot[pi.parent]
		end
	end

	-- Static per-subtree aggregates (post-order over `order`).
	local subPmax = {}
	local subDmax = {}
	local subPmaxNonWind = {}
	local subWindCount = {}
	local subWindBase = {}
	local totalProduce = 0
	local totalDrain = 0
	for i = 1, #order do
		local u = order[i]
		local did = nodeDefByUID[u]
		subPmax[u] = did and GetNodePmax(did) or 0
		subDmax[u] = did and GetNodeDmax(u, did) or 0
		totalProduce = totalProduce + subPmax[u]
		totalDrain = totalDrain + subDmax[u]
		if did and isWindgenByDef[did] then
			subWindCount[u] = 1
			subWindBase[u] = GetCachedMinWind(u)
			subPmaxNonWind[u] = 0
		else
			subWindCount[u] = 0
			subWindBase[u] = 0
			subPmaxNonWind[u] = (did and pmaxByDef[did]) or 0
		end
	end
	local drainCorrection = totalProduce > 0 and totalProduce/totalDrain or 1
	for i = 1, #order do
		local u = order[i]
		subDmax[u] = subDmax[u] * drainCorrection
	end
	for i = #order, 1, -1 do
		local u = order[i]
		local pi = parentInTree[u]
		if pi then
			local p = pi.parent
			subPmax[p]        = subPmax[p]        + subPmax[u]
			subDmax[p]        = subDmax[p]        + subDmax[u]
			subPmaxNonWind[p] = subPmaxNonWind[p] + subPmaxNonWind[u]
			subWindCount[p]   = subWindCount[p]   + subWindCount[u]
			subWindBase[p]    = subWindBase[p]    + subWindBase[u]
		end
	end

	mpCache.adj            = adj
	mpCache.parentInTree   = parentInTree
	mpCache.order          = order
	mpCache.componentRoot  = componentRoot
	mpCache.subPmax        = subPmax
	mpCache.subDmax        = subDmax
	mpCache.subPmaxNonWind = subPmaxNonWind
	mpCache.subWindCount   = subWindCount
	mpCache.subWindBase    = subWindBase
	mpCache.valid          = true
end

-- `flowMode = false` skips the per-tick consumer rules-param reads and the
-- post-order subDcur accumulation, returning all flows = 0. At 1500+ pylons
-- this is the bulk of the per-tick cost (the only path that scales with the
-- consumer set size). Capacities still come from the static cache, and edge
-- reorientation falls back to capacity direction so the layout stays stable.
local function ComputeMaxPotentials(flowMode)
	local perf = cablePerf
	local tBuild0 = perf and Spring.GetTimer()
	if not mpCache.valid then BuildMpCache() end
	local tBuild1 = perf and Spring.GetTimer()
	local order          = mpCache.order
	local parentInTree   = mpCache.parentInTree
	local componentRoot  = mpCache.componentRoot
	local subPmax        = mpCache.subPmax
	local subDmax        = mpCache.subDmax

	local subPcur, subDcur
	if flowMode then
		local subPmaxNonWind = mpCache.subPmaxNonWind
		local subWindCount   = mpCache.subWindCount
		local subWindBase    = mpCache.subWindBase

		-- ZK's per-windmill formula (unit_windmill_control.lua:142):
		--   windEnergy_i = (windMax − curr_strength) * myMin_i + curr_strength
		-- This is linear in curr_strength, so the subtree sum is also linear:
		--   Σ windE = subWindBase * (1 − f) + windMax * f * subWindCount
		-- where f = curr_strength / windMax = WindStrength rules-param ∈ [0,1].
		--
		-- IMPORTANT: ZK's `strength` and Spring.GetWind() are different. The
		-- engine-side GetWind() is NOT capped to windMax (returns ~27 on a
		-- map whose windMax=2.5) — using it forces windFrac to clamp to 1
		-- every tick, attributing windMax × N to wind output (~2× truth).
		-- The authoritative ZK value is GameRulesParam("WindStrength").
		local windMax = Spring.GetGameRulesParam("WindMax") or 2.5
		local windFrac = GetCurWindFrac()

		-- subPcur from cached aggregates: 0 per-pylon reads.
		subPcur = {}
		for i = 1, #order do
			local u = order[i]
			subPcur[u] = subWindBase[u] + windFrac * (windMax * subWindCount[u] - subWindBase[u])
				+ subPmaxNonWind[u]
		end

		-- Consumer reads still per-tick (mex draw / builder energyUse fluctuate).
		subDcur = {}
		for i = 1, #order do
			local u = order[i]
			local did = nodeDefByUID[u]
			subDcur[u] = (did and consumerByDef[did]) and GetNodeDcurrent(u, did) or 0
		end
		for i = #order, 1, -1 do
			local u = order[i]
			local pi = parentInTree[u]
			if pi then
				subDcur[pi.parent] = subDcur[pi.parent] + subDcur[u]
			end
		end
	end

	-- Per-edge min-cut math + reorientation. Component root is precomputed
	-- so we don't walk parent chains per edge.
	local capacities = {}
	local flows = {}
	local debugLog = DEBUG_FLOW and {} or nil
	local function fmtD(v) return v >= INF_DRAW * 0.5 and "INF" or string.format("%.0f", v) end

	for cid, info in pairs(parentInTree) do
		local key = info.key
		local pid = info.parent
		local r = componentRoot[cid]

		local totalP, totalD = subPmax[r], subDmax[r]
		local sP, sD = subPmax[cid], subDmax[cid]
		local oP, oD = totalP - sP, totalD - sD
		local capAB = (sP < oD) and sP or oD
		local capBA = (oP < sD) and oP or sD
		local cap = (capAB > capBA) and capAB or capBA
		capacities[key] = cap
		local potentialSrcSubtree = capAB > capBA

		local flow, flowSrcSubtree
		if flowMode then
			local totalPcur, totalDcur = subPcur[r], subDcur[r]
			local sPc, sDc = subPcur[cid], subDcur[cid]
			local oPc, oDc = totalPcur - sPc, totalDcur - sDc
			local flowAB = (sPc < oDc) and sPc or oDc
			local flowBA = (oPc < sDc) and oPc or sDc
			if flowAB >= flowBA then
				flow, flowSrcSubtree = flowAB, true
			else
				flow, flowSrcSubtree = flowBA, false
			end
			if flow < 0 then flow = 0 end
			if flow <= 0 then flowSrcSubtree = potentialSrcSubtree end
		else
			flow, flowSrcSubtree = 0, potentialSrcSubtree
		end
		flows[key] = flow

		local edge = edges[key]
		if edge then
			local newParent = flowSrcSubtree and cid or pid
			local newChild  = flowSrcSubtree and pid or cid
			if edge.parentID ~= newParent then
				local pAlly = allyOfUnit[newParent]
				local cAlly = allyOfUnit[newChild]
				local np = pAlly and nodes[pAlly] and nodes[pAlly][newParent]
				local nc = cAlly and nodes[cAlly] and nodes[cAlly][newChild]
				if np and nc then
					edge.parentID, edge.childID = newParent, newChild
					edge.px, edge.pz = np.x, np.z
					edge.cx, edge.cz = nc.x, nc.z
				end
			end
		end

		if debugLog then
			local e = edges[key]
			local pname = nodeDefByUID[e.parentID] and UnitDefs[nodeDefByUID[e.parentID]].name or tostring(e.parentID)
			local cname = nodeDefByUID[e.childID]  and UnitDefs[nodeDefByUID[e.childID]].name  or tostring(e.childID)
			debugLog[#debugLog + 1] = string.format(
				"  %-13s -> %-13s  sP=%-7.1f sD=%-5s oP=%-7.1f oD=%-5s  cap=%.1f flow=%.1f",
				pname, cname, sP, fmtD(sD), oP, fmtD(oD), cap, flow)
		end
	end

	if debugLog and #debugLog > 0 then
		Spring.Echo("[OD-cables] capacities:")
		for i = 1, #debugLog do Spring.Echo(debugLog[i]) end
	end

	if perf then
		local tEnd = Spring.GetTimer()
		perfStats.mpBuildMs   = Spring.DiffTimers(tBuild1, tBuild0) * 1000
		perfStats.mpComputeMs = Spring.DiffTimers(tEnd, tBuild1) * 1000
	end

	return capacities, flows
end

-------------------------------------------------------------------------------------
-- Hand a Full snapshot to the rendering side. One snapshot per ally; the
-- per-ally batching is preserved because OnCableTreeFull's diff is per-ally.
-- Capacity drift between topology changes is ignored (acceptable: cable
-- colour only updates when the grid actually mutates).
-------------------------------------------------------------------------------------

-- Returns true if newFlow differs enough from oldFlow to warrant a re-send.
-- Loose absolute floor + a relative threshold above it: small absolute flows
-- are noisy (mex draw fluctuates by ±0.x E/s as targets move), while large
-- ones need relative tolerance because bubble speed ∝ sqrt(flow).
local function flowChanged(newFlow, oldFlow)
	local d = newFlow - oldFlow
	if d < 0 then d = -d end
	if d <= FLOW_ABS_EPSILON then return false end
	local base = oldFlow
	if base < 0 then base = -base end
	if base < FLOW_ABS_EPSILON then return true end  -- big abs change off ~zero
	return (d / base) > FLOW_REL_EPSILON
end

-- Cheap pre-check that runs BEFORE ComputeMaxPotentials. The mp.compute
-- pass is O(N) over every pylon (~4ms at 4000 nodes) — running it just to
-- discover "nothing changed" is wasted work. Instead, sample only the
-- consumer-typed nodes (typically ~50 of 4000) plus the wind state; if
-- nothing has shifted, skip mp + bin + dispatch entirely. The bubble shader
-- keeps extrapolating from its last bake at the last-sent speed, which is
-- the correct visual when flows haven't changed.
local function ConsumersOrWindChanged()
	for uid, did in pairs(consumerNodeIndex) do
		local cur = GetNodeDcurrent(uid, did)
		local last = lastConsumerDcur[uid]
		if not last or math.abs(cur - last) > 0.5 then
			return true
		end
	end
	if math.abs(GetCurWindFrac() - lastWindFrac) > 0.05 then return true end
	return false
end

local function SendAll()
	local perf = cablePerf

	-- O(consumers) early-skip BEFORE the expensive O(N) ComputeMaxPotentials.
	-- Topology changes always force through; FORCE_SEND_TICKS clamps drift.
	ticksSinceSend = ticksSinceSend + 1
	if not topologyDirty and ticksSinceSend < FORCE_SEND_TICKS then
		if not ConsumersOrWindChanged() then
			if perf then perfStats.skipped = (perfStats.skipped or 0) + 1 end
			return false
		end
	end

	local capacities, flows = ComputeMaxPotentials(cableFlowMode)

	-- Belt-and-suspenders flow-comparison: even after consumer/wind changed,
	-- the resulting flows may still be within tolerance (binding constraint
	-- elsewhere). Skip if no edge's flow changed visibly.
	if not topologyDirty and ticksSinceSend < FORCE_SEND_TICKS then
		local anyChanged = false
		for key, _ in pairs(edges) do
			local newFlow = flows[key] or 0
			local oldFlow = lastSentFlow[key]
			if oldFlow == nil or flowChanged(newFlow, oldFlow) then
				anyChanged = true
				break
			end
		end
		if not anyChanged then
			if perf then perfStats.skipped = (perfStats.skipped or 0) + 1 end
			return false
		end
	end
	ticksSinceSend = 0

	local tBin0 = perf and Spring.GetTimer()

	-- Per-grid efficiency cache. gridefficiency is uniform across a whole
	-- grid (set on every member by unit_mex_overdrive), so reading it per
	-- edge does ~2*E rules-param reads where ~G (G = number of distinct
	-- grids, typically <10) suffices. At 460+ edges this turns ~900 reads
	-- into ~5. lastGridNum is the SyncWithGrid-maintained gridID per pylon.
	local effByGrid = {}
	local function gridEffForUnit(uid)
		local gid = lastGridNum[uid]
		if not gid or gid == 0 then return nil end
		local gk = GridKey(allyOfUnit[uid], gid) -- gridIDs are only unique within an allyteam
		local cached = effByGrid[gk]
		if cached ~= nil then return cached end
		local eff = spGetUnitRulesParam(uid, "gridefficiency")
		if eff and eff < 0 then eff = 0 end
		effByGrid[gk] = eff or false  -- `false` distinguishes "tried, nil" from "uncached"
		return eff
	end

	-- Bin edges by ally, in one pass.
	local perAlly = {}
	for key, edge in pairs(edges) do
		local ally = allyOfUnit[edge.parentID] or allyOfUnit[edge.childID]
		if ally then
			local pa = perAlly[ally]
			if not pa then
				pa = {
					keys = {}, pxs = {}, pzs = {}, cxs = {}, czs = {},
					caps = {}, maxxed = {}, flows = {}, effs = {}, n = 0,
				}
				perAlly[ally] = pa
			end
			pa.n = pa.n + 1
			local i = pa.n
			pa.keys[i] = key
			pa.pxs[i], pa.pzs[i] = edge.px, edge.pz
			pa.cxs[i], pa.czs[i] = edge.cx, edge.cz
			pa.caps[i]  = capacities[key] or 0
			pa.maxxed[i]  = (spGetUnitRulesParam(edge.parentID, "OD_gridMaxxed") or spGetUnitRulesParam(edge.childID, "OD_gridMaxxed")) == 1
			pa.flows[i] = flows[key] or 0
			-- Cached per-grid lookup; fall back to child end if parent's grid
			-- is unknown. 0 → magenta in the shader (unit_mex_overdrive's
			-- "no grid" sentinel).
			local eff = gridEffForUnit(edge.parentID) or gridEffForUnit(edge.childID) or 0
			pa.effs[i] = eff
			-- Snapshot for the next tick's stability check.
			lastSentFlow[key] = pa.flows[i]
		end
	end
	local tBin1 = perf and Spring.GetTimer()

	-- One snapshot per ally that currently has edges.
	for ally, pa in pairs(perAlly) do
		OnCableTreeFull({
			allyTeamID = ally, edgeCount = pa.n,
			keys = pa.keys, pxs = pa.pxs, pzs = pa.pzs,
			cxs = pa.cxs, czs = pa.czs,
			caps = pa.caps, maxxed = pa.maxxed, flows = pa.flows, effs = pa.effs,
		})
		alliesWithEdges[ally] = true
	end

	-- Allies whose last edge just disappeared get one zero-edge snapshot so
	-- the renderer clears them; then we forget them.
	for ally in pairs(alliesWithEdges) do
		if not perAlly[ally] then
			OnCableTreeFull({
				allyTeamID = ally, edgeCount = 0,
				keys = {}, pxs = {}, pzs = {}, cxs = {}, czs = {},
				caps = {}, maxxed = {}, flows = {}, effs = {},
			})
			alliesWithEdges[ally] = nil
		end
	end
	-- Update the snapshots ConsumersOrWindChanged() compares against next
	-- tick. Doing this only on the success path means a skipped tick keeps
	-- the previous baseline so a stable run continues to skip.
	for uid, did in pairs(consumerNodeIndex) do
		lastConsumerDcur[uid] = GetNodeDcurrent(uid, did)
	end
	lastWindFrac = GetCurWindFrac()

	if perf then
		local tEnd = Spring.GetTimer()
		perfStats.binMs      = Spring.DiffTimers(tBin1, tBin0) * 1000
		perfStats.dispatchMs = Spring.DiffTimers(tEnd, tBin1) * 1000
	end
end

-------------------------------------------------------------------------------------
-- GameFrame
-------------------------------------------------------------------------------------

-- Sends one zero-edge snapshot per ally that currently has cables, so the
-- renderer clears its geometry. Used when the visualization is toggled off
-- so no stale cables linger.
local function ClearAll()
	for ally in pairs(alliesWithEdges) do
		OnCableTreeFull({
			allyTeamID = ally, edgeCount = 0,
			keys = {}, pxs = {}, pzs = {}, cxs = {}, czs = {},
			caps = {}, maxxed = {}, flows = {}, effs = {},
		})
	end
	alliesWithEdges = {}
	edges = {}
	topologyDirty = false
	-- Reset stability snapshots; on next enable, all edges read as new.
	lastSentFlow = {}
	ticksSinceSend = 0
end

-- Periodic topology refresh + send. Driven by gadget:GameFrame on the
-- SYNC_PERIOD cadence so the cost is bounded regardless of how often pylons
-- move/build.
local function RunSyncTick(n)
	if not cableEnabled then return end
	if n % SYNC_PERIOD == 2 then
		local perf = cablePerf
		local tStart = perf and Spring.GetTimer()
		SyncWithGrid()
		-- Flow mode: always send (flow magnitudes + grid efficiency colour
		-- change every tick). No-flow mode: only send on topology change —
		-- there's no per-tick state to refresh, and the per-tick send cost
		-- (capacity-only ComputeMaxPotentials + per-ally upload) is the
		-- entire point of the toggle.
		local sentThisTick = false
		if cableFlowMode or topologyDirty then
			-- SendAll returns false when its stability check short-circuited.
			sentThisTick = (SendAll() ~= false)
			topologyDirty = false
		end
		if perf then
			local tEnd = Spring.GetTimer()
			local nEdges = 0
			for _ in pairs(edges) do nEdges = nEdges + 1 end
			local nNodes = 0
			for _, allyNodes in pairs(nodes) do
				for _ in pairs(allyNodes) do nNodes = nNodes + 1 end
			end
			-- Total wallclock for this tick (sync + send).
			local totalMs = Spring.DiffTimers(tEnd, tStart) * 1000
			local rebuildLine = ""
			if perfStats.worstRebuildMs > 0 then
				rebuildLine = string.format(
					" | worstRebuild=%dms[N=%d hash=%.1f neigh=%.1f prim=%.1f]",
					perfStats.worstRebuildMs, perfStats.worstRebuildN,
					perfStats.worstRebuildHashMs, perfStats.worstRebuildNeighMs,
					perfStats.worstRebuildPrimMs)
			end
			Spring.Echo(string.format(
				"[CableTree] tick: nodes=%d edges=%d total=%.2fms | " ..
				"sync(drop=%.2f refresh=%.2f mst=%.2f[rebuild=%d incr=%d] compose=%.2f diff=%.2f) | " ..
				"mp(build=%.2f compute=%.2f) | send(bin=%.2f dispatch=%.2f sent=%s flow=%s skipped=%d)%s",
				nNodes, nEdges, totalMs,
				perfStats.dropMs, perfStats.refreshMs, perfStats.mstMs,
				perfStats.mstRebuilds, perfStats.mstIncrements,
				perfStats.composeMs, perfStats.diffMs,
				perfStats.mpBuildMs, perfStats.mpComputeMs,
				perfStats.binMs, perfStats.dispatchMs,
				tostring(sentThisTick), tostring(cableFlowMode),
				perfStats.skipped or 0,
				rebuildLine))
			-- Reset per-tick stats so the next tick starts clean.
			perfStats.binMs, perfStats.dispatchMs = 0, 0
			perfStats.mpBuildMs, perfStats.mpComputeMs = 0, 0
			perfStats.worstRebuildMs, perfStats.worstRebuildN = 0, 0
			perfStats.worstRebuildHashMs = 0
			perfStats.worstRebuildNeighMs = 0
			perfStats.worstRebuildPrimMs  = 0
		end
	end
end

local DETAIL_KEYS = { off = DETAIL_OFF, noflow = DETAIL_NOFLOW, full = DETAIL_FULL }
local DETAIL_NAMES = { [DETAIL_OFF] = "off", [DETAIL_NOFLOW] = "noflow", [DETAIL_FULL] = "full" }

-- Single point that mutates the visualisation state. Sets cableEnabled +
-- cableFlowMode atomically so the FS uniform and the topology-loop gating
-- stay consistent. Persists to Spring config and forces one immediate send
-- so the new state shows up without waiting for the next tick.
local function SetDetailLevel(level)
	if level == cableDetail then return end
	cableDetail = level
	cableEnabled  = level ~= DETAIL_OFF
	cableFlowMode = level == DETAIL_FULL
	Spring.SetConfigInt("OverdriveCableDetail", level)
	if level == DETAIL_OFF then
		ClearAll()
	else
		-- Reset stability snapshots so the next SendAll definitely fires
		-- (toggling between noflow ↔ full needs to push the new flow values
		-- to the renderer; the FS uniform also needs the new enableFlow).
		lastSentFlow = {}
		ticksSinceSend = FORCE_SEND_TICKS  -- force-send next tick
		topologyDirty = true
		SendAll()
		topologyDirty = false
	end
end

-- /cabletree detail off|noflow|full  — set detail level (the menu widget
--                                       drives this; can also be typed)
-- /cabletree ghosts on|off           — toggle per-segment ghost tracking
-- /cabletree ghosts dump <slot>      — print coverage bits for a slot
-- /cabletree ghosts dumpkey <key>    — print coverage bits for an edgeKey
-- /cabletree perf                    — toggle per-cycle timing log
-- /cabletree status                  — print current state
local function ToUint(v)
	local n = math.floor((v or 0) + 0.5)
	if n < 0 then n = n + 4294967296 end
	return n
end

local function FormatCoverage(slot)
	if not coverageSSBO or not slot or slot < 0 then return "—" end
	-- LuaVBOImpl::Download maps the buffer with GL_MAP_READ_BIT, which by
	-- spec does NOT flush incoherent shader writes. Without an explicit
	-- glMemoryBarrier, GS atomicOr writes are invisible to the readback.
	-- Recoil exposes gl.MemoryBarrier (LuaOpenGL.cpp:2945); barrier flags
	-- in LuaConstGL.cpp.
	if gl.MemoryBarrier and GL.SHADER_STORAGE_BARRIER_BIT then
		gl.MemoryBarrier(GL.SHADER_STORAGE_BARRIER_BIT + GL.BUFFER_UPDATE_BARRIER_BIT)
	end
	-- Detach the indexed binding before MapBuffer (mirrors printf pattern).
	coverageSSBO:UnbindBufferRange(6)
	local data = coverageSSBO:Download(0, slot, 1, true) or {}
	local x, y, z, w = ToUint(data[1]), ToUint(data[2]), ToUint(data[3]), ToUint(data[4])
	-- Convert .x to 24-bit binary string aligned with MAX_SEGMENTS.
	local bits = {}
	for i = 23, 0, -1 do
		bits[#bits + 1] = (math.floor(x / (2 ^ i)) % 2 == 1) and "1" or "0"
	end
	return string.format("x=0x%06x  y=0x%x  z=0x%x  w=0x%x  bits=%s",
		x, y, z, w, table.concat(bits))
end

local function CableTreeCmd(cmd, line, words, playerID)
	if (playerID ~= Spring.GetMyPlayerID()) then
		return
	end
	local arg = (words and words[1]) or ""
	if arg == "detail" then
		local key = (words and words[2]) or ""
		local lvl = DETAIL_KEYS[key]
		if lvl then
			SetDetailLevel(lvl)
			Spring.Echo("[CableTree] detail=" .. DETAIL_NAMES[cableDetail])
		else
			Spring.Echo("[CableTree] usage: /cabletree detail off|noflow|full")
		end
	elseif arg == "ghosts" then
		local sub = (words and words[2]) or ""
		if sub == "on" or sub == "off" then
			cableGhosts = (sub == "on")
			Spring.SetConfigInt("OverdriveCableGhosts", cableGhosts and 1 or 0)
			-- Toggling OFF: drop every snapshotted ghost edge and free its slot
			-- so the next time it toggles on the user starts from a clean slate.
			-- Otherwise the ghostEdges table would persist and the next ON would
			-- revive every dead enemy edge from this match.
			if not cableGhosts then
				for k in pairs(ghostEdges) do
					ghostEdges[k] = nil
					FreeSlot(k)
				end
				ghostNeedsRebuild = true
			end
			Spring.Echo("[CableTree] ghosts " .. (cableGhosts and "ON" or "OFF"))
		elseif sub == "dump" then
			local slot = tonumber(words and words[3] or "")
			if slot then
				Spring.Echo(string.format("[CableTree] coverage[%d] = %s",
					slot, FormatCoverage(slot)))
			else
				Spring.Echo("[CableTree] usage: /cabletree ghosts dump <slot>")
			end
		elseif sub == "dumpkey" then
			local key = words and words[3] or ""
			local slot = slotByKey[key]
			if slot then
				Spring.Echo(string.format("[CableTree] coverage[%s slot=%d] = %s",
					key, slot, FormatCoverage(slot)))
			else
				Spring.Echo("[CableTree] no slot for edgeKey '" .. key .. "'")
			end
		else
			local nSlots = 0
			for _ in pairs(slotByKey) do nSlots = nSlots + 1 end
			Spring.Echo(string.format(
				"[CableTree] ghosts %s; %d slots in use, nextSlot=%d, free=%d",
				cableGhosts and "ON" or "OFF",
				nSlots, nextSlot, #freeSlots))
			Spring.Echo("[CableTree] usage: /cabletree ghosts on|off | dump <slot> | dumpkey <key>")
		end
	elseif arg == "perf" then
		cablePerf = not cablePerf
		Spring.Echo("[CableTree] perf logging " .. (cablePerf and "ON" or "OFF"))
	elseif arg == "status" then
		local nEdges = 0
		for _ in pairs(edges) do nEdges = nEdges + 1 end
		local nSlots = 0
		for _ in pairs(slotByKey) do nSlots = nSlots + 1 end
		Spring.Echo(string.format(
			"[CableTree] detail=%s perf=%s ghosts=%s edges=%d slots=%d",
			DETAIL_NAMES[cableDetail], tostring(cablePerf),
			tostring(cableGhosts), nEdges, nSlots))
	else
		Spring.Echo("[CableTree] usage: /cabletree detail off|noflow|full | ghosts | perf | status")
	end
	return true
end

-------------------------------------------------------------------------------------
-- Unit lifecycle: only track node positions
-------------------------------------------------------------------------------------

function gadget:UnitCreated(unitID, unitDefID, unitTeam)
	if not pylonDefs[unitDefID] then return end
	local allyTeamID = spGetUnitAllyTeam(unitID)
	local x, _, z = spGetUnitPosition(unitID)
	nodes[allyTeamID][unitID] = {
		x = x, z = z,
		range = pylonDefs[unitDefID],
		unitDefID = unitDefID,
	}
	allyOfUnit[unitID] = allyTeamID
	nodeDefByUID[unitID] = unitDefID
	if consumerByDef[unitDefID] then
		consumerNodeIndex[unitID] = unitDefID
	end
	-- Add to global spatial hash + compute neighbours (bidirectional, written
	-- into both this pylon's and each candidate's pylonNeighbours table).
	PylonAddSpatial(allyTeamID, unitID, x, z)
	PylonBuildNeighbours(allyTeamID, unitID)
end

function gadget:UnitDestroyed(unitID, unitDefID, unitTeam)
	-- Don't remove from nodes/lastGridNum here.
	-- SyncWithGrid will detect the dead unit via spValidUnitID,
	-- mark the affected grid as changed, and clean up.
end

function gadget:UnitGiven(unitID, unitDefID, newTeam, oldTeam)
	if not pylonDefs[unitDefID] then return end
	local _, _, _, _, _, newAlly = Spring.GetTeamInfo(newTeam, false)
	local _, _, _, _, _, oldAlly = Spring.GetTeamInfo(oldTeam, false)
	if not newAlly or not oldAlly then return end
	if newAlly ~= oldAlly then
		-- Old ally's grid loses this specific pylon: queue an incremental
		-- remove so SyncWithGrid patches the MST without rebuilding it.
		MarkGridRemove(oldAlly, lastGridNum[unitID], unitID)
		local oldNode = nodes[oldAlly] and nodes[oldAlly][unitID]
		if oldNode then
			PylonRemoveSpatial(oldAlly, unitID, oldNode.x, oldNode.z)
		end
		PylonClearNeighbours(unitID)
		if nodes[oldAlly] then nodes[oldAlly][unitID] = nil end
		lastGridNum[unitID] = nil
		allyOfUnit[unitID] = nil
		nodeDefByUID[unitID] = nil
		if nodes[newAlly] then
			local x, _, z = spGetUnitPosition(unitID)
			nodes[newAlly][unitID] = {
				x = x, z = z,
				range = pylonDefs[unitDefID],
				unitDefID = unitDefID,
			}
			allyOfUnit[unitID] = newAlly
			nodeDefByUID[unitID] = unitDefID
			if consumerByDef[unitDefID] then
				consumerNodeIndex[unitID] = unitDefID
			end
			PylonAddSpatial(newAlly, unitID, x, z)
			PylonBuildNeighbours(newAlly, unitID)
		else
			consumerNodeIndex[unitID] = nil
			lastConsumerDcur[unitID] = nil
		end
	end
end

-- Topology setup: registers chat command, scans pre-existing pylons (for
-- luarules-reload paths). Called from gadget:Initialize below — the rendering
-- half's Initialize is the one entry point now that there is no synced tier.
local function InitTopology()
	gadgetHandler:AddChatAction("cabletree", CableTreeCmd)
	-- First pass: register every existing pylon in nodes + spatial hash.
	-- Second pass: build neighbour lists (so each pylon can see the others
	-- that were also added in pass one).
	local seenUnits = {}
	for _, unitID in ipairs(Spring.GetAllUnits()) do
		local unitDefID = spGetUnitDefID(unitID)
		if unitDefID and pylonDefs[unitDefID] then
			local allyTeamID = spGetUnitAllyTeam(unitID)
			local x, _, z = spGetUnitPosition(unitID)
			nodes[allyTeamID][unitID] = {
				x = x, z = z,
				range = pylonDefs[unitDefID],
				unitDefID = unitDefID,
			}
			allyOfUnit[unitID] = allyTeamID
			nodeDefByUID[unitID] = unitDefID
			if consumerByDef[unitDefID] then
				consumerNodeIndex[unitID] = unitDefID
			end
			PylonAddSpatial(allyTeamID, unitID, x, z)
			seenUnits[#seenUnits + 1] = { unitID, allyTeamID }
		end
	end
	for i = 1, #seenUnits do
		PylonBuildNeighbours(seenUnits[i][2], seenUnits[i][1])
	end
end

-------------------------------------------------------------------------------------
-- Rendering side: shader-based cable drawing via DrawWorldPreUnit. Cables are
-- drawn as quad strips projected onto ground height; fragment shader provides
-- procedural organic texture + LOS-gated animation.
-------------------------------------------------------------------------------------

local spGetMyAllyTeamID    = Spring.GetMyAllyTeamID
local spGetSpectatingState = Spring.GetSpectatingState

local luaShaderDir = "LuaUI/Widgets/Include/"
local LuaShader = VFS.Include(luaShaderDir .. "LuaShader.lua")
VFS.Include(luaShaderDir .. "instancevbotable.lua")

-------------------------------------------------------------------------------------
-- Config
-------------------------------------------------------------------------------------

-- Depth bias that pulls the drawn cable toward the camera so it wins the
-- z-fight against terrain. NOT to mask a geometry bug: the cable hugs the
-- full-resolution heightmap, but the ROAM terrain renderer simplifies its mesh
-- by camera distance, and the simplified surface can rise (imperceptibly) above
-- the full-res heightmap and "eat" the cable. That deviation is small, so a
-- bounded camera-ward polygon offset wins it while genuine foreground hills (a
-- large depth delta) still occlude the cable correctly, and units (drawn after,
-- depth-tested against the biased cable) still occlude it. Polygon offset scales
-- with depth precision (distance), which roughly tracks how ROAM error grows
-- with zoom-out. Negative = toward camera (the repo's draw-on-top convention,
-- cf. unit_glow/unit_tint at -2,-2). Keep UNITS as small as still stops the
-- eating: too large and cables bleed through low hills genuinely in front.
local CABLE_DEPTH_BIAS_FACTOR = -1.0   -- slope-scaled term (cables are near-flat, so this stays small)
local CABLE_DEPTH_BIAS_UNITS  = -4.0   -- constant term in min-resolvable-depth units

-- Wither hold pacing (see WITHER_HOLD_FRAMES). The actual grow/wither sweep
-- rates live in the fragment shader (GROWTH_RATE/WITHER_RATE, elmos/sec);
-- the CPU only supplies the appear/wither timestamps.
local GAME_SPEED  = Game.gameSpeed or 30

-------------------------------------------------------------------------------------
-- State
-------------------------------------------------------------------------------------

-- edgesByAllyTeam[ally][edgeKey] = { px, pz, cx, cz, capacity, appearFrame, witherFrame }
local edgesByAllyTeam = {}
local renderEdges = {}
local renderEdgesByKey = {}    -- flat lookup: edgeKey -> renderEdge entry
local needsRebuild = false

-- Orphaned enemy edges that the local viewer has seen at least one segment of
-- in LOS. The synced gadget broadcasts every ally team's grid to all clients,
-- but a player shouldn't *learn* that an enemy edge died until they re-scout
-- the area. We snapshot the geometry the moment synced removes the edge and
-- render it via a separate VBO using the same shader; the FS gates it by the
-- per-segment coverage bits the live pass set.
--
-- ghostEdges[edgeKey] = { px, pz, cx, cz, capacity, slot, key }
-- The slot reference keeps the SSBO entry alive (we don't FreeSlot until the
-- ghost itself retires after a re-scout-clear pass).
-- (ghostEdges and ghostNeedsRebuild are forward-declared near the top of
-- the file so CableTreeCmd can reach them.)
local MAX_CABLE_SEGMENTS = 22
local TENT_STATIONS      = MAX_CABLE_SEGMENTS + 1
local VERTS_PER_EDGE     = TENT_STATIONS * 3 + 9  -- 23 * 3 tent verts + 3 twigs * 3 verts
local CABLE_INDEX_COUNT  = MAX_CABLE_SEGMENTS * 12 + 9

local ghostEdgeSSBO
local ghostBakedSSBO
local ghostSSBOCapacity = 0
local numGhostEdges     = 0
local lastGhostBakeFrame = -1

-- Rolling cleanup cursor: each tick we scan a small slice of ghostEdges
-- (3-point IsPosInLos) instead of scanning all of them every 30 frames.
-- Keeps per-frame cost flat and predictable regardless of ghost count.
local ghostCleanupCursor = nil   -- next key to start at; nil = restart from head
local GHOST_CLEANUP_PER_FRAME = 32

local cableBakeShader     -- compute shader: bakes per-edge tent+twig geometry into SSBO
local cableShader         -- forward shader for cable rendering
local cableShadowShader   -- depth-only SHADOW_PASS variant, drawn in the shadow map pass
local cableDeferredShader -- model-gbuffer DEFERRED_PASS variant, drawn in DrawOpaqueUnitsLua
local cableTemplateVBO    -- static 78-vert per-cable template (uvY, isBranch)
local cableIndexVBO       -- static 273-index triangle list for 1 cable
local cableDrawVAO        -- shared VAO used for instanced live & ghost draws
local liveEdgeSSBO
local liveBakedSSBO
local liveSSBOCapacity  = 0
local numCableEdges     = 0
local lastLiveBakeFrame = -1
-- (drawPerf collapsed into cablePerf at the top of the file; flowMode
-- collapsed into cableFlowMode. Both names live in the topology block above.)

local function EnsureEdgeBuffers(edgeSSBO, bakedSSBO, curCap, neededEdges)
	if neededEdges <= curCap and edgeSSBO and bakedSSBO then
		return edgeSSBO, bakedSSBO, curCap
	end
	local newCap = math.max(256, curCap)
	while newCap < neededEdges do
		newCap = newCap * 2
	end
	if edgeSSBO then edgeSSBO:Delete() end
	if bakedSSBO then bakedSSBO:Delete() end

	local newEdge = gl.GetVBO(GL.SHADER_STORAGE_BUFFER, true)
	local newBaked = gl.GetVBO(GL.SHADER_STORAGE_BUFFER, true)
	if not newEdge or not newBaked then
		if newEdge then newEdge:Delete() end
		if newBaked then newBaked:Delete() end
		return nil, nil, 0
	end
	-- 3 vec4s per edge (endpoints, cableData, gridData).
	-- Note: for GL.SHADER_STORAGE_BUFFER, default type is GL_FLOAT_VEC4 and
	-- size counts vec4s (default 1), so size=1 gives 1 vec4 = 4 floats per attr.
	newEdge:Define(newCap, {
		{ id = 0, name = "endpoints", size = 1 },
		{ id = 1, name = "cableData", size = 1 },
		{ id = 2, name = "gridData",  size = 1 },
	})
	-- 2 vec4s per baked vertex (posAlong, tanSpawn)
	newBaked:Define(newCap * VERTS_PER_EDGE, {
		{ id = 0, name = "posAlong", size = 1 },
		{ id = 1, name = "tanSpawn", size = 1 },
	})
	return newEdge, newBaked, newCap
end

-------------------------------------------------------------------------------------
-- Per-edge SSBO build
-------------------------------------------------------------------------------------

-- Emit one packed CableEdge record per cable (12 floats = 3 vec4s). The compute
-- shader expands each edge into its wiggly tent ribbon and twigs once per frame.
local function GenerateOrganicTree()
	local _, fullview = spGetSpectatingState()
	local n = #renderEdges
	if n == 0 then return {}, 0 end

	local edges = {}
	local k = 0
	for i = 1, n do
		local e = renderEdges[i]
		local cap = max(1, e.capacity or 1)
		local appearTime = (e.appearFrame or 0) / GAME_SPEED
		local witherTime = e.witherFrame and (e.witherFrame / GAME_SPEED) or 0
		local eff = (e.eff or 0) * (e.maxxed and -1 or 1)
		local flow = e.flow or 0
		local isOwn = (fullview and 2) or (e.isOwnAlly and 1) or 0
		-- Coverage SSBO slot index, or -1 to disable bit updates / lookups
		-- in the compute/vertex shaders. Stored as float here for SSBO layout
		-- simplicity; shaders cast to int. Negative values fit fine through
		-- the float<-int round-trip for any reasonable slot count.
		local slot = e.slot or -1

		edges[k+1]  = e.px;  edges[k+2]  = e.pz;         edges[k+3]  = e.cx;        edges[k+4]  = e.cz
		edges[k+5]  = cap;   edges[k+6]  = appearTime;   edges[k+7]  = witherTime;  edges[k+8]  = slot
		edges[k+9]  = eff;   edges[k+10] = flow;         edges[k+11] = isOwn;       edges[k+12] = 0
		k = k + 12
	end
	return edges, n
end

-- Build CableEdge records for the ghost SSBO from `ghostEdges`. Same 12-float
-- layout as the live pass, with gridData.z = -1.0 telling the shaders "ghost".
local function GenerateGhostTree()
	local edges = {}
	local k = 0
	local count = 0
	for _, e in pairs(ghostEdges) do
		local cap = max(1, e.capacity or 1) * (e.maxxed and -1 or 1)
		local slot = e.slot or -1
		-- Ghost edges have no temporal animation: appear=0, wither=0, no flow.
		-- gridData.z = -1.0 tells the shaders "always ghost".

		edges[k+1]  = e.px;  edges[k+2]  = e.pz;   edges[k+3]  = e.cx;   edges[k+4]  = e.cz
		edges[k+5]  = cap;   edges[k+6]  = 0.0;    edges[k+7]  = 0.0;    edges[k+8]  = slot
		edges[k+9]  = 0.0;   edges[k+10] = 0.0;    edges[k+11] = -1.0;   edges[k+12] = 0.0
		k = k + 12
		count = count + 1
	end
	return edges, count
end

local function RebuildGhostVBO()
	ghostNeedsRebuild = false
	local edges, edgeCount = GenerateGhostTree()
	numGhostEdges = edgeCount
	lastGhostBakeFrame = -1
	if edgeCount == 0 then return end
	ghostEdgeSSBO, ghostBakedSSBO, ghostSSBOCapacity =
		EnsureEdgeBuffers(ghostEdgeSSBO, ghostBakedSSBO, ghostSSBOCapacity, edgeCount)
	if not ghostEdgeSSBO then
		numGhostEdges = 0
		return
	end
	ghostEdgeSSBO:Upload(edges, nil, 0, 1, edgeCount * 12)
end

-------------------------------------------------------------------------------------
-- Forward cable rendering via DrawWorldPreUnit.
-- Compute shader resamples heightmap once per frame so cables follow terraform,
-- baking vertices into an SSBO reused across shadow, deferred, and forward passes.
-- Fragment shader does its own diffuse+specular lighting on a synthesized
-- cylinder normal, plus traveling energy pulses gated by LOS ($info).
-------------------------------------------------------------------------------------

-- Cable shader sources live in dedicated .glsl files alongside the gadget
-- (LuaRules/Gadgets/Shaders/) so they get proper editor syntax highlighting
-- and the gadget itself stays focused on Lua state. The placeholder
-- '//__ENGINEUNIFORMBUFFERDEFS__' inside the compute/VS/FS files is substituted
-- at shader-compile time in gadget:Initialize below.
local SHADER_DIR   = 'LuaRules/Gadgets/Shaders/'
local cableCompSrc = VFS.LoadFile(SHADER_DIR .. 'gfx_overdrive_cables.comp.glsl')
local cableVSSrc   = VFS.LoadFile(SHADER_DIR .. 'gfx_overdrive_cables.vert.glsl')
local cableFSSrc   = VFS.LoadFile(SHADER_DIR .. 'gfx_overdrive_cables.frag.glsl')

-------------------------------------------------------------------------------------
-- Receive data from synced
-------------------------------------------------------------------------------------

-- Whether the local viewer should treat `allyTeamID`'s cables as "own"
-- (always visible, optionally ghosted out of LOS) vs "enemy" (only visible
-- inside actual LOS). Specs and full-view see everything as own.
local function isOwnAlly(allyTeamID)
	local _, fullview = spGetSpectatingState()
	if fullview then
		return true
	end
	return allyTeamID == spGetMyAllyTeamID()
end

local function RebuildRenderEdges()
	renderEdges = {}
	renderEdgesByKey = {}
	for _, edges in pairs(edgesByAllyTeam) do
		for k, e in pairs(edges) do
			e.key = k
			renderEdges[#renderEdges + 1] = e
			renderEdgesByKey[k] = e
		end
	end
end

-- In-place diff of the incoming Full snapshot against existing state:
-- survivors keep their appearFrame (no animation restart), missing edges
-- get marked withering, new edges get appearFrame = current frame.
-- Bound to the forward-declared local at the top of the file so the
-- topology side can call it directly.
function OnCableTreeFull(data)
	if not data then return end
	local ally = data.allyTeamID
	-- Always accept; the FS gates enemy fragments by LOS so unscouted enemy
	-- cables are invisible without dropping their data here.
	local ownAlly = isOwnAlly(ally)

	local tStart = cablePerf and Spring.GetTimer() or nil
	local frame = Spring.GetGameFrame()
	local existing = edgesByAllyTeam[ally] or {}

	-- Local viewer's allyTeam — used to decide whether the player can see
	-- ANY part of an enemy edge (start, midpoint, or end). Drives:
	--   - whether wither/grow animations play (witnessed events).
	--   - whether visible properties (capacity → ribbon width, position)
	--     refresh from synced. Per "see any segment → infer whole cable
	--     reflects current state": as soon as one endpoint or the midpoint
	--     is in LOS we update everything; otherwise the cable holds its
	--     last-seen values so unobserved builds can't leak thickness/flow
	--     changes through the fog rendering.
	-- 3 short-circuited IsPosInLos calls per edge per OnCableTreeFull tick;
	-- bounded by sync rate (~1 Hz) and engine-side these calls are cheap.
	local myAlly = spGetMyAllyTeamID()
	local function anyInLOS(px, pz, cx, cz)
		if ownAlly then return true end
		if Spring.IsPosInLos(px, 0, pz, myAlly) then return true end
		local mx, mz = (px + cx) * 0.5, (pz + cz) * 0.5
		if Spring.IsPosInLos(mx, 0, mz, myAlly) then return true end
		return Spring.IsPosInLos(cx, 0, cz, myAlly)
	end

	-- Build a fast lookup of incoming keys.
	local incoming = {}
	for i = 1, data.edgeCount do
		incoming[data.keys[i]] = i
	end

	-- Refresh cached own/enemy flag for every edge of this ally before any
	-- branching below uses it. Without this, a /team or spec view switch
	-- leaves stale e.isOwnAlly = true on ex-own edges; the disappear loop
	-- would then take the own-ally branch and play a wither animation in
	-- fog instead of snapshotting the dead edge to a ghost. The GameFrame
	-- wither-snapshot path also reads e.isOwnAlly, so the refresh has to
	-- land on every edge, not just survivors of this tick.
	for _, e in pairs(existing) do
		e.isOwnAlly = ownAlly
	end

	-- Edges that synced no longer reports.
	-- Own-ally → start withering animation (player knows their grid lost a
	-- pylon, the visual reflects that).
	-- Enemy → snapshot into ghostEdges and remove from live immediately. The
	-- player doesn't know the cable died, so it should keep rendering as a
	-- ghost at the last-seen segments until they re-scout. Wither animation
	-- is skipped because that would leak the death event.
	-- When cableGhosts is OFF, enemy edges that disappear are simply removed
	-- (no ghost snapshot, no rendering cost) — same behaviour as before the
	-- ghost feature existed.
	for k, e in pairs(existing) do
		if not incoming[k] and not e.witherFrame then
			if not ownAlly then
				-- If the player can see the midpoint right now, play the
				-- wither animation in-place; the snapshot to ghost happens
				-- later in GameFrame when wither completes (see WITHER_HOLD
				-- handler). Out of LOS, snapshot immediately and silently.
				if anyInLOS(e.px, e.pz, e.cx, e.cz) then
					e.witherFrame = frame
				else
					if cableGhosts and e.slot and e.slot >= 0 then
						ghostEdges[k] = {
							px = e.px, pz = e.pz, cx = e.cx, cz = e.cz,
							capacity = e.capacity or 0,
							slot = e.slot,
							key = k,
						}
						ghostNeedsRebuild = true
					end
					existing[k] = nil
				end
			else
				e.witherFrame = frame
			end		end
	end

	-- If a fresh edge resurrects an old ghost (enemy rebuilt the same pylon
	-- pair, or MST rerouted back through it), drop the ghost — live takes
	-- over. PRESERVE the SSBO bits so the player keeps seeing the same
	-- segments as memory; mark the resurrection so the fresh-edge branch
	-- below skips the growth animation (otherwise the seen segments would
	-- play a "ghost regrow" cropping from u=0 — visually wrong because the
	-- player has already seen those segments).
	local resurrectedKeys
	for k in pairs(incoming) do
		if ghostEdges[k] then
			ghostEdges[k] = nil
			ghostNeedsRebuild = true
			resurrectedKeys = resurrectedKeys or {}
			resurrectedKeys[k] = true
		end
	end

	-- Add new, refresh capacity / flow / efficiency on survivors.
	for k, i in pairs(incoming) do
		local e = existing[k]
		local newFlow = data.flows and data.flows[i] or 0
		-- Withering edge that's resurrected by the new snapshot: cancel
		-- the wither, treat as a survivor (no growth restart). Otherwise
		-- the cable would finish withering and disappear despite synced
		-- saying it's back.
		if e and e.witherFrame then
			e.witherFrame = nil
		end
		if e and not e.witherFrame then
			-- Visible properties (capacity drives ribbon width, position drives
			-- the chord) only refresh when the player can see the edge. For
			-- enemy edges in fog we keep the last-seen values so a build that
			-- changes an unobserved cable's thickness doesn't suddenly update
			-- its ghost render. Flow / eff are also only meaningful in LOS
			-- (they animate the live render), so refreshing them in fog is
			-- harmless but we keep the gate uniform.
			local visible = ownAlly or anyInLOS(data.pxs[i], data.pzs[i], data.cxs[i], data.czs[i])
			if visible then
				e.capacity = data.caps[i]
				e.maxxed   = data.maxxed[i]
				e.flow     = newFlow
				e.eff      = data.effs and data.effs[i] or 0
				e.px, e.pz = data.pxs[i], data.pzs[i]
				e.cx, e.cz = data.cxs[i], data.czs[i]
			end
			e.isOwnAlly = ownAlly
			-- Late-bind a coverage slot if missing (e.g., gadget was reloaded
			-- after the SSBO was added but with pre-existing edges).
			if not e.slot then e.slot = AllocSlot(k) or -1 end
		else
			-- Fresh edge: allocate a coverage SSBO slot. Slot is keyed by the
			-- unitID-pair (k = "minUid:maxUid") so reroutes across the same
			-- pylons stay in the same slot. Slot returns nil if the pool is
			-- exhausted (4096 simultaneous tracked edges); we still create
			-- the edge but with slot = -1 (GS treats as "don't update bits").
			local slot = AllocSlot(k) or -1
			-- Growth animation policy:
			--   own ally → grow (player just built this).
			--   enemy in LOS → grow (player witnessed it being built).
			--   enemy in fog → no growth (player doesn't know about it; growth
			--                  would crop in from u=0 = misleading).
			--   resurrected ghost → no growth (continuity of memory).
			local af
			if resurrectedKeys and resurrectedKeys[k] then
				af = 0
			elseif ownAlly or anyInLOS(data.pxs[i], data.pzs[i], data.cxs[i], data.czs[i]) then
				af = frame
			else
				af = 0
			end
			existing[k] = {
				px = data.pxs[i], pz = data.pzs[i],
				cx = data.cxs[i], cz = data.czs[i],
				capacity = data.caps[i],
				maxxed   = data.maxxed[i],
				flow     = newFlow,
				eff      = data.effs and data.effs[i] or 0,
				isOwnAlly = ownAlly,
				appearFrame = af,
				witherFrame = nil,
				key      = k,
				slot     = slot,
			}		end
	end

	edgesByAllyTeam[ally] = existing
	local tDiff = cablePerf and Spring.GetTimer() or nil
	RebuildRenderEdges()
	needsRebuild = true

	if cablePerf then
		local tEnd = Spring.GetTimer()
		Spring.Echo(string.format(
			"[CableTree] OnCableTreeFull: diff=%.2f ms  rebuildIdx=%.2f ms  edges=%d",
			Spring.DiffTimers(tDiff,  tStart) * 1000,
			Spring.DiffTimers(tEnd,   tDiff)  * 1000,
			data.edgeCount))
	end
end

-------------------------------------------------------------------------------------
-- VBO rebuild
-------------------------------------------------------------------------------------

local function RebuildVBO()
	local tStart = cablePerf and Spring.GetTimer() or nil
	local edges, edgeCount = GenerateOrganicTree()
	lastLiveBakeFrame = -1
	if edgeCount == 0 then
		numCableEdges = 0
		needsRebuild = false
		return
	end

	liveEdgeSSBO, liveBakedSSBO, liveSSBOCapacity =
		EnsureEdgeBuffers(liveEdgeSSBO, liveBakedSSBO, liveSSBOCapacity, edgeCount)
	if not liveEdgeSSBO then
		numCableEdges = 0
		needsRebuild = false
		return
	end

	local tUp0 = cablePerf and Spring.GetTimer() or nil
	liveEdgeSSBO:Upload(edges, nil, 0, 1, edgeCount * 12)
	numCableEdges = edgeCount
	needsRebuild = false

	if cablePerf then
		local tEnd = Spring.GetTimer()
		Spring.Echo(string.format(
			"[CableTree] draw rebuild: build=%.2f ms  upload=%.2f ms  edges=%d",
			Spring.DiffTimers(tUp0, tStart) * 1000,
			Spring.DiffTimers(tEnd, tUp0)   * 1000,
			edgeCount))
	end
end

local function BakeEdges(edgeSSBO, bakedSSBO, edgeCount)
	if edgeCount <= 0 or not cableBakeShader or not edgeSSBO or not bakedSSBO then
		return
	end
	local groups = math.ceil(edgeCount / 64)
	gl.Texture(0, "$info:los")
	gl.Texture(1, "$heightmap")
	edgeSSBO:BindBufferRange(4)
	if coverageSSBO then
		coverageSSBO:BindBufferRange(6)
	end
	bakedSSBO:BindBufferRange(7)

	cableBakeShader:Activate()
	cableBakeShader:SetUniformInt("numEdges", edgeCount)
	cableBakeShader:SetUniform("ghostsEnabled", (cableGhosts and coverageSSBO) and 1.0 or 0.0)
	-- Make the compute shader's baked vertex writes and coverage atomicOr/atomicAnd
	-- writes visible to subsequent SSBO consumers (the instanced draw passes on this
	-- frame, the ghost pass on the next frame, plus any Download from chat handlers).
	-- Without this barrier the writes live in the shader-store cache and never
	-- become coherent with later reads on the same buffers.
	local barrier = GL.SHADER_STORAGE_BARRIER_BIT + (GL.BUFFER_UPDATE_BARRIER_BIT or 0)
	gl.DispatchCompute(groups, 1, 1, barrier)
	cableBakeShader:Deactivate()

	edgeSSBO:UnbindBufferRange(4)
	if coverageSSBO then
		coverageSSBO:UnbindBufferRange(6)
	end
	bakedSSBO:UnbindBufferRange(7)
	gl.Texture(0, false)
	gl.Texture(1, false)
end

-- Bake live cable geometry at most once per rendered frame and reuse the baked
-- SSBO across DrawShadowUnitsLua, DrawOpaqueUnitsLua (deferred), and DrawWorldPreUnit.
local function EnsureLiveCablesBaked()
	if numCableEdges <= 0 or not liveEdgeSSBO or not liveBakedSSBO then return false end
	local df = Spring.GetDrawFrame()
	if lastLiveBakeFrame ~= df then
		BakeEdges(liveEdgeSSBO, liveBakedSSBO, numCableEdges)
		lastLiveBakeFrame = df
	end
	return true
end

local function EnsureGhostCablesBaked()
	if numGhostEdges <= 0 or not ghostEdgeSSBO or not ghostBakedSSBO then return false end
	local df = Spring.GetDrawFrame()
	if lastGhostBakeFrame ~= df then
		BakeEdges(ghostEdgeSSBO, ghostBakedSSBO, numGhostEdges)
		lastGhostBakeFrame = df
	end
	return true
end

-------------------------------------------------------------------------------------
-- Drawing via DrawWorldPreUnit (forward, opaque)
-------------------------------------------------------------------------------------

-- Conservative cap on how long a withering edge stays in geometry; the
-- fragment shader has already discarded its pixels long before this.
-- Worst case path length ~2000 elmos / 400 elmos/sec = 5s; pad to be safe.
local WITHER_HOLD_FRAMES = 8 * GAME_SPEED

function gadget:GameFrame(n)
	-- 1) Topology refresh (was previously a synced gadget:GameFrame). Runs
	--    on the SYNC_PERIOD cadence, may invoke OnCableTreeFull (sets
	--    needsRebuild) and update edgesByAllyTeam.
	RunSyncTick(n)

	-- 2) Drop fully-withered edges so geometry doesn't grow unboundedly.
	-- Enemy edges that withered in LOS get snapshotted to ghostEdges here
	-- (deferred from OnCableTreeFull so the player sees the full wither
	-- animation first). After the snapshot, the cable seamlessly continues
	-- to render via the ghost VBO from previously-seen segments.
	local dropped = false
	for ally, edges in pairs(edgesByAllyTeam) do
		for k, e in pairs(edges) do
			if e.witherFrame and (n - e.witherFrame) >= WITHER_HOLD_FRAMES then
				if not e.isOwnAlly and cableGhosts and e.slot and e.slot >= 0 then
					ghostEdges[k] = {
						px = e.px, pz = e.pz, cx = e.cx, cz = e.cz,
						capacity = e.capacity or 0,
						slot = e.slot,
						key = k,
					}
					ghostNeedsRebuild = true
				end
				edges[k] = nil
				dropped = true
			end
		end
	end
	if dropped then
		RebuildRenderEdges()
		needsRebuild = true	end

	-- 3) Rebuild immediately when dirty, so topology changes (new/withered
	--    edges, refreshed flow/eff) reach the GPU without visible latency.
	if needsRebuild then
		RebuildVBO()
	end

	-- 4) Ghost VBO follows the orphaned-enemy table. Rebuilds are rare —
	--    only when an enemy edge dies (snapshot in) or resurrects (drop).
	if ghostNeedsRebuild then
		RebuildGhostVBO()
	end

	-- 5) Ghost cleanup — rolling, amortised. Every frame we scan up to
	--    GHOST_CLEANUP_PER_FRAME entries via a cursor that advances through
	--    the table, wrapping back to the start when it falls off the end.
	--    Net: every ghost gets checked roughly every (count/perFrame) frames
	--    regardless of total count, with bounded per-frame engine-call cost
	--    (3 × IsPosInLos per scanned entry). Replaces the prior
	--    "iterate everything every 30 frames" stutter.
	if cableGhosts and next(ghostEdges) then
		local _, fullView = spGetSpectatingState()
		if not fullView then
			local ally = spGetMyAllyTeamID()
			local removed = false
			local checked = 0
			local k = ghostCleanupCursor and ghostEdges[ghostCleanupCursor] and ghostCleanupCursor
			while checked < GHOST_CLEANUP_PER_FRAME do
				k = next(ghostEdges, k)
				if k == nil then break end           -- end of table; cursor wraps next tick
				local e = ghostEdges[k]
				local mx, mz = (e.px + e.cx) * 0.5, (e.pz + e.cz) * 0.5
				if Spring.IsPosInLos(e.px, 0, e.pz, ally)
				   and Spring.IsPosInLos(mx, 0, mz, ally)
				   and Spring.IsPosInLos(e.cx, 0, e.cz, ally) then
					ghostEdges[k] = nil
					FreeSlot(k)
					removed = true
				end
				checked = checked + 1
			end
			ghostCleanupCursor = k                   -- nil = restart; otherwise resume here
			if removed then ghostNeedsRebuild = true end
		end
	end
end

function gadget:DrawWorldPreUnit()
	-- Honour the menu toggle immediately, even while paused (RebuildVBO
	-- only fires from GameFrame, which doesn't tick during pause; without
	-- this gate the cables would linger on screen until unpause).
	if not cableEnabled then return end
	if not cableDrawVAO or not cableShader then return end
	local drawLive  = numCableEdges > 0
	local drawGhost = cableGhosts and numGhostEdges > 0
	if not drawLive and not drawGhost then return end

	if drawLive then
		drawLive = EnsureLiveCablesBaked()
	end
	if drawGhost then
		drawGhost = EnsureGhostCablesBaked()
	end
	if not drawLive and not drawGhost then return end

	cableShader:Activate()
	-- Smooth gameTime: GetGameSeconds() ticks at the sim rate (GAME_SPEED).
	-- At higher game speeds each sim step covers more game-time, so the
	-- per-frame phase delta the FS sees gets bigger and bubbles visibly jump
	-- between sim ticks. Adding GetFrameTimeOffset() (the [0,1] fraction
	-- through the current sim interval, used by the engine for visual interp)
	-- divided by GAME_SPEED gives a continuous time that advances smoothly
	-- between sim ticks on all game speeds.
	local frameOff = Spring.GetFrameTimeOffset and Spring.GetFrameTimeOffset() or 0
	cableShader:SetUniform("gameTime", Spring.GetGameSeconds() + frameOff / GAME_SPEED)
	cableShader:SetUniform("enableFlow", cableFlowMode and 1.0 or 0.0)
	cableShader:SetUniform("ghostsEnabled", cableGhosts and 1.0 or 0.0)
	-- Shadow reception: only sample the shadow map when the engine actually has
	-- one this frame, so the FS never reads a stale/absent $shadow (it returns
	-- "fully lit" when disabled). The texture is bound below at unit 3.
	local haveShadows = (Spring.HaveShadows and Spring.HaveShadows()) or false
	cableShader:SetUniform("shadowsEnabled", haveShadows and 1.0 or 0.0)
	-- LOS-overlay state: out-of-LOS dimming on own/ally cables is a LOS-view
	-- affordance. With the overlay off (normal view) it reads as a stray shadow
	-- on the player's own grid, so the FS lifts those cables to full brightness
	-- when this is 0. Drives only the bark dim; enemy cables are unaffected.
	local losView = (Spring.GetMapDrawMode and Spring.GetMapDrawMode() == "los") or false
	cableShader:SetUniform("losViewEnabled", losView and 1.0 or 0.0)

	-- Bind the per-edge coverage SSBO at binding=6. Both the live and ghost
	-- draws use the same shader program so a single binding covers them.
	if coverageSSBO then
		local b = coverageSSBO:BindBufferRange(6)
		if cablePerf and Spring.GetGameFrame() % 30 == 0 then
			Spring.Echo("[CableTree] SSBO BindBufferRange(6) -> " .. tostring(b))
		end
	end

	-- $info:los is the actual game-logic LOS texture (single-channel red), NOT
	-- the user's visual LOS-overlay (which is what plain $info samples and which
	-- becomes a height-map view when the overlay is toggled off — defeating any
	-- LOS gating done against it).
	gl.Texture(0, "$info:los")
	gl.Texture(2, CABLE_TEXTURE)
	if haveShadows then gl.Texture(3, "$shadow") end
	gl.Culling(false)
	gl.DepthTest(GL.LEQUAL)
	gl.DepthMask(true)
	-- Pull cables toward the camera so they win the z-fight against ROAM-
	-- simplified terrain (see CABLE_DEPTH_BIAS_* notes). Covers both the live
	-- and ghost draws below; disabled in the cleanup block.
	gl.PolygonOffset(CABLE_DEPTH_BIAS_FACTOR, CABLE_DEPTH_BIAS_UNITS)
	-- Live cable pass: opaque (FS writes alpha=1.0). Blending enabled
	-- globally is harmless here since src=1, dst=0 → identity.
	gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)

	if drawLive then
		liveEdgeSSBO:BindBufferRange(4)
		liveBakedSSBO:BindBufferRange(7)
		cableDrawVAO:DrawElements(GL.TRIANGLES, CABLE_INDEX_COUNT, 0, numCableEdges)
		liveEdgeSSBO:UnbindBufferRange(4)
		liveBakedSSBO:UnbindBufferRange(7)
	end

	-- Ghost pass: orphaned enemy edges, semi-transparent flat-gray render.
	-- DepthMask off so ghosts don't occlude live cables behind them and so
	-- the alpha-blend composes against terrain without writing depth that
	-- would clamp later geometry.
	if drawGhost then
		gl.DepthMask(false)
		ghostEdgeSSBO:BindBufferRange(4)
		ghostBakedSSBO:BindBufferRange(7)
		cableDrawVAO:DrawElements(GL.TRIANGLES, CABLE_INDEX_COUNT, 0, numGhostEdges)
		ghostEdgeSSBO:UnbindBufferRange(4)
		ghostBakedSSBO:UnbindBufferRange(7)
		gl.DepthMask(true)
	end

	cableShader:Deactivate()
	if coverageSSBO then
		coverageSSBO:UnbindBufferRange(6)
	end
	gl.Texture(0, false)
	gl.Texture(2, false)
	if haveShadows then gl.Texture(3, false) end
	gl.PolygonOffset(false)
	gl.DepthTest(false)
	gl.DepthMask(false)
	gl.Culling(GL.BACK)
end

-------------------------------------------------------------------------------------
-- Shadow casting. DrawShadowUnitsLua fires inside the engine's unit shadow-map
-- pass (same callin cus_gl4 uses to shadow units), once per gadget. We re-draw
-- the per-frame baked live cable SSBO through the SHADOW_PASS shader variant:
-- identical tent geometry, but positions go through shadowViewProj and the FS
-- writes depth only. The engine has the shadow FBO + depth state bound around
-- this call, so we touch as little GL state as possible. Ghosts (separate SSBO)
-- are not drawn, so they don't cast shadows.
-------------------------------------------------------------------------------------
function gadget:DrawShadowUnitsLua()
	if not cableEnabled then return end
	if not cableShadowShader or not cableDrawVAO or numCableEdges == 0 then return end
	if not EnsureLiveCablesBaked() then return end

	cableShadowShader:Activate()
	-- Match the forward pass's smooth game-time so a growing/withering cable
	-- casts a shadow trimmed to exactly the visible extent (FS reads gameTime).
	local frameOff = Spring.GetFrameTimeOffset and Spring.GetFrameTimeOffset() or 0
	cableShadowShader:SetUniform("gameTime", Spring.GetGameSeconds() + frameOff / GAME_SPEED)

	-- $info:los gates enemy cables to LOS so their shadow matches their in-LOS
	-- visibility.
	gl.Texture(0, "$info:los")
	liveEdgeSSBO:BindBufferRange(4)
	liveBakedSSBO:BindBufferRange(7)
	-- Thin tent → let both faces cast (mirror the forward pass's Culling(false)).
	gl.Culling(false)
	-- Force depth write — the whole point of the shadow pass is populating the
	-- shadow depth map; don't assume the engine left DepthMask on for us.
	gl.DepthTest(true)
	gl.DepthMask(true)
	cableDrawVAO:DrawElements(GL.TRIANGLES, CABLE_INDEX_COUNT, 0, numCableEdges)

	liveEdgeSSBO:UnbindBufferRange(4)
	liveBakedSSBO:UnbindBufferRange(7)
	gl.Texture(0, false)
	gl.Culling(GL.BACK)   -- restore engine default for subsequent shadow draws
	cableShadowShader:Deactivate()
end

-------------------------------------------------------------------------------------
-- Deferred lighting. DrawOpaqueUnitsLua fires once per opaque-unit pass; the
-- engine passes deferredPass=true on the invocation that fills the *model
-- gbuffer* (the same MRT cus_gl4 writes for units). We re-draw the per-frame
-- baked live cable SSBO through the DEFERRED_PASS variant: identical tent
-- geometry via cameraViewProj, but the FS writes normal/diffuse into the
-- gbuffer instead of a lit colour. This makes deferred projectile lights shade
-- the cable's own cylinder normal rather than bleeding the terrain underneath
-- through it.
--
-- The forward visible cable still comes from DrawWorldPreUnit (FS unchanged,
-- bubbles intact) — the gbuffer is purely auxiliary geometry for the light
-- pass, exactly as it is for units (which also draw forward AND deferred). So
-- this should NOT double-light the cable; if it ever looks double-bright, the
-- assumption that the gbuffer isn't separately resolved would be wrong.
-------------------------------------------------------------------------------------
function gadget:DrawOpaqueUnitsLua(deferredPass, drawReflection, drawRefraction)
	-- Only the genuine deferred gbuffer fill. The forward-opaque invocation is
	-- already covered by DrawWorldPreUnit; reflection/refraction don't need
	-- cables in the gbuffer.
	if not deferredPass or drawReflection or drawRefraction then return end
	if not cableEnabled then return end
	if not cableDeferredShader or not cableDrawVAO or numCableEdges == 0 then return end
	if not EnsureLiveCablesBaked() then return end

	cableDeferredShader:Activate()
	-- Match the forward pass's smooth game-time so the gbuffer silhouette tracks
	-- the growing/withering visible extent (FS shares the grow/wither discards).
	local frameOff = Spring.GetFrameTimeOffset and Spring.GetFrameTimeOffset() or 0
	cableDeferredShader:SetUniform("gameTime", Spring.GetGameSeconds() + frameOff / GAME_SPEED)

	-- $info:los gates enemy cables to LOS (matching their forward visibility).
	gl.Texture(0, "$info:los")
	liveEdgeSSBO:BindBufferRange(4)
	liveBakedSSBO:BindBufferRange(7)
	-- Thin tent → both faces contribute. Opaque replace into the MRT (no blend),
	-- depth-test against units already in the gbuffer, and write our own depth so
	-- the light pass reconstructs the cable surface and occludes correctly.
	gl.Culling(false)
	gl.Blending(false)
	gl.DepthTest(GL.LEQUAL)
	gl.DepthMask(true)
	-- Same camera-ward bias as the forward pass so the gbuffer depth/normals the
	-- light pass reconstructs match the visible cable surface — otherwise ROAM
	-- poke-through would shade the terrain under the cable instead of the cable.
	gl.PolygonOffset(CABLE_DEPTH_BIAS_FACTOR, CABLE_DEPTH_BIAS_UNITS)
	cableDrawVAO:DrawElements(GL.TRIANGLES, CABLE_INDEX_COUNT, 0, numCableEdges)

	liveEdgeSSBO:UnbindBufferRange(4)
	liveBakedSSBO:UnbindBufferRange(7)
	gl.PolygonOffset(false)
	gl.Texture(0, false)
	gl.Blending(true)
	gl.Culling(GL.BACK)
	cableDeferredShader:Deactivate()
end

-------------------------------------------------------------------------------------
-- Lifecycle
-------------------------------------------------------------------------------------

local function BuildCableTemplateVAO()
	local vbo = gl.GetVBO(GL.ARRAY_BUFFER, false)
	local ibo = gl.GetVBO(GL.ELEMENT_ARRAY_BUFFER, false)
	if not vbo or not ibo then
		if vbo then vbo:Delete() end
		if ibo then ibo:Delete() end
		return nil, nil, nil
	end

	-- Static per-vertex attributes: (uvY, isBranch) for 23*3 tent verts + 3*3 twig verts.
	local vData = {}
	local vi = 0
	for _ = 0, MAX_CABLE_SEGMENTS do
		vData[vi+1] = -1.0; vData[vi+2] = 0.0  -- outerL
		vData[vi+3] =  0.0; vData[vi+4] = 0.0  -- apex
		vData[vi+5] =  1.0; vData[vi+6] = 0.0  -- outerR
		vi = vi + 6
	end
	for _ = 1, 3 do
		vData[vi+1] = -1.0; vData[vi+2] = 1.0  -- rootL
		vData[vi+3] =  1.0; vData[vi+4] = 1.0  -- rootR
		vData[vi+5] = -1.0; vData[vi+6] = 1.0  -- tip3D
		vi = vi + 6
	end
	vbo:Define(VERTS_PER_EDGE, {
		{ id = 0, name = "vInfo", size = 2 },
	})
	vbo:Upload(vData)

	-- Static triangle index list matching the two tent slopes + 3 twig triangles.
	local iData = {}
	local ii = 0
	for k = 0, MAX_CABLE_SEGMENTS - 1 do
		local b0 = k * 3
		local b1 = (k + 1) * 3
		-- Left slope: (apex0, outerL0, apex1), (outerL0, outerL1, apex1)
		iData[ii+1] = b0 + 1; iData[ii+2] = b0 + 0; iData[ii+3] = b1 + 1
		iData[ii+4] = b0 + 0; iData[ii+5] = b1 + 0; iData[ii+6] = b1 + 1
		-- Right slope: (apex0, outerR0, apex1), (outerR0, outerR1, apex1)
		iData[ii+7]  = b0 + 1; iData[ii+8]  = b0 + 2; iData[ii+9]  = b1 + 1
		iData[ii+10] = b0 + 2; iData[ii+11] = b1 + 2; iData[ii+12] = b1 + 1
		ii = ii + 12
	end
	local twigBase = TENT_STATIONS * 3
	for t = 0, 2 do
		local tb = twigBase + t * 3
		iData[ii+1] = tb + 0; iData[ii+2] = tb + 1; iData[ii+3] = tb + 2
		ii = ii + 3
	end
	ibo:Define(#iData)
	ibo:Upload(iData)

	local vao = gl.GetVAO()
	if not vao then
		vbo:Delete()
		ibo:Delete()
		return nil, nil, nil
	end
	vao:AttachVertexBuffer(vbo)
	vao:AttachIndexBuffer(ibo)
	return vbo, ibo, vao
end

-- AMD's Windows drivers up to 22.6.1 can freeze the game when cables are drawn (#6374).
-- Their GL version has a build number in third place (3.0.14830), newer drivers have a 0 there (4.6.0).
local function HasOldAmdDriver()
	if Platform.glVendor ~= "ATI Technologies Inc." then
		return false
	end
	local build = string.match(Platform.glVersionShort or "", "^%d+%.%d+%.(%d+)")
	return (tonumber(build) or 0) > 0
end

function gadget:Initialize()
	if not gl.CreateShader or not gl.GetVBO or not gl.GetVAO or not gl.DispatchCompute then
		gadgetHandler:RemoveGadget()
		return
	end
	if HasOldAmdDriver() then
		Spring.Echo("[CableTree] Energy grid cables are off because they can freeze the game with this AMD driver (22.6.1 or older).")
		gadgetHandler:RemoveGadget()
		return
	end

	local engineUniformBufferDefs = LuaShader.GetEngineUniformBufferDefs()
	local compSrc = cableCompSrc
		:gsub("//__ENGINEUNIFORMBUFFERDEFS__", engineUniformBufferDefs)
		:gsub("__MAX_CABLE_SEGMENTS__", MAX_CABLE_SEGMENTS)
	local vsSrc = cableVSSrc
		:gsub("//__ENGINEUNIFORMBUFFERDEFS__", engineUniformBufferDefs)
		:gsub("__MAX_CABLE_SEGMENTS__", MAX_CABLE_SEGMENTS)
	local fsSrc = cableFSSrc:gsub("//__ENGINEUNIFORMBUFFERDEFS__", engineUniformBufferDefs)

	cableBakeShader = LuaShader({
		compute = compSrc,
		uniformInt = {
			infoTex = 0,
			heightmapTex = 1,
			numEdges = 0,
		},
		uniformFloat = {
			ghostsEnabled = cableGhosts and 1.0 or 0.0,
		},
	}, "Cable Bake Compute Shader")

	if not cableBakeShader:Initialize() then
		Spring.Echo("[CableTree] Compute shader compile failed")
		gadgetHandler:RemoveGadget()
		return
	end

	cableShader = LuaShader({
		vertex = vsSrc,
		fragment = fsSrc,
		uniformInt = {
			infoTex = 0,
			cableTex = 2,
			shadowTex = 3,
		},
		uniformFloat = {
			gameTime = 0,
			enableFlow = cableFlowMode and 1.0 or 0.0,
			ghostsEnabled = cableGhosts and 1.0 or 0.0,
			shadowsEnabled = 0,
			losViewEnabled = 0,
		},
	}, "Cable Forward Shader")

	if not cableShader:Initialize() then
		Spring.Echo("[CableTree] Forward shader compile failed")
		cableBakeShader:Finalize()
		cableBakeShader = nil
		gadgetHandler:RemoveGadget()
		return
	end

	-- Shadow-caster variant: the same VS/FS compiled with SHADOW_PASS defined.
	-- The VS swaps cameraViewProj -> shadowViewProj; the FS trims to
	-- own/spectator cables and writes depth only (no lighting). Drawn from
	-- gadget:DrawShadowUnitsLua so the cables drop shadows in the same
	-- shadow-map pass as units. If it fails to compile we just skip shadow
	-- casting (the forward pass is unaffected).
	local function injectDefine(src, define)
		return (src:gsub("(#version%s+%d+)", "%1\n#define " .. define .. " 1", 1))
	end
	cableShadowShader = LuaShader({
		vertex   = injectDefine(vsSrc, "SHADOW_PASS"),
		fragment = injectDefine(fsSrc, "SHADOW_PASS"),
		uniformInt   = { infoTex = 0, cableTex = 2, shadowTex = 3 },
		uniformFloat = { gameTime = 0 },
	}, "Cable Shadow Shader")
	if not cableShadowShader:Initialize() then
		Spring.Echo("[CableTree] Shadow shader compile failed; shadow casting disabled")
		cableShadowShader = nil
	end

	-- Deferred-lighting variant: same VS/FS compiled with DEFERRED_PASS. The VS
	-- uses the normal cameraViewProj path (not shadow); the FS writes cus_gl4's
	-- model gbuffer MRT (normal/diffuse) instead of a lit colour, so deferred
	-- projectile lights illuminate the cable's own cylinder surface instead of
	-- the terrain underneath. Drawn from gadget:DrawOpaqueUnitsLua's deferred
	-- pass. Compile failure just disables the integration (forward unaffected).
	cableDeferredShader = LuaShader({
		vertex   = vsSrc,
		fragment = injectDefine(fsSrc, "DEFERRED_PASS"),
		uniformInt   = { infoTex = 0, cableTex = 2, shadowTex = 3 },
		uniformFloat = { gameTime = 0 },
	}, "Cable Deferred Shader")
	if not cableDeferredShader:Initialize() then
		Spring.Echo("[CableTree] Deferred shader compile failed; deferred lighting integration disabled")
		cableDeferredShader = nil
	end

	cableTemplateVBO, cableIndexVBO, cableDrawVAO = BuildCableTemplateVAO()
	if not cableDrawVAO then
		Spring.Echo("[CableTree] Failed to create cable template VAO")
		gadgetHandler:RemoveGadget()
		return
	end

	-- Per-edge coverage SSBO. Spring's VBO API requires vec4-aligned attribs,
	-- so each slot is one vec4 (size counts vec4s here); we only use .x (the
	-- coverage uint).
	-- Bit `i` of slot[s].x = "segment i of the cable in slot s has been in LOS
	-- at least once". Persistent across frames; initial values zero.
	-- gl.GetVBO(target, freqUpdated_bool). freqUpdated=true → GL_DYNAMIC_DRAW
	-- on the underlying buffer, suitable for shader writes. Defaulting to
	-- false marks it static, which on some drivers traps shader stores.
	coverageSSBO = gl.GetVBO(GL.SHADER_STORAGE_BUFFER, true)
	if coverageSSBO then
		coverageSSBO:Define(COVERAGE_MAX_SLOTS, {
			{ id = 0, name = "coverageData", size = 1 },
		})
		local zeros = {}
		for i = 1, 4 * COVERAGE_MAX_SLOTS do zeros[i] = 0 end
		coverageSSBO:Upload(zeros)
	else
		Spring.Echo("[CableTree] SSBO unsupported; ghosting disabled")
		cableGhosts = false
	end

	-- Topology side: register chat command + scan existing pylons.
	InitTopology()
end

-- Local viewer changed team / spec state (e.g. /team N, going spec, joining
-- as player). Re-tag every edge's cached own/enemy flag against the new
-- viewer, drop ghosts whose ally is now own-side (you can see them live —
-- a ghost duplicate would render on top), and force a live VBO rebuild so
-- the per-vert isOwn flag flips this frame instead of waiting for the next
-- sync tick. Filtered to the local player so other players' team changes
-- don't trigger the work.
function gadget:PlayerChanged(playerID)
	if playerID ~= Spring.GetLocalPlayerID() then return end
	local touched = false
	for ally, edges in pairs(edgesByAllyTeam) do
		local ownAlly = isOwnAlly(ally)
		for _, e in pairs(edges) do
			if e.isOwnAlly ~= ownAlly then
				e.isOwnAlly = ownAlly
				touched = true
			end
		end
	end
	-- Ghosts only exist for enemy edges. If a previously-enemy ally is now
	-- own-side (spec switched into them, or you joined the team), the live
	-- render is authoritative; drop the stale ghost snapshots.
	for k, g in pairs(ghostEdges) do
		local edge = renderEdgesByKey and renderEdgesByKey[k]
		if edge and edge.isOwnAlly then
			ghostEdges[k] = nil
			ghostNeedsRebuild = true
		end
	end
	if touched then		needsRebuild = true
	end
end

function gadget:Shutdown()
	if cableBakeShader then cableBakeShader:Finalize(); cableBakeShader = nil end
	if cableShader then cableShader:Finalize(); cableShader = nil end
	if cableShadowShader then cableShadowShader:Finalize(); cableShadowShader = nil end
	if cableDeferredShader then cableDeferredShader:Finalize(); cableDeferredShader = nil end
	if cableDrawVAO then cableDrawVAO:Delete(); cableDrawVAO = nil end
	if cableTemplateVBO then cableTemplateVBO:Delete(); cableTemplateVBO = nil end
	if cableIndexVBO then cableIndexVBO:Delete(); cableIndexVBO = nil end
	if liveEdgeSSBO then liveEdgeSSBO:Delete(); liveEdgeSSBO = nil end
	if liveBakedSSBO then liveBakedSSBO:Delete(); liveBakedSSBO = nil end
	if ghostEdgeSSBO then ghostEdgeSSBO:Delete(); ghostEdgeSSBO = nil end
	if ghostBakedSSBO then ghostBakedSSBO:Delete(); ghostBakedSSBO = nil end
	if coverageSSBO then coverageSSBO:Delete(); coverageSSBO = nil end
end

