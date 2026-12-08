-- Phase 0 spike unit: player-model anim set (vanilla GMod player anims via the playermodel's m_anm include).
CB.RegisterUnit("spike_clone", {
	Name = "CB Spike: Clone (player anims)",
	Category = "vj_cards_base (spikes)",
	Model = "models/ct_trp/pm_ct_trp.mdl",
	Health = 100,
	AnimSet = "player",
	HoldType = "ar2",
	Weapon = "dc15a",
	-- Thermal detonators: at enemies 350-1100 away, or where one was last seen (behind cover), every
	-- 15-25 s; never near an ally. The vanilla player throw gesture.
	Grenade = {
		Projectile = "thermal_det", Anim = "vjges_gesture_item_throw", ReleaseFrac = 0.5,
		Attach = "anim_attachment_RH", Min = 350, Max = 1100, Chance = 0.3, CheckDelay = 1.5,
		Cooldown = { 15, 25 }, MemoryTime = 4, Speed = 650,
		Sound = "vj_sw_clone_wars_era/weapons/grenade/throw.wav",
	},
	-- Player-model flinch gestures by where the bolt hit (as players flinch).
	Hurt = {
		Flinch = {
			Gesture = true, Chance = 0.5, Cooldown = { 0.6, 1.2 }, MinDamage = 5,
			ByHitGroup = {
				[HITGROUP_HEAD] = ACT_FLINCH_HEAD, [HITGROUP_CHEST] = ACT_FLINCH_STOMACH,
				[HITGROUP_STOMACH] = ACT_FLINCH_STOMACH, [HITGROUP_LEFTARM] = ACT_FLINCH_LEFTARM,
				[HITGROUP_RIGHTARM] = ACT_FLINCH_RIGHTARM, [HITGROUP_LEFTLEG] = ACT_FLINCH_LEFTLEG,
				[HITGROUP_RIGHTLEG] = ACT_FLINCH_RIGHTLEG,
			},
			Default = ACT_FLINCH_STOMACH,
		},
	},
	Class = { "CLASS_GALACTIC_REPUBLIC", "CLASS_PLAYER_ALLY" },
})
