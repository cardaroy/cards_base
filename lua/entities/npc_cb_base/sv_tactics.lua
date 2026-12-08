-- Combat moves (Phase 3). Runs from CB_Process (scheduler round-robin), never per tick.
--
-- Visible enemy, by distance against the unit's Range = { min, ideal, max }:
--   beyond max    chase     step toward ideal range (at most CB_MoveStep per move)
--   inside min    retreat   step away, facing the enemy
--   in the band   cover / flank / strafe / hold (ranged); engage = hold and face (melee)
--                 cover then hides and peeks out to shoot (sv_cover.lua)
-- Remembered (not visible): investigate the last known position, then search (hold).
-- Aimed at by a player: sidestep (chance = CB_Agility, cooldown 1.5-3 s).
--
-- Every spot comes from a straight-line probe (cb/sv_move.lua), so the direct mover walks it
-- with no engine route. When the line toward the goal is blocked, one engine route to the goal
-- is allowed per cb_route_cooldown seconds and within cb_route_budget per tick.
-- Stuck escalation (CB_StuckCheck, from CB_Tick): re-pick, then a random sidestep, then a
-- teleport to the last good position, only when no player has the NPC in PVS.

local cv_tactics = CreateConVar("cb_tactics", "1", FCVAR_ARCHIVE, "cb NPCs choose combat moves (chase, keep range, flank, cover, investigate); 0 = perceive and face only", 0, 1)
local cv_routeCD = CreateConVar("cb_route_cooldown", "3", FCVAR_ARCHIVE, "min seconds between engine route fallbacks per NPC", 0.5, 30)
local cv_rushers = CreateConVar("cb_rushers_per_target", "2", FCVAR_ARCHIVE, "how many cb NPCs at once move in on a target that went out of sight; the rest watch the spot", 0, 32)
local cv_routeMax = CreateConVar("cb_route_maxdist", "2500", FCVAR_ARCHIVE, "engine route fallback only for goals within this distance (no long-range pathing)", 200, 8000)

local TOWARD  = { 0, 25, -25, 50, -50 }
local AWAY    = { 180, 150, -150, 120, -120, 90, -90 }
local FLANK_L = { 70, 90, 50, 110 }
local FLANK_R = { -70, -90, -50, -110 }

local sqrt = math.sqrt

local function count(k)
	local s = CB.Stats
	s[k] = (s[k] or 0) + 1
end

function ENT:CB_SetTactic(name)
	self.cb_tactic = name
	count("t_" .. name)
end

-- The straight line toward `goal` was blocked: leap onto a ledge / across a gap if the goal
-- side has one within reach, else the engine route fallback. Leap search is cooled down per
-- NPC (1 s when nothing found, 4 s after a missed landing) so a plain wall costs one search.
-- Landing toward `goal` (beside it first when `near`), skipping a landing that just failed.
-- Returns land, edgeL, edgeTop or nil.
function ENT:CB_FindLeapTo(goal, near, now)
	local land, e, top
	if near then land, e, top = CB.FindLeapNear(self, goal, self.CB_LeapUp, self.CB_LeapDist, 20) end
	if not land then
		land, e, top = CB.FindLeap(self, CB.Bearing(self:GetPos(), goal), self.CB_LeapUp, self.CB_LeapDist, near and 16 or 24, goal.z)
	end
	local b = self.cb_badLand
	if land and b and now < b.untilT then
		local dx, dy, dz = land.x - b.x, land.y - b.y, land.z - b.z
		if dx * dx + dy * dy + dz * dz < 64 * 64 then return nil end
	end
	return land, e, top
end

-- Ranged units walk round what's in the way (a crate) before leaping onto it; melee units
-- (magnaguards) leap: getting on top is how they reach people.
local AROUND_L = { 70, 100, -70, -100 }
local AROUND_R = { -70, -100, 70, 100 }

