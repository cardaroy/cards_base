-- Ranged combat (Phase 4 batch 1): bursts from the unit's weapon (cb/sh_weapons.lua).
--
-- CB_CombatThink (from CB_Process, every 0.25-0.75 s) decides when a burst starts: enemy
-- visible, within the weapon's MaxDist and the unit's max range x 1.25, burst cooldown over, and
-- a reaction delay after the enemy first becomes visible. CB_FireTick (from CB_Tick, per tick
-- while a burst is on) fires the shots at the weapon's rate, only while facing the enemy
-- within 30 degrees, so a unit running away from or across its target holds fire.
-- Each shot: one FireBullets (engine trace + tracer effect), one EmitSound, a gesture restart.
-- Bolt weapons instead launch a moving bolt (CB_FireBolt, cb/sv_bolts.lua).

local cv_combat = CreateConVar("cb_combat", "1", FCVAR_ARCHIVE, "cb NPCs shoot (0 = move and face only)", 0, 1)
local cv_dmg    = CreateConVar("cb_damage_scale", "1", FCVAR_ARCHIVE, "multiplier on all cb NPC weapon damage", 0, 10)

local FACE_COS = math.cos(math.rad(30))
-- One effect per shot (cb_shot, lua/effects): each client draws the weapon's tracer, plays its
-- sound and, on an armoured cb NPC, the spark. The engine's own impact effect and decal are off
-- (the blaster tracer draws its impact), so a shot costs one message instead of tracer + sound
-- + impact.
local shotFx = EffectData()
local shotSrc = Vector()
local shotW
local NO_FX = { effects = false, damage = true }
local band = bit.band
local bullet = { Num = 1, Force = 1, Tracer = 0, HullSize = 0 }
local shotHit, shotHitDist -- what the current shot hit and how far along (blocked check, stats)
bullet.Callback = function(att, tr)
	shotHit = tr.Entity
	shotHitDist = tr.Fraction * (bullet.Distance or 56756)
	local w = shotW
	if not w then return NO_FX end
	local flags, ent = 0, att
	local e = tr.Entity
	local a = IsValid(e) and e.IsCBNPC and e.CB_Hurt and e.CB_Hurt.Armor
	if a and band(w.DamageType, a.Types) ~= 0 then flags, ent = 1, e end
	shotFx:SetStart(shotSrc)
	shotFx:SetOrigin(tr.HitPos)
	shotFx:SetNormal(tr.HitNormal)
	shotFx:SetEntity(ent)
	shotFx:SetFlags(flags)
	shotFx:SetMaterialIndex(w.index)
	util.Effect("cb_shot", shotFx, true, true)
	local s = CB.Stats
	s.fxShots = (s.fxShots or 0) + 1
	return NO_FX
end
local vSrc, vDir, vSpread, vAim = Vector(), Vector(), Vector(), Vector()
local tan, rad, sqrt, Rand = math.tan, math.rad, math.sqrt, math.Rand

local function count(k, n)
	local s = CB.Stats
	s[k] = (s[k] or 0) + (n or 1)
end

function ENT:CB_CombatInit()
	local w = self.CB_Weapon and CB.Weapons[self.CB_Weapon]
	if self.CB_Weapon and not w then CB.Log("%s: unknown weapon '%s'", self:GetClass(), tostring(self.CB_Weapon)) end
	self.cb_weapon = w
	self:SetCBWeapon(w and w.id or "")
	self.cb_burstLeft = 0
	self.cb_nextBurst = 0
end

-- Enemy changed: a new target gets a fresh reaction delay (CB_SetEnemy calls this).
function ENT:CB_CombatEnemyChanged(new)
	self.cb_burstLeft = 0
	if new then self.cb_nextBurst = math.max(self.cb_nextBurst or 0, CurTime() + Rand(0.4, 0.8)) end
end

