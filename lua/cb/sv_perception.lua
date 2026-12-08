-- Perception: budgeted line of sight with a per-pair cache, hearing from events, target choice.
--
-- LOS: at most cb_los_budget traces per tick across all cb NPCs. Each NPC caches its result
-- per target for cb_los_ttl seconds; past the budget the cached (or unknown) answer is used,
-- so LOS degrades to staler answers under load instead of costing more.
-- Hearing: gunfire (EntityFireBullets, throttled per shooter) and explosions (blast damage)
-- go into a small ring buffer; NPCs read the recent events near them when they think.
-- Target choice: hostile combatants from CB.Index within sight range, scored by distance with
-- bonuses for whoever hurt us or was heard; the current target is kept unless a new one
-- scores clearly better (cb_target_switch).

local cv_losBudget = CreateConVar("cb_los_budget", "16", FCVAR_ARCHIVE, "max line-of-sight traces per tick for all cb NPCs", 2, 256)
local cv_losTTL    = CreateConVar("cb_los_ttl", "0.5", FCVAR_ARCHIVE, "seconds a line-of-sight result stays cached per NPC/target pair", 0.1, 5)
local cv_switch    = CreateConVar("cb_target_switch", "0.7", FCVAR_ARCHIVE, "a new target must score below this fraction of the current one to replace it", 0.1, 1)
local cv_memory    = CreateConVar("cb_target_memory", "8", FCVAR_ARCHIVE, "seconds an unseen target is remembered (last known position)", 0, 60)
local cv_sight     = CreateConVar("cb_sight_range", "8000", FCVAR_ARCHIVE, "default sight range for units that don't set SightRange", 500, 20000)

local st = CB.Stats
st.los, st.losMax = 0, 0

---------------------------------------------------------------------------
-- Line of sight
---------------------------------------------------------------------------
local trOut = {}
local trIn = { mask = MASK_BLOCKLOS, output = trOut }

local function aimPoint(ent)
	if ent:IsPlayer() then return ent:EyePos() end
	return ent:WorldSpaceCenter()
end

