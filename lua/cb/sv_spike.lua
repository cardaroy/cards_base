-- Phase 0 spike commands (gmodadminsuite permissions, see sv_perms.lua). Delete or gate this file once Phase 0 closes.
--   cb_spike_spawn <class> [count] [model]   spawn at your aim, grid-spaced (model overrides CB_Model)
--   cb_spike_goto [walk]                     aimed NPC (or all) moves to your aim point
--   cb_spike_dodge [face]                    aimed NPC (or all) hops to a trace-picked spot now
--   cb_spike_autododge <0|1> [face]          all NPCs hop every 3-6 s ("face" = keep facing you)
--   cb_spike_anim <spec> [lock]              aimed NPC plays a VJ-style spec: ACT_X, 123, vjseq_x, vjges_x, name
--   cb_spike_stun [secs]                     aimed NPC (or all) is stunned, as by the Droid Popper (default 8)
--   cb_spike_los                             aimed NPC -> you: what its sight trace and a bullet trace hit
--   cb_spike_anims                           dump aimed NPC's sequences (server view) to your console
--   cb_spike_stats                           RunAI rate, move fails, scheduler cost
--   cb_spike_clear                           remove every cb NPC

-- Effect counters run from load until the first cb_spike_stats (then between calls).
CB.Stats.fxSince = CB.Stats.fxSince or CurTime()

-- PrintMessage drops anything over 255 bytes without a word, so long lines (the worst tick split)
-- go out in pieces, broken at " | " or ", " where possible.
local function out(ply, fmt, ...)
	local s = string.format(fmt, ...)
	if not IsValid(ply) then print(s) return end
	local first = true
	while #s > 0 do
		local piece = s
		if #s > 240 then
			local cut = 240
			for i = 240, 120, -1 do
				local c = s:sub(i, i + 2)
				if c == " | " or c:sub(1, 2) == ", " then cut = i break end
			end
			piece = s:sub(1, cut)
			s = s:sub(cut + 1):gsub("^[|, ]+", "")
		else
			s = ""
		end
		ply:PrintMessage(HUD_PRINTCONSOLE, first and piece or ("    " .. piece))
		first = false
	end
end

-- Permission per command: see sv_perms.lua (gmodadminsuite OpenPermissions).
local PERM = {
	cb_spike_spawn = "spawn", cb_spike_clear = "spawn",
	cb_spike_goto = "command", cb_spike_dodge = "command", cb_spike_autododge = "command", cb_spike_anim = "command", cb_spike_stun = "command", cb_spike_los = "debug",
	cb_spike_anims = "debug", cb_spike_stats = "debug",
}

local function cmd(name, fn)
	concommand.Add(name, function(ply, _, args)
		if not CB.Can(ply, PERM[name] or "debug") then
			out(ply, "[cb] no permission (vj_cards_base/%s)", PERM[name] or "debug")
			return
		end
		fn(ply, args)
	end)
end

-- Aimed cb NPC, else nearest cb NPC to the aim point (within 1024).
local function aimed(ply)
	if not IsValid(ply) then return end
	local tr = ply:GetEyeTrace()
	if IsValid(tr.Entity) and tr.Entity.IsCBNPC then return tr.Entity, tr end
	local best, bd = nil, 1024 * 1024
	for _, npc in ipairs(CB.List) do
		if IsValid(npc) then
			local d = npc:GetPos():DistToSqr(tr.HitPos)
			if d < bd then best, bd = npc, d end
		end
	end
	return best, tr
end

local function targets(ply)
	local tr = IsValid(ply) and ply:GetEyeTrace()
	if tr and IsValid(tr.Entity) and tr.Entity.IsCBNPC then return { tr.Entity }, tr end
	return CB.List, tr
end

