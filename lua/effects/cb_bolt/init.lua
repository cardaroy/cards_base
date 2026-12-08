-- Blaster bolt for cb weapons that set BoltColor (drawn by cb_shot, client only). A short glowing
-- bolt flies from the muzzle at BoltSpeed, then the ArcCW CGI pack's blaster_laser_hit impact
-- plays in the same colour. For weapons whose ArcCW tracer is not a real effect (the CGI red /
-- green bolts come from ArcCW's physical bullets, e.g. the E-5's "new_tracer_red").
--   Start = muzzle, Origin = end point, MaterialIndex = weapon index (CB.WeaponList)
--   Flag 2 = a moving bolt (weapon Bolt = true): Origin is only the farthest it can fly. Each
--   frame the bolt traces the stretch it just covered (filtering Entity, the shooter) and stops
--   on what it hits, as the server's bolt does (cb/sv_bolts.lua). Without the flag the shot has
--   already hit at Origin and this is only its tracer.

local GLOW = Material("sprites/light_glow02_add")
local CORE = Material("effects/spark")
local WHITE = Color(255, 255, 255)
local band = bit.band

local tr, out = { mask = MASK_SHOT }, {}
tr.output = out
local vA, vB = Vector(), Vector()

function EFFECT:Init(data)
	local w = CB.WeaponList and CB.WeaponList[data:GetMaterialIndex()]
	self.W = w
	self.Color = w and w.BoltColor or Color(255, 25, 25)
	self.Speed = w and w.BoltSpeed or 12000
	self.Len = w and w.BoltLength or 150
	self.StartPos = data:GetStart()
	self.EndPos = data:GetOrigin()
	local d = self.EndPos - self.StartPos
	self.Dist = d:Length()
	self.Dir = self.Dist > 0 and d / self.Dist or Vector(1, 0, 0)
	self.Normal = -self.Dir
	self.Born = CurTime()
	self.Flight = math.max(self.Dist / self.Speed, 0.001)
	self.DieTime = self.Born + self.Flight
	if band(data:GetFlags(), 2) ~= 0 then
		self.Moving = true
		self.Shooter = data:GetEntity()
		self.Traced = 0 -- distance along already checked
		self.MaxTrace = self.Dist + 16 -- a little past Origin, so a wall there is found
	end
	self:SetRenderBoundsWS(self.StartPos, self.EndPos)
end

-- Moving bolt: check the stretch flown since last frame. Returns true when it hit something.
function EFFECT:TraceStep(now)
	local hd = now >= self.DieTime and self.MaxTrace or math.min((now - self.Born) * self.Speed, self.MaxTrace)
	if hd <= self.Traced then return false end
	local s, dir = self.StartPos, self.Dir
	vA:Set(dir) vA:Mul(self.Traced) vA:Add(s)
	vB:Set(dir) vB:Mul(hd) vB:Add(s)
	tr.start, tr.endpos = vA, vB
	tr.filter = IsValid(self.Shooter) and self.Shooter or nil
	util.TraceLine(tr)
	self.Traced = hd
	if not out.Hit then
		if hd >= self.MaxTrace then self.Moving, self.NoImpact = false, true end -- flew out, hit nothing
		return false
	end
	-- Stop here: shorten the flight so Render and the impact use the hit point.
	self.EndPos = out.HitPos * 1
	self.Normal = out.HitNormal * 1
	self.Dist = self.StartPos:Distance(self.EndPos)
	self.Flight = math.max(self.Dist / self.Speed, 0.001)
	self.DieTime = self.Born + self.Flight
	local e, w = out.Entity, self.W
	if IsValid(e) and e.IsCBNPC and w then
		local a = e.CB_Hurt and e.CB_Hurt.Armor
		if a and band(w.DamageType, a.Types) ~= 0 then CB.ArmorSpark(e, self.EndPos, self.Normal) end
	end
	return true
end

function EFFECT:Think()
	local now = CurTime()
	if self.Moving and self:TraceStep(now) then self.Moving = false end
	if now < self.DieTime then return true end
	if self.NoImpact then return false end
	local c = self.Color
	local ed = EffectData()
	ed:SetOrigin(self.EndPos)
	ed:SetNormal(self.Normal)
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
