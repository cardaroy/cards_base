-- Weapons as data (Phase 4). A unit names one with `Weapon = "<id>"`; the base fires it with
-- FireBullets from the NPC itself (no weapon entity, no per-weapon Think). Shared: clients read
-- WorldModel/Offset to draw the gun in the hand (npc_cb_base/cl_init.lua).
--
-- Fields (distances in units, times in seconds, angles in degrees):
--   WorldModel, Offset = { bone, pos, ang }   drawn on the client; pos/ang applied like ArcCW's
--                                             WorldModelOffset (bone frame: forward/right/up)
--   Damage, DamageMin, RangeMin, Range        full damage up to RangeMin, falls to DamageMin at Range
--   MaxDist                                   bullets stop here
--   Delay                                     seconds between shots in a burst (60 / RPM)
--   Burst = { min, max }, BurstDelay = { min, max }
--   Spread                                    cone half-angle standing still; x MoveSpread moving
--   Sound, SoundLevel, Tracer                 Sound = wav path or { paths } (random); Tracer = effect
--                                             name (Lua effects work)
--   BoltColor, BoltSpeed, BoltLength          with Tracer = "cb_bolt": our own bolt in that colour
--   Bolt = true                               a real moving bolt (cb/sv_bolts.lua): flies at
--                                             BoltSpeed (default 4500) and does its damage where it
--                                             lands, so it can be dodged. Tracer is forced to cb_bolt
--   BoltLead                                  0-1: how much of the target's movement over the bolt's
--                                             flight time the shooter aims ahead (default 0)
--   DamageType
--   ParticleFile, Particles = { { name, attach }, ... }  looping particles on the unit's model
--     attachments, started on each client (no networking); the file is registered here
-- NPC damage is set for NPCs, not copied from the player weapon; cb_damage_scale scales it all.

CB.Weapons = CB.Weapons or {}
CB.WeaponList = CB.WeaponList or {} -- index -> def, same order on server and clients (shot effects send the index)

function CB.RegisterWeapon(id, def)
	def.id = id
	def.Delay = def.Delay or 0.2
	def.Burst = def.Burst or { 3, 5 }
	def.BurstDelay = def.BurstDelay or { 0.8, 1.6 }
	def.Spread = def.Spread or 2
	def.MoveSpread = def.MoveSpread or 1.6
	def.Damage = def.Damage or 10
	def.DamageMin = def.DamageMin or def.Damage
	def.RangeMin = def.RangeMin or 800
	def.Range = def.Range or 4000
	def.MaxDist = def.MaxDist or 8000
	def.SoundLevel = def.SoundLevel or 90
	def.DamageType = def.DamageType or DMG_BULLET
	if def.Bolt then
		def.Tracer = "cb_bolt"
		def.BoltSpeed = def.BoltSpeed or 4500
		def.BoltLead = def.BoltLead or 0
	end
	local old = CB.Weapons[id]
	def.index = old and old.index or #CB.WeaponList + 1
	CB.WeaponList[def.index] = def
	CB.Weapons[id] = def
	if CLIENT and def.WorldModel then util.PrecacheModel(def.WorldModel) end
	if def.ParticleFile then
		game.AddParticles(def.ParticleFile)
		for _, p in ipairs(def.Particles or {}) do PrecacheParticleSystem(p.name) end
	end
	return def
end

-- DC-15A: model, offset, sound and tracer from arccw_cgi_k_dc15a (ArcCW CGI Republic pack, which
-- must be installed: the tracer effect and sound live there). Player version: 40-28 damage,
-- 300 RPM, 20-120 m. NPC version keeps the rate and ranges, with far lower damage.
CB.RegisterWeapon("dc15a", {
	Name = "DC-15A",
	WorldModel = "models/kraken/cgi/world/w_cgi_dc15a.mdl",
	Offset = { bone = "ValveBiped.Bip01_R_Hand", pos = Vector(-8, 4, -6), ang = Angle(-6, 0, -180) },
	Damage = 12, DamageMin = 8,
	RangeMin = 787, Range = 4724, -- 20 m / 120 m
	Delay = 60 / 300,
	Burst = { 3, 6 }, BurstDelay = { 0.7, 1.5 },
	Spread = 2.2, MoveSpread = 1.6,
	Sound = "kraken/cgi/republic/dc15/sw02_weapons_blasters_dc15_laser_close_var_03_01.wav",
	SoundLevel = 90,
	Tracer = "new_tracer_blue",
})