function ENT:CB_LeapOrRoute(goal, run, face, now)
	if self.CB_Range[3] > 300 then
		local pos = self:GetPos()
		local want = math.min(pos:Distance(goal), self.CB_MoveStep, 300)
		if want > 80 then
			local spot = CB.PickAlong(self, CB.Bearing(pos, goal), self:EntIndex() % 2 == 0 and AROUND_L or AROUND_R, want, 80, 12)
			if spot then
				count("t_around")
				self:CB_MoveDirect(spot, run, face)
				return true
			end
		end
	end
	if self.CB_CanLeap and now >= (self.cb_nextLeap or 0) and self:IsOnGround() then
		local land, e, top = self:CB_FindLeapTo(goal, false, now)
		if land then
			self:CB_Leap(land, e, top)
			self.cb_nextLeap = now + 1
			return true
		end
		self.cb_nextLeap = now + 1
	end
	return self:CB_RouteFallback(goal, run, face, now)
end

-- A point to face (where an enemy vanished): answers IsValid / GetPos like an entity, so the
-- facing code in CB_Tick and the direct mover take it as cb_faceEnt unchanged.
local function watchPoint(self)
	local wp = self.cb_watchPt
	if not wp then
		wp = { pos = Vector(), IsValid = function() return true end, GetPos = function(s) return s.pos end }
		self.cb_watchPt = wp
	end
	return wp
end

-- Heard a noise with nothing to fight (cb_noise from sv_perception): turn toward it for a moment
-- ("alert"), then move up to it ("investigate") and look around there. Forgotten after 10 s.
function ENT:CB_NoiseThink(now)
	local ns = self.cb_noise
	if not ns or now - ns.t > 10 then return false end
	if now < (self.cb_nextDecide or 0) then return true end
	local wp = watchPoint(self)
	wp.pos:SetUnpacked(ns.x, ns.y, ns.z + 40)
	local pos = self:GetPos()
	local dx, dy = ns.x - pos.x, ns.y - pos.y
	local d = math.sqrt(dx * dx + dy * dy)
	if now - ns.t0 < 1 or d <= 300 then
		self:CB_SetTactic("alert")
		if not self.cb_direct and not self.CurrentSchedule then self.cb_faceEnt = wp end
		self.cb_nextDecide = now + 0.5
		return true
	end
	if self.CurrentSchedule then return true end
	self:CB_SetTactic("investigate")
	local np = Vector(ns.x, ns.y, ns.z)
	local spot = CB.PickAlong(self, CB.Bearing(pos, np), TOWARD, math.min(d - 200, self.CB_MoveStep), 80, 12)
	if spot then self:CB_MoveDirect(spot, true, nil) else self:CB_LeapOrRoute(np, true, nil, now) end
	self.cb_nextDecide = now + 1
	return true
end

-- Rush slots: at most cb_rushers_per_target units move in on one unseen target at a time.
-- A slot is held for 3 s and renewed while investigating, so it frees itself when the unit
-- sees the target again, gives up or dies.
function ENT:CB_ClaimRush(e, now)
	local t = e.cb_rush
	if not t then t = {} e.cb_rush = t end
	if (t[self] or 0) > now then t[self] = now + 3 return true end
	local n = 0
	for npc, exp in pairs(t) do
		if exp <= now or not npc:IsValid() then t[npc] = nil else n = n + 1 end
	end
	if n >= cv_rushers:GetInt() then return false end
	t[self] = now + 3
	return true
end

-- Standing on a prop (crate, container) with the goal 40+ below: leap down toward it, trying
-- bearings round to the back. Walk probes refuse drops, so without this a unit that got onto
-- a crate stays there.
local DOWN_OFFS = { 0, 60, -60, 120, -120, 180 }
function ENT:CB_GetDown(goal, now)
	if not self.CB_CanLeap or now < (self.cb_nextLeap or 0) or not self:IsOnGround() then return false end
	local ge = self:GetGroundEntity()
	if not IsValid(ge) or ge:IsNPC() or ge:IsPlayer() or ge:IsNextBot() then return false end -- world: not valid
	local pos = self:GetPos()
	if goal.z > pos.z - 40 then return false end
	self.cb_nextLeap = now + 1
	local b = CB.Bearing(pos, goal)
	for i = 1, #DOWN_OFFS do
		local land, e, top = CB.FindLeap(self, b + DOWN_OFFS[i], self.CB_LeapUp, self.CB_LeapDist, 8, goal.z)
		if land and land.z < pos.z - 24 then
			self:CB_SetTactic("drop")
			self:CB_Leap(land, e, top)
			return true
		end
	end
	self.cb_nextLeap = now + 3 -- prop-built maps: the floor itself can be a prop; don't search every second
	CB.Debug(1, "%s on %s, %.0f above its goal, found no way down", tostring(self), ge:GetClass(), pos.z - goal.z)
	return false