function ENT:CB_CombatThink(now)
	local w = self.cb_weapon
	if not cv_combat:GetBool() then return end
	local ra = self.CB_RangeAttack
	if ra and self:CB_RangeThink(now, ra) then return end
	local g = self.CB_Grenade
	if g and self:CB_GrenadeThink(now, g) then return end
	local cv = self.cb_cover -- hidden or stepping back: no shots (a grenade can still go over)
	if cv and (cv.phase == "hide" or cv.phase == "back") then return end
	if not w then return end
	if w.Melee then return self:CB_MeleeThink(now, w) end
	if self.cb_burstLeft > 0 or now < self.cb_nextBurst then return end
	local e = self.cb_enemy
	if not IsValid(e) or self.cb_leap or self.cb_play then return end
	if not self.cb_enemyVis then return self:CB_SuppressThink(now, w) end
	self.cb_suppress = nil
	local p, ep = self:GetPos(), e:GetPos()
	local maxd = math.min(w.MaxDist, self.CB_Range[3] * 1.25)
	if p:DistToSqr(ep) > maxd * maxd then return end
	if not self:CB_ShotClear(e, now) then return end -- wall or ally in the line of fire
	self.cb_burstLeft = math.random(w.Burst[1], w.Burst[2])
	self.cb_nextShot = now
	self.cb_gestLayer = nil
	self.cb_tickWork = true
end

-- Suppression: while watching where the enemy vanished (sv_tactics), one burst per loss of
-- sight into that spot, from 60% of units (weapon Suppress = false opts out). No line-of-fire
-- check: hitting the cover is the point.
function ENT:CB_SuppressThink(now, w)
	if w.Suppress == false or now >= (self.cb_watchUntil or 0) or self.cb_suppressDone == self.cb_watchSeen then return end
	local wp = self.cb_watchPt
	if not wp then return end
	self.cb_suppressDone = self.cb_watchSeen
	if math.random() > 0.6 then return end
	local maxd = math.min(w.MaxDist, self.CB_Range[3] * 1.25)
	if self:GetPos():DistToSqr(wp.pos) > maxd * maxd then return end
	self.cb_suppress = true
	self.cb_burstLeft = math.random(w.Burst[1], w.Burst[2])
	self.cb_nextShot = now
	self.cb_gestLayer = nil
	self.cb_tickWork = true
	count("suppressBursts")
end

-- Rough muzzle point from the NPC's own frame (no server bone setup per shot): chest height,
-- a little forward and to the right. The tracer starts here; close enough at combat range.
local function muzzle(self)
	local p = self:GetPos()
	local a = rad(self:GetAngles().y)
	local c, s = math.cos(a), math.sin(a)
	local h = self:OBBMaxs().z * 0.72
	vSrc:SetUnpacked(p.x + c * 18 + s * 7, p.y + s * 18 - c * 7, p.z + h)
	return vSrc
end

local function aimPoint(e)
	if e:IsPlayer() then
		local p = e:GetPos()
		local h = e:Crouching() and 28 or 44 -- chest
		vAim:SetUnpacked(p.x, p.y, p.z + h)
		return vAim
	end
	return e:WorldSpaceCenter()
end

-- The enemy can't be shot from here after all (a shot or the line check hit something first):
-- end the burst and treat it as hidden until perception looks again, so tactics react
-- (flank, investigate) instead of firing into the wall.
function ENT:CB_ShotBlocked(e, now)
	self.cb_burstLeft = 0
	self.cb_enemyVis = false
	if self.cb_losT then self.cb_losT[e], self.cb_losV[e] = now, false end
	count("shotsBlocked")
end

local shotTr, shotOut = { mask = MASK_SHOT }, {}
shotTr.output = shotOut
-- Before a burst: one trace along the real line of fire (muzzle to aim point, what bullets hit).
-- Blocked = something other than the enemy more than 48 units short of it.
function ENT:CB_ShotClear(e, now)
	local src, tgt = muzzle(self), aimPoint(e)
	shotTr.start, shotTr.endpos, shotTr.filter = src, tgt, self
	util.TraceLine(shotTr)
	CB.Stats.traces = CB.Stats.traces + 1
	if not shotOut.Hit or shotOut.Entity == e then return true end
	local hd = src:Distance(shotOut.HitPos)
	if hd >= src:Distance(tgt) - 48 then return true end
	-- Blocked right in front of the muzzle while the eyes see the enemy (a crate it stands
	-- behind, an ally beside it): the enemy isn't hidden, the gun is. Step aside for a clear
	-- line (sv_tactics "reposition") instead of treating the enemy as gone.
	if hd < 80 then
		self.cb_muzzleBlocked = now
		count("muzzleBlocked")
		return false
	end
	self:CB_ShotBlocked(e, now)
	return false
end

