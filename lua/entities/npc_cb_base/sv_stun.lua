-- Stun (Phase 4): the NPC shuts down until ent.DroidStunnedUntil (CurTime) passes.
--
-- The Droid Popper (arccw_medal_weapons, NADE_MEDAL_Stun) sets DroidStunnedUntil on every NPC in
-- its blast; droidgrid and Stoneman honour the same field. Its own SetEnemy / NPC-state handling
-- doesn't reach cb NPCs (our enemy is cb_enemy, our AI runs from the scheduler), so cb reads the
-- field itself: CB_Process calls CB_StunThink first and does nothing else while it returns true.
-- Anything else can stun a cb NPC with npc:CB_Stun(seconds).
--
-- While stunned: no perception, decisions, dodges, shots, swings, rockets or grenades; pending
-- melee, rocket and grenade timers are cancelled; flinches are skipped. The enemy is kept for when it wakes.
--
-- Unit field Anims.Stun (any anim spec, see cb/sv_anim.lua):
--   Stun = { start = spec, loop = spec, stop = spec }  -- e.g. magnaguard Shutdown /
--     ShutdownBreathe / Startup; stop is timed to end when the stun does. Any part optional.
--   Stun = spec                                        -- loop only
-- Without one it stands still; player-set units twitch with their flinch gesture.

local Rand = math.Rand

local function phases(self)
	local st = self.CB_Anims.Stun
	if st == nil then return nil end
	if istable(st) and (st.start or st.loop or st.stop) then return st end
	return { loop = st }
end

function ENT:CB_Stun(secs)
	local untilT = CurTime() + secs
	if untilT > (self.DroidStunnedUntil or 0) then self.DroidStunnedUntil = untilT end
	self:CB_Wake()
	self.cb_nextProc = 0
end

-- Called first in CB_Process. True while stunned (CB_Process returns).
function ENT:CB_StunThink(now)
	local su = self.DroidStunnedUntil or 0
	local s = self.cb_stun
	if not s then
		if now >= su then return false end
		self:CB_StunStart(now, su)
		s = self.cb_stun
	elseif su > s.ends then
		s.ends = su -- stunned again while stunned
	end

	local st = s.anims
	if now >= s.ends - s.stopDur and s.phase ~= "stop" and st and st.stop then
		s.phase = "stop"
		self:PlayAnim(st.stop, true, false, false)
	elseif now >= s.ends then
		-- Done, unless the start-up animation is still playing.
		if s.phase == "stop" and self.cb_play then return true end
		self:CB_StunEnd(now)
		return false
	elseif not self.cb_play and st and st.loop then
		-- Shut-down animation finished (or a re-stun outlived the start-up): hold the loop until
		-- the start-up has to begin.
		s.phase = "loop"
		local hold = s.ends - s.stopDur - now
		if hold > 0.05 then self:PlayAnim(st.loop, true, hold, false) end
	end

	if not st and now >= s.twitchAt then
		s.twitchAt = now + Rand(0.5, 0.9)
		local f = self.CB_Hurt and self.CB_Hurt.Flinch
		local act = f and f.Gesture ~= false and f.Default
		if act then
			local layer = CB.PlayGesture(self, CB.ANIM_GES_ACT, act, 1)
			if layer and self.cb_remap then self:SetCBGest(self:GetLayerSequence(layer)) end
		end
	end
	return true
end

function ENT:CB_StunStart(now, su)
	local st = phases(self)
	self.cb_stun = {
		ends = su, phase = "start", anims = st, twitchAt = now,
		stopDur = st and st.stop and CB.AnimDuration(self, st.stop) or 0,
	}
	-- Cancel what it was doing: bursts, the pending melee / rocket fallback timers (keyed on
	-- these counters), the current move or animation, and gestures (staff swings).
	self.cb_burstLeft = 0
	self.cb_swing = (self.cb_swing or 0) + 1
	self.cb_rangeShot = (self.cb_rangeShot or 0) + 1
	self.cb_throw = (self.cb_throw or 0) + 1 -- grenade not yet released
	self.cb_play = nil
	self:CB_CoverEnd("stunned", now)
	self:CB_StopAll()
	self:RemoveAllGestures()
	self.cb_tickWork = true -- CB_Tick settles the pose and drops this when idle
	if st and st.start then self:PlayAnim(st.start, true, false, false) end
	CB.Stats.stuns = (CB.Stats.stuns or 0) + 1
	CB.Debug(1, "%s stunned for %.1f s", tostring(self), su - now)
end

function ENT:CB_StunEnd(now)
	self.cb_stun = nil
	if self.cb_play then
		self.cb_play = nil
		self:CB_StopAll()
	end
	self:SetPlaybackRate(1)
	self:ResetIdealActivity(ACT_IDLE)
	-- A short pause before it fires again; decide straight away.
	self.cb_nextBurst = math.max(self.cb_nextBurst or 0, now + Rand(0.4, 0.8))
	self.cb_nextDecide = 0
	CB.Debug(1, "%s stun over", tostring(self))
end
