-- Unit registry. A unit is a data table plus optional overrides; each becomes a scripted
-- entity class npc_cb_<id> derived from npc_cb_base, so spawnmenu, undo, cleanup and
-- ents.Create all work as for any NPC. Unit files live in lua/cb/units/*.lua (shared).
--
-- CB.RegisterUnit("magnaguard", {
--     Name = "Magnaguard", Category = "vj_cards_base",
--     Model = "models/...mdl" or { "a.mdl", "b.mdl" },  -- table = random pick per spawn
--     Health = 250, AnimSet = "native" | "player", HoldType = "ar2",
--     Class = { "CLASS_CIS" },                            -- VJ_NPC_Class-compatible
--     Faction = "cis",                 -- cb faction (sv_factions.lua); default derived from Class
--     SightRange = 8000, FOV = 150, HearRange = 1,       -- perception (HearRange = multiplier)
--     Range = { 300, 900, 1800 },      -- min/ideal/max enemy distance; max <= 300 = melee
--     Tactics = true, MoveStep = 700, Agility = 0.6, CoverChance = 0.3,  -- combat moves
--     MoveSpeed = 1.4, ProcInterval = 0.15, Quick = true,  -- faster, fewer pauses (optional)
--     CanLeap = true, LeapUp = 160, LeapDist = 400,                       -- ledges / gaps
--     Weapon = "dc15a",                                                   -- cb/sh_weapons.lua
--     Grenade = { Projectile = "thermal_det", Anim = ..., Min, Max, ... }  -- sv_grenade.lua
--     WatchTime = { 2, 4 },            -- seconds it watches (and suppresses) where an enemy vanished
--                                      -- before moving in; melee units default to { 0, 0 }
--     Hull, Caps, MaxYawSpeed, DodgeMin, DodgeMax, DodgeDelay, AutoDodge,  -- optional
--     SpawnMenu = true,                                   -- list in the NPC tab (default true)
--     Overrides = { OnInput = function(self, name) ... end },  -- any ENT method/field
-- })
-- Base resolution in scripted_ents is lazy (at spawn), so registering from autorun before
-- the entities/ folder loads is fine.

CB.Units = CB.Units or {}        -- [id] = def
CB.UnitClasses = CB.UnitClasses or {} -- [class] = id

local FIELDS = {
	Model = "CB_Model", Health = "CB_Health", Hull = "CB_Hull", Caps = "CB_Caps",
	MaxYawSpeed = "CB_MaxYawSpeed", AnimSet = "CB_AnimSet", HoldType = "CB_HoldType",
	Class = "CB_Class", DodgeMin = "CB_DodgeMin", DodgeMax = "CB_DodgeMax",
	DodgeDelay = "CB_DodgeDelay", AutoDodge = "CB_AutoDodge",
	Faction = "CB_Faction", SightRange = "CB_SightRange", FOV = "CB_FOV", HearRange = "CB_HearRange",
	Tactics = "CB_Tactics", Range = "CB_Range", MoveStep = "CB_MoveStep", Agility = "CB_Agility",
	CoverChance = "CB_CoverChance", CanStrafe = "CB_CanStrafe",
	CanLeap = "CB_CanLeap", LeapUp = "CB_LeapUp", LeapDist = "CB_LeapDist",
	Weapon = "CB_Weapon", Anims = "CB_Anims", Hurt = "CB_Hurt", EventSounds = "CB_EventSounds",
	RangeAttack = "CB_RangeAttack", MoveSpeed = "CB_MoveSpeed", ProcInterval = "CB_ProcInterval",
	Quick = "CB_Quick", Grenade = "CB_Grenade", WatchTime = "CB_WatchTime",
}

function CB.RegisterUnit(id, def)
	assert(isstring(id) and id:match("^[%w_]+$"), "CB.RegisterUnit: id must be [a-z0-9_]")
	local class = "npc_cb_" .. id:lower()
	local ENT = {
		Base = "npc_cb_base",
		Type = "ai",
		PrintName = def.Name or class,
		Category = def.Category or "vj_cards_base",
		Spawnable = false,
		AdminOnly = true,
		AutomaticFrameAdvance = true,
		IsCBNPC = true,
		CB_Unit = id,
	}
	for k, field in pairs(FIELDS) do
		if def[k] ~= nil then ENT[field] = def[k] end
	end
	if def.Overrides then
		for k, v in pairs(def.Overrides) do ENT[k] = v end
	end
	CB.Units[id] = def
	CB.UnitClasses[class] = id
	scripted_ents.Register(ENT, class)
	if def.SpawnMenu ~= false then
		list.Set("NPC", class, { Name = ENT.PrintName, Class = class, Category = ENT.Category, AdminOnly = true })
	end
	return class
end

-- Load unit files, sorted so the order is stable.
local files = file.Find("cb/units/*.lua", "LUA")
table.sort(files)
for _, f in ipairs(files) do
	local path = "cb/units/" .. f
	if SERVER then AddCSLuaFile(path) end
	include(path)
end
