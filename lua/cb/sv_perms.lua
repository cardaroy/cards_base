-- Staff permissions through gmodadminsuite's OpenPermissions (chat: !openpermissions vj_cards_base).
-- Tick the ranks that should have each permission (trialmoderator and up). GAS operators always pass.
-- Without OpenPermissions, falls back to SAM's IsAdmin (adminlevel >= 1).
--   vj_cards_base/spawn    spawn and remove cb NPCs
--   vj_cards_base/command  order cb NPCs (move, dodge, play animations)
--   vj_cards_base/debug    stats and animation dumps

CB.Perms = { "spawn", "command", "debug" }
local LABELS = {
	spawn   = { "Spawn / remove NPCs", "icon16/user_add.png" },
	command = { "Command NPCs", "icon16/arrow_right.png" },
	debug   = { "Debug commands", "icon16/bug.png" },
}

local function register()
	if CB.OP then return end
	CB.OP = OpenPermissions:RegisterAddon("vj_cards_base", {
		Name = "vj_cards_base",
		Color = Color(40, 90, 140),
		Icon = "icon16/group.png",
	})
	for _, id in ipairs(CB.Perms) do
		CB.OP:AddToTree({
			Label = LABELS[id][1], Icon = LABELS[id][2], Value = id,
			Default = OpenPermissions.CHECKBOX.CROSSED,
		})
	end
end

if OpenPermissions_Ready == true then register() end
hook.Add("OpenPermissions:Ready", "cb_perms", register)

-- Server console (NULL player) always passes.
function CB.Can(ply, perm)
	if not IsValid(ply) then return true end
	if OpenPermissions and OpenPermissions.HasPermission and CB.OP then
		return OpenPermissions:HasPermission(ply, "vj_cards_base/" .. perm) == true
	end
	return ply:IsAdmin()
end

-- Spawnmenu NPC tab: cb NPCs need vj_cards_base/spawn too (SAM rank limits still apply after this).
hook.Add("PlayerSpawnNPC", "cb_perms", function(ply, npcType)
	if isstring(npcType) and npcType:sub(1, 7) == "npc_cb_" then
		if not CB.Can(ply, "spawn") then return false end
		if not CB.CanSpawnMore() then
			ply:ChatPrint("[cb] NPC cap reached (" .. CB.cv_max:GetInt() .. ")")
			return false
		end
	end
end)
