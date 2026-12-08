-- Grenades (Phase 4): units with a Grenade field lob a ballistic cb_projectile at their enemy,
-- or at its last known position when it went behind cover (within MemoryTime).
--
-- Grenade = {
--   Projectile = "thermal_det",       -- cb/sh_weapons.lua, a Ballistic type with a Fuse
--   Anim = spec,                      -- throw gesture (plays over movement); ReleaseFrac of it
--   ReleaseFrac = 0.5, Attach = "anim_attachment_RH",  -- release point in the animation / hand
--   Min = 350, Max = 1100,            -- horizontal distance to the target spot
--   Chance = 0.3, CheckDelay = 1.5,   -- chance per check, seconds between checks
--   Cooldown = { 15, 25 },            -- seconds between throws
--   MemoryTime = 4,                   -- throw at a remembered enemy seen this recently
--   Speed = 650,                      -- sets the flight time: distance / Speed, 0.7-1.7 s
--   Sound = "...",                    -- on release
-- }
--
-- No throw when an ally (anyone not hostile) is within 1.2x the blast radius of the landing spot,
-- or when the arc is blocked (2 traces, counted against the movement trace budget).

local sqrt, Rand, abs = math.sqrt, math.Rand, math.abs
local cv_gap = CreateConVar("cb_grenade_target_gap", "6", FCVAR_ARCHIVE, "seconds after a cb grenade is thrown at someone before any cb NPC throws another at them", 0, 60)
local near = {}
local tr, trOut = { mask = MASK_SOLID }, {}
tr.output = trOut
local vA, vB = Vector(), Vector()

local function count(k)
	local s = CB.Stats
	s[k] = (s[k] or 0) + 1
end

local function gravity() return GetConVar("sv_gravity"):GetFloat() end

-- Launch velocity that lands at (tx, ty, tz) after T seconds.
local function solve(src, tx, ty, tz, T, G)
	return (tx - src.x) / T, (ty - src.y) / T, (tz - src.z + 0.5 * G * T * T) / T
end

local function releasePoint(self, attach)
	local id = attach and self:LookupAttachment(attach)
	if id and id > 0 then
		local a = self:GetAttachment(id)
		if a then return a.Pos end
	end
	local p, f = self:GetPos(), self:GetForward()
	return Vector(p.x + f.x * 12, p.y + f.y * 12, p.z + self:OBBMaxs().z * 0.85)
end

-- Arc clear: release point -> apex -> just above the landing spot.
local function arcClear(self, src, vx, vy, vz, tx, ty, tz, G, enemy)
	local ta = vz > 0 and vz / G or 0
	vA:SetUnpacked(src.x + vx * ta, src.y + vy * ta, src.z + vz * ta - 0.5 * G * ta * ta)
	vB:SetUnpacked(tx, ty, tz + 16)
	tr.filter = self
	CB.Stats.traces = CB.Stats.traces + 2
	tr.start, tr.endpos = src, vA
	util.TraceLine(tr)
	if trOut.Hit then return false end
	tr.start, tr.endpos = vA, vB
	util.TraceLine(tr)
	return not trOut.Hit or trOut.Entity == enemy or trOut.Fraction > 0.9
end

-- From CB_CombatThink. True when a throw started (no burst this think).
function ENT:CB_GrenadeThink(now, g)
	if now < (self.cb_nextGrenade or 0) or self.cb_play or self.cb_leap then return false end
	local e = self.cb_enemy
	if not IsValid(e) then return false end
	local vis = self.cb_enemyVis
	if not vis and now - (self.cb_enemySeen or 0) > (g.MemoryTime or 4) then return false end
	self.cb_nextGrenade = now + (g.CheckDelay or 1.5)
	if math.random() > (g.Chance or 0.3) then return false end
	-- One grenade per target per cb_grenade_target_gap across every cb NPC, so a crowd can't take
	-- turns throwing into one player.
	if now < (e.cb_grenadeAt or 0) then count("grenadeTarget") return false end
	local def = CB.Projectiles[g.Projectile]
	if not def then return false end

	-- Target spot: where it's heading (half a second ahead), or where it was last seen.
	local tx, ty, tz
	if vis then
		local ep, ev = e:GetPos(), e:GetVelocity()
		tx, ty, tz = ep.x + ev.x * 0.5, ep.y + ev.y * 0.5, ep.z
	else
		tx, ty, tz = self.cb_enemyLX, self.cb_enemyLY, self.cb_enemyLZ
		if not tx then return false end
	end
	local p = self:GetPos()
	local dx, dy = tx - p.x, ty - p.y
	local hd = sqrt(dx * dx + dy * dy)
	if hd < g.Min or hd > g.Max or abs(tz - p.z) > 300 then return false end
	local fwd = self:GetForward()
	if (fwd.x * dx + fwd.y * dy) / hd < 0.34 then return false end -- more than ~70 degrees off

	-- Allies near the landing spot.
	local I, myFac = CB.Index, self.cb_faction
	local n = CB.IndexQuery(tx, ty, tz, def.Radius * 1.2, near)
	for k = 1, n do
		local i = near[k]
		local ent = I.ent[i]
		if ent ~= e and ent ~= self and IsValid(ent) and not CB.Hostile(myFac, I.fac[i]) then
			count("grenadeAlly")
			return false
		end
	end

	local G = gravity()
	local T = math.Clamp(hd / (g.Speed or 650), 0.7, 1.7)
	local src = releasePoint(self, g.Attach)
	local vx, vy, vz = solve(src, tx, ty, tz, T, G)
	if not arcClear(self, src, vx, vy, vz, tx, ty, tz, G, e) then
		count("grenadeBlocked")
		return false
	end

	self.cb_nextGrenade = now + Rand(g.Cooldown[1], g.Cooldown[2])
	e.cb_grenadeAt = now + cv_gap:GetFloat()
	self.cb_burstLeft = 0
	local dur = g.Anim and self:PlayAnim(g.Anim, false, false, false) or 0
	local rel = dur > 0 and dur * (g.ReleaseFrac or 0.5) or 0.3
	self.cb_nextBurst = math.max(self.cb_nextBurst or 0, now + rel + 0.4)
	self.cb_throw = (self.cb_throw or 0) + 1
	local id = self.cb_throw
	timer.Simple(rel, function()
		if IsValid(self) and not self.cb_dead and not self.cb_stun and self.cb_throw == id then
			self:CB_ThrowGrenade(g, def, tx, ty, tz, T)
		end
	end)
	count("grenades")
	CB.Debug(2, "%s grenade at %.0f u (%s, %.2f s flight)", tostring(self), hd, vis and "visible" or "remembered", T)
	return true
end

function ENT:CB_ThrowGrenade(g, def, tx, ty, tz, T)
	local src = releasePoint(self, g.Attach)
	local vx, vy, vz = solve(src, tx, ty, tz, T, gravity())
	local pr = ents.Create("cb_projectile")
	if not IsValid(pr) then return end
	pr:SetPos(src)
	pr:SetAngles(self:GetAngles())
	pr:SetOwner(self)
	pr:SetProjIndex(def.index)
	pr.cb_vel = Vector(vx, vy, vz)
	pr:Spawn()
	if g.Sound then self:EmitSound(g.Sound, 75) end
end
