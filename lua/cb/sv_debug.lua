-- Staff debug overlay (vj_cards_base/debug permission). `cb_overlay` toggles it per player.
-- engine debugoverlay doesn't draw for clients on a dedicated server, so the server sends a
-- compact snapshot twice a second to subscribed players only; cl_debug.lua draws it.
-- Costs nothing while nobody is subscribed (the timer exits on its first line).

util.AddNetworkString("cb_overlay")

local cv_range = CreateConVar("cb_overlay_range", "3000", FCVAR_ARCHIVE, "cb_overlay: show NPCs within this distance of the viewer", 256, 16384)
local MAX_SENT = 64
local subs = {} -- [ply] = true

concommand.Add("cb_overlay", function(ply, _, args)
	if not IsValid(ply) then return end
	if not CB.Can(ply, "debug") then
		ply:PrintMessage(HUD_PRINTCONSOLE, "[cb] no permission (vj_cards_base/debug)")
		return
	end
	local on = args[1] and args[1] ~= "0" or (args[1] == nil and not subs[ply])
	subs[ply] = on or nil
	ply:PrintMessage(HUD_PRINTCONSOLE, "[cb] overlay " .. (on and "on" or "off"))
	if not on then
		net.Start("cb_overlay") net.WriteBool(false) net.Send(ply)
	end
end)

hook.Add("PlayerDisconnected", "cb_overlay", function(ply) subs[ply] = nil end)

-- Short state for one NPC: what it is doing right now.
local function state(npc)
	if npc.cb_dead then return "dead" end
	local t = npc.cb_tactic
	if t then return t .. (npc.cb_direct and "/direct" or npc:IsMoving() and "/route" or "") end
	if npc.cb_play then return "anim" end
	if npc.cb_direct then return "direct" end
	local sched = npc.CurrentSchedule
	if sched then return sched.DebugName or "sched" end
	if npc:IsMoving() then return "route" end
	return "idle"
end

local near = {}
local sendTo -- defined below the timer
timer.Create("cb_overlay", 0.5, 0, function()
	if not next(subs) then return end
	local s = CB.Stats
	local range = cv_range:GetFloat()
	local rangeSq = range * range
	for ply in pairs(subs) do
		if not IsValid(ply) or not CB.Can(ply, "debug") then subs[ply] = nil
		else sendTo(ply, s, rangeSq) end
	end
end)

sendTo = function(ply, s, rangeSq)
		local eye = ply:EyePos()
		local n = 0
		for _, npc in ipairs(CB.List) do
			if npc:IsValid() and npc:GetPos():DistToSqr(eye) < rangeSq then
				n = n + 1
				near[n] = npc
				if n >= MAX_SENT then break end
			end
		end
		net.Start("cb_overlay")
			net.WriteBool(true)
			net.WriteUInt(#CB.List, 10)
			net.WriteUInt(s.near or 0, 10) net.WriteUInt(s.mid or 0, 10) net.WriteUInt(s.asleep or 0, 10)
			net.WriteFloat(s.ms or 0) net.WriteFloat(s.msMax or 0)
			net.WriteUInt(s.budgetHits or 0, 16)
			net.WriteUInt(n, 7)
			for i = 1, n do
				local npc = near[i]
				near[i] = nil
				net.WriteEntity(npc)
				net.WriteUInt(npc.cb_tier or 1, 2)
				net.WriteString(state(npc))
				net.WriteString(npc.cb_faction or "?")
				local en = npc.cb_enemy
				net.WriteEntity(IsValid(en) and en or NULL)
				net.WriteBool(npc.cb_enemyVis == true)
				net.WriteUInt(math.Clamp(npc:Health(), 0, 65535), 16)
				net.WriteUInt(math.min(npc.cb_moveFails or 0, 255), 8)
				local d = npc.cb_direct
				net.WriteBool(d ~= nil)
				if d then net.WriteVector(Vector(d.x, d.y, d.z)) end
			end
		net.Send(ply)
end
