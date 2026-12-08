-- Phase 0 spike unit: native model ACTs + event-1100 inputs (magnaguard.mdl).
CB.RegisterUnit("spike_magna", {
	Name = "CB Spike: Magnaguard (native anims)",
	Category = "vj_cards_base (spikes)",
	Model = "models/vjsw/confederacyofindependentsystems/magnaguard.mdl",
	Health = 1000,
	AnimSet = "native",
	Class = { "CLASS_CIS" },
	Range = { 0, 90, 180 }, -- melee: closes in, then holds and swings
	MaxYawSpeed = 720, -- turns twice as fast as the default
	Agility = 0.8,
	-- Fast and relentless: 1.4x run speed (anim sped up to match), thinks every 0.15 s, and
	-- picks its next move the moment a move / swing / dodge ends.
	MoveSpeed = 1.4, ProcInterval = 0.15, Quick = true,
	Weapon = "magna_staff",
	-- Wrist rockets as the VJ magnaguard: FireRockets at enemies 1000-3000 away, every 20-25 s,
	-- one rocket per FireRocket model event, launched up from the Rocket attachment then at the
	-- enemy.
	RangeAttack = {
		Anim = "vjseq_FireRockets", Projectile = "sbd_rocket", Attach = "Rocket", Event = "FireRocket",
		Min = 1000, Max = 3000, Cone = 50, Cooldown = { 20, 25 }, Sound = "VJ.Weapon_RPG.Single",
	},
	-- The model's own animations, as the VJ magnaguard uses them.
	Anims = {
		IdleRelaxed = "RelaxBreathe",
		Dodge = { left = "vjseq_DodgeLeft", right = "vjseq_DodgeRight" },
		DodgeRandom = { 5, 10 },
		Leap = { jump = "vjseq_TakeOff", glide = ACT_GLIDE, land = "vjseq_Land" },
		RunBack = "RunBackward",
		-- Stunned (Droid Popper): powers down, slumps, powers back up as the stun ends.
		Stun = { start = "vjseq_Shutdown", loop = "vjseq_ShutdownBreathe", stop = "vjseq_Startup" },
	},
	-- Damage response as the VJ magnaguard: bullets, slashes and clubs do a quarter damage (armour
	-- sound, no sparks). Shock damage (stun rounds) makes it twitch; deaths play the model's own animations.
	Hurt = {
		-- No spark: the blaster tracers draw their own impact.
		Armor = { Types = bit.bor(DMG_BULLET, DMG_SLASH, DMG_CLUB), Mult = 0.25, Spark = false, Sound = "VJ.Impact.Armor" },
		Flinch = { Anims = "ACT_FLINCH_SHOCK", Gesture = false, Types = DMG_SHOCK, Chance = 1, Cooldown = { 3, 5 }, MinDamage = 1 },
		DeathAnims = { "vjseq_Death", "vjseq_Death2" },
		ShockDeath = "vjseq_ElectrocutionDeath",
	},
	-- The model's sound events (VJ magnaguard OnInput).
	EventSounds = {
		Level = 80,
		footstep = {
			"vj_sw_clone_wars_era/snpcs/footsteps/magnaguardstep02.wav", "vj_sw_clone_wars_era/snpcs/footsteps/magnaguardstep03.wav",
			"vj_sw_clone_wars_era/snpcs/footsteps/magnaguardstep04.wav", "vj_sw_clone_wars_era/snpcs/footsteps/magnaguardstep05.wav",
			"vj_sw_clone_wars_era/snpcs/footsteps/magnaguardstep06.wav", "vj_sw_clone_wars_era/snpcs/footsteps/magnaguardstep07.wav",
			"vj_sw_clone_wars_era/snpcs/footsteps/magnaguardstep08.wav", "vj_sw_clone_wars_era/snpcs/footsteps/magnaguardstep09.wav",
			"vj_sw_clone_wars_era/snpcs/footsteps/magnaguardstep10.wav",
		},
		MeleeAttackSound = "vj_sw_clone_wars_era/snpcs/magnaguard/drd_YYY_GG_melee_01.wav",
		MeleeAttack2Sound = "vj_sw_clone_wars_era/snpcs/magnaguard/drd_YYY_GG_melee_02.wav",
		ActionBreatheIdleSound = "vj_sw_clone_wars_era/snpcs/magnaguard/drd_YYY_GG_ActnBrthe_01.wav",
		DodgeLeftSound = "vj_sw_clone_wars_era/snpcs/magnaguard/drd_YYY_GG_dodgeLeft_01.wav",
		DodgeLeftLandSound = "vj_sw_clone_wars_era/snpcs/magnaguard/drd_YYY_GG_dgeLeftLnd_01.wav",
		DodgeUpSound = "vj_sw_clone_wars_era/snpcs/magnaguard/drd_YYY_GG_DdgUpFlp_01.wav",
		DodgeUpLandSound = "vj_sw_clone_wars_era/snpcs/magnaguard/drd_YYY_GG_DdgUpLnd_01.wav",
		LandSound = "vj_sw_clone_wars_era/snpcs/magnaguard/drd_YYY_GG_Land_01.wav",
		ShutdownSound = "vj_sw_clone_wars_era/snpcs/magnaguard/drd_YYY_GG_shutDwn_01.wav",
		TurnLeftSound = "vj_sw_clone_wars_era/snpcs/magnaguard/drd_YYY_GG_TrnLeft_01.wav",
		TurnRightSound = "vj_sw_clone_wars_era/snpcs/magnaguard/drd_YYY_GG_TrnRight_01.wav",
		WallAttachSound = "vj_sw_clone_wars_era/snpcs/magnaguard/drd_YYY_GG_WllAtch_01.wav",
		WallDetachSound = "vj_sw_clone_wars_era/snpcs/magnaguard/drd_YYY_GG_WllDtch_01.wav",
		DeathSound1 = "vj_sw_clone_wars_era/snpcs/magnaguard/drd_YYY_GG_Death_01.wav",
		DeathSound2 = "vj_sw_clone_wars_era/snpcs/magnaguard/drd_YYY_GG_Death_02.wav",
		DeathSound3 = "vj_sw_clone_wars_era/snpcs/magnaguard/drd_YYY_GG_Death_03.wav",
		Death2ExplosionSound = "vj_sw_clone_wars_era/snpcs/magnaguard/exp_YYY_GGdie_01.wav",
		PikeHitGroundSound = "SolidMetal.ImpactHard",
	},
	LeapUp = 320, LeapDist = 600, -- droid legs: higher, longer leaps than clones
})
