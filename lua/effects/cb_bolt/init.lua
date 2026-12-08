-- Blaster bolt for cb weapons that set BoltColor (drawn by cb_shot, client only). A short glowing
-- bolt flies from the muzzle to the hit position at BoltSpeed, then the ArcCW CGI pack's
-- blaster_laser_hit impact plays in the same colour. For weapons whose ArcCW tracer is not a
-- real effect (the CGI red / green bolts come from ArcCW's physical bullets, e.g. the E-5's
-- "new_tracer_red").
--   Start = muzzle, Origin = hit position, MaterialIndex = weapon index (CB.WeaponList)

local GLOW = Material("sprites/light_glow02_add")
local CORE = Material("effects/spark")
local WHITE = Color(255, 255, 255)

function EFFECT:Init(data)
	local w = CB.WeaponList and CB.WeaponList[data:GetMaterialIndex()]
	self.Color = w and w.BoltColor or Color(255, 25, 25)
	self.Speed = w and w.BoltSpeed or 12000
	self.Len = w and w.BoltLength or 150
	self.StartPos = data:GetStart()
	self.EndPos = data:GetOrigin()
	local d = self.EndPos - self.StartPos
	self.Dist = d:Length()
	self.Dir = self.Dist > 0 and d / self.Dist or Vector(1, 0, 0)
	self.Flight = math.max(self.Dist / self.Speed, 0.001)
	self.DieTime = CurTime() + self.Flight
	self:SetRenderBoundsWS(self.StartPos, self.EndPos)
end

function EFFECT:Think()
	if CurTime() < self.DieTime then return true end
	local c = self.Color
	local ed = EffectData()
	ed:SetOrigin(self.EndPos)
	ed:SetNormal(-self.Dir)
	ed:SetStart(Vector(c.r, c.g, c.b)) -- blaster_laser_hit reads its colour from Start
	util.Effect("blaster_laser_hit", ed)
	return false
end

function EFFECT:Render()
	local t = 1 - math.Clamp((self.DieTime - CurTime()) / self.Flight, 0, 1)
	local len = math.min(self.Len, self.Dist * 0.7)
	local hd = t * self.Dist
	local head = self.StartPos + self.Dir * hd
	local tail = self.StartPos + self.Dir * math.max(hd - len, 0)
	local c = self.Color
	render.SetMaterial(GLOW)
	render.DrawBeam(tail, head + self.Dir * len * 0.3, 39, 0, 1, c)
	render.SetMaterial(CORE)
	render.DrawBeam(tail, head, 23, 0, 1, c)
	render.DrawBeam(tail, head, 7.6, 0, 1, WHITE)
end
