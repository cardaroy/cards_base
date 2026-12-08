-- Phase 0 spike unit: player-model anim set (vanilla GMod player anims via the playermodel's m_anm include).
CB.RegisterUnit("spike_clone", {
	Name = "CB Spike: Clone (player anims)",
	Category = "vj_cards_base (spikes)",
	Model = "models/ct_trp/pm_ct_trp.mdl",
	Health = 100,
	AnimSet = "player",
	HoldType = "ar2",
	Weapon = "dc15a",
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