function ENT:CB_FireGesture()
	local layer = self.cb_gestLayer
	if layer and self:IsValidLayer(layer) then
		self:SetLayerCycle(layer, 0)
		return
	end
	local act = ACT_GESTURE_RANGE_ATTACK1
	if self.cb_actMap then act = self.cb_actMap[act] or act end
	layer = CB.PlayGesture(self, CB.ANIM_GES_ACT, act, 1)
	self.cb_gestLayer = layer
	if layer and self.cb_remap then self:SetCBGest(self:GetLayerSequence(layer)) end
end

-- Bolt weapons (Bolt = true): aim, with lead and spread, and launch a moving bolt
-- (cb/sv_bolts.lua) that does the damage when it arrives. One trace along the line now: for the
-- blocked check below, and so clients know how far it can fly (to the first wall; through
-- players and NPCs, which may step aside). Returns false at the bolt cap: the caller fires an
-- instant shot instead.
local boltTr, boltOut = { mask = MASK_SHOT }, {}
boltTr.output = boltOut
local vBolt, vFar = Vector(), Vector()
local cos, sin, TAU = math.cos, math.sin, math.pi * 2

local function mover(e)
	return IsValid(e) and (e:IsPlayer() or e:IsNPC() or e:IsNextBot())
end

function ENT:CB_FireBolt(w, src, tgt, e, dist, spread, dmg)
	if not CB.BoltRoom() then return false end
	local x, y, z = tgt.x, tgt.y, tgt.z
	if w.BoltLead > 0 and e then -- aim ahead along the ground (not up: jumps would throw it off)
		local v = e:GetVelocity()
		local t = dist / w.BoltSpeed * w.BoltLead
		x, y = x + v.x * t, y + v.y * t
	end
	local dx, dy, dz = x - src.x, y - src.y, z - src.z
	local d = sqrt(dx * dx + dy * dy + dz * dz)
	if d < 1 then return false end
	dx, dy, dz = dx / d, dy / d, dz / d
	-- Spread: a random point in the cone, from the aim's right and up axes.
	local hl = sqrt(dx * dx + dy * dy)
	local rx, ry = 1, 0
	if hl > 0.01 then rx, ry = dy / hl, -dx / hl end
	local ux, uy, uz = ry * dz, -rx * dz, rx * dy - ry * dx
	local a, m = Rand(0, TAU), sqrt(Rand(0, 1)) * spread
	local ca, sa = cos(a) * m, sin(a) * m
	dx, dy, dz = dx + rx * ca + ux * sa, dy + ry * ca + uy * sa, dz + uz * sa
	d = sqrt(dx * dx + dy * dy + dz * dz)
	vBolt:SetUnpacked(dx / d, dy / d, dz / d)

	vFar:Set(vBolt)
	vFar:Mul(w.MaxDist)
	vFar:Add(src)
	boltTr.start, boltTr.endpos, boltTr.filter = src, vFar, self
	util.TraceLine(boltTr)
	local far = vFar
	if boltOut.Hit then
		shotHit, shotHitDist = boltOut.Entity, boltOut.Fraction * w.MaxDist
		if not mover(boltOut.Entity) then far = boltOut.HitPos end
	end

	shotFx:SetStart(src)
	shotFx:SetOrigin(far)
	shotFx:SetNormal(-vBolt)
	shotFx:SetEntity(self)
	shotFx:SetFlags(2)
	shotFx:SetMaterialIndex(w.index)
	util.Effect("cb_shot", shotFx, true, true)
	count("fxShots")
	CB.FireBolt(self, w, src, vBolt, dmg, src:Distance(far) + 16)
	return true
end

