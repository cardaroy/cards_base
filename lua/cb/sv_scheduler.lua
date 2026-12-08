-- One global Think for every cb NPC (no per-NPC hooks: each hook.Add/Remove rebuilds the
-- Srlion GetTable cache). Per tick:
--   * tier check for a small slice of NPCs (nearest-player distance + PVS)
--   * cheap upkeep for NPCs that are moving (pose params, facing); mid tier every other tick
--   * a round-robin slice of CB_Process calls, capped by cb_proc_per_tick
-- Tiers: 1 near (full rate), 2 mid (half rate), 3 asleep (no AI; see ENT:CB_Sleep).
-- Timing goes into CB.Stats so the spikes and perfprobe_sv can be compared.

CB.List = CB.List or {}   -- array of NPCs, stable order for round-robin
local list = CB.List
local cursor, tierCursor = 1, 1

local cv_slice    = CreateConVar("cb_proc_per_tick", "4", FCVAR_ARCHIVE, "max cb NPCs processed per tick (hard cap; cb_proc_budget_ms usually stops first under load)", 1, 64)
local cv_budget   = CreateConVar("cb_proc_budget_ms", "0.5", FCVAR_ARCHIVE, "per-tick time budget for the process slice in ms; at least one NPC is always processed", 0.05, 10)
local cv_interval = CreateConVar("cb_proc_interval", "0.25", FCVAR_ARCHIVE, "minimum seconds between CB_Process calls per NPC (near tier)", 0.05, 2)
local cv_near     = CreateConVar("cb_tier_near", "2500", FCVAR_ARCHIVE, "within this distance of a player an NPC runs at full rate", 256, 16384)
local cv_far      = CreateConVar("cb_tier_far", "5000", FCVAR_ARCHIVE, "beyond this distance from every player an NPC sleeps", 512, 32768)
local cv_tierPer  = CreateConVar("cb_tier_per_tick", "2", FCVAR_ARCHIVE, "NPCs whose tier is re-checked per tick", 1, 32)
local cv_traces   = CreateConVar("cb_trace_budget", "24", FCVAR_ARCHIVE, "max movement traces per tick; NPCs past it wait for the next tick", 4, 256)
local cv_routes   = CreateConVar("cb_route_budget", "1", FCVAR_ARCHIVE, "max new engine routes per tick (route builds are synchronous and can take ~2 ms on prop-dense maps)", 1, 16)
CB.cv_routes = cv_routes
CB.cv_directDodge = CreateConVar("cb_direct_dodge", "1", FCVAR_ARCHIVE, "dodges step along the traced line themselves (no engine route build; 0 = engine routes)", 0, 1)
CB.cv_routeNoJump = CreateConVar("cb_route_nojump", "0", FCVAR_ARCHIVE, "build dodge routes without jump fallback (A/B test for prop-dense maps)", 0, 1)
local cv_sleep    = CreateConVar("cb_sleep", "1", FCVAR_ARCHIVE, "allow far NPCs to sleep (0 = never)", 0, 1)

CB.TIER_NEAR, CB.TIER_MID, CB.TIER_SLEEP = 1, 2, 3

function CB.CanSpawnMore()
	return #list < CB.cv_max:GetInt()
end

