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
		self:SetMoveType(MOVETYPE_FLY)
		self:SetSolid(SOLID_NONE) -- hits come from our own trace, not engine collision
		self:DrawShadow(false)
		local o = self:GetOwner()
		local v
		if def.LaunchVel and IsValid(o) then
			v = o:GetUp() * def.LaunchVel[1] + o:GetForward() * def.LaunchVel[2]
		else
			v = self:GetForward() * def.Speed
		end
		self:SetLocalVelocity(v)
		self:SetAngles(v:Angle())
		self.t0 = CurTime()
		self.homed = not def.HomeDelay
		self.lastPos = self:GetPos()
		CB.Stats.projectiles = (CB.Stats.projectiles or 0) + 1
	end

	-- Turn toward the target once, leading it by its velocity over the flight time.
	function ENT:CB_Home()
		self.homed = true
		local t = self.cb_target
		if not IsValid(t) then return false end
		local p = self:GetPos()
		local aim = t:WorldSpaceCenter()
		local ft = p:Distance(aim) / self.def.Speed
		aim = aim + t:GetVelocity() * ft
		local v = (aim - p):GetNormalized() * self.def.Speed
		self:SetLocalVelocity(v)
		self:SetAngles(v:Angle())
		return true
	end

	function ENT:Think()
		local now = CurTime()
		local def = self.def
		if not def then return end
		if not self.homed and now - self.t0 >= def.HomeDelay then
			if not self:CB_Home() then self:Remove() return end -- target gone (as VJ)
		end
		local p = self:GetPos()
		tr.start, tr.endpos = self.lastPos, p
		tr.filter = { self, self:GetOwner() }
		util.TraceLine(tr)
		if trOut.Hit then
			self:CB_Explode(trOut.HitPos)
			return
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
		if def.BlastSound then sound.Play(def.BlastSound, pos, def.BlastLevel or 95) end
		if def.Shake then util.ScreenShake(pos, def.Shake[1], def.Shake[2], def.Shake[3], def.Shake[4]) end
		self:Remove()
	end
else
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
	end

	function ENT:OnRemove()
		if self.cb_trail and self.cb_trail:IsValid() then self.cb_trail:StopEmission() end
	end
end
