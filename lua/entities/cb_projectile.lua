-- Shared projectile for every cb weapon that fires one (types in cb/sh_weapons.lua). Spawned by
-- npc_cb_base (sv_combat.lua: CB_FireProjectile) with SetProjIndex, SetOwner and cb_target set.
AddCSLuaFile()

ENT.Type = "anim"
ENT.Base = "base_anim"
ENT.PrintName = "CB Projectile"
ENT.Spawnable = false

function ENT:SetupDataTables()
	self:NetworkVar("Int", 0, "ProjIndex")
end

if SERVER then
	local tr, trOut = {}, {}
	tr.output = trOut
	tr.mask = MASK_SHOT

	function ENT:Initialize()
		local def = CB.ProjectileList[self:GetProjIndex()]
		if not def then self:Remove() return end
		self.def = def
		self:SetModel(def.Model)
		-- Ballistic (grenades): the engine applies gravity; the thrower solved the launch velocity.
		self:SetMoveType(def.Ballistic and MOVETYPE_FLYGRAVITY or MOVETYPE_FLY)
		self:SetSolid(SOLID_NONE) -- hits come from our own trace, not engine collision
		self:DrawShadow(false)
		local o = self:GetOwner()
		local v
		if self.cb_vel then
			v = self.cb_vel
		elseif def.LaunchVel and IsValid(o) then
			v = o:GetUp() * def.LaunchVel[1] + o:GetForward() * def.LaunchVel[2]
		else
			v = self:GetForward() * def.Speed
		end
		self:SetLocalVelocity(v)
		if def.Ballistic then
			self:SetLocalAngularVelocity(Angle(math.Rand(-400, 400), math.Rand(-400, 400), 0))
		else
			self:SetAngles(v:Angle())
		end
		self.t0 = CurTime()
		self.homed = not def.HomeDelay
		self.lastPos = self:GetPos()
		CB.Stats.projectiles = (CB.Stats.projectiles or 0) + 1
	end

	-- Homing: from HomeDelay on, the velocity turns toward the target (led by its velocity over
	-- the remaining flight time) by at most TurnRate degrees a second, so the rocket curves in
	-- instead of snapping onto the target. Speed eases from the launch speed up to Speed.
	-- Without TurnRate it turns all at once (straight shot). Returns false when the target is gone.
	function ENT:CB_Steer(dt)
		local t = self.cb_target
		if not IsValid(t) then return false end
		local def = self.def
		local p = self:GetPos()
		local v = self:GetVelocity()
		local spd = v:Length()
		spd = math.min(def.Speed, spd + (def.Accel or def.Speed) * dt)
		local aim = t:WorldSpaceCenter()
		aim = aim + t:GetVelocity() * (p:Distance(aim) / math.max(spd, 1))
		local want = (aim - p):GetNormalized()
		local dir = spd > 1 and v / spd or want
		local rate = def.TurnRate
		if rate then
			local cosA = math.Clamp(dir:Dot(want), -1, 1)
			local ang = math.deg(math.acos(cosA))
			local maxA = rate * dt
			if ang > maxA and ang > 0.01 then
				-- rotate dir toward want by maxA within their plane
				local f = maxA / ang
				dir = (dir * (1 - f) + want * f):GetNormalized()
			else
				dir = want
			end
		else
			dir = want
		end
		v = dir * spd
		self:SetLocalVelocity(v)
		self:SetAngles(v:Angle())
		return true
	end

	-- Bounce off what the trace hit, losing speed (def.Bounce); settle on a floor once slow.
	function ENT:CB_Bounce(now)
		local n = trOut.HitNormal
		local v = self:GetVelocity()
		v:Sub(n * (2 * v:Dot(n)))
		v:Mul(self.def.Bounce or 0.35)
		self:SetPos(trOut.HitPos + n * 3)
		if n.z > 0.7 and v:Length() < 90 then
			self:SetMoveType(MOVETYPE_NONE)
			self:SetLocalVelocity(vector_origin)
			self:SetLocalAngularVelocity(angle_zero)
			self.rest = true
		else
			self:SetLocalVelocity(v)
		end
	end

	function ENT:Think()
		local now = CurTime()
		local def = self.def
		if not def then return end
		if def.Fuse and now - self.t0 >= def.Fuse then
			self:CB_Explode(self:GetPos())
			return
		end
		if self.rest then -- lying still: nothing to trace until the fuse
			self:NextThink(self.t0 + def.Fuse)
			return true
		end
		local dt = now - (self.lastT or now)
		self.lastT = now
		if not self.homed and now - self.t0 >= def.HomeDelay then self.homed = true end
		if self.homed and def.HomeDelay and dt > 0 and (def.TurnRate or not self.steered) then
			self.steered = true
			if not self:CB_Steer(dt > 0 and dt or engine.TickInterval()) and not def.TurnRate then
				self:Remove() return -- target gone before the one-off turn (as VJ)
			end
		end
		local p = self:GetPos()
		tr.start, tr.endpos = self.lastPos, p
		tr.filter = { self, self:GetOwner() }
		util.TraceLine(tr)
		if trOut.Hit then
			if not def.Fuse then
				self:CB_Explode(trOut.HitPos)
				return
			end
			self:CB_Bounce(now)
			p = self:GetPos()
		end
		if now - self.t0 > def.Life then
			self:CB_Explode(p)
			return
		end
		self.lastPos = p
		self:NextThink(now)
		return true
	end

	function ENT:CB_Explode(pos)
		if self.cb_done then return end
		self.cb_done = true
		local def = self.def
		local o = self:GetOwner()
		util.BlastDamage(self, IsValid(o) and o or self, pos, def.Radius, def.Damage)
		if def.Blast then ParticleEffect(def.Blast, pos, angle_zero) end
		if def.BlastEffect then -- engine effect, e.g. "Explosion" (fireball and sound, one message)
			local ed = EffectData()
			ed:SetOrigin(pos)
			util.Effect(def.BlastEffect, ed)
		end
		if def.BlastSound then sound.Play(def.BlastSound, pos, def.BlastLevel or 95) end
		if def.Shake then util.ScreenShake(pos, def.Shake[1], def.Shake[2], def.Shake[3], def.Shake[4]) end
		self:Remove()
	end
else
	local glowMat
	-- Trail particle on the client only (no networking); started once the type has arrived.
	function ENT:Draw()
		if not self.cb_trailDone then
			local def = CB.ProjectileList and CB.ProjectileList[self:GetProjIndex()]
			if def then
				self.cb_trailDone = true
				if def.Trail then self.cb_trail = CreateParticleSystem(self, def.Trail, PATTACH_ABSORIGIN_FOLLOW) end
			end
		end
		self:DrawModel()
		-- Blinking light (grenades), drawn here instead of a server sprite entity.
		local def = CB.ProjectileList and CB.ProjectileList[self:GetProjIndex()]
		if def and def.Glow and (CurTime() * 4) % 1 < 0.5 then
			glowMat = glowMat or Material("sprites/light_glow02_add")
			render.SetMaterial(glowMat)
			render.DrawSprite(self:GetPos(), 14, 14, def.Glow)
		end
	end

	function ENT:OnRemove()
		if self.cb_trail and self.cb_trail:IsValid() then self.cb_trail:StopEmission() end
	end
end
