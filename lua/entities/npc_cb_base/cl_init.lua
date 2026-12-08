include("shared.lua")

-- Player-anim units: translate the server's sequence numbers to this client's model before
-- the bones are set up (see cb/sh_animsync.lua for why). Runs every draw because each network
-- update puts the server's numbers back; cost is a cached lookup and a few comparisons, plus one
-- SetPoseParameter per pose param of the model.
function ENT:Draw(flags)
	if self:GetCBRemap() then self:CB_Remap() end
	self:DrawModel(flags)
	local wid = self:GetCBWeapon()
	if wid ~= "" then self:CB_DrawWeapon(wid) end
end

-- Weapon in the hand, the way stoneman_clone_base does it (tested on the same clone model): a
-- clientside model, bone merged when it has ValveBiped.Bip01_R_Hand (its hand bone sits on
-- ours, like a player's world model), else FollowBone on our hand bone with the weapon's
-- Offset (ArcCW WorldModelOffset format) turned into the bone's local space. The engine draws
-- it; never DrawModel a bone merged entity with EF_NODRAW (wiki bug #1558). Re-attached when the
-- parent link is lost (leaving the PVS drops it, GMod bug #861).
local HAND_BONE = "ValveBiped.Bip01_R_Hand"

local function offsetToLocal(off)
	local p, a = off and off.pos or vector_origin, off and off.ang or angle_zero
	local ang = Angle(0, 0, 0)
	local pos = ang:Forward() * p.x + ang:Right() * p.y + ang:Up() * p.z
	ang:RotateAroundAxis(ang:Right(), a.p)
	ang:RotateAroundAxis(ang:Up(), a.y)
	ang:RotateAroundAxis(ang:Forward(), a.r)
	return pos, ang
end

function ENT:CB_AttachWeapon(m, w)
	if w.BoneMerge or m:LookupBone(HAND_BONE) then
		m:SetParent(self)
		m:SetLocalPos(vector_origin)
		m:SetLocalAngles(angle_zero)
		m:AddEffects(EF_BONEMERGE)
		m:AddEffects(EF_BONEMERGE_FASTCULL)
		return
	end
	local hand = self:LookupBone(w.Offset and w.Offset.bone or HAND_BONE)
	if not hand then m:SetParent(self) return end
	local pos, ang = offsetToLocal(w.Offset)
	m:FollowBone(self, hand)
	m:SetLocalPos(pos)
	m:SetLocalAngles(ang)
end

function ENT:CB_DrawWeapon(wid)
	local w = CB.Weapons and CB.Weapons[wid]
	if not w or not w.WorldModel then return end
	local m = self.cb_wm
	if not IsValid(m) or self.cb_wmId ~= wid then
		if IsValid(m) then m:Remove() end
		m = ClientsideModel(w.WorldModel, RENDERGROUP_OPAQUE)
		if not IsValid(m) then return end
		self.cb_wm, self.cb_wmId = m, wid
		self:CB_AttachWeapon(m, w)
	elseif m:GetParent() ~= self then
		self:CB_AttachWeapon(m, w)
	end
	if w.Particles then self:CB_WeaponParticles(w) end
end

-- Weapon particles: created here on the client, following the unit's attachments. Checked each
-- draw and re-created if the engine dropped them (e.g. after leaving the PVS). Beyond
-- cb_fx_particle_dist from the viewer they're stopped (a magnaguard staff is 2 systems with
-- several children each: the costliest client effect per NPC).
local cv_pdist = CreateClientConVar("cb_fx_particle_dist", "2500", true, false, "cb NPC weapon particles (magnaguard staff glow) only within this distance of you", 0, 20000)

function ENT:CB_WeaponParticles(w)
	local fx = self.cb_fx
	if not fx then fx = {} self.cb_fx = fx end
	local d = cv_pdist:GetFloat()
	if EyePos():DistToSqr(self:GetPos()) > d * d then
		for i, e in pairs(fx) do
			if e and e:IsValid() then e:StopEmissionAndDestroyImmediately() end
			fx[i] = nil
		end
		return
	end
	for i, p in ipairs(w.Particles) do
		local e = fx[i]
		if not (e and e:IsValid()) then
			local att = self:LookupAttachment(p.attach)
			if att and att > 0 then
				fx[i] = CreateParticleSystem(self, p.name, PATTACH_POINT_FOLLOW, att)
			end
		end
	end
end

function ENT:OnRemove()
	if IsValid(self.cb_wm) then self.cb_wm:Remove() end
	self.cb_wm = nil
	for _, e in ipairs(self.cb_fx or {}) do
		if e and e:IsValid() then e:StopEmissionAndDestroyImmediately() end
	end
	self.cb_fx = nil
end

local MAX_LAYERS = 8

function ENT:CB_Remap()
	local mdl = self:GetModel()
	local map = CB.AnimMaps[mdl]
	if not map then CB.RequestAnimMap(self) return end

	local cs = CB.ClientSeq(self, map, self:GetCBSeq())
	if self:GetSequence() ~= cs then self:SetSequence(cs) end

	-- Gesture layers arrive with server numbers too. Translate every layer on its own: several
	-- can be up at once (fire gesture + flinch), and CBGest only names the latest, so a layer it
	-- doesn't name used to keep the server number and play a wrong sequence (T-pose while firing).
	-- lsrv/lcli: last server number seen on the layer and what we wrote for it; a layer still
	-- holding our own number is already done.
	local lsrv, lcli = self.cb_lsrv, self.cb_lcli
	if not lsrv then lsrv, lcli = {}, {} self.cb_lsrv, self.cb_lcli = lsrv, lcli end
	for l = 0, MAX_LAYERS - 1 do
		if self:IsValidLayer(l) then
			local s = self:GetLayerSequence(l)
			if s >= 0 and not (s == lcli[l] and s ~= lsrv[l]) then
				local c = CB.ClientSeq(self, map, s)
				lsrv[l], lcli[l] = s, c
				if c ~= s then self:SetLayerSequence(l, c) end
			end
		end
	end

	-- Pose params also arrive by number, so every client param is written by name each draw:
	-- move_x/move_y from the server's values, everything else to a neutral 0 (clamped to range).
	-- Writing all of them makes this idempotent whatever the network put in each slot.
	local list = self.cb_poseList
	if not list or self.cb_poseMdl ~= mdl then
		local n = self:GetNumPoseParameters()
		if n == 0 then return end
		list = {}
		for i = 0, n - 1 do
			local name = self:GetPoseParameterName(i)
			local lo, hi = self:GetPoseParameterRange(i)
			list[#list + 1] = { name, math.Clamp(0, lo or 0, hi or 0) }
		end
		self.cb_poseList, self.cb_poseMdl = list, mdl
	end
	local mx, my = self:GetCBMoveX(), self:GetCBMoveY()
	for i = 1, #list do
		local e = list[i]
		local name = e[1]
		self:SetPoseParameter(name, name == "move_x" and mx or name == "move_y" and my or e[2])
	end
	self:InvalidateBoneCache()
end
