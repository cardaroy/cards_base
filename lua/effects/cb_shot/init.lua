-- One cb NPC shot (sent by npc_cb_base/sv_combat.lua, one message per shot): this client draws
-- the weapon's tracer, plays its sound and, when it hit an armoured cb NPC (flag 1, Entity =
-- the target), that unit's armour spark and sound. Everything is skipped beyond
-- cb_fx_shot_dist from the viewer, so far-off fights cost nothing to draw.
--   Start = muzzle, Origin = hit position, Normal = hit normal, MaterialIndex = weapon index
--   Flag 2 = a moving bolt (cb/sv_bolts.lua): Entity = the shooter, Origin = the farthest it can
--   fly; cb_bolt finds what it hits on its way, as the server does.

local cv_dist = CreateClientConVar("cb_fx_shot_dist", "6000", true, false, "cb NPC shots farther than this from you draw no tracer and play no sound", 500, 30000)

CB = CB or {}
CB.FxStats = CB.FxStats or { shots = 0, skipped = 0, sparks = 0 }
local fs = CB.FxStats

function EFFECT:Init(data)
	fs.shots = fs.shots + 1
	local w = CB.WeaponList and CB.WeaponList[data:GetMaterialIndex()]
	if not w then return end
	local src, hit = data:GetStart(), data:GetOrigin()
	local eye = EyePos()
	local d = cv_dist:GetFloat()
	d = d * d
	if eye:DistToSqr(src) > d and eye:DistToSqr(hit) > d then
		fs.skipped = fs.skipped + 1
		return
	end
	local snd = w.Sound
	if istable(snd) then snd = snd[math.random(#snd)] end -- variants (wav paths; no sound scripts)
	if snd then sound.Play(snd, src, w.SoundLevel or 90, math.random(95, 105), 1) end
	if w.Tracer then
		local ed = EffectData()
		ed:SetStart(src)
		ed:SetOrigin(hit)
		ed:SetNormal(data:GetNormal())
		ed:SetMaterialIndex(data:GetMaterialIndex()) -- weapon index, for cb_bolt
		ed:SetFlags(data:GetFlags())
		ed:SetEntity(data:GetEntity())
		util.Effect(w.Tracer, ed)
	end
	if bit.band(data:GetFlags(), 1) ~= 0 then CB.ArmorSpark(data:GetEntity(), hit, data:GetNormal()) end
end

function EFFECT:Think() return false end
function EFFECT:Render() end