-- E-5 (B1 battle droid rifle): world model from VJ Base (has its own hand bone, so it is bone
-- merged), sounds from arccw_cgi_k_e5 (ArcCW CGI Republic pack). Its ArcCW tracer
-- "new_tracer_red" is a physical-bullet profile, not an effect, so it uses cb_bolt in red.
-- Player version: 42-27 damage, 400 RPM. NPC version: like the DC-15A, a bit faster and weaker.
-- Real moving bolts (dodgeable): 4500 u/s, so about 0.5 s over 2000 units; aims a third of the way
-- ahead of a moving target.
CB.RegisterWeapon("e5", {
	Name = "E-5",
	WorldModel = "models/vj_base/weapons/w_e5.mdl",
	Damage = 10, DamageMin = 7,
	RangeMin = 787, Range = 4724,
	Delay = 60 / 400,
	Burst = { 4, 7 }, BurstDelay = { 0.7, 1.5 },
	Spread = 2.6, MoveSpread = 1.6,
	Sound = {
		"kraken/cgi/republic/e-5/sw02_weapons_blasters_e5_laser_close_var_04_01.wav",
		"kraken/cgi/republic/e-5/sw02_weapons_blasters_e5_laser_close_var_04_02.wav",
		"kraken/cgi/republic/e-5/sw02_weapons_blasters_e5_laser_close_var_04_03.wav",
		"kraken/cgi/republic/e-5/sw02_weapons_blasters_e5_laser_close_var_04_04.wav",
		"kraken/cgi/republic/e-5/sw02_weapons_blasters_e5_laser_close_var_04_05.wav",
		"kraken/cgi/republic/e-5/sw02_weapons_blasters_e5_laser_close_var_04_06.wav",
	},
	SoundLevel = 90,
	Tracer = "cb_bolt", BoltColor = Color(255, 25, 25),
	Bolt = true, BoltSpeed = 4500, BoltLead = 0.35,
})