end

-- Engine route straight to `goal` (the line was blocked). Budgeted and rate-limited.
function ENT:CB_RouteFallback(goal, run, face, now)
	if now < (self.cb_nextRoute or 0) then return false end
	if CB.Stats.routes >= CB.cv_routes:GetInt() then return false end
	if self:GetPos():DistToSqr(goal) > cv_routeMax:GetFloat() ^ 2 then return false end
	count("t_route")
	self:CB_MoveTo(goal, run, face)
	-- Failed builds cost ~1-2 ms each: back off 2x per failure in a row (up to 8x).
	if self.cb_taskFailed then
		self.cb_routeFails = math.min((self.cb_routeFails or 0) + 1, 3)
	else
		self.cb_routeFails = 0
	end
	self.cb_nextRoute = now + cv_routeCD:GetFloat() * 2 ^ self.cb_routeFails
	return not self.cb_taskFailed
end

-- Where to stand relative to the enemy: at `dist` from it, on our side, spread by a per-NPC
-- slot so several melee units surround a target instead of queueing behind each other.
local function standPoint(npc, ep, pos, dist, spread)
	local back = CB.Bearing(ep, pos)
	if spread then back = back + ((npc:EntIndex() % 5) - 2) * 35 end
	local a = math.rad(back)
	return Vector(ep.x + math.cos(a) * dist, ep.y + math.sin(a) * dist, ep.z)
end

