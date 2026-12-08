-- vj_cards_base loader. The one autorun entry; everything else lives in lua/cb/.
-- Clean-room: no VJ Base code. VJ-compatible interfaces only (anim specs, VJ_NPC_Class).
CB = CB or {}
CB.Version = "0.0.1-phase0"

local function load(path)
	local realm = string.GetFileFromFilename(path):sub(1, 3)
	if realm == "sh_" then
		if SERVER then AddCSLuaFile(path) end
		include(path)
	elseif realm == "sv_" then
		if SERVER then include(path) end
	elseif realm == "cl_" then
		if SERVER then AddCSLuaFile(path) else include(path) end
	end
end

-- Explicit order; no file.Find so load order is stable.
load("cb/sh_core.lua")
load("cb/sv_perms.lua")
load("cb/sh_weapons.lua")
load("cb/sh_units.lua")
load("cb/sh_animsync.lua")
load("cb/sv_factions.lua")
load("cb/sv_index.lua")
load("cb/sv_perception.lua")
load("cb/sv_anim.lua")
load("cb/sv_move.lua")
load("cb/sv_bolts.lua")
load("cb/sv_scheduler.lua")
load("cb/sv_spike.lua")
load("cb/cl_spike.lua")
load("cb/sv_debug.lua")
load("cb/cl_debug.lua")