-- Melee weapons: Melee = true. The base plays one of MeleeAnims (activities or sequence names,
-- locked, facing the enemy) when the enemy is within Reach and in front, then deals damage on
-- the model's "melee" animation event (input), or at MeleeHitFrac of the animation when the
-- model has no such event. Hits: hostile combatants within HitReach and HitCone (degrees, half
-- angle) in front, at most one hit per target per event. Kick = alternative damage table the
-- model can switch to with its "IsKickMelee" / "IsStaffMelee" events.
--   BoneMerge = true: the world model is bone merged whole (models rigged on the unit's skeleton).

-- MagnaGuard electrostaff: staff model and sounds from the VJ SW Clone Wars pack (must be
-- installed), staff 55 / kick 50 damage as that pack's magnaguard.
CB.RegisterWeapon("magna_staff", {
	Name = "Electrostaff",
	Melee = true,
	WorldModel = "models/vjsw/confederacyofindependentsystems/MagnaGuard_Staff.mdl",
	BoneMerge = true,
	-- The purple electric glow at both staff ends, as the VJ magnaguard (its attachments are on
	-- the magnaguard model itself).
	ParticleFile = "particles/magnaguard_staff_fx.pcf",
	Particles = {
		{ name = "magnaguard_staff_elec_nade", attach = "Staff_Top" },
		{ name = "magnaguard_staff_elec_nade", attach = "Staff_Bot" },
	},
	-- As the VJ magnaguard: staff swings are gestures (it keeps moving and turning), lunges are
	-- sequences that carry it forward and knock back.
	MeleeAnims = { "vjges_MeleeAttack", "vjges_MeleeAttack2" },
	MeleeHitFrac = 0.45,
	MeleeCooldown = { 0.1, 0.35 },
	MeleeRate = 1.15, -- playback rate of swings and lunges (attack speed)
	Reach = 120, HitReach = 145, HitCone = 65,
	Lunge = { Anims = { "vjseq_Lunge", "vjseq_Lunge2" }, Min = 170, Max = 260, Chance = 0.5,
		Knockback = 350, KnockUp = 120, KnockPlayers = true },
	-- As VJ: swings knock back NPCs only (100-140 forward), lunges knock back players too; staff
	-- hits (not kicks) spark.
	Damage = 55, DamageType = DMG_SLASH, Knockback = 120, KnockUp = 10, HitSpark = "StunstickImpact",
	HitSounds = {
		"vj_sw_clone_wars_era/snpcs/magnaguard/STAFF_ELECIMP_1.wav",
		"vj_sw_clone_wars_era/snpcs/magnaguard/STAFF_ELECIMP_2.wav",
		"vj_sw_clone_wars_era/snpcs/magnaguard/STAFF_ELECIMP_3.wav",
	},
	MissSounds = {
		"vj_sw_clone_wars_era/snpcs/magnaguard/STAFF_MISS_1.wav",
		"vj_sw_clone_wars_era/snpcs/magnaguard/STAFF_MISS_2.wav",
		"vj_sw_clone_wars_era/snpcs/magnaguard/STAFF_MISS_3.wav",
		"vj_sw_clone_wars_era/snpcs/magnaguard/STAFF_MISS_4.wav",
	},
	SoundLevel = 90,
	Kick = {
		Damage = 50, DamageType = DMG_CLUB, Knockback = 120, KnockUp = 10, HitSpark = false,
		HitSounds = { "vj_base/impact/metal_crush1.wav", "vj_base/impact/metal_crush2.wav", "vj_base/impact/metal_crush3.wav" },
		MissSounds = { "Zombie.AttackMiss" },
		SoundLevel = 75,
	},
})

---------------------------------------------------------------------------
-- Projectiles (Phase 4): one shared entity, cb_projectile, flies every type. No physics object:
-- engine MOVETYPE_FLY movement (clients interpolate it from the velocity) plus one trace per
-- tick per projectile along the step it just moved.
--   Model, Speed, Life
--   LaunchVel = { up, forward }  launch velocity in the shooter's frame, then after HomeDelay
--     it turns once toward the target (VJ wrist rockets: 400 up, then 2000 at the enemy)
--   Damage, Radius, DamageType (util.BlastDamage), Blast = particle, BlastSound, BlastLevel,
--   Shake = { amplitude, frequency, duration, radius }, Trail = particle (clients)
--   Ballistic = true  gravity arc; the thrower sets the launch velocity (sv_grenade.lua)
--   Fuse = seconds    explode on the timer, bouncing (Bounce = speed kept) until then
--   BlastEffect = engine effect name ("Explosion"), Glow = Color: blinking light (clients)
---------------------------------------------------------------------------
CB.Projectiles = CB.Projectiles or {}
CB.ProjectileList = CB.ProjectileList or {}

function CB.RegisterProjectile(id, def)
	def.id = id
	local old = CB.Projectiles[id]
	def.index = old and old.index or #CB.ProjectileList + 1
	def.Speed = def.Speed or 2000
	def.Life = def.Life or 6
	CB.ProjectileList[def.index] = def
	CB.Projectiles[id] = def
	if def.Trail then PrecacheParticleSystem(def.Trail) end
	if def.Blast then PrecacheParticleSystem(def.Blast) end
	return def
end

-- Magnaguard wrist rocket, as the VJ pack's obj_vj_cw_sbdrocket (70 damage, 200 radius). The trail
-- and blast particles come from the VJ SW content.
CB.RegisterProjectile("sbd_rocket", {
	Model = "models/weapons/w_missile_launch.mdl",
	-- Pops up off the wrist, then curves in: 1100 u/s top speed, turning at most 110 deg/s, so
	-- it arcs over and can be outrun sideways. Life covers a 3000-unit shot with the curve.
	Speed = 1100, Accel = 900, TurnRate = 110, Life = 7,
	LaunchVel = { 450, 150 }, HomeDelay = 0.25,
	Damage = 70, Radius = 200, DamageType = DMG_BLAST,
	Trail = "ins_rockettrail",
	Blast = "doom_rev_missile_blast",
	BlastSound = "vj_sw_clone_wars_era/weapons/shared/wristrocketexplosion.wav", BlastLevel = 95,
	Shake = { 16, 200, 1, 3000 },
})

-- Thermal detonator, thrown by clones (VJ SW pack model and throw sound). Bounces, then goes off
-- 2.2 s after the throw: time to run from it.
CB.RegisterProjectile("thermal_det", {
	Model = "models/vsw/thermaldetonator.mdl",
	Ballistic = true, Fuse = 2.2, Bounce = 0.35, Life = 8,
	Damage = 85, Radius = 260, DamageType = DMG_BLAST,
	BlastEffect = "Explosion",
	Glow = Color(255, 40, 40),
	Shake = { 10, 150, 0.8, 1500 },
})

-- Client: armour spark and sound when a cb shot or bolt hits an armoured cb NPC with a damage
-- type its armour takes (cb_shot for instant shots, cb_bolt for moving bolts). At most one per
-- unit every 0.15 s.
if CLIENT then
	CB.FxStats = CB.FxStats or { shots = 0, skipped = 0, sparks = 0 }
	function CB.ArmorSpark(ent, pos, normal)
		local a = IsValid(ent) and ent.CB_Hurt and ent.CB_Hurt.Armor
		local now = CurTime()
		if not a or now < (ent.cb_sparkAt or 0) then return end
		ent.cb_sparkAt = now + 0.15
		CB.FxStats.sparks = CB.FxStats.sparks + 1
		if a.Spark then
			local ed = EffectData()
			ed:SetOrigin(pos)
			ed:SetNormal(normal)
			ed:SetMagnitude(3)
			ed:SetScale(1)
			util.Effect("ElectricSpark", ed)
		end
		if a.Sound then EmitSound(a.Sound, pos, ent:EntIndex()) end
	end
end