function ENT:CB_Decide(now)
	if not cv_tactics:GetBool() or not self.CB_Tactics then return false end
	local enemy = self.cb_enemy
	if not IsValid(enemy) then
		self:CB_CoverEnd("no enemy", now)
		if self:CB_NoiseThink(now) then return true end
		self.cb_tactic = nil
		return false -- caller falls back to idle / spike autododge
	end
	if now < (self.cb_nextDecide or 0) then return true end
	-- Busy with a schedule: wait for it, except a pursuit (chase / close in on a visible enemy),
	-- which re-aims while still moving. Committing to a whole move made melee units run to
	-- where the player had been, which was easy to kite.
	if self.CurrentSchedule and not (self.cb_direct and self.cb_enemyVis
		and (self.cb_tactic == "chase" or self.cb_tactic == "close")) then
		return true
	end

	if self.cb_cover then
		local handled = self:CB_CoverThink(now, enemy)
		if handled then return true end
	end

	local pos = self:GetPos()
	local r = self.CB_Range
	local step = self.CB_MoveStep
	local melee = r[3] <= 300

	-- On top of a crate with the enemy (or where it was last seen) below: get down first.
	local goal = self.cb_enemyVis and enemy:GetPos()
		or (self.cb_enemyLX and Vector(self.cb_enemyLX, self.cb_enemyLY, self.cb_enemyLZ))
	if goal and self:CB_GetDown(goal, now) then
		self.cb_nextDecide = now + 0.5
		return true
	end

	if self.cb_enemyVis then
		local ep = enemy:GetPos()
		local d = pos:Distance(ep)
		local bearing = CB.Bearing(pos, ep)
		-- Melee pursuit aims where the enemy will be: its velocity times the time to get there
		-- (at ~300 u/s), capped at 0.6 s so a strafing player doesn't throw it far off.
		local mp = ep
		if melee then
			local v = enemy:GetVelocity()
			local t = math.min(d / 300, 0.6)
			mp = Vector(ep.x + v.x * t, ep.y + v.y * t, ep.z)
		end

		-- Melee unit with the enemy on a higher or lower ledge within leap reach (horizontal): go
		-- straight for the leap. Checked before chase, otherwise the chase walks along the ledge
		-- wall / edge first.
		local dz = ep.z - pos.z
		if melee and math.abs(dz) > 40 and self.CB_CanLeap and enemy:IsOnGround() then -- not a player mid-jump
			local hx, hy = ep.x - pos.x, ep.y - pos.y
			if hx * hx + hy * hy < (self.CB_LeapDist + r[3]) ^ 2 then
				-- No leap (ramp, stairs, out of reach): far away, chase walks it below; already
				-- close (enemy just above/below on a ledge), try an engine route to it.
				local tac = dz > 0 and "climb" or "drop"
				if now >= (self.cb_nextLeap or 0) and self:IsOnGround() then
					local land, e, top = self:CB_FindLeapTo(ep, true, now)
					if land then
						self:CB_SetTactic(tac)
						self:CB_Leap(land, e, top)
						self.cb_nextLeap = now + 1
						self.cb_nextDecide = now + 0.5
						return true
					end
					self.cb_nextLeap = now + 1
				end
				if d <= r[3] then
					self:CB_SetTactic(tac)
					self:CB_RouteFallback(ep, true, nil, now)
					self.cb_nextDecide = now + 0.5
					return true
				end
			end
		end

		if d > r[3] then
			self:CB_SetTactic("chase")
			-- Melee units in the last 600 units head for their surround slot.
			local goal = standPoint(self, mp, pos, r[2] + 30, melee and d < 600)
			local gb = CB.Bearing(pos, goal)
			local gd = pos:Distance(goal)
			local want = math.min(gd, step)
			local spot = CB.PickAlong(self, gb, TOWARD, want, math.min(want, 120), 12)
			if spot then
				self:CB_MoveDirect(spot, true, d < r[3] * 1.5 and enemy or nil)
				self.cb_nextDecide = now + (self.CB_Quick and 0.15 or melee and 0.25 or 0.4)
			else
				self:CB_LeapOrRoute(goal, true, nil, now)
				self.cb_nextDecide = now + 1
			end
			return true
		end

		if d < r[1] then
			self:CB_SetTactic("retreat")
			local spot = CB.PickAlong(self, bearing, AWAY, math.min(r[2] - d, step), 80, 12)
			if spot then self:CB_MoveDirect(spot, true, enemy) end
			self.cb_nextDecide = now + 0.6
			return true
		end

		if melee then
			-- Inside Range max but outside the weapon's reach: keep closing in (Range max only
			-- says when to stop chasing; swings need the enemy within Reach, horizontally).
			local w = self.cb_weapon
			local reach = (w and w.Melee and w.Reach) or r[2]
			local hx, hy = ep.x - pos.x, ep.y - pos.y
			local hd = sqrt(hx * hx + hy * hy)
			if hd > reach * 0.75 then
				self:CB_SetTactic("close")
				local want = hd - reach * 0.5
				local spot = CB.PickAlong(self, CB.Bearing(pos, mp), TOWARD, want, math.min(want, 16), 8)
				if spot then self:CB_MoveDirect(spot, true, nil) end
				self.cb_nextDecide = now + 0.2
				return true
			end
			if self.cb_direct then self:CB_StopAll() end -- reached it mid-pursuit: stop here
			self:CB_SetTactic("engage") -- attacks: CB_CombatThink (sv_combat.lua)
			self.cb_nextDecide = now + (self.CB_Quick and 0.2 or 0.5)
			return true
		end

		-- The gun is blocked right in front (sv_combat CB_ShotClear) though the eyes see it: a short
		-- side step to get a clear line, alternating sides.
		if not melee and now - (self.cb_muzzleBlocked or 0) < 1 then
			self.cb_muzzleBlocked = nil
			self.cb_repoSide = not self.cb_repoSide
			local spot = CB.PickAlong(self, bearing, self.cb_repoSide and FLANK_L or FLANK_R, math.Rand(80, 200), 60, 8)
				or CB.PickAlong(self, bearing, self.cb_repoSide and FLANK_R or FLANK_L, math.Rand(80, 200), 60, 8)
			if spot then
				self:CB_SetTactic("reposition")
				self:CB_MoveDirect(spot, true, enemy)
				self.cb_nextDecide = now + 0.6
				return true
			end
		end

		local roll = math.random()
		local hp = self:Health() / math.max(self:GetMaxHealth(), 1)
		if now > (self.cb_nextCover or 0) and (hp < 0.5 or roll < self.CB_CoverChance) then
			self.cb_nextCover = now + 8
			-- Units that can crouch also use low cover (crates): hidden at crouched chest height.
			local map = self.cb_actMap
			local h = (map and map[ACT_CROUCHIDLE]) and 32 or 48
			local spot, how, why, via = CB.FindCover(self, enemy, 40, 500, 36, h)
			if spot then
				CB.Debug(1, "%s takes cover (%s, %.0f u away, hidden at %d)", tostring(self), how, pos:Distance(spot), h)
				local k = how == "ray" and "cover_ray" or "cover_prop"
				CB.Stats[k] = (CB.Stats[k] or 0) + 1
				self:CB_CoverStart(spot, enemy, now, h, via) -- hide and peek: sv_cover.lua
				return true
			end
			CB.Debug(1, "%s no cover: %s", tostring(self), why)
			CB.Stats.coverNoSpot = (CB.Stats.coverNoSpot or 0) + 1
		end
		if roll < 0.55 then
			if self.cb_flankSide == nil or now > (self.cb_flankUntil or 0) then
				self.cb_flankSide = math.random(0, 1) == 1
				self.cb_flankUntil = now + 10
			end
			local spot = CB.PickAlong(self, bearing, self.cb_flankSide and FLANK_L or FLANK_R, math.Rand(200, 450), 120, 10)
			if spot then
				self:CB_SetTactic("flank")
				self:CB_MoveDirect(spot, true, enemy)
			else
				self.cb_flankSide = not self.cb_flankSide -- that side is blocked; try the other next time
			end
			self.cb_nextDecide = now + math.Rand(0.8, 1.6)
		elseif roll < 0.8 then
			self:CB_SetTactic("strafe")
			self:CB_Dodge(enemy)
			self.cb_nextDecide = now + math.Rand(0.8, 1.8)
		else
			self:CB_SetTactic("hold")
			self.cb_nextDecide = now + math.Rand(1, 2.5)
		end
		return true
	end

	-- Remembered but not visible. First watch where it vanished for WatchTime (aiming there;
	-- sv_combat suppresses the spot), then up to cb_rushers_per_target units rush the last known
	-- position; the rest side-step once for a new angle on it and keep watching.
	local lx, ly, lz = self.cb_enemyLX, self.cb_enemyLY, self.cb_enemyLZ
	if lx then
		local wp = watchPoint(self)
		wp.pos:SetUnpacked(lx, ly, lz + 40)
		if self.cb_watchSeen ~= self.cb_enemySeen then -- sight just lost (cb_enemySeen holds while unseen)
			self.cb_watchSeen = self.cb_enemySeen
			local wt = self.CB_WatchTime or (melee and { 0, 0 } or { 2, 4 })
			self.cb_watchUntil = self.cb_enemySeen + math.Rand(wt[1], wt[2])
			self.cb_angled = nil
		end
		if now < self.cb_watchUntil then
			self:CB_SetTactic("watch")
			if not self.cb_direct and not self.CurrentSchedule then self.cb_faceEnt = wp end
			self.cb_nextDecide = math.min(now + 0.4, self.cb_watchUntil)
			return true
		end
		local dx, dy = lx - pos.x, ly - pos.y
		local d = sqrt(dx * dx + dy * dy)
		local lp = Vector(lx, ly, lz)
		if d <= 100 then
			self:CB_SetTactic("search")
		elseif melee or self:CB_ClaimRush(enemy, now) then
			self:CB_SetTactic("investigate")
			local spot = CB.PickAlong(self, CB.Bearing(pos, lp), TOWARD, math.min(d, step), math.min(d - 20, 80), 12)
			if spot then self:CB_MoveDirect(spot, true, nil) else self:CB_LeapOrRoute(lp, true, nil, now) end
		elseif not self.cb_angled then
			self.cb_angled = true
			local side = self:EntIndex() % 2 == 0 and FLANK_L or FLANK_R
			local spot = CB.PickAlong(self, CB.Bearing(pos, lp), side, math.Rand(150, 300), 100, 10)
			self:CB_SetTactic("angle")
			if spot then self:CB_MoveDirect(spot, true, wp) end
		else
			self:CB_SetTactic("watch")
			if not self.cb_direct and not self.CurrentSchedule then self.cb_faceEnt = wp end
		end
	end
	self.cb_nextDecide = now + 1
	return true
