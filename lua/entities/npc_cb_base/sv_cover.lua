-- Cover with peeking (Phase 4). Started by CB_Decide's cover pick (sv_tactics.lua); while
-- self.cb_cover is set, CB_CoverThink runs before the normal decision, so a hidden enemy doesn't
-- turn into "investigate".
--
--   go    run to the cover spot, facing the enemy
--   hide  1.2-2.5 s out of sight; no shots (grenades may still arc over). Low cover (head
--         visible over it) on a unit with a crouch idle: crouched. Entering hide re-checks that
--         the spot still hides it (1 trace): flanked = leave.
--   peek  low cover: stand up; tall cover: step out sideways to a spot picked on arrival that
--         sees the enemy. 1.4-2.4 s of shooting; a player aiming at it cuts the peek short
--         (after 0.6 s).
--   back  (tall cover) step back to the spot, then hide again
-- After 2-4 peeks, 10-16 s, or when hit while hidden, the enemy gets inside Range min, or the
-- enemy changes: leave, and the normal decision picks the next move at once.

local Rand, sqrt = math.Rand, math.sqrt

local function count(k)
	local s = CB.Stats
	s[k] = (s[k] or 0) + 1
end

local function countEnd(reason)
	local s = CB.Stats
	s.coverEnd = s.coverEnd or {}
	s.coverEnd[reason] = (s.coverEnd[reason] or 0) + 1
end

-- Player e aiming at npc, within a cone about 50 units wide at its distance.
local function aimedBy(e, npc)
	if not e:IsPlayer() then return false end
	local eye, c = e:EyePos(), npc:WorldSpaceCenter()
	local dx, dy, dz = c.x - eye.x, c.y - eye.y, c.z - eye.z
	local len = sqrt(dx * dx + dy * dy + dz * dz)
	if len < 1 then return true end
	local aim = e:GetAimVector()
	return (dx * aim.x + dy * aim.y + dz * aim.z) / len >= math.cos(math.atan(50 / len))
end

-- Sideways spot (either side, 40-90 units) from which the enemy can be seen.
local function findPeek(self, enemy)
	local b = CB.Bearing(self:GetPos(), enemy:GetPos())
	local first = math.random(0, 1) == 1 and 90 or -90
	for _, side in ipairs({ first, -first }) do
		local p = CB.PickAlong(self, b + side, { 0, side > 0 and -20 or 20 }, 90, 40, 4)
		if p and not CB.HiddenFrom(p, enemy, 56) then return p end
	end
end

function ENT:CB_SetCrouch(on)
	on = on or nil
	if self.cb_crouch == on then return end
	self.cb_crouch = on
	if not (self.cb_direct or self.cb_play or self.cb_leap or self.CurrentSchedule) then
		self:ResetIdealActivity(ACT_IDLE)
	end
end

-- via: a waypoint round the side of the prop when the straight walk to the spot goes through it.
function ENT:CB_CoverStart(spot, enemy, now, h, via)
	self.cb_cover = {
		spot = spot, enemy = enemy, phase = "go", h = h or 48, -- h: height it must be hidden at
		via = via, leaveT = now + Rand(10, 16), peeks = 0, maxPeeks = math.random(2, 4),
	}
	self:CB_SetTactic("cover")
	count("coverStarts")
	self:CB_MoveDirect(via or spot, true, enemy)
	self.cb_nextDecide = now + 0.3
end

function ENT:CB_CoverEnd(reason, now)
	if not self.cb_cover then return end
	self.cb_cover = nil
	countEnd(reason)
	self:CB_SetCrouch(false)
	self.cb_nextCover = (now or CurTime()) + Rand(5, 10)
	CB.Debug(1, "%s leaves cover (%s)", tostring(self), reason)
end

function ENT:CB_CoverHide(c, now)
	if not CB.HiddenFrom(c.spot, c.enemy, c.h) then
		self:CB_CoverEnd(c.phase == "go" and "not hidden on arrival" or "flanked", now)
		return nil
	end
	c.phase = "hide"
	count("coverHides")
	c.untilT = now + Rand(1.2, 2.5)
	c.hideT = now
	self.cb_burstLeft = 0
	if c.low then self:CB_SetCrouch(true) end
	self:CB_SetTactic("cover")
	self.cb_nextDecide = c.untilT
	return true
end

-- From CB_Decide. true = handled; nil = cover over, decide normally.
function ENT:CB_CoverThink(now, enemy)
	local c = self.cb_cover
	if enemy ~= c.enemy then self:CB_CoverEnd("new enemy", now) return nil end
	if now > c.leaveT then self:CB_CoverEnd("time", now) return nil end
	local pos = self:GetPos()
	if self.cb_enemyVis and pos:Distance(enemy:GetPos()) < self.CB_Range[1] then
		self:CB_CoverEnd("enemy too close", now)
		return nil
	end
	if self.cb_direct or self.CurrentSchedule then return true end -- still moving

	local ph = c.phase
	if ph == "go" then
		if c.via then -- at the side of the prop: now in behind it
			if pos:Distance(c.via) > 60 then self:CB_CoverEnd("didn't reach the way round", now) return nil end
			c.via = nil
			self:CB_MoveDirect(c.spot, true, enemy)
			return true
		end
		if pos:Distance(c.spot) > 60 then self:CB_CoverEnd("didn't reach it", now) return nil end
		c.spot = pos -- where it actually stopped
		local map = self.cb_actMap
		c.low = map and map[ACT_CROUCHIDLE] and not CB.HiddenFrom(pos, enemy, 64) or false
		if not c.low then
			c.peekSpot = findPeek(self, enemy)
			if not c.peekSpot then c.maxPeeks, c.noPeek = 0, true end -- nowhere to peek from: hide once, leave
		end
		return self:CB_CoverHide(c, now)
	elseif ph == "hide" then
		if (self.cb_attackedAt or 0) > c.hideT then
			self:CB_CoverEnd("hit while hidden", now)
			return nil
		end
		if now < c.untilT then return true end
		if c.peeks >= c.maxPeeks then self:CB_CoverEnd(c.noPeek and "no peek spot" or "done", now) return nil end
		c.peeks = c.peeks + 1
		c.phase = "peek"
		c.untilT = now + Rand(1.4, 2.4)
		c.peekT = now
		self:CB_SetTactic("peek")
		-- Look again now instead of trusting the cached "can't see" from behind cover.
		if self.cb_losT then self.cb_losT[enemy] = nil end
		if c.low then
			self:CB_SetCrouch(false)
		else
			self:CB_MoveDirect(c.peekSpot, true, enemy)
		end
		self.cb_nextDecide = now + 0.25
		return true
	elseif ph == "peek" then
		-- At least 0.6 s out, so being aimed at doesn't cancel every peek before a shot.
		if now < c.untilT and (now < c.peekT + 0.6 or not aimedBy(enemy, self)) then
			self.cb_nextDecide = now + 0.25
			return true
		end
		if c.low then return self:CB_CoverHide(c, now) end
		c.phase = "back"
		self.cb_burstLeft = 0
		self:CB_MoveDirect(c.spot, true, enemy)
		self.cb_nextDecide = now + 0.25
		return true
	elseif ph == "back" then
		if pos:Distance(c.spot) > 60 then self:CB_CoverEnd("couldn't get back", now) return nil end
		return self:CB_CoverHide(c, now)
	end
	self:CB_CoverEnd("bad phase", now)
	return nil
end