-- true / false, or nil when unknown (no cached answer and the tick's budget is spent).
function CB.CanSee(npc, target, now)
	local ct = npc.cb_losT
	if not ct then ct = {} npc.cb_losT = ct npc.cb_losV = {} end
	local t = ct[target]
	if t then
		-- Far pairs change slowly on screen: TTL grows with distance (+1 s per 4000 units).
		local a, b = npc:GetPos(), target:GetPos()
		local dx, dy = a.x - b.x, a.y - b.y
		if now - t < cv_losTTL:GetFloat() + math.sqrt(dx * dx + dy * dy) / 4000 then return npc.cb_losV[target] end
	end
	if st.los >= cv_losBudget:GetInt() then
		if t then return npc.cb_losV[target] end
		return nil
	end
	st.los = st.los + 1
	trIn.start = npc:EyePos()
	trIn.endpos = aimPoint(target)
	trIn.filter = npc
	util.TraceLine(trIn)
	local vis = not trOut.Hit or trOut.Entity == target
	ct[target], npc.cb_losV[target] = now, vis
	return vis
end

-- Drop cache entries for targets that went away (called when an NPC thinks).
local function pruneLOS(npc, now)
	local ct, cv = npc.cb_losT, npc.cb_losV
	if not ct then return end
	for ent, t in pairs(ct) do
		if not ent:IsValid() or now - t > 10 then ct[ent], cv[ent] = nil, nil end
	end
end

---------------------------------------------------------------------------
-- Hearing (events only)
---------------------------------------------------------------------------
local RING = 64
local evX, evY, evZ, evEnt, evT, evR = {}, {}, {}, {}, {}, {}
local evHead = 0
local lastShot = setmetatable({}, { __mode = "k" }) -- shooter -> time, weak keys

local function pushEvent(x, y, z, ent, radius, now)
	evHead = evHead % RING + 1
	evX[evHead], evY[evHead], evZ[evHead], evEnt[evHead], evT[evHead], evR[evHead] = x, y, z, ent, now, radius
end
CB.PushSoundEvent = function(pos, ent, radius) pushEvent(pos.x, pos.y, pos.z, ent, radius, CurTime()) end

hook.Add("EntityFireBullets", "cb_hearing", function(ent)
	if #CB.List == 0 or not IsValid(ent) then return end
	local now = CurTime()
	local t = lastShot[ent]
	if t and now - t < 0.3 then return end -- one event per shooter per 0.3 s
	lastShot[ent] = now
	local p = ent:GetPos()
	pushEvent(p.x, p.y, p.z, ent, 2500, now)
end)

hook.Add("EntityTakeDamage", "cb_hearing", function(_, dmg)
	if #CB.List == 0 or not dmg:IsDamageType(DMG_BLAST) then return end
	local p = dmg:GetDamagePosition()
	pushEvent(p.x, p.y, p.z, dmg:GetAttacker(), 3500, CurTime())
end)

---------------------------------------------------------------------------
-- Target choice
---------------------------------------------------------------------------
-- A target stays valid only while alive, targetable (no FL_NOTARGET) and still hostile
-- (factions can change mid-fight via cb_faction or an LVS driver getting out).
function CB.IsValidTarget(myFac, ent)
	if not IsValid(ent) then return false end
	if ent:IsPlayer() then
		if not ent:Alive() or ent:IsFlagSet(FL_NOTARGET) then return false end
	elseif ent.cb_dead or ent._Dead == true or ent:IsFlagSet(FL_NOTARGET) then
		return false
	elseif ent.LVS then
		if ent.GetHP and ent:GetHP() <= 0 then return false end
	elseif ent:Health() <= 0 then
		return false
	end
	return CB.Hostile(myFac, CB.FactionOf(ent))
end

local found = {}
local candI, candS = {}, {}
local cos, rad = math.cos, math.rad
local Hostile = CB.Hostile

function CB.Perceive(npc, now)
	st.perceive = (st.perceive or 0) + 1
	local myFac = npc.cb_faction
	if not myFac then return end
	local p = npc:GetPos()
	local px, py, pz = p.x, p.y, p.z
	local I = CB.Index

	-- Hearing: hostile sources of recent events within their radius (and our hearing range).
	local heard = npc.cb_heard
	if not heard then heard = {} npc.cb_heard = heard end
	local hearMul = npc.CB_HearRange or 1
	for k = 1, RING do
		local t = evT[k]
		if t and now - t < 1.0 and t > (npc.cb_lastHear or 0) then
			local src = evEnt[k]
			if IsValid(src) and src ~= npc then
				local r = evR[k] * hearMul
				local dx, dy, dz = evX[k] - px, evY[k] - py, evZ[k] - pz
				if dx * dx + dy * dy + dz * dz < r * r and Hostile(myFac, CB.FactionOf(src)) then
					heard[src] = now
				end
			end
		end
	end
	npc.cb_lastHear = now

	-- Candidates: hostile, within sight range; in the vision cone, or heard / hurt us recently.
	local range = npc.CB_SightRange or cv_sight:GetFloat()
	local n = CB.IndexQuery(px, py, pz, range, found)
	local fwd = npc:GetForward()
	local fx, fy = fwd.x, fwd.y
	local coneCos = cos(rad((npc.CB_FOV or 150) * 0.5))
	local cur = npc.cb_enemy
	if cur ~= nil and not CB.IsValidTarget(myFac, cur) then
		npc:CB_SetEnemy(nil, now)
		cur = nil
	end
	local attacker, attackedAt = npc.cb_attacker, npc.cb_attackedAt or 0
	local m = 0
	for k = 1, n do
		local i = found[k]
		local ent = I.ent[i]
		if ent ~= npc and Hostile(myFac, I.fac[i]) and ent:IsValid() then
			local dx, dy, dz = I.x[i] - px, I.y[i] - py, I.z[i] - pz
			local d = math.sqrt(dx * dx + dy * dy + dz * dz)
			local h = heard[ent]
			local recentHit = ent == attacker and now - attackedAt < 5
			local inCone = d < 1 or (dx * fx + dy * fy) / math.max(math.sqrt(dx * dx + dy * dy), 1) >= coneCos
			if inCone or recentHit or ent == cur or (h and now - h < 5) then
				local s = d
				if recentHit then s = s - 1500 end
				if h and now - h < 5 then s = s - 500 end
				m = m + 1
				candI[m], candS[m] = ent, s
			end
		end
	end
	for k = m + 1, #candI do candI[k], candS[k] = nil, nil end

	-- Visible candidates, best score first: selection without sorting (m is small), LOS
	-- checked only for the few best until one is visible.
	local best, bestS
	local curS, curVis
	for _ = 1, math.min(m, 4) do
		local bi, bs
		for k = 1, m do
			if candI[k] and (not bs or candS[k] < bs) then bi, bs = k, candS[k] end
		end
		if not bi then break end
		local ent = candI[bi]
		candI[bi] = false
		local vis = CB.CanSee(npc, ent, now)
		if ent == cur then curS, curVis = bs, vis end
		if vis and not best then best, bestS = ent, bs end
		if best and (curS or not cur) then break end
	end
	-- Current target's own LOS if it wasn't among the checked ones.
	if IsValid(cur) and curVis == nil then curVis = CB.CanSee(npc, cur, now) end

	-- Stickiness: keep the current target while visible unless the new one is clearly better.
	local pick = best
	if IsValid(cur) and curVis then
		if not best or best == cur or not curS or bestS >= curS * cv_switch:GetFloat() then pick = cur end
	end

	if pick then
		if pick ~= cur then npc:CB_SetEnemy(pick, now) end
		npc.cb_enemyVis = true
		npc.cb_enemySeen = now
		local ep = pick:GetPos()
		npc.cb_enemyLX, npc.cb_enemyLY, npc.cb_enemyLZ = ep.x, ep.y, ep.z
	elseif IsValid(cur) and now - (npc.cb_enemySeen or 0) < cv_memory:GetFloat() then
		npc.cb_enemyVis = false -- remembered: last known position stays
	elseif cur ~= nil then
		npc:CB_SetEnemy(nil, now)
	end

	if (npc.cb_pruneAt or 0) < now then
		npc.cb_pruneAt = now + 5
		pruneLOS(npc, now)
		for ent, t in pairs(heard) do if not ent:IsValid() or now - t > 10 then heard[ent] = nil end end
	end
end