end

-- A player enemy aiming at us: sidestep. Called from CB_Process (every 0.25-0.75 s).
-- Dodge with the unit's Dodge sequences (root motion) to whichever side has 150 units clear.
function ENT:CB_DodgeAnim()
	local d = self.CB_Anims.Dodge
	if not d or self.cb_play or self.cb_leap or not self:IsOnGround() then return false end
	local yaw = self:GetAngles().y
	local first = math.random(0, 1) == 1
	for i = 1, 2 do
		local right = (i == 1) == first
		local spec = right and d.right or d.left
		-- probe() keeps 16 units off whatever it hits, so ask for 170 to accept 120+ clear (it asked
		-- 150 and needed 140: at most 134 ever came back, and no dodge ever passed).
		if spec and CB.PickAlong(self, yaw + (right and -90 or 90), { 0 }, 170, 120, 3) then
			self:CB_StopAll()
			self:CB_SetTactic("dodge")
			self:PlayAnim(spec, true, false, false, 0, { AutoMove = true })
			return true
		end
	end
	return false
end

function ENT:CB_CheckAimed(now)
	if self.cb_cover then return end -- in cover it ducks instead (sv_cover.lua)
	local e = self.cb_enemy
	-- Random dodges (VJ magnaguard: enemy in view within 1200, every 5-10 s).
	local dr = self.CB_Anims.DodgeRandom
	if dr and self.cb_enemyVis and IsValid(e) and now >= (self.cb_nextAnimDodge or 0)
		and self:GetPos():DistToSqr(e:GetPos()) < 1200 * 1200 then -- mid-move too, as VJ
		self.cb_nextAnimDodge = now + math.Rand(dr[1], dr[2])
		if self:CB_DodgeAnim() then
			self.cb_nextDecide = now + 0.5
			return
		end
	end
	if not self.cb_enemyVis or not IsValid(e) or not e:IsPlayer() then return end
	-- Plain sidesteps wait for the current move; Dodge sequences cut in (they stop it).
	if now < (self.cb_nextSidestep or 0) or (self.cb_direct and not self.CB_Anims.Dodge) then return end
	local eye, c = e:EyePos(), self:WorldSpaceCenter()
	local dx, dy, dz = c.x - eye.x, c.y - eye.y, c.z - eye.z
	local len = sqrt(dx * dx + dy * dy + dz * dz)
	if len < 1 or len > 3000 then return end
	local aim = e:GetAimVector()
	-- inside a cone about 40 units wide at our distance
	if (dx * aim.x + dy * aim.y + dz * aim.z) / len < math.cos(math.atan(40 / len)) then return end
	self.cb_nextSidestep = now + math.Rand(1.5, 3)
	if math.random() > self.CB_Agility then return end
	if self.CB_Anims.Dodge then
		if self:CB_DodgeAnim() then self.cb_nextDecide = now + 0.5 end
		return
	end
	self:CB_StopAll()
	self:CB_SetTactic("sidestep")
	self:CB_Dodge(e)
	self.cb_nextDecide = now + 0.8