cmd("cb_spike_los", function(ply)
	local npc = aimed(ply)
	if not IsValid(npc) or not IsValid(ply) then out(ply, "[cb] aim at a cb NPC") return end
	local function show(name, mask, from)
		local t = util.TraceLine({ start = from, endpos = ply:EyePos(), mask = mask, filter = npc })
		local h = t.Entity
		local what = not t.Hit and "nothing (clear)" or h == ply and "you (clear)"
			or string.format("%s model %s, collision group %d, contents %d, %.0f u along", tostring(h),
				IsValid(h) and h:GetModel() or "-", IsValid(h) and h:GetCollisionGroup() or -1, t.Contents or -1,
				t.Fraction * from:Distance(ply:EyePos()))
		out(ply, "[cb] %-22s %s", name, what)
	end
	show("sight (MASK_SIGHT)", CB.MASK_SIGHT, npc:EyePos())
	show("old (MASK_BLOCKLOS)", MASK_BLOCKLOS, npc:EyePos())
	show("bullet (MASK_SHOT)", MASK_SHOT, npc:WorldSpaceCenter())
	out(ply, "[cb] perception says: enemy %s, visible %s", tostring(npc.cb_enemy), tostring(npc.cb_enemyVis))
end)

cmd("cb_spike_stun", function(ply, args)
	local secs = math.Clamp(tonumber(args[1]) or 8, 0.5, 60)
	local list = targets(ply)
	local n = 0
	for _, npc in ipairs(list) do
		if IsValid(npc) and not npc.cb_dead then npc:CB_Stun(secs) n = n + 1 end
	end
	out(ply, "[cb] stunned %d NPC(s) for %.1f s", n, secs)
end)

cmd("cb_spike_spawn", function(ply, args)
	local class = args[1] or "npc_cb_spike_clone"
	local count = math.Clamp(tonumber(args[2]) or 1, 1, 48)
	local model = args[3]
	local tr = IsValid(ply) and ply:GetEyeTrace()
	local origin = tr and tr.HitPos or vector_origin
	local side = math.ceil(math.sqrt(count))
	local t0 = SysTime()
	local made = 0
	if IsValid(ply) then undo.Create("cb NPCs") end
	for i = 0, count - 1 do
		if not CB.CanSpawnMore() then out(ply, "[cb] cap reached (cb_max_npcs %d)", CB.cv_max:GetInt()) break end
		local npc = ents.Create(class)
		if not IsValid(npc) then out(ply, "[cb] can't create %s", class) break end
		if model then npc.CB_Model = model end
		npc:SetPos(origin + Vector((i % side) * 64, math.floor(i / side) * 64, 8))
		if IsValid(ply) then npc:SetAngles(Angle(0, ply:EyeAngles().y + 180, 0)) end
		npc:Spawn()
		npc:Activate()
		if IsValid(ply) then undo.AddEntity(npc) end
		made = made + 1
	end
	if IsValid(ply) then
		if made > 0 then undo.SetPlayer(ply) undo.Finish() else undo.Finish() end
	end
	out(ply, "[cb] spawned %d x %s in %.2f ms", made, class, (SysTime() - t0) * 1000)
end)

cmd("cb_spike_goto", function(ply, args)
	local list, tr = targets(ply)
	if not tr then return end
	local walk = args[1] == "walk"
	for _, npc in ipairs(list) do
		if IsValid(npc) then npc:CB_MoveTo(tr.HitPos, not walk) end
	end
end)

cmd("cb_spike_dodge", function(ply, args)
	local list = targets(ply)
	local face = args[1] == "face" and ply or nil
	local ok, n = 0, 0
	for _, npc in ipairs(list) do
		if IsValid(npc) then
			n = n + 1
			if npc:CB_Dodge(face) then ok = ok + 1 end
		end
	end
	out(ply, "[cb] dodge: %d/%d found a spot", ok, n)
end)

