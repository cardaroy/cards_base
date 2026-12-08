-- Trandoshan hunter: the clones' enemy counterpart. Same player-anim rifleman setup as
-- spike_clone (flinches, thermal detonators, cover), on the CIS side with an E-5.
-- Model from the Workshop "[CGI] Trandoshan Hunter Pack" (2844689596).
CB.RegisterUnit("trandoshan", {
	Name = "Trandoshan Hunter",
	Category = "vj_cards_base",
	Model = "models/hunter/pm_trandoshan_hunter.mdl",
	Health = 100,
	AnimSet = "player",
	HoldType = "ar2",
	Weapon = "e5",
	Class = { "CLASS_CIS" }, -- allied with magnaguards and CIS droids; { "CLASS_CB_HOSTILE" } = fights everyone
	Grenade = {
		Projectile = "thermal_det", Anim = "vjges_gesture_item_throw", ReleaseFrac = 0.5,
		Attach = "anim_attachment_RH", Min = 350, Max = 1100, Chance = 0.3, CheckDelay = 1.5,
		Cooldown = { 15, 25 }, MemoryTime = 4, Speed = 650,
		Sound = "vj_sw_clone_wars_era/weapons/grenade/throw.wav",
	},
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
})