-- Per tick while a burst is on. Returns true while there's still firing to do.
function ENT:CB_FireTick(now)
	if self.cb_burstLeft <= 0 then return false end
	if now < self.cb_nextShot then return true end
	local w, e = self.cb_weapon, self.cb_enemy
	local sup = self.cb_suppress
	if sup and self.cb_enemyVis then sup, self.cb_suppress = nil, nil end -- it showed itself: aim at it
	if not w or not IsValid(e) or self.cb_leap or not cv_combat:GetBool()
		or (not sup and not self.cb_enemyVis) or (sup and now > (self.cb_watchUntil or 0) + 1) then
		self.cb_burstLeft = 0
		return false
	end
	local src = muzzle(self)
	local tgt = sup and self.cb_watchPt.pos or aimPoint(e)
	local dx, dy, dz = tgt.x - src.x, tgt.y - src.y, tgt.z - src.z
	local dist = sqrt(dx * dx + dy * dy + dz * dz)
	local hd = sqrt(dx * dx + dy * dy)
	-- Facing: hold the shot (not the burst) until turned toward the target.
	local fwd = self:GetForward()
	if hd > 1 and (fwd.x * dx + fwd.y * dy) / hd < FACE_COS then
		self.cb_nextShot = now + 0.05
		return true
	end
	local t0 = SysTime()
	vDir:SetUnpacked(dx / dist, dy / dist, dz / dist)
	local moving = self.cb_direct ~= nil or self:IsMoving()
	local spread = tan(rad(w.Spread * (moving and w.MoveSpread or 1) * (sup and 1.6 or 1)))
	vSpread:SetUnpacked(spread, spread, 0)
	local f = math.Clamp((dist - w.RangeMin) / math.max(w.Range - w.RangeMin, 1), 0, 1)
	local dmg = (w.Damage + (w.DamageMin - w.Damage) * f) * cv_dmg:GetFloat()
	if not (w.Bolt and self:CB_FireBolt(w, src, tgt, not sup and e or nil, dist, spread, dmg)) then
		bullet.Attacker = self
		bullet.Src = src
		bullet.Dir = vDir
		bullet.Spread = vSpread
		bullet.Damage = dmg
		bullet.Distance = w.MaxDist
		bullet.IgnoreEntity = self
		bullet.AmmoType = ""
		shotW = w
		shotSrc:Set(src)
		self:FireBullets(bullet) -- Callback sends the cb_shot effect (tracer + sound)
		shotW = nil
	end
	self:CB_FireGesture()
	CB.Gunfire(self, w.HearRadius or 3000) -- heard by everyone near (sv_perception)
	count("shots")
	local ms = (SysTime() - t0) * 1000
	count("fireMs", ms)
	-- This shot stopped well short of the enemy on something else (it ducked behind a wall, or an
	-- ally stepped in): end the burst. A spread miss lands near or past the enemy, so it doesn't.
	if not sup and shotHit ~= e and shotHitDist and shotHitDist < dist - 48 then
		if shotHitDist < 80 then -- its own cover / an ally right in front: reposition, enemy still seen
			self.cb_burstLeft = 0
			self.cb_muzzleBlocked = now
			count("muzzleBlocked")
		else
			self:CB_ShotBlocked(e, now)
		end
		shotHit, shotHitDist = nil, nil
		return false
	end
	-- Slowest shot and what it hit: a kill runs every death hook on the server inside our tick.
	local s = CB.Stats
	if ms > (s.shotMsMax or 0) then
		local h = shotHit
		s.shotMsMax = ms
		s.shotMax = string.format("%s%s", tostring(h), (IsValid(h) and h:Health() <= 0) and " (killed)" or "")
	end
	shotHit, shotHitDist = nil, nil

	self.cb_burstLeft = self.cb_burstLeft - 1
	if self.cb_burstLeft > 0 then
		self.cb_nextShot = now + w.Delay
		return true
	end
	self.cb_nextBurst = now + Rand(w.BurstDelay[1], w.BurstDelay[2])
	return false
end

---------------------------------------------------------------------------
-- Melee (Phase 4 batch 2): weapons with Melee = true (cb/sh_weapons.lua).
---------------------------------------------------------------------------
local MELEE_FACE_COS = math.cos(math.rad(45))
local found = {}