cmd("cb_spike_autododge", function(ply, args)
	local on = args[1] ~= "0"
	local face = on and args[2] == "face" and ply or nil
	for _, npc in ipairs(CB.List) do
		if IsValid(npc) then
			npc.cb_autoDodge = on
			npc.cb_spikeFace = face -- perception's visible enemy takes priority over this
			npc.cb_faceEnt = face
			if not on then npc:CB_StopAll() end
		end
	end
	out(ply, "[cb] autododge %s%s on %d NPCs", on and "on" or "off", face and " (facing you)" or "", #CB.List)
end)

cmd("cb_spike_anim", function(ply, args)
	local npc = aimed(ply)
	if not IsValid(npc) then out(ply, "[cb] no cb NPC aimed") return end
	local spec = args[1]
	if not spec then return end
	if tonumber(spec) then spec = tonumber(spec)
	elseif spec:sub(1, 4) == "ACT_" and isnumber(_G[spec]) then spec = _G[spec] end
	local d = npc:PlayAnim(spec, args[2] == "lock", false, false, 0, {
		OnFinish = function() out(ply, "[cb] anim %s finished", tostring(args[1])) end,
	})
	local k, id, seq = CB.ResolveAnim(npc, spec)
	out(ply, "[cb] %s -> kind %s id %s seq %s (%s) dur %.2f", tostring(args[1]), tostring(k), tostring(id),
		tostring(seq), seq and npc:GetSequenceName(seq) or "?", d)
end)

cmd("cb_spike_anims", function(ply)
	local npc = aimed(ply)
	if not IsValid(npc) then out(ply, "[cb] no cb NPC aimed (aim at it, or near it)") return end
	local n = npc:GetSequenceCount()
	local lines = {}
	local function add(fmt, ...) lines[#lines + 1] = string.format(fmt, ...) end
	add("SERVER %s model %s seqs %d current %d (%s) act %d", tostring(npc), npc:GetModel(), n,
		npc:GetSequence(), npc:GetSequenceName(npc:GetSequence()), npc:GetActivity())
	for i = 0, npc:GetNumPoseParameters() - 1 do
		local nm = npc:GetPoseParameterName(i)
		local lo, hi = npc:GetPoseParameterRange(i)
		add("  pose %d %s = %.2f [%g..%g]", i, nm, npc:GetPoseParameter(nm), lo or 0, hi or 0)
	end
	local header = #lines
	for i = 0, n - 1 do
		add("  %3d %-32s %-34s spd %6.1f dur %5.2f", i, npc:GetSequenceName(i),
			npc:GetSequenceActivityName(i), npc:GetSequenceGroundSpeed(i), npc:SequenceDuration(i))
	end
	-- Full list to a file: one console message per sequence (394 on clones) can overflow the
	-- client's reliable buffer. Only the header goes to the console.
	file.CreateDir("cb_spike")
	local fname = "cb_spike/anims_" .. string.GetFileFromFilename(npc:GetModel()):gsub("%.mdl$", ""):lower() .. ".txt"
	file.Write(fname, table.concat(lines, "\n"))
	for i = 1, header do out(ply, "[cb] %s", lines[i]) end
	out(ply, "[cb] %d sequences written to garrysmod/data/%s", n, fname)
end)

cmd("cb_spike_stats", function(ply)
	local s = CB.Stats
	out(ply, "[cb] %d NPCs (near %d, mid %d, asleep %d) | scheduler avg %.4f ms max %.4f ms | last tick: %d procs, %d traces, %d routes",
		#CB.List, s.near or 0, s.mid or 0, s.asleep or 0, s.ms, s.msMax, s.procs, s.traces, s.routes)
	if s.maxSplit then out(ply, "[cb] worst tick split: %s", s.maxSplit) end
	out(ply, "[cb] ticks cut short by cb_proc_budget_ms %.2f: %d", GetConVar("cb_proc_budget_ms"):GetFloat(), s.budgetHits or 0)
	out(ply, "[cb] perception: index %d combatants (last rebuild %.3f ms) | LOS max %d/tick (cb_los_budget %d) | %d perceive calls",
		s.indexN or 0, s.indexMs or 0, s.losMax or 0, GetConVar("cb_los_budget"):GetInt(), s.perceive or 0)
	local tl = {}
	for k, v in SortedPairs(s) do
		if isstring(k) and k:sub(1, 2) == "t_" then tl[#tl + 1] = k:sub(3) .. " " .. v end
	end
	out(ply, "[cb] tactics: %s", #tl > 0 and table.concat(tl, ", ") or "none")
	if s.indexSlow then out(ply, "[cb] slowest index rebuild: %s", s.indexSlow) end
	out(ply, "[cb] stuck %d, hard stuck %d (teleported %d), props pushed %d",
		s.stuck or 0, s.hardStuck or 0, s.unstickTeleports or 0, s.pushes or 0)
	if s.routeMsMax then
		local ok, bad = s.routeOk or 0, s.routeFails or 0
		out(ply, "[cb] route build: avg %.3f ms, max %.3f ms | %d found, %d failed (%.0f%% fail)",
			s.routeMsAvg or 0, s.routeMsMax, ok, bad, (ok + bad) > 0 and bad * 100 / (ok + bad) or 0)
	end
	if (s.directMoves or 0) > 0 then
		out(ply, "[cb] direct moves: %d, %d blocked/timed out (cb_direct_dodge %d)", s.directMoves, s.directFails or 0, CB.cv_directDodge:GetInt())
	end
	if (s.shots or 0) > 0 then
		out(ply, "[cb] shots: %d, avg %.3f ms each, %d bursts stopped by a wall or ally in the way, %d held because the gun was blocked up close (cb_combat %d, cb_damage_scale %.2f)", s.shots,
			(s.fireMs or 0) / s.shots, s.shotsBlocked or 0, s.muzzleBlocked or 0, GetConVar("cb_combat"):GetInt(), GetConVar("cb_damage_scale"):GetFloat())
	end
	do
		local secs = math.max(CurTime() - (s.fxSince or CurTime()), 1)
		out(ply, "[cb] effect messages over %.0f s: shots %d (%.1f/s), armour sparks %d (%.1f/s, cap cb_fx_sparks %d/s), event sounds %d (%.1f/s)",
			secs, s.fxShots or 0, (s.fxShots or 0) / secs, s.fxSparks or 0, (s.fxSparks or 0) / secs,
			GetConVar("cb_fx_sparks"):GetInt(), s.fxEvents or 0, (s.fxEvents or 0) / secs)
	end
	if (s.rangeAttacks or 0) > 0 or (s.projectiles or 0) > 0 then
		out(ply, "[cb] range attacks: %d, projectiles fired %d", s.rangeAttacks or 0, s.projectiles or 0)
	end
	if (s.swings or 0) > 0 then
		out(ply, "[cb] melee: %d swings, %d hit (%.0f%%)", s.swings, s.meleeHits or 0, 100 * (s.meleeHits or 0) / s.swings)
	end
	if (s.shotMsMax or 0) > 0 then
		out(ply, "[cb] slowest shot %.3f ms, hit %s", s.shotMsMax, s.shotMax or "?")
	end
	if (s.bolts or 0) > 0 then
		out(ply, "[cb] bolts: %d fired, %d hit something hurtable (%.0f%%, %d of them props), %d stopped by an ally, %d traces, at most %d in flight (cap %d), slowest tick %.3f ms (hits %.3f ms)",
			s.bolts, s.boltHits or 0, 100 * (s.boltHits or 0) / s.bolts, s.boltProps or 0, s.boltAlly or 0, s.boltTraces or 0, s.boltsMax or 0,
			GetConVar("cb_bolt_max"):GetInt(), s.boltMsMax or 0, s.boltHitMsMax or 0)
		if s.boltHitOne then out(ply, "[cb] slowest bolt hit %.3f ms: %s", s.boltHitOneMax, s.boltHitOne) end
	end
	out(ply, "[cb] hearing: %d sound events, %d targets picked up by ear, %d noises investigated (ArcCW hooked: %s)",
		s.sounds or 0, s.heardTargets or 0, s.heardNoises or 0, tostring(ArcCW and ArcCW.cb_wrapped or false))
	if (s.suppressBursts or 0) > 0 then
		out(ply, "[cb] suppression: %d bursts into where an enemy vanished (cb_rushers_per_target %d)", s.suppressBursts, GetConVar("cb_rushers_per_target"):GetInt())
	end
	if (s.friendlyBlocked or 0) > 0 then
		out(ply, "[cb] friendly fire blocked: %d hits (cb_friendly_fire %d)", s.friendlyBlocked, GetConVar("cb_friendly_fire"):GetInt())
	end
	if (s.grenades or 0) > 0 or (s.grenadeAlly or 0) > 0 or (s.grenadeBlocked or 0) > 0 then
		out(ply, "[cb] grenades: %d thrown, held back: %d ally near the spot, %d arc blocked, %d target had one recently (cb_grenade_target_gap %d s)",
			s.grenades or 0, s.grenadeAlly or 0, s.grenadeBlocked or 0, s.grenadeTarget or 0, GetConVar("cb_grenade_target_gap"):GetInt())
	end
	if (s.coverStarts or 0) > 0 or (s.coverNoSpot or 0) > 0 then
		out(ply, "[cb] cover: %d starts (%d behind props, %d by rays), %d hides, %d peeks, %d tries found no hidden spot",
			s.coverStarts or 0, s.cover_prop or 0, s.cover_ray or 0, s.coverHides or 0, s.t_peek or 0, s.coverNoSpot or 0)
		local why = {}
		for k, v in SortedPairs(s.coverEnd or {}) do why[#why + 1] = string.format("%s %d", k, v) end
		if #why > 0 then out(ply, "[cb] cover left: %s", table.concat(why, ", ")) end
	end
	if (s.stuns or 0) > 0 then
		out(ply, "[cb] stuns: %d", s.stuns)
	end
	if (s.leaps or 0) > 0 then
		out(ply, "[cb] leaps: %d, %d missed the landing", s.leaps, s.leapFails or 0)
	end
	local now = CurTime()
	for _, npc in ipairs(CB.List) do
		if IsValid(npc) then
			-- Rate since the previous cb_spike_stats call (not lifetime), so near/far readings are separate.
			local age = math.max(now - npc.cb_runAIFirst, 0.001)
			local rate = npc.cb_runAI / age
			npc.cb_runAI, npc.cb_runAIFirst = 0, now
			local tierName = ({ "near", "mid", "ASLEEP" })[npc.cb_tier or 1]
			-- While asleep, RunAI calls should be ~0 if the engine sleepstate works; if they keep
			-- coming at ~8/s, only the Lua early-out is saving anything.
			out(ply, "  %s %s RunAI %.1f/s over %.0fs (while asleep: %d) moving %s fails %d sched %s seq %s dist-to-nearest-player %.0f",
				tostring(npc), tierName, rate, age, npc.cb_sleepRunAI or 0, tostring(npc:IsMoving()), npc.cb_moveFails,
				npc.CurrentSchedule and npc.CurrentSchedule.DebugName or "-", npc:GetSequenceName(npc:GetSequence()),
				(function()
					local b = math.huge
					for _, p in player.Iterator() do b = math.min(b, p:GetPos():Distance(npc:GetPos())) end
					return b
				end)())
		end
	end
	s.msMax = 0
	s.maxSplit = nil
	s.routeMsMax = nil
	s.routeOk, s.routeFails = 0, 0
	s.directMoves, s.directFails = 0, 0
	s.leaps, s.leapFails = 0, 0
	s.shots, s.fireMs, s.shotsBlocked, s.muzzleBlocked = 0, 0, 0, 0
	s.swings, s.meleeHits = 0, 0
	s.rangeAttacks, s.projectiles = 0, 0
	s.stuns = 0
	s.coverStarts, s.coverHides, s.coverEnd = 0, 0, {}
	s.grenades, s.grenadeAlly, s.grenadeBlocked, s.grenadeTarget = 0, 0, 0, 0
	s.bolts, s.boltHits, s.boltTraces, s.boltsMax, s.boltMsMax = 0, 0, 0, 0, 0
	s.boltAlly, s.boltHitMsMax, s.friendlyBlocked, s.coverNoSpot = 0, 0, 0, 0
	s.boltProps, s.boltHitOneMax, s.boltHitOne = 0, 0, nil
	s.cover_prop, s.cover_ray, s.suppressBursts = 0, 0, 0
	s.sounds, s.heardTargets, s.heardNoises = 0, 0, 0
	s.shotMsMax, s.shotMax = 0, nil
	s.fxShots, s.fxSparks, s.fxEvents, s.fxSince = 0, 0, 0, CurTime()
	s.budgetHits = 0
	s.losMax, s.perceive = 0, 0
	for k in pairs(s) do
		if isstring(k) and k:sub(1, 2) == "t_" then s[k] = nil end
	end
	s.stuck, s.hardStuck, s.unstickTeleports, s.pushes = 0, 0, 0, 0
	s.indexSlow, s.indexSlowMs = nil, nil
end)

cmd("cb_spike_clear", function(ply)
	local n = 0
	for _, npc in ipairs(table.Copy(CB.List)) do
		if IsValid(npc) then npc:Remove() n = n + 1 end
	end
	out(ply, "[cb] removed %d", n)
end)
