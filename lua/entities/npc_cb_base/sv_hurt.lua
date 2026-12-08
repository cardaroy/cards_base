-- Damage response (Phase 4 batch 3): armour, hit groups, flinches, death animations, and model
-- event sounds. All data on the unit (fields Hurt and EventSounds, see init.lua's config).
--
-- Hurt = {
--   Armor = { Types = DMG_* bits, Mult = 0.25, Spark = true, Sound = "..." }  -- damage of those
--     types is scaled; sparks/sound at most every 0.15 s per NPC
--   HitGroups = { [HITGROUP_HEAD] = 2, ... }  -- extra bullet multipliers by hit group (on top of
--     the gamemode's own ScaleNPCDamage)
--   Flinch = { Anims = spec | ByHitGroup = { [HITGROUP_*] = ACT_* }, Default = ACT_*,
--     Gesture = true (plays over whatever it's doing) | false (locked sequence),
--     Chance = 0.4, Cooldown = { min, max }, MinDamage = 5, Types = DMG_* bits (optional) }
--   DeathAnims = spec, DeathAnimChance = 1, ShockDeath = spec (DMG_SHOCK / DMG_DISSOLVE)
--     -- death animation, then the client ragdoll from the last pose; never for blast deaths
--     -- or in the air
--   DeathSounds = { ... }  -- played when it dies without a death animation
-- }
-- EventSounds = { [input name] = path | { paths }, Level = 80 }  -- model events (inputs)

local band = bit.band
local Rand = math.Rand

-- Armour sparks from the server (player weapons, melee): at most cb_fx_sparks per second in all.
-- Shots from cb NPCs carry their spark in the cb_shot effect instead (sv_combat.lua).
local cv_sparks = CreateConVar("cb_fx_sparks", "20", FCVAR_ARCHIVE, "max armour spark effects per second the server sends (all cb NPCs together)", 0, 200)
local sparkSec, sparkN = 0, 0
local cv_evServer = CreateConVar("cb_event_sounds", "1", FCVAR_ARCHIVE, "play model event sounds (footsteps, voices); they are server-side events, each one a sound message", 0, 1)

hook.Add("ScaleNPCDamage", "cb_hitgroups", function(npc, hitgroup, dmg)
	if not npc.IsCBNPC then return end
	npc.cb_lastHitGroup = hitgroup
	local hg = npc.CB_Hurt and npc.CB_Hurt.HitGroups
	local m = hg and hg[hitgroup]
	if m then dmg:ScaleDamage(m) end
end)

-- Armour, before health is taken (called from OnTakeDamage).
function ENT:CB_HurtArmor(dmg, now)
	local a = self.CB_Hurt and self.CB_Hurt.Armor
	if not a or band(dmg:GetDamageType(), a.Types) == 0 then return end
	dmg:ScaleDamage(a.Mult)
	local inf = dmg:GetInflictor()
	if IsValid(inf) and inf.IsCBNPC and dmg:IsBulletDamage() then return end -- spark rode the shot effect
	if now < (self.cb_sparkAt or 0) then return end
	self.cb_sparkAt = now + 0.15
	local sec = math.floor(now)
	if sec ~= sparkSec then sparkSec, sparkN = sec, 0 end
	if sparkN >= cv_sparks:GetInt() then return end
	sparkN = sparkN + 1
	CB.Stats.fxSparks = (CB.Stats.fxSparks or 0) + 1
	if a.Spark then
		local pos = dmg:GetDamagePosition()
		if pos:IsZero() then pos = self:WorldSpaceCenter() end
		local ed = EffectData()
		ed:SetOrigin(pos)
		local f = dmg:GetDamageForce()
		ed:SetNormal(f:IsZero() and self:GetUp() or -f:GetNormalized())
		ed:SetMagnitude(3)
		ed:SetScale(1)
		util.Effect("ElectricSpark", ed)
	end
	if a.Sound then self:EmitSound(a.Sound) end
end

function ENT:CB_Flinch(dmg, now)
	local f = self.CB_Hurt and self.CB_Hurt.Flinch
	if not f or self.cb_leap or self.cb_stun or now < (self.cb_nextFlinch or 0) then return end
	if dmg:GetDamage() < (f.MinDamage or 5) then return end
	if f.Types and band(dmg:GetDamageType(), f.Types) == 0 then return end
	if math.random() > (f.Chance or 0.4) then return end
	local hg = self.cb_lastHitGroup or HITGROUP_GENERIC
	self.cb_lastHitGroup = nil
	local cd = f.Cooldown or { 1.5, 3 }
	if f.Gesture ~= false then
		local act = f.ByHitGroup and f.ByHitGroup[hg] or f.Default
		if not act then return end
		local layer = CB.PlayGesture(self, CB.ANIM_GES_ACT, act, 1)
		if not layer then return end
		if self.cb_remap then self:SetCBGest(self:GetLayerSequence(layer)) end
	else
		if self.cb_play then return end -- don't cut a swing / dodge / lunge short
		if self:PlayAnim(f.Anims, true, false, false) <= 0 then return end
	end
	self.cb_nextFlinch = now + Rand(cd[1], cd[2])
	CB.Stats.flinches = (CB.Stats.flinches or 0) + 1
end

-- Death animation to play, or nil for an immediate ragdoll.
function ENT:CB_DeathAnim(dmg)
	local h = self.CB_Hurt
	if not h or not self:IsOnGround() then return end
	local dt = dmg:GetDamageType()
	if band(dt, DMG_BLAST) ~= 0 then return end
	local spec
	if h.ShockDeath and band(dt, bit.bor(DMG_SHOCK, DMG_DISSOLVE)) ~= 0 then
		spec = h.ShockDeath
	elseif h.DeathAnims and math.random() <= (h.DeathAnimChance or 1) then
		spec = h.DeathAnims
	end
	if not spec then return end
	local _, _, seq = CB.ResolveAnim(self, spec)
	if seq and seq >= 0 then return seq end
end

-- Model events: inputs named in EventSounds play their sound.
function ENT:CB_EventSound(name)
	local es = self.CB_EventSounds
	local s = es and es[name]
	if not s or not cv_evServer:GetBool() then return end
	CB.Stats.fxEvents = (CB.Stats.fxEvents or 0) + 1
	if istable(s) then s = s[math.random(#s)] end
	self:EmitSound(s, es.Level or 80, math.random(97, 103))
end