end

---------------------------------------------------------------------------
-- Stuck detection (from CB_Tick while moving)
---------------------------------------------------------------------------
-- Would a player notice a short teleport? Anyone within 2500 units looking roughly toward it
-- (60-degree half cone). PVS alone is useless here: in open areas everyone is in PVS.
local function seenByAnyPlayer(ent)
	local c = ent:WorldSpaceCenter()
	for _, ply in player.Iterator() do
		if ply:Alive() then
			local eye = ply:EyePos()
			local dx, dy, dz = c.x - eye.x, c.y - eye.y, c.z - eye.z
			local d = sqrt(dx * dx + dy * dy + dz * dz)
			if d < 2500 then
				if d < 200 then return true end
				local aim = ply:GetAimVector()
				if (dx * aim.x + dy * aim.y + dz * aim.z) / d > 0.5 then return true end
			end
		end
	end
	return false
end

-- One escalation step for "can't make progress" (no movement in 1 s, or the engine reports a
-- movement failure): re-pick, then a random sidestep, then a short hidden teleport.
function ENT:CB_Escalate(now, why)
	count("stuck")
	if now - (self.cb_stuckFirst or 0) > 10 then self.cb_stuckFirst, self.cb_stuckN = now, 0 end
	local n = (self.cb_stuckN or 0) + 1
	self.cb_stuckN = n
	self:CB_StopAll()
	self.cb_failStreak = (self.cb_failStreak or 0) + 1
	self.cb_nextDecide = now + 0.5
	CB.Debug(1, "%s stuck: %s (%d in 10 s)", tostring(self), why, n)
	if n >= 4 then
		count("hardStuck")
		local gx = self.cb_goodX
		if gx then
			local p = self:GetPos()
			local dx, dy = gx - p.x, self.cb_goodY - p.y
			if dx * dx + dy * dy < 400 * 400 and not seenByAnyPlayer(self) then
				self:SetPos(Vector(gx, self.cb_goodY, self.cb_goodZ + 4))
				count("unstickTeleports")
				self.cb_stuckN = 0
				return
			end
		end
		self.cb_nextDecide = now + 2 -- can't hide a teleport: give it a breather before retrying
	elseif n >= 2 then
		local spot = CB.PickLocalSpot(self, 60, 200, 8, math.random(0, 359))
		if spot then self:CB_MoveDirect(spot, true, nil) end
	end