function ENT:CB_MeleeThink(now, w)
	if now < self.cb_nextBurst or self.cb_play or self.cb_leap then return end
	local e = self.cb_enemy
	if not self.cb_enemyVis or not IsValid(e) then return end
	local p, ep = self:GetPos(), e:GetPos()
	local dx, dy, dz = ep.x - p.x, ep.y - p.y, ep.z - p.z
	local hd = sqrt(dx * dx + dy * dy)
	if math.abs(dz) > 72 then return end
	-- Close: swing (gesture, keeps moving). A bit further: lunge (sequence with root motion),
	-- if the weapon has one (VJ magnaguard: gestures within 70, lunge at 180-200).
	local lg = w.Lunge
	local lunge = false
	if hd > w.Reach then
		if not lg or hd < lg.Min or hd > lg.Max then return end
		if math.random() > lg.Chance then self.cb_nextBurst = now + 0.5 return end
		lunge = true
	end
	local fwd = self:GetForward()
	if hd > 1 and (fwd.x * dx + fwd.y * dy) / hd < MELEE_FACE_COS then
		self.cb_faceEnt = e -- turn toward it (CB_Tick), swing next think
		self.cb_tickWork = true
		return
	end
	self.cb_swing = (self.cb_swing or 0) + 1
	self.cb_meleeKick = false
	self.cb_meleeLunge = lunge
	self.cb_meleeHitSet = {}
	self.cb_swingHit, self.cb_swingMissed = false, false
	-- Pick from the list without repeating the last one (random picks repeated the same swing
	-- several times running).
	local list = lunge and lg.Anims or w.MeleeAnims
	local key = lunge and "cb_lastLunge" or "cb_lastSwing"
	local i = math.random(#list)
	if #list > 1 and i == self[key] then i = i % #list + 1 end
	self[key] = i
	local spec = list[i]
	local dur
	local rate = w.MeleeRate or 1
	if lunge then
		dur = self:PlayAnim(spec, true, false, true, 0, { AutoMove = true, PlayBackRate = rate })
	else
		dur = self:PlayAnim(spec, true, false, true, 0, { PlayBackRate = rate })
	end
	CB.Debug(2, "%s melee %s (%.2f s)", tostring(self), tostring(spec), dur)
	if dur <= 0 then self.cb_nextBurst = now + 1 return end
	self.cb_nextBurst = now + dur + Rand(w.MeleeCooldown[1], w.MeleeCooldown[2])
	count("swings")
	-- No "melee" event in this animation: hit at MeleeHitFrac instead.
	local swing = self.cb_swing
	timer.Simple(dur * w.MeleeHitFrac, function()
		if IsValid(self) and self.cb_swing == swing and not self.cb_swingEvent then self:CB_MeleeHit() end
	end)
	self.cb_swingEvent = false
end

-- Model events (AcceptInput, caller == self): "melee" hits, IsKickMelee / IsStaffMelee pick
-- which damage table the next hit uses.
function ENT:CB_MeleeInput(name)
	local ra = self.CB_RangeAttack
	if ra and ra.Event == name then
		self.cb_rangeEvent = true
		self:CB_FireProjectile()
		return
	end
	local w = self.cb_weapon
	if not w or not w.Melee then return end
	if name == "melee" then
		self.cb_swingEvent = true
		self:CB_MeleeHit()
	elseif name == "IsKickMelee" then
		self.cb_meleeKick = true
	elseif name == "IsStaffMelee" then
		self.cb_meleeKick = false
	end
end

function ENT:CB_MeleeHit()
	local w = self.cb_weapon
	if not w or self.cb_dead then return end
	local k = (self.cb_meleeKick and w.Kick) or (self.cb_meleeLunge and w.Lunge) or w
	local p = self:GetPos()
	local fwd = self:GetForward()
	local fx, fy = fwd.x, fwd.y
	local coneCos = math.cos(math.rad(w.HitCone))
	local reach = w.HitReach
	local myFac = self.cb_faction
	local I = CB.Index
	local n = CB.IndexQuery(p.x, p.y, p.z, reach + 64, found)
	local hitSet = self.cb_meleeHitSet or {}
	self.cb_meleeHitSet = hitSet
	local hits = 0
	local scale = cv_dmg:GetFloat()
	for i = 1, n do
		local idx = found[i]
		local ent = I.ent[idx]
		if ent ~= self and not hitSet[ent] and ent:IsValid() and CB.Hostile(myFac, I.fac[idx]) then
			local dx, dy, dz = I.x[idx] - p.x, I.y[idx] - p.y, I.z[idx] - p.z
			local hd = sqrt(dx * dx + dy * dy)
			local r = reach + ent:OBBMaxs().x
			if hd <= r and math.abs(dz) < 90 and (hd < 1 or (fx * dx + fy * dy) / hd >= coneCos) then
				hitSet[ent] = true
				hits = hits + 1
				local d = DamageInfo()
				d:SetDamage((k.Damage or w.Damage) * scale)
				d:SetDamageType(k.DamageType or w.DamageType or DMG_SLASH)
				d:SetAttacker(self)
				d:SetInflictor(self)
				d:SetDamagePosition(ent:WorldSpaceCenter())
				d:SetDamageForce(fwd * (k.Damage or w.Damage) * 300)
				ent:TakeDamageInfo(d)
				-- Knockback as VJ: NPCs always, players only when the attack says so (lunges).
				local kb = k.Knockback or w.Knockback or 0
				if kb > 0 and ent:IsValid() then
					local kbv = Vector(fx * kb, fy * kb, k.KnockUp or w.KnockUp or 0)
					if ent:IsPlayer() then
						if k.KnockPlayers then ent:SetVelocity(kbv) end
					elseif ent:IsNextBot() then
						if ent.loco then ent.loco:SetVelocity(kbv) end
					elseif ent:IsNPC() then
						ent:SetGroundEntity(NULL)
						ent:SetVelocity(kbv)
					end
				end
				-- Staff hits spark (VJ magnaguard: StunstickImpact at the target's nearest point).
				local hs = k.HitSpark or (k == w.Lunge and w.HitSpark) or (k == w and w.HitSpark)
				if hs and ent:IsValid() then
					local c = self:WorldSpaceCenter()
					local hp = ent:NearestPoint(c)
					local ed = EffectData()
					ed:SetOrigin(hp)
					ed:SetNormal((hp - c):GetNormalized())
					ed:SetMagnitude(3)
					ed:SetScale(1)
					util.Effect(hs, ed)
				end
			end
		end
	end
	-- A swing can carry several "melee" events. Count it once (hit if any event hit), and play
	-- the miss sound only for a swing that hasn't hit, once: the second event of a swing that
	-- already hit finds its target in hitSet and used to whoosh right after the hit.
	local snd
	if hits > 0 then
		snd = k.HitSounds or w.HitSounds
		if not self.cb_swingHit then self.cb_swingHit = true count("meleeHits") end
	elseif not self.cb_swingHit and not self.cb_swingMissed then
		self.cb_swingMissed = true
		snd = k.MissSounds or w.MissSounds
	end
	if snd then self:EmitSound(snd[math.random(#snd)], k.SoundLevel or w.SoundLevel or 80, math.random(95, 105)) end
end

---------------------------------------------------------------------------
-- Range attack with projectiles (Phase 4): unit field RangeAttack = {
--   Anim, Projectile = id, Attach = attachment name, Event = input name that fires one
--   (the model's own event; without one, one projectile at FireFrac of the animation),
--   Min, Max (distance), Cone (degrees either side of facing), Cooldown = { min, max },
--   Sound }  -- VJ magnaguard: FireRockets, 1000-3000, every 20-25 s
---------------------------------------------------------------------------
function ENT:CB_RangeThink(now, ra)
	if now < (self.cb_nextRange or 0) or self.cb_play or self.cb_leap or not self:IsOnGround() then return false end
	local e = self.cb_enemy
	if not self.cb_enemyVis or not IsValid(e) then return false end
	local p, ep = self:GetPos(), e:GetPos()
	local dx, dy = ep.x - p.x, ep.y - p.y
	local hd = sqrt(dx * dx + dy * dy)
	if hd < ra.Min or hd > ra.Max then return false end
	local fwd = self:GetForward()
	if (fwd.x * dx + fwd.y * dy) / hd < math.cos(math.rad(ra.Cone or 50)) then return false end
	self.cb_nextRange = now + Rand(ra.Cooldown[1], ra.Cooldown[2])
	self.cb_rangeShot = (self.cb_rangeShot or 0) + 1
	self.cb_rangeEvent = false
	local dur = self:PlayAnim(ra.Anim, true, false, true)
	if dur <= 0 then
		self:CB_FireProjectile()
		return true
	end
	local shot = self.cb_rangeShot
	timer.Simple(dur * (ra.FireFrac or 0.5), function()
		if IsValid(self) and not self.cb_dead and self.cb_rangeShot == shot and not self.cb_rangeEvent then
			self:CB_FireProjectile()
		end
	end)
	count("rangeAttacks")
	return true
end

function ENT:CB_FireProjectile()
	local ra = self.CB_RangeAttack
	local def = ra and CB.Projectiles[ra.Projectile]
	if not def then return end
	local pos, ang = self:WorldSpaceCenter(), self:GetAngles()
	local att = ra.Attach and self:LookupAttachment(ra.Attach)
	if att and att > 0 then
		local a = self:GetAttachment(att)
		if a then pos, ang = a.Pos, a.Ang end
	end
	local pr = ents.Create("cb_projectile")
	if not IsValid(pr) then return end
	pr:SetPos(pos)
	pr:SetAngles(ang)
	pr:SetOwner(self)
	pr:SetProjIndex(def.index)
	pr.cb_target = self.cb_enemy
	pr:Spawn()
	if ra.Sound then self:EmitSound(ra.Sound) end
end