function CB.Register(npc)
	if CB.Active[npc] then return end
	CB.Active[npc] = true
	npc.cb_tier = CB.TIER_NEAR
	list[#list + 1] = npc
end

function CB.Unregister(npc)
	if not CB.Active[npc] then return end
	CB.Active[npc] = nil
	for i = #list, 1, -1 do
		if list[i] == npc then table.remove(list, i) break end
	end
	if cursor > #list then cursor = 1 end
	if tierCursor > #list then tierCursor = 1 end
end

---------------------------------------------------------------------------
-- Player positions, refreshed every 0.5 s (one GetPos per player) so tier checks
-- allocate nothing. Flat arrays: px[i], py[i], pz[i], pent[i].
---------------------------------------------------------------------------
local px, py, pz, pent, pcount = {}, {}, {}, {}, 0
local nextPlayerRefresh = 0

local function refreshPlayers(now)
	if now < nextPlayerRefresh then return end
	nextPlayerRefresh = now + 0.5
	local n = 0
	for _, ply in player.Iterator() do
		if ply:Alive() then
			n = n + 1
			local p = ply:GetPos()
			px[n], py[n], pz[n], pent[n] = p.x, p.y, p.z, ply
		end
	end
	for i = n + 1, pcount do pent[i] = nil end
	pcount = n
end

-- Returns nearest-player distance squared and whether any player has the NPC in PVS
-- (PVS only tested when the distance alone doesn't decide).
local function evalTier(npc, nearSq, farSq, asleep)
	local p = npc:GetPos()
	local x, y, z = p.x, p.y, p.z
	local best = math.huge
	for i = 1, pcount do
		local dx, dy, dz = px[i] - x, py[i] - y, pz[i] - z
		local d = dx * dx + dy * dy + dz * dz
		if d < best then best = d end
	end
	-- Hysteresis: a sleeping NPC must come 10% inside the far range to wake, so it doesn't flap.
	local far = asleep and farSq * 0.81 or farSq
	if best < nearSq then return CB.TIER_NEAR, best end
	if best >= far then return CB.TIER_SLEEP, best end
	for i = 1, pcount do
		local ply = pent[i]
		if ply:IsValid() and ply:TestPVS(npc) then return CB.TIER_MID, best end
	end
	return CB.TIER_SLEEP, best
end

local SysTime, CurTime = SysTime, CurTime
local stats = CB.Stats
stats.ms, stats.msMax, stats.procs = 0, 0, 0
stats.near, stats.mid, stats.asleep = 0, 0, 0

hook.Add("Think", "cb_scheduler", function()
	local n = #list
	local tick = stats.tick + 1
	stats.tick = tick
	if (stats.los or 0) > (stats.losMax or 0) then stats.losMax = stats.los end
	stats.traces, stats.routes, stats.routeMsTick, stats.los = 0, 0, 0, 0
	-- Blaster bolts in flight (cb/sv_bolts.lua); they outlive their shooters, so before the empty
	-- check. Their time counts toward the tick (a bolt hit runs the target's damage hooks).
	local tb = SysTime()
	if CB.BoltsThink then CB.BoltsThink(CurTime()) end
	tb = SysTime() - tb
	if tb * 1000 > (stats.boltMsMax or 0) then stats.boltMsMax = tb * 1000 end
	if n == 0 then return end

	local t0 = SysTime() - tb
	local mem0 = collectgarbage("count")
	local now = CurTime()
	local tTier, tUp

	-- drop invalid entries
	for i = n, 1, -1 do
		local npc = list[i]
		if not npc:IsValid() then
			table.remove(list, i)
			CB.Active[npc] = nil
		end
	end
	n = #list
	if n == 0 then return end
	if cursor > n then cursor = 1 end
	if tierCursor > n then tierCursor = 1 end

	-- combatant index (cb/sv_index.lua), rebuilt every cb_index_interval
	local rebuilt = CB.IndexRebuild(now)
	local tIdx = SysTime()

	-- tier checks: a small slice per tick
	refreshPlayers(now)
	local near, far = cv_near:GetFloat(), cv_far:GetFloat()
	local nearSq, farSq = near * near, far * far
	local canSleep = cv_sleep:GetBool() and pcount > 0
	for _ = 1, math.min(cv_tierPer:GetInt(), n) do
		local npc = list[tierCursor]
		tierCursor = tierCursor % n + 1
		local tier
		if pcount == 0 then
			tier = cv_sleep:GetBool() and CB.TIER_SLEEP or CB.TIER_NEAR -- empty server: everything sleeps
		else
			tier = evalTier(npc, nearSq, farSq, npc.cb_tier == CB.TIER_SLEEP)
			if tier == CB.TIER_SLEEP and not canSleep then tier = CB.TIER_MID end
		end
		if tier ~= npc.cb_tier then npc:CB_SetTier(tier) end
	end
	tTier = SysTime()

	-- upkeep: moving NPCs; mid tier on even ticks only
	local even = tick % 2 == 0
	local cNear, cMid, cSleep = 0, 0, 0
	local slowU, slowUNpc = 0, nil
	for i = 1, n do
		local npc = list[i]
		if not npc then break end -- one was unregistered mid-loop (died in CB_Tick): list shrank
		local t = npc.cb_tier
		if t == CB.TIER_NEAR then cNear = cNear + 1
		elseif t == CB.TIER_MID then cMid = cMid + 1
		else cSleep = cSleep + 1 end
		if npc.cb_tickWork and (t == CB.TIER_NEAR or (t == CB.TIER_MID and even)) then
			local tu = SysTime()
			npc:CB_Tick(now)
			tu = SysTime() - tu
			if tu > slowU then slowU, slowUNpc = tu, npc end
		end
		-- Player-anim units: publish the server's sequence number for client remapping
		-- (cb/sh_animsync.lua). NetworkVars only send on change.
		if npc.cb_remap and t ~= CB.TIER_SLEEP then
			local s = npc:GetSequence()
			if s ~= npc.cb_netSeq then npc.cb_netSeq = s npc:SetCBSeq(s) end
		end
	end
	stats.near, stats.mid, stats.asleep = cNear, cMid, cSleep
	tUp = SysTime()

	-- round-robin process slice (sleeping NPCs are skipped and don't use a slot)
	local slice, interval, done = cv_slice:GetInt(), cv_interval:GetFloat(), 0
	local traceBudget, routeBudget = cv_traces:GetInt(), cv_routes:GetInt()
	-- Time budget: stop once this stage has used cb_proc_budget_ms. The NPCs left over keep
	-- their place in the round-robin and run next tick (cb_nextProc is only set when processed).
	local deadline = tUp + cv_budget:GetFloat() / 1000
	local slowP, slowNpc = 0, nil
	for _ = 1, n do
		if done >= slice or stats.traces >= traceBudget or stats.routes >= routeBudget then break end
		if done > 0 and SysTime() >= deadline then stats.budgetHits = (stats.budgetHits or 0) + 1 break end
		local npc = list[cursor]
		if not npc then cursor = 1 break end -- list shrank mid-loop (an NPC was unregistered)
		cursor = cursor % n + 1
		local t = npc.cb_tier
		if t ~= CB.TIER_SLEEP and now >= (npc.cb_nextProc or 0) then
			local iv = npc.CB_ProcInterval or interval
			npc.cb_nextProc = now + (t == CB.TIER_MID and iv * 2 or iv)
			local tp = SysTime()
			npc:CB_Process(now)
			tp = SysTime() - tp
			if tp > slowP then slowP, slowNpc = tp, npc end
			done = done + 1
		end
	end

	local t1 = SysTime()
	local ms = (t1 - t0) * 1000
	stats.ms = stats.ms * 0.95 + ms * 0.05
	if ms > stats.msMax then
		-- Remember what the worst tick was spent on (shown by cb_spike_stats).
		stats.msMax = ms
		stats.maxSplit = string.format("bolts %.3f / index %.3f%s / tier %.3f / upkeep %.3f / process %.3f ms (route builds %.3f ms), %d traces, %d LOS, %d routes, %d procs",
			tb * 1000, (tIdx - t0 - tb) * 1000, rebuilt and " (rebuilt)" or "", (tTier - tIdx) * 1000, (tUp - tTier) * 1000, (t1 - tUp) * 1000,
			stats.routeMsTick or 0, stats.traces, stats.los or 0, stats.routes, done)
		-- Lua memory dropping inside the tick = a GC step ran in it (its cost lands on us).
		local freed = mem0 - collectgarbage("count")
		if freed > 0 then stats.maxSplit = stats.maxSplit .. string.format(", GC step freed %.0f KB", freed) end
		if slowUNpc then
			stats.maxSplit = stats.maxSplit .. string.format(" | slowest upkeep %.3f ms: %s", slowU * 1000, tostring(slowUNpc))
		end
		if slowNpc then
			stats.maxSplit = stats.maxSplit .. string.format(" | slowest proc %.3f ms: %s tactic %s",
				slowP * 1000, tostring(slowNpc), IsValid(slowNpc) and tostring(slowNpc.cb_tactic) or "?")
		end
	end
	stats.procs = done
end)
