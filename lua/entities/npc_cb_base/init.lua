AddCSLuaFile("cl_init.lua")
AddCSLuaFile("shared.lua")
include("shared.lua")
include("sv_tactics.lua")
include("sv_combat.lua")
include("sv_hurt.lua")
include("sv_stun.lua")
include("sv_grenade.lua")
include("sv_cover.lua")

util.AddNetworkString("cb_ragdoll")

---------------------------------------------------------------------------
-- Config (override in subclasses)
---------------------------------------------------------------------------
ENT.CB_Model        = "models/combine_soldier.mdl"
ENT.CB_Health       = 100
ENT.CB_Hull         = HULL_HUMAN
ENT.CB_Caps         = bit.bor(CAP_MOVE_GROUND, CAP_MOVE_JUMP, CAP_TURN_HEAD, CAP_OPEN_DOORS)
ENT.CB_MaxYawSpeed  = 360
ENT.CB_AnimSet      = "native"   -- "native" (model's own ACTs) | "player" (ACT_HL2MP_* + move_x/move_y)
ENT.CB_HoldType     = "ar2"      -- player set only
ENT.CB_Class        = { "CLASS_CB" } -- VJ_NPC_Class-compatible list (read by VJ and Stoneman)
ENT.CB_AutoDodge    = false      -- spike: hop to a trace-picked spot every few seconds
ENT.CB_DodgeMin     = 80
ENT.CB_DodgeMax     = 300
ENT.CB_DodgeDelay   = { 3, 6 }
ENT.CB_Tactics      = true            -- combat moves (sv_tactics.lua)
ENT.CB_Range        = { 300, 900, 1800 } -- min, ideal, max distance to the enemy (max <= 300 = melee)
ENT.CB_MoveStep     = 700             -- longest single combat move
ENT.CB_Agility      = 0.6             -- chance to sidestep when a player aims at it
ENT.CB_MoveSpeed    = 1               -- movement speed multiplier (step distance and move anim rate)
ENT.CB_ProcInterval = nil             -- own minimum seconds between thinks (nil = cb_proc_interval)
ENT.CB_Quick        = false           -- re-decide the moment a move / animation ends, shorter waits
ENT.CB_CoverChance  = 0.3             -- chance per in-band decision to look for cover
ENT.CB_CanLeap      = true            -- jump onto ledges / across gaps when walking can't reach
ENT.CB_LeapUp       = 160             -- highest ledge above its feet
ENT.CB_LeapDist     = 400             -- farthest landing (horizontal)
ENT.CB_Weapon       = nil             -- weapon id from cb/sh_weapons.lua (nil = unarmed)
-- Optional model animations (any anim spec, see cb/sv_anim.lua):
--   IdleRelaxed = sequence name played as idle while it has no enemy
--   Dodge = { left = spec, right = spec }, DodgeRandom = { min, max }  dodge sequences (root
--     motion) used for sidesteps, plus a random dodge every min..max s with an enemy in view
--   Leap = { jump = spec, glide = spec, land = spec }  leap launch / in air / landing
--   RunBack = sequence name: run backwards while facing the enemy (units that can't strafe)
--   Stun = { start = spec, loop = spec, stop = spec } | spec  shut-down while stunned (sv_stun.lua)
ENT.CB_Anims        = {}
ENT.CB_Grenade      = nil             -- grenade throws (sv_grenade.lua)
ENT.CB_RangeAttack  = nil             -- projectile attack (sv_combat.lua: CB_RangeThink)
ENT.CB_Hurt         = nil             -- damage response: armour, flinch, death anims (sv_hurt.lua)
ENT.CB_EventSounds  = nil             -- model event (input) name -> sound (sv_hurt.lua)

---------------------------------------------------------------------------
-- Lifecycle
---------------------------------------------------------------------------
function ENT:Initialize()
	-- Global cap (cb_max_npcs). Checked here so every spawn path is covered.
	if not CB.CanSpawnMore() then
		CB.Log("cap reached (%d), removing %s", CB.cv_max:GetInt(), self:GetClass())
		self.cb_dead = true
		SafeRemoveEntityDelayed(self, 0)
		return
	end

	local mdl = self.CB_Model
	if istable(mdl) then mdl = mdl[math.random(#mdl)] end
	self:SetModel(mdl)
	self:SetHullType(self.CB_Hull)
	self:SetHullSizeNormal()
	self:SetSolid(SOLID_BBOX)
	self:SetMoveType(MOVETYPE_STEP)
	self:CapabilitiesAdd(self.CB_Caps)
	self:SetMaxYawSpeed(self.CB_MaxYawSpeed)
	self:SetHealth(self.CB_Health)
	self:SetMaxHealth(self.CB_Health)

	-- Faction (cb/sv_factions.lua): explicit unit Faction, else derived from the VJ class list.
	-- A unit that only sets Faction gets that faction's VJ classes so VJ NPCs agree with us.
	local fac = self.CB_Faction or CB.FactionFromVJ(self.CB_Class) or "neutral"
	self.cb_faction = CB.Factions[fac] and fac or "neutral"
	if self.CB_Faction and not CB.FactionFromVJ(self.CB_Class) then
		self.CB_Class = CB.Factions[self.cb_faction].VJ
	end
	self.VJ_NPC_Class = self.CB_Class
	if self.CB_CanStrafe == nil then self.CB_CanStrafe = self.CB_AnimSet == "player" end

	if self.CB_AnimSet == "player" then
		self.cb_actMap = CB.PlayerActMap(self.CB_HoldType)
		self.cb_ppX, self.cb_ppY = -1, -1 -- resolved lazily, see CB_PoseInit
		-- Clients translate our sequence numbers by name (cb/sh_animsync.lua); the scheduler
		-- polls GetSequence into CBSeq for awake NPCs.
		self.cb_remap = true
		self:SetCBRemap(true)
		self:SetCBGest(-1)
		self:SetCBMoveX(1)
	end

	self.cb_runAI, self.cb_runAIFirst = 0, CurTime()
	self.cb_moveFails = 0
	self.cb_sleepRunAI = 0
	self.cb_autoDodge = self.CB_AutoDodge
	self.cb_nextDodge = CurTime() + math.Rand(1, 3)

	self:CB_CombatInit()
	CB.Register(self)
	self:CB_Init()
end

function ENT:CB_Init() end -- subclass hook

-- Player-set pose params (move_x/move_y) live in the $includemodel animation files, not the
-- base .mdl, and aren't resolvable right after SetModel in Initialize. Look them up on first
-- use and keep retrying until found. Engine move speed comes from the run sequence's ground
-- speed at the current pose; at (0,0) the 9-way blend is a standing pose with ~0 speed, so
-- park it on "forward" (move_x 1) whenever the NPC isn't moving.
function ENT:CB_PoseInit()
	if not self.cb_actMap then return false end
	if self.cb_ppX < 0 then
		self.cb_ppX = self:LookupPoseParameter("move_x")
		self.cb_ppY = self:LookupPoseParameter("move_y")
		if self.cb_ppX < 0 then return false end
		CB.Debug(1, "%s pose params resolved: move_x %d move_y %d", tostring(self), self.cb_ppX, self.cb_ppY)
	end
	return true
end

-- Pose params are networked; a change of a few hundredths each tick still costs a delta per
-- watching player. Only send changes larger than POSE_EPS (0.05 of the -1..1 range is invisible).
local POSE_EPS = 0.05
function ENT:CB_SetMovePose(x, y)
	if math.abs(x - (self.cb_poseX or 99)) >= POSE_EPS then
		self:SetPoseParameter("move_x", x)
		self.cb_poseX = x
		if self.cb_remap then self:SetCBMoveX(x) end
	end
	if self.cb_ppY >= 0 and math.abs(y - (self.cb_poseY or 99)) >= POSE_EPS then
		self:SetPoseParameter("move_y", y)
		self.cb_poseY = y
		if self.cb_remap then self:SetCBMoveY(y) end
	end
end

function ENT:CB_PoseForward()
	if not self:CB_PoseInit() then return end
	self:CB_SetMovePose(1, 0)
end

---------------------------------------------------------------------------
-- Owned resources: everything an NPC starts that could outlive it goes through these, so
-- removal (death, undo, cleanup, cap) always stops it. No stuck loops, no orphan timers.
---------------------------------------------------------------------------
-- Named per-NPC timer. Same name replaces the old one. fn(self) only runs while valid.
function ENT:CB_Timer(name, delay, reps, fn)
	local id = "cb_" .. self:EntIndex() .. "_" .. name
	self.cb_timers = self.cb_timers or {}
	self.cb_timers[name] = id
	timer.Create(id, delay, reps, function()
		if IsValid(self) and not self.cb_dead then fn(self) else timer.Remove(id) end
	end)
end

function ENT:CB_RemoveTimer(name)
	local id = self.cb_timers and self.cb_timers[name]
	if id then timer.Remove(id) self.cb_timers[name] = nil end
end

-- Looping sound by key (CSoundPatch). Same key restarts it.
function ENT:CB_LoopSound(key, path, level, pitch)
	self.cb_loops = self.cb_loops or {}
	local old = self.cb_loops[key]
	if old then old:Stop() end
	local snd = CreateSound(self, path)
	snd:SetSoundLevel(level or 75)
	snd:PlayEx(1, pitch or 100)
	self.cb_loops[key] = snd
	return snd
end

function ENT:CB_StopLoop(key)
	local snd = self.cb_loops and self.cb_loops[key]
	if snd then snd:Stop() self.cb_loops[key] = nil end
end

-- One-shot sound that is stopped if the NPC is removed mid-sound (long voice lines etc).
function ENT:CB_Sound(path, level, pitch, volume)
	self.cb_emitted = self.cb_emitted or {}
	self.cb_emitted[path] = true
	self:EmitSound(path, level or 75, pitch or 100, volume or 1)
end

function ENT:CB_ReleaseAll()
	if self.cb_timers then
		for _, id in pairs(self.cb_timers) do timer.Remove(id) end
		self.cb_timers = nil
	end
	if self.cb_loops then
		for _, snd in pairs(self.cb_loops) do snd:Stop() end
		self.cb_loops = nil
	end
	if self.cb_emitted then
		for path in pairs(self.cb_emitted) do self:StopSound(path) end
		self.cb_emitted = nil
	end
	self.cb_play = nil
end

function ENT:OnRemove()
	CB.Unregister(self)
	self:CB_ReleaseAll()
	self:CB_OnRemove()
end

function ENT:CB_OnRemove() end -- subclass hook

---------------------------------------------------------------------------
-- AI loop. RunAI is called by the engine at its own decision interval (efficiency-scaled);
-- counting calls lets cb_spike_stats show the real rate (Spike D).
---------------------------------------------------------------------------
function ENT:RunAI(strExp)
	if self.cb_dead then return end -- removed by the cap, or dying
	self.cb_runAI = self.cb_runAI + 1
	-- Asleep: if the engine sleepstate worked, RunAI isn't called at all. If it is still
	-- called, this early-out is the fallback (saves our Lua, not the engine's think).
	if self.cb_asleep then
		self.cb_sleepRunAI = self.cb_sleepRunAI + 1
		return
	end
	-- Not self.BaseClass: in a subclass that resolves to npc_cb_base and recurses.
	return baseclass.Get("base_ai").RunAI(self, strExp)
end

---------------------------------------------------------------------------
-- Tiers and sleep (driven by sv_scheduler.lua)
---------------------------------------------------------------------------
-- Engine sleep states (ai_basenpc.h): 0 awake, 3 = waiting for input (only the Wake input
-- wakes it), so the engine never wakes it on its own; we decide.
local AISS_AWAKE, AISS_WAITING_FOR_INPUT = 0, 3

function ENT:CB_SetTier(tier)
	local old = self.cb_tier
	self.cb_tier = tier
	if tier == CB.TIER_SLEEP then
		self:CB_Sleep()
	elseif old == CB.TIER_SLEEP then
		self:CB_Wake()
	end
end

function ENT:CB_Sleep()
	if self.cb_asleep or self.cb_dead then return end
	self:CB_StopAll()
	self.cb_tickWork = nil
	self.cb_asleep = true
	self.cb_sleptAt = CurTime()
	self.cb_sleepRunAI = 0
	self:SetKeyValue("sleepstate", tostring(AISS_WAITING_FOR_INPUT))
	CB.Debug(1, "%s sleeps", tostring(self))
end

-- Wakes now; the scheduler re-tiers it on its next check (a player still far away puts it
-- back to sleep, so wake-on-damage from a sniper doesn't keep it awake forever).
function ENT:CB_Wake()
	if not self.cb_asleep then return end
	self.cb_asleep = nil
	self.cb_tier = CB.TIER_NEAR
	self.cb_nextProc = 0
	self:SetKeyValue("sleepstate", tostring(AISS_AWAKE))
	self:Input("Wake")
	CB.Debug(1, "%s wakes (RunAI calls while asleep: %d)", tostring(self), self.cb_sleepRunAI or 0)
end

function ENT:SelectSchedule()
	-- Idle: no schedule. MaintainActivity (called by base RunAI) keeps the idle activity.
end

function ENT:CB_StartSchedule(sched)
	if self:DoingEngineSchedule() then
		self:ClearSchedule()
		self:EngineScheduleFinish()
	end
	self:StartSchedule(sched)
end

function ENT:CB_StopAll()
	self:ScheduleFinished()
	self:ClearSchedule()
	self:StopMoving()
	self:SetMoveYawLocked(false)
	self.cb_yawLocked = nil
	self.cb_faceEnt = nil
	if self.cb_direct then self:SetIdealActivity(ACT_IDLE) end
	self.cb_direct = nil
	self.cb_leap = nil -- mid-air physics still finishes the arc; only the pose hold stops
end

-- Called by the global scheduler, round-robin, at most every cb_proc_interval.
function ENT:CB_Process(now)
	-- Stunned (Droid Popper or CB_Stun): shut down, nothing else runs.
	if (self.cb_stun or (self.DroidStunnedUntil and now < self.DroidStunnedUntil)) and self:CB_StunThink(now) then return end
	if self.cb_actMap and not self.cb_posed and not self.cb_tickWork then
		self:CB_PoseForward()
		self.cb_posed = self.cb_ppX >= 0
	end
	-- Floor gone (removed prop, physgun): let it fall. 1 hull trace per second, idle only
	-- (moving NPCs get ground checks from the engine / direct mover, leaps from physics).
	if now >= (self.cb_groundAt or 0) and not self.cb_leap and not self.cb_direct and not self:IsMoving() then
		self.cb_groundAt = now + 1
		CB.CheckGround(self)
	end
	CB.Perceive(self, now)
	-- Face a visible enemy (idle turn in CB_Tick, strafe while dodging); else the spike's
	-- "face" player, if any.
	-- In cover it keeps facing the enemy while hidden, ready to peek.
	-- Watching where an unseen enemy vanished (sv_tactics): face that spot.
	local face = (self.cb_enemyVis or self.cb_cover) and self.cb_enemy
		or ((self.cb_tactic == "watch" or self.cb_tactic == "angle" or self.cb_tactic == "alert") and self.cb_watchPt)
		or self.cb_spikeFace
	if face ~= nil and not IsValid(face) then face = nil end
	-- Mid-move, keep what the move started with (a chase runs facing its path).
	if not self.cb_direct and not self.CurrentSchedule then self.cb_faceEnt = face end
	if self.cb_faceEnt then self.cb_tickWork = true end
	self:CB_CheckAimed(now)
	self:CB_CombatThink(now) -- shooting runs alongside whatever move is decided
	if self:CB_Decide(now) then return end
	if self.cb_autoDodge and not self.CurrentSchedule and now >= self.cb_nextDodge then
		local delay = math.Rand(self.CB_DodgeDelay[1], self.CB_DodgeDelay[2])
		-- Boxed in (e.g. prop-built maps): after 3 failures in a row, wait 4x longer.
		if (self.cb_failStreak or 0) >= 3 then delay = delay * 4 end
		self.cb_nextDodge = now + delay
		if not self:CB_Dodge(self.cb_faceEnt) then
			self.cb_failStreak = (self.cb_failStreak or 0) + 1 -- no spot found counts as a fail
		end
	end
end

---------------------------------------------------------------------------
-- Movement
---------------------------------------------------------------------------
-- faceEnt: keep facing this entity while moving (strafe). Uses SetMoveYawLocked + ideal yaw.
function ENT:CB_MoveTo(pos, run, faceEnt)
	self:CB_Wake()
	self:SetLastPosition(pos)
	CB.Stats.routes = CB.Stats.routes + 1
	if not self.CB_CanStrafe then faceEnt = nil end
	self.cb_faceEnt = IsValid(faceEnt) and faceEnt or nil
	local p0 = self:GetPos()
	self.cb_lx, self.cb_ly = p0.x, p0.y
	self.cb_tickWork = true
	self:CB_PoseForward()
	-- Starting the schedule runs TASK_GET_PATH_TO_LASTPOSITION synchronously: the engine
	-- builds the route right here. Time it so route cost is visible (cb_spike_stats).
	-- cb_route_nojump 1: drop CAP_MOVE_JUMP while the route is built, so a failed direct
	-- route doesn't fall back to jump-route simulation (A/B for prop-dense maps).
	local noJump = CB.cv_routeNoJump:GetBool() and bit.band(self:CapabilitiesGet(), CAP_MOVE_JUMP) ~= 0
	if noJump then self:CapabilitiesRemove(CAP_MOVE_JUMP) end
	self.cb_taskFailed = nil
	local t0 = SysTime()
	self:CB_StartSchedule(run == false and CB.SchedWalk or CB.SchedRun)
	local ms = (SysTime() - t0) * 1000
	local st = CB.Stats
	if noJump then self:CapabilitiesAdd(CAP_MOVE_JUMP) end
	-- Route result: OnTaskFailed fires on failure; TaskComplete (bTaskComplete) on success.
	local result = self.cb_taskFailed and "FAILED" or (self.bTaskComplete and "found" or "pending")
	if self.cb_taskFailed then st.routeFails = (st.routeFails or 0) + 1 else st.routeOk = (st.routeOk or 0) + 1 end
	if ms > 2 or CB.cv_debug:GetInt() >= 2 then
		CB.Debug(1, "%s route %.2f ms, dist %.0f, %s, nodes %d, nojump %s", tostring(self), ms,
			self:GetPos():Distance(pos), result, ai.GetNodeCount(), tostring(noJump))
	end
	st.routeMsTick = (st.routeMsTick or 0) + ms
	st.routeMsAvg = (st.routeMsAvg or ms) * 0.9 + ms * 0.1
	if ms > (st.routeMsMax or 0) then st.routeMsMax = ms end
end

function ENT:CB_Dodge(faceEnt)
	local yaw
	if IsValid(faceEnt) then yaw = (faceEnt:GetPos() - self:GetPos()):Angle().y end
	local spot = CB.PickLocalSpot(self, self.CB_DodgeMin, self.CB_DodgeMax, 8, yaw)
	if not spot then return false end
	if CB.cv_directDodge:GetBool() then
		self:CB_MoveDirect(spot, true, faceEnt)
	else
		self:CB_MoveTo(spot, true, faceEnt)
	end
	return true
end

---------------------------------------------------------------------------
-- Direct moves (cb_direct_dodge 1): walk a straight line we already traced as clear, stepping
-- the NPC ourselves in OverrideMove with MoveGroundStep. No engine route build at all (on
-- prop-dense maps a route build can take 2-7 ms in one call). Per-tick stepping replaces the
-- navigator's own stepping, so the running cost is about the same.
---------------------------------------------------------------------------
function ENT:CB_MoveDirect(pos, run, faceEnt)
	self:CB_Wake()
	local p0 = self:GetPos()
	local dist = p0:Distance(pos)
	-- With no navigator goal the engine doesn't consider the NPC moving and puts the idle
	-- activity back, so pin the (translated) run/walk sequence for the whole move.
	local act = (run ~= false) and ACT_RUN or ACT_WALK
	local seq = -1
	if not self.CB_CanStrafe then
		-- No strafe anims: face the path, turn after. Moving away from the face target with a
		-- RunBack sequence: run backwards still facing it (magnaguard retreat).
		local back = self.CB_Anims.RunBack
		if back and IsValid(faceEnt) and dist > 1 then
			local fp = faceEnt:GetPos()
			local mx, my = (pos.x - p0.x) / dist, (pos.y - p0.y) / dist
			local fx, fy = fp.x - p0.x, fp.y - p0.y
			local fl = math.sqrt(fx * fx + fy * fy)
			if fl > 1 and (mx * fx + my * fy) / fl < -0.5 then seq = self:LookupSequence(back) end
		end
		if seq < 0 then faceEnt = nil end
	end
	if seq < 0 then
		local tact = self:CB_TranslateAct(act) or act
		seq = self:SelectWeightedSequence(tact)
		if seq < 0 then seq = self:SelectWeightedSequence(act) end
	end
	self.cb_direct = {
		x = pos.x, y = pos.y, z = pos.z,
		run = run ~= false,
		act = act, seq = seq,
		deadline = CurTime() + 0.75 + dist / 120, -- generous: even a slow walk arrives before this
	}
	self.cb_faceEnt = IsValid(faceEnt) and faceEnt or nil
	self.cb_lx, self.cb_ly = p0.x, p0.y
	self.cb_tickWork = true
	self:CB_PoseForward()
	CB.Stats.directMoves = (CB.Stats.directMoves or 0) + 1
	self:CB_StartSchedule(CB.SchedDirect)
end

function ENT:TaskStart_CBDirect()
	local d = self.cb_direct
	if not d then self:TaskComplete() return end
	self:CB_HoldMoveSequence(d)
end

function ENT:CB_HoldMoveSequence(d)
	if d.seq and d.seq >= 0 then
		if self:GetSequence() ~= d.seq then
			self:ResetSequence(d.seq)
		end
		self:SetPlaybackRate(d == self.cb_direct and self.CB_MoveSpeed or 1) -- feet keep pace with the scaled step (not leaps)
		self:SetIdealSequence(d.seq)
	else
		self:SetIdealActivity(d.act)
	end
end

function ENT:Task_CBDirect()
	local d = self.cb_direct
	if not d then self:TaskComplete() return end
	if d.done or CurTime() > d.deadline then
		if not d.arrived then
			self.cb_failStreak = (self.cb_failStreak or 0) + 1
			CB.Stats.directFails = (CB.Stats.directFails or 0) + 1
			CB.Debug(1, "%s direct move %s", tostring(self), d.done and "blocked" or "timed out")
		else
			self.cb_failStreak = 0
		end
		self.cb_direct = nil
		self:SetIdealActivity(ACT_IDLE)
		self:TaskComplete()
		self:CB_QuickNext()
	end
end

---------------------------------------------------------------------------
-- Leaps: ballistic jump to a landing from CB.FindLeap (cb/sv_move.lua). Same launch as VJ
-- Base's leap attack: leave the ground, set the velocity, and MOVETYPE_STEP physics applies
-- gravity until it lands. The arc peaks 40 units above the higher end (the traced clearance).
---------------------------------------------------------------------------
local cv_gravity = GetConVar("sv_gravity")

-- edgeL / edgeTop (optional, from the finders): horizontal distance to the edge the arc must
-- pass over, and its height. Flight time is raised until the parabola is 12+ above it there
-- (height at fraction f of the way = straight line + g/2 * f(1-f) * t^2); without it, long drops
-- came down on their own ledge and far climbs met the wall below the lip.
function ENT:CB_Leap(land, edgeL, edgeTop)
	self:CB_Wake()
	local p = self:GetPos()
	local g = math.max(cv_gravity:GetFloat(), 1)
	local apex = math.max(p.z, land.z) + 40
	local vz = math.sqrt(2 * g * (apex - p.z))
	local t = vz / g + math.sqrt(2 * math.max(apex - land.z, 0) / g)
	local dx, dy = land.x - p.x, land.y - p.y
	local D, dzL = math.sqrt(dx * dx + dy * dy), land.z - p.z
	if edgeL and D > 1 then
		local f = math.Clamp(edgeL / D, 0.05, 0.95)
		local need = edgeTop + 12 - (p.z + dzL * f)
		if need > 0 then
			local tReq = math.sqrt(2 * need / (g * f * (1 - f)))
			if tReq > t then t = math.min(tReq, 2.5) end
		end
		vz = dzL / t + g * t / 2
	end
	-- Jump pose: the unit's Leap.jump, else translated ACT_JUMP (player set), else the model's
	-- own jump/glide, else run. Leap.glide replaces it on the way down (CB_Tick).
	local la = self.CB_Anims.Leap
	local seq, glideSeq = -1, nil
	if la and la.jump then
		local _, _, s = CB.ResolveAnim(self, la.jump)
		seq = s or -1
	end
	if la and la.glide then
		local _, _, s = CB.ResolveAnim(self, la.glide)
		glideSeq = s
	end
	if seq < 0 then seq = self:SelectWeightedSequence(self:CB_TranslateAct(ACT_JUMP) or ACT_JUMP) end
	if seq < 0 then seq = self:SelectWeightedSequence(ACT_JUMP) end
	if seq < 0 then seq = self:SelectWeightedSequence(ACT_GLIDE) end
	if seq < 0 then seq = self:SelectWeightedSequence(self:CB_TranslateAct(ACT_RUN) or ACT_RUN) end
	self:CB_StopAll()
	self.cb_leap = {
		x = land.x, y = land.y, z = land.z,
		act = ACT_JUMP, seq = seq, glideSeq = glideSeq,
		jumpEnd = CurTime() + (seq >= 0 and self:SequenceDuration(seq) or 0),
		vh = D / t, -- planned horizontal speed (re-applied in flight)
		D = D, dz = dzL, t = t, edge = edgeL,
		t0 = CurTime(),
		deadline = CurTime() + t + 1.5,
	}
	local yaw = math.deg(math.atan2(dy, dx))
	self:SetAngles(Angle(0, yaw, 0))
	self:SetIdealYaw(yaw)
	self.cb_tickWork = true
	CB.Stats.leaps = (CB.Stats.leaps or 0) + 1
	self:CB_StartSchedule(CB.SchedLeap)
	self:SetGroundEntity(NULL)
	self:SetLocalVelocity(Vector(dx / t, dy / t, vz))
	CB.Debug(2, "%s leap %.0f units, dz %.0f, %.2f s", tostring(self), math.sqrt(dx * dx + dy * dy), land.z - p.z, t)
end

function ENT:TaskStart_CBLeap()
	local l = self.cb_leap
	if not l then self:TaskComplete() return end
	self:CB_HoldMoveSequence(l)
end

function ENT:Task_CBLeap()
	local l = self.cb_leap
	if not l then self:TaskComplete() return end
	local now = CurTime()
	local landed = now - l.t0 > 0.15 and self:IsOnGround()
	if not landed and now < l.deadline then return end
	local p = self:GetPos()
	local dx, dy, dz = l.x - p.x, l.y - p.y, l.z - p.z
	-- Fell short or bounced off something: count it; stuck escalation handles the rest.
	if not landed or dx * dx + dy * dy > 64 * 64 or math.abs(dz) > 32 then
		CB.Stats.leapFails = (CB.Stats.leapFails or 0) + 1
		self.cb_nextLeap = now + 4
		-- Don't retry the same landing for a while (same failure would repeat every 4 s).
		self.cb_badLand = { x = l.x, y = l.y, z = l.z, untilT = now + 15 }
		CB.Debug(1, "%s leap missed by %.0f (dz %.0f)%s | leap was %.0f across, %.0f up, edge %s, %.2f s",
			tostring(self), math.sqrt(dx * dx + dy * dy), dz, landed and "" or ", timed out",
			l.D, l.dz, l.edge and string.format("%.0f", l.edge) or "-", l.t)
	end
	self.cb_leap = nil
	self:SetLocalVelocity(vector_origin)
	self:SetIdealActivity(ACT_IDLE)
	self:TaskComplete()
	local la = self.CB_Anims.Leap
	if landed and la and la.land then self:PlayAnim(la.land, true, false, false) end
end

-- AIMoveResult_t (ai_movetypes.h): OK = 0, CHANGE_TYPE = 1, blocked/illegal are negative.
local vStep = Vector()
function ENT:OverrideMove(interval)
	if self.cb_leap then
		-- Airborne: step physics flies the arc; hold the jump pose, keep the navigator out.
		self:CB_HoldMoveSequence(self.cb_leap)
		return true
	end
	local d = self.cb_direct
	if not d or d.done then return false end
	local p = self:GetPos()
	local dx, dy = d.x - p.x, d.y - p.y
	local dist = math.sqrt(dx * dx + dy * dy)
	self:CB_HoldMoveSequence(d)
	-- Speed from the pinned move sequence (at the current move_x/move_y pose) so feet match.
	local speed = d.seq and d.seq >= 0 and self:GetSequenceGroundSpeed(d.seq) or 0
	if speed < 10 then speed = d.run and 200 or 90 end -- model without ground speed on its run
	local step = speed * self.CB_MoveSpeed * interval
	if dist <= step + 4 then
		vStep:SetUnpacked(d.x, d.y, d.z)
		d.done, d.arrived = true, true
	else
		local k = step / dist
		vStep:SetUnpacked(p.x + dx * k, p.y + dy * k, d.z)
	end
	-- Yaw for this step: the face target while strafing (passing -1 let the step turn us back
	-- toward the path, so strafing clones didn't face what they shot), else the path.
	local yaw
	local fe = self.cb_faceEnt
	if fe and fe:IsValid() then
		local fp = fe:GetPos()
		yaw = math.deg(math.atan2(fp.y - p.y, fp.x - p.x))
	else
		yaw = math.deg(math.atan2(dy, dx))
	end
	local res = self:MoveGroundStep(vStep, nil, yaw, true, false)
	if res and res < 0 and not d.arrived then
		d.done = true -- blocked (prop, NPC, player): end the move, the task reports it
		if dist > 1 then self:CB_PushBlocker(dx / dist, dy / dist) end
	end
	return true
end

-- Per-tick upkeep while moving (only runs while cb_tickWork is set).
-- Allocation-light: scalar math instead of Vector/Angle temporaries. The first perfprobe_sv run
-- had cb_scheduler as the top allocator (5.7 KB/tick with 24 strafing NPCs).
local atan2, deg, rad, cos, sin, sqrt = math.atan2, math.deg, math.rad, math.cos, math.sin, math.sqrt
local vLeap = Vector()
local vAng = Angle()
local TICK = engine.TickInterval()

function ENT:CB_Tick(now)
	local moving = self:IsMoving() or self.cb_direct ~= nil
	local face = self.cb_faceEnt
	local pos = self:GetPos()
	local px, py = pos.x, pos.y

	if face then
		if face:IsValid() then
			if moving and not self.cb_yawLocked then self:SetMoveYawLocked(true) self.cb_yawLocked = true end
			-- Moving: strafe facing it. Idle with no schedule: turn in place toward it.
			if moving or not self.CurrentSchedule then
				local fp = face:GetPos()
				local want = deg(atan2(fp.y - py, fp.x - px))
				-- Turn ourselves at CB_MaxYawSpeed deg/s: the engine's yaw update only ran on
				-- its own think, so clones lagged behind (or never faced) what they shot.
				-- Skipped once within 4 degrees (most ticks for a standing NPC).
				local cur = self:GetAngles().y
				local diff = math.AngleDifference(want, cur)
				if math.abs(diff) > 4 then
					local stepMax = self.CB_MaxYawSpeed * TICK
					if diff > stepMax then diff = stepMax elseif diff < -stepMax then diff = -stepMax end
					vAng:SetUnpacked(0, cur + diff, 0)
					self:SetAngles(vAng)
					self:SetIdealYaw(want)
				end
			end
		else
			self.cb_faceEnt = nil
			face = nil
		end
	end

	if self.cb_actMap and self.cb_ppX >= 0 and self.cb_lx then
		local dx, dy = px - self.cb_lx, py - self.cb_ly
		local len = sqrt(dx * dx + dy * dy)
		if len > 0.5 then
			local yaw = rad(self:GetAngles().y)
			local c, s = cos(yaw), sin(yaw)
			-- world delta -> local: forward = dx*c + dy*s, left = dy*c - dx*s.
			-- Player anims want move_y + = right, so move_y = -left.
			self:CB_SetMovePose((dx * c + dy * s) / len, (dx * s - dy * c) / len)
		end
	end
	self.cb_lx, self.cb_ly = px, py
	local firing = self.cb_burstLeft > 0 and self:CB_FireTick(now)
	local l = self.cb_leap
	if l then
		-- In flight: touching the ledge wall on the way up cancels horizontal velocity, so a
		-- steep climb peaks short of the lip and drops back. Re-apply the planned horizontal
		-- speed toward the landing every tick (gravity keeps its vertical part); once above
		-- the lip, at least 150 so it carries onto the ledge instead of hanging at the edge.
		-- Launch anim done, or falling: switch to the glide loop.
		if l.glideSeq and l.seq ~= l.glideSeq and (now >= l.jumpEnd or self:GetVelocity().z < 0) then
			l.seq = l.glideSeq
		end
		if not self:IsOnGround() and now - l.t0 > 0.05 then
			local dx, dy = l.x - px, l.y - py
			local hd = sqrt(dx * dx + dy * dy)
			local vz = self:GetVelocity().z
			local sp = 0
			if hd > 6 then
				sp = l.vh
				if pos.z >= l.z + 2 and sp < 150 then sp = 150 end
				if sp > hd * 10 then sp = hd * 10 end -- ease in, no overshoot
				sp = sp / hd
			end
			vLeap:SetUnpacked(dx * sp, dy * sp, vz)
			self:SetLocalVelocity(vLeap)
		end
		return -- no stuck check / pose work mid-air
	end
	self:CB_StuckCheck(now, px, py, moving)

	if not moving and not self.CurrentSchedule and not face and not firing then
		self.cb_tickWork = nil
		if self.cb_yawLocked then self:SetMoveYawLocked(false) self.cb_yawLocked = nil end
		self:CB_PoseForward()
	end
end

-- Engine task failure (e.g. TASK_GET_PATH_TO_LASTPOSITION found no route). Without this the
-- Lua schedule stays on the failed task. End it so the NPC can pick a new action.
function ENT:OnTaskFailed(code, reason)
	self.cb_taskFailed = true
	self.cb_failStreak = (self.cb_failStreak or 0) + 1
	CB.Debug(2, "%s task failed (%s %s)", tostring(self), tostring(code), tostring(reason or ""))
	self:ScheduleFinished()
end

function ENT:OnMovementComplete()
	self.cb_failStreak = 0
end

function ENT:OnMovementFailed()
	self.cb_moveFails = self.cb_moveFails + 1
	CB.Debug(1, "%s movement failed (%d), tactic %s, sched %s", tostring(self), self.cb_moveFails,
		tostring(self.cb_tactic), self.CurrentSchedule and self.CurrentSchedule.DebugName or "-")
	-- Same escalation as "no progress" (sv_tactics.lua), so repeated failures can't loop.
	self:CB_Escalate(CurTime(), "movement failed")
end

---------------------------------------------------------------------------
-- Animation
---------------------------------------------------------------------------
local fallbackCache = {} -- [model][act] = translated act, for acts the model can't play

function ENT:TranslateActivity(act)
	-- Holding a specific sequence (direct move, locked PlayAnim): SetIdealSequence works through
	-- ACT_SPECIFIC_SEQUENCE (not exposed to Lua); translating it would turn it into idle.
	if self.cb_direct or self.cb_play or self.cb_leap then return end
	return self:CB_TranslateAct(act)
end

-- The translation itself, without the held-sequence guard: CB_MoveDirect picks its run/walk
-- sequence through this, because a re-decide mid-move (chase) calls it with cb_direct still set,
-- and TranslateActivity would then return nothing (untranslated ACT_RUN: T-pose on player models).
function ENT:CB_TranslateAct(act)
	-- Relaxed idle until it has an enemy (VJ magnaguard: RelaxBreathe, ActionBreathe once alerted).
	local relax = self.CB_Anims.IdleRelaxed
	if relax and act == ACT_IDLE and self.cb_enemy == nil then
		local ra = self.cb_relaxAct
		if ra == nil then
			local s = self:LookupSequence(relax)
			ra = s >= 0 and self:GetSequenceActivity(s) or false
			if ra and ra <= 0 then ra = false end
			self.cb_relaxAct = ra
		end
		if ra then return ra end
	end
	local map = self.cb_actMap
	if not map then return end
	if act == ACT_IDLE and self.cb_crouch and map[ACT_CROUCHIDLE] then return map[ACT_CROUCHIDLE] end -- hiding behind low cover
	if act == ACT_RESET or act == ACT_INVALID or act == ACT_DO_NOT_DISTURB then return end
	local t = map[act]
	if t then return t end
	-- Unmapped act: if the model has no sequence for it, fall back to idle instead of T-posing.
	local mdl = self:GetModel()
	local mc = fallbackCache[mdl]
	if not mc then mc = {} fallbackCache[mdl] = mc end
	local f = mc[act]
	if f == nil then
		f = self:SelectWeightedSequence(act) >= 0 and act or map.cb_idle
		mc[act] = f
	end
	return f
end

-- VJ-compatible argument order:
-- PlayAnim(spec, lockAnim, lockAnimTime, faceEnemy, delay, extra{OnFinish, PlayBackRate,
--          AlwaysUseSequence, AlwaysUseGesture})
-- Returns the expected duration (0 if the spec didn't resolve).
function ENT:PlayAnim(spec, lockAnim, lockAnimTime, faceEnemy, delay, extra)
	if delay and delay > 0 then
		timer.Simple(delay, function()
			if IsValid(self) then self:PlayAnim(spec, lockAnim, lockAnimTime, faceEnemy, 0, extra) end
		end)
		return CB.AnimDuration(self, spec) + delay
	end

	self:CB_Wake()
	local kind, id, seq = CB.ResolveAnim(self, spec)
	if not kind then
		CB.Debug(1, "%s PlayAnim: can't resolve %s", tostring(self), tostring(spec))
		return 0
	end
	extra = extra or {}
	local rate = extra.PlayBackRate or 1
	if extra.AlwaysUseGesture and kind == CB.ANIM_ACT then kind = CB.ANIM_GES_ACT
	elseif extra.AlwaysUseGesture and kind == CB.ANIM_SEQ then kind = CB.ANIM_GES_SEQ
	elseif extra.AlwaysUseSequence and kind == CB.ANIM_ACT then kind, id = CB.ANIM_SEQ, seq end

	local dur = self:SequenceDuration(seq) / rate

	if kind == CB.ANIM_GES_ACT or kind == CB.ANIM_GES_SEQ then
		local layer = CB.PlayGesture(self, kind, id, rate)
		if layer and self.cb_remap then self:SetCBGest(self:GetLayerSequence(layer)) end
		if extra.OnFinish then
			timer.Simple(dur, function() if IsValid(self) then extra.OnFinish(false, spec) end end)
		end
		return dur
	end

	local hold = dur
	if lockAnimTime == false then hold = dur
	elseif type(lockAnimTime) == "number" and lockAnimTime > 0 then hold = lockAnimTime end

	self.cb_play = {
		seq = seq, rate = rate, hold = hold, onFinish = extra.OnFinish, spec = spec,
		face = faceEnemy and true or false, lock = lockAnim and true or false,
		move = extra.AutoMove and true or false, -- root motion (dodges, lunges)
	}
	self:CB_StopAll()
	self:CB_StartSchedule(CB.SchedPlay)
	return hold
end

function ENT:TaskStart_CBPlaySeq()
	local p = self.cb_play
	if not p then self:TaskComplete() return end
	self:SetIdealSequence(p.seq)
	self:ResetSequence(p.seq)
	self:SetCycle(0)
	self:SetPlaybackRate(p.rate)
	p.endT = CurTime() + p.hold
end

function ENT:Task_CBPlaySeq()
	local p = self.cb_play
	if not p then self:TaskComplete() return end
	if p.face then
		-- Our enemy (the engine's GetEnemy is never set), turned at CB_MaxYawSpeed like CB_Tick.
		local e = self.cb_enemy
		if IsValid(e) then
			local ep, sp = e:GetPos(), self:GetPos()
			local want = math.deg(math.atan2(ep.y - sp.y, ep.x - sp.x))
			local cur = self:GetAngles().y
			local diff = math.AngleDifference(want, cur)
			-- Tasks run on the NPC's think, not every tick: turn by the time since the last call.
			local now = CurTime()
			local dt = math.Clamp(now - (p.faceT or now - FrameTime()), 0, 0.25)
			p.faceT = now
			local stepMax = self.CB_MaxYawSpeed * dt
			if diff > stepMax then diff = stepMax elseif diff < -stepMax then diff = -stepMax end
			self:SetAngles(Angle(0, cur + diff, 0))
			self:SetIdealYaw(want)
		end
	end
	-- Root-motion sequences: move the NPC along with the animation.
	if p.move then self:AutoMovement(self:GetAnimTimeInterval()) end
	if CurTime() < p.endT then return end
	self.cb_play = nil
	self:SetPlaybackRate(1)
	self:TaskComplete()
	if p.onFinish then p.onFinish(false, p.spec) end
	self:CB_QuickNext()
end

-- CB_Quick units: think and decide again on the next scheduler tick instead of standing idle
-- until the next round-robin slot and decide timer (the pauses between moves).
function ENT:CB_QuickNext()
	if not self.CB_Quick then return end
	self.cb_nextProc = 0
	self.cb_nextDecide = 0
end

-- Animation events. Event 1100-style inputs in the model reach AcceptInput with caller == self;
-- cb_debug 2 logs both paths so Spike B can see which one fires.
function ENT:HandleAnimEvent(event, eventTime, cycle, evType, options)
	CB.Debug(2, "%s animevent %d '%s' cycle %.2f", tostring(self), event, options or "", cycle)
	return self:OnAnimEvent(event, eventTime, cycle, evType, options)
end

function ENT:OnAnimEvent(event, eventTime, cycle, evType, options) end -- subclass hook

function ENT:AcceptInput(name, activator, caller, data)
	if caller == self then
		CB.Debug(2, "%s input '%s'", tostring(self), name)
		self:CB_MeleeInput(name)
		self:CB_EventSound(name)
		return self:OnInput(name, activator, caller, data)
	end
end

function ENT:OnInput(name, activator, caller, data) end -- subclass hook

---------------------------------------------------------------------------
-- Damage / death (Phase 0: minimal; client ragdoll, no server corpse)
---------------------------------------------------------------------------
function ENT:OnTakeDamage(dmg)
	if self.cb_dead then return 0 end
	self:CB_Wake()
	local att = dmg:GetAttacker()
	if IsValid(att) and att ~= self then
		-- Perception gives this attacker a score bonus for 5 s, even outside the vision cone.
		self.cb_attacker, self.cb_attackedAt = att, CurTime()
	end
	local now = CurTime()
	self:CB_HurtArmor(dmg, now)
	local hp = self:Health() - dmg:GetDamage()
	self:SetHealth(hp)
	if hp <= 0 then
		self:CB_Die(dmg)
	else
		self:CB_Flinch(dmg, now)
	end
	return dmg:GetDamage()
end

---------------------------------------------------------------------------
-- Enemy (set by CB.Perceive, cb/sv_perception.lua)
---------------------------------------------------------------------------
function ENT:CB_SetEnemy(ent, now)
	local old = self.cb_enemy
	self.cb_enemy = ent
	self.cb_enemyVis = false
	if ent then self.cb_enemySeen = now end
	CB.Debug(2, "%s enemy %s -> %s", tostring(self), tostring(old), tostring(ent))
	self:CB_CombatEnemyChanged(ent)
	-- Relaxed <-> alert idle: re-pick the idle when standing.
	if self.CB_Anims.IdleRelaxed and (old == nil) ~= (ent == nil)
		and not (self.cb_direct or self.cb_play or self.cb_leap or self.CurrentSchedule) then
		self:ResetIdealActivity(ACT_IDLE)
	end
	self:CB_OnEnemyChanged(ent, old)
end

function ENT:CB_OnEnemyChanged(new, old) end -- subclass hook

function ENT:CB_Die(dmg)
	self.cb_dead = true
	CB.Unregister(self)
	self:CB_StopAll()
	self:CB_ReleaseAll()
	hook.Run("OnNPCKilled", self, dmg:GetAttacker(), dmg:GetInflictor())
	local force = dmg:GetDamageForce()
	-- Death animation (sv_hurt.lua), then the ragdoll from its last pose. RunAI stops at
	-- cb_dead, so nothing replaces the sequence; players and bullets pass through meanwhile.
	local seq = self:CB_DeathAnim(dmg)
	if seq then
		self:SetCollisionGroup(COLLISION_GROUP_DEBRIS)
		self:ResetSequence(seq)
		self:SetCycle(0)
		self:SetPlaybackRate(1)
		if self.cb_remap then self:SetCBSeq(seq) end
		timer.Simple(self:SequenceDuration(seq) * 0.95, function()
			if IsValid(self) then self:CB_Ragdoll(force) end
		end)
		return
	end
	local ds = self.CB_Hurt and self.CB_Hurt.DeathSounds
	if ds then self:EmitSound(ds[math.random(#ds)], 80) end
	self:CB_Ragdoll(force)
end

function ENT:CB_Ragdoll(force)
	net.Start("cb_ragdoll")
		net.WriteEntity(self)
		net.WriteVector(force)
	net.SendPVS(self:GetPos())
	self:SetNoDraw(true)
	self:SetSolid(SOLID_NONE)
	SafeRemoveEntityDelayed(self, 0.25)
end
