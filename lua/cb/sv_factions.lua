-- Factions. Every combatant resolves to a faction id; two combatants are hostile when their
-- factions differ, neither is neutral, and the pair isn't listed in CB.Allied.
--
-- Players: Republic by default (cb_player_faction), staff can move one player to another
-- faction for an event with `cb_faction` (vj_cards_base/command). Overrides last until the
-- player disconnects or the map changes.
-- Other combatants: cb NPCs (unit Faction/Class), Stoneman droids (IsFriendly -> republic,
-- else cis), LVS vehicles (player driver's faction, else AI team when the AI is on).

CB.Factions = {
	republic = { Name = "Galactic Republic", VJ = { "CLASS_GALACTIC_REPUBLIC", "CLASS_PLAYER_ALLY" }, LVSTeam = 2 },
	cis      = { Name = "CIS",               VJ = { "CLASS_CIS" },                                    LVSTeam = 1 },
	mando    = { Name = "Mandalorian",       VJ = { "CLASS_MANDALORIAN" } },
	hostile  = { Name = "Hostile to all",    VJ = { "CLASS_CB_HOSTILE" },                             LVSTeam = 3 },
	neutral  = { Name = "Neutral",           VJ = {} },
}

-- Pairs of different factions that are NOT hostile, both directions. Empty by default.
CB.Allied = CB.Allied or {}
-- e.g. CB.Allied.republic = { mando = true }; CB.Allied.mando = { republic = true }

local cv_plyFaction = CreateConVar("cb_player_faction", "republic", FCVAR_ARCHIVE, "faction every player is on unless staff override it with cb_faction")

-- LVS AITEAM -> faction (LVS: 0 neutral, 1 CIS/Empire, 2 Republic/Rebels, 3 hostile to all).
local LVS_TEAM = {}
for id, f in pairs(CB.Factions) do if f.LVSTeam then LVS_TEAM[f.LVSTeam] = id end end
LVS_TEAM[0] = "neutral"

-- VJ_NPC_Class list -> faction (first match wins; player-ally beats everything).
local VJ_CLASS = {
	CLASS_PLAYER_ALLY = "republic", CLASS_GALACTIC_REPUBLIC = "republic", CLASS_REPUBLIC = "republic",
	CLASS_CIS = "cis", CLASS_SEPARATIST = "cis",
	CLASS_MANDALORIAN = "mando", CLASS_CB_HOSTILE = "hostile",
}

function CB.FactionFromVJ(list)
	if not istable(list) then return nil end
	for _, c in ipairs(list) do
		if c == "CLASS_PLAYER_ALLY" then return "republic" end
	end
	for _, c in ipairs(list) do
		local f = VJ_CLASS[c]
		if f then return f end
	end
	return nil
end

function CB.PlayerFaction(ply)
	local f = ply.cb_faction
	if f then return f end
	f = cv_plyFaction:GetString()
	return CB.Factions[f] and f or "republic"
end

-- Faction id, or nil for "not a combatant".
function CB.FactionOf(ent)
	if ent:IsPlayer() then return CB.PlayerFaction(ent) end
	if ent.IsCBNPC then return ent.cb_faction end
	if ent.IsStonemanDroids then
		return (ent.IsFriendly or ent.PlayerFriendly) and "republic" or "cis"
	end
	if ent.LVS then
		local drv = ent.GetDriver and ent:GetDriver()
		if IsValid(drv) and drv:IsPlayer() then return CB.PlayerFaction(drv) end
		if ent.GetAI and ent:GetAI() then
			return LVS_TEAM[ent.GetAITEAM and ent:GetAITEAM() or 0] or "hostile"
		end
		return nil -- parked, no AI
	end
	if ent.VJ_NPC_Class then return CB.FactionFromVJ(ent.VJ_NPC_Class) end
	return nil
end

function CB.Hostile(fa, fb)
	if not fa or not fb or fa == fb then return false end
	if fa == "neutral" or fb == "neutral" then return false end
	local al = CB.Allied[fa]
	if al and al[fb] then return false end
	return true
end

-- Same faction or allied (both known). Neutral is neither.
function CB.Friendly(fa, fb)
	if not fa or not fb then return false end
	if fa == fb then return fa ~= "neutral" end
	local al = CB.Allied[fa]
	return al and al[fb] or false
end

-- No friendly fire from cb NPCs: their shots, bolts and grenades don't hurt their own side
-- (players included). Crowds of riflemen otherwise shoot each other in the back.
local cv_ff = CreateConVar("cb_friendly_fire", "0", FCVAR_ARCHIVE, "cb NPC damage hurts their own and allied factions", 0, 1)
hook.Add("EntityTakeDamage", "cb_friendly_fire", function(target, dmg)
	local att = dmg:GetAttacker()
	if not (IsValid(att) and att.IsCBNPC) or att == target or cv_ff:GetBool() then return end
	if CB.Friendly(att.cb_faction, CB.FactionOf(target)) then
		CB.Stats.friendlyBlocked = (CB.Stats.friendlyBlocked or 0) + 1
		return true
	end
end)

---------------------------------------------------------------------------
-- cb_faction [player|^|me] [faction|reset]   (^ = the player you aim at)
---------------------------------------------------------------------------
local function out(ply, fmt, ...)
	local s = string.format(fmt, ...)
	if IsValid(ply) then ply:PrintMessage(HUD_PRINTCONSOLE, s) else print(s) end
end

local function findPlayer(caller, q)
	if q == "me" then return IsValid(caller) and caller or nil end
	if q == "^" then
		local tr = IsValid(caller) and caller:GetEyeTrace()
		return tr and IsValid(tr.Entity) and tr.Entity:IsPlayer() and tr.Entity or nil
	end
	q = q:lower()
	local hit
	for _, p in player.Iterator() do
		if p:Nick():lower():find(q, 1, true) then
			if hit then return nil, "more than one player matches '" .. q .. "'" end
			hit = p
		end
	end
	return hit
end

concommand.Add("cb_faction", function(ply, _, args)
	if not CB.Can(ply, "command") then out(ply, "[cb] no permission (vj_cards_base/command)") return end
	if not args[1] then
		local ids = table.GetKeys(CB.Factions) table.sort(ids)
		out(ply, "[cb] factions: %s | default player faction: %s", table.concat(ids, ", "), cv_plyFaction:GetString())
		for _, p in player.Iterator() do
			if p.cb_faction then out(ply, "  %s -> %s (override)", p:Nick(), p.cb_faction) end
		end
		out(ply, "[cb] usage: cb_faction <name|^|me> <faction|reset>")
		return
	end
	local target, err = findPlayer(ply, args[1])
	if not IsValid(target) then out(ply, "[cb] %s", err or ("no player '" .. args[1] .. "'")) return end
	local f = args[2] and args[2]:lower()
	if not f then out(ply, "[cb] %s is %s", target:Nick(), CB.PlayerFaction(target)) return end
	if f == "reset" then
		target.cb_faction = nil
	elseif CB.Factions[f] then
		target.cb_faction = f
	else
		out(ply, "[cb] unknown faction '%s'", f) return
	end
	CB.Log("%s set %s's faction to %s", IsValid(ply) and ply:Nick() or "console", target:Nick(), CB.PlayerFaction(target))
	out(ply, "[cb] %s is now %s", target:Nick(), CB.PlayerFaction(target))
end)