end

function ENT:CB_StuckCheck(now, px, py, moving)
	if not moving then self.cb_stuckT = nil return end
	local e = self.cb_enemy
	if e and e:IsValid() then
		local ep = e:GetPos()
		local dx, dy = ep.x - px, ep.y - py
		local near = self.CB_Range[3] + 80
		if dx * dx + dy * dy < near * near then self.cb_stuckT = nil return end
	end
	if not self.cb_stuckT then self.cb_stuckT, self.cb_stuckX, self.cb_stuckY = now, px, py return end
	if now - self.cb_stuckT < 1 then return end
	local dx, dy = px - self.cb_stuckX, py - self.cb_stuckY
	self.cb_stuckT, self.cb_stuckX, self.cb_stuckY = now, px, py
	if dx * dx + dy * dy > 256 then -- moved > 16 u in the last second
		if self:IsOnGround() then self.cb_goodX, self.cb_goodY, self.cb_goodZ = px, py, self:GetPos().z end
		return
	end
	self:CB_Escalate(now, "no progress")
end

-- Direct move blocked: shove a light physics prop out of the way (once per block).
function ENT:CB_PushBlocker(fx, fy)
	local ent = CB.BlockerAhead(self, fx, fy, 40)
	if not IsValid(ent) or ent:GetClass() ~= "prop_physics" then return end
	local phys = ent:GetPhysicsObject()
	if not IsValid(phys) or not phys:IsMoveable() or phys:GetMass() > 200 then return end
	phys:Wake()
	phys:ApplyForceCenter(Vector(fx, fy, 0.25) * phys:GetMass() * 250)
	count("pushes")
end
