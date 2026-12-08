-- Client side: death ragdolls (client-only, no server corpse) and the Spike C pose check.
CB.DropProps = CB.DropProps or {}

-- Client effect costs: shot effects received / skipped by distance, armour sparks drawn, and the
-- live per-NPC effects (weapon models, staff particle systems), since the last call.
CB.FxStats = CB.FxStats or { shots = 0, skipped = 0, sparks = 0 }
local fxSince = CurTime()
concommand.Add("cb_fx_stats", function()
	local fs = CB.FxStats
	local secs = math.max(CurTime() - fxSince, 1)
	local npcs, wms, systems = 0, 0, 0
	for _, e in ipairs(ents.GetAll()) do
		if e.IsCBNPC then
			npcs = npcs + 1
			if IsValid(e.cb_wm) then wms = wms + 1 end
			for _, p in pairs(e.cb_fx or {}) do if p and p:IsValid() then systems = systems + 1 end end
		end
	end
	local drops = 0
	for _, p in ipairs(CB.DropProps) do if IsValid(p) then drops = drops + 1 end end
	print(string.format("[cb] client over %.0f s: shot effects %d (%.1f/s), %d skipped by distance (cb_fx_shot_dist %d), armour sparks %d",
		secs, fs.shots, fs.shots / secs, fs.skipped, GetConVar("cb_fx_shot_dist"):GetInt(), fs.sparks))
	print(string.format("[cb] live: %d cb NPCs known, %d weapon models, %d particle systems (cb_fx_particle_dist %d), %d dropped weapons | FPS %.0f",
		npcs, wms, systems, GetConVar("cb_fx_particle_dist"):GetInt(), drops, 1 / math.max(RealFrameTime(), 0.001)))
	fs.shots, fs.skipped, fs.sparks = 0, 0, 0
	fxSince = CurTime()
end)

net.Receive("cb_ragdoll", function()
	local ent = net.ReadEntity()
	local force = net.ReadVector()
	if not IsValid(ent) then return end
	-- The weapon drops as a clientside physics prop where it was held (bone merged models: their
	-- root bone sits on the hand), and goes away after 30 s.
	local wm = ent.cb_wm
	if IsValid(wm) then
		local pos, ang = wm:GetBonePosition(0)
		if not pos or pos:IsZero() then pos, ang = wm:GetPos(), wm:GetAngles() end
		-- At most 12 dropped weapons at a time (oldest goes first), 15 s each.
		local list = CB.DropProps
		for i = #list, 1, -1 do if not IsValid(list[i]) then table.remove(list, i) end end
		while #list >= 12 do
			local old = table.remove(list, 1)
			if IsValid(old) then old:Remove() end
		end
		local prop = ents.CreateClientProp(wm:GetModel())
		if IsValid(prop) then
			prop:SetPos(pos)
			prop:SetAngles(ang)
			prop:Spawn()
			local pp = prop:GetPhysicsObject()
			if IsValid(pp) then pp:Wake() pp:ApplyForceCenter(force * 0.02) end
			SafeRemoveEntityDelayed(prop, 15)
			list[#list + 1] = prop
		end
		wm:Remove()
		ent.cb_wm = nil
	end
	local rag = ent:BecomeRagdollOnClient()
	if IsValid(rag) then
		local phys = rag:GetPhysicsObject()
		if IsValid(phys) then phys:ApplyForceCenter(force * 0.1) end
		-- Ragdolls fade via the engine's own ragdoll cleanup (g_ragdoll_maxcount / fadespeed).
	end
end)

-- Compare against the server's cb_spike_anims header: model, sequence count, current sequence.
-- A mismatch means the client resolved $includemodel differently (missing glcwanims mount etc.).
concommand.Add("cb_spike_clanim", function()
	local ent = LocalPlayer():GetEyeTrace().Entity
	if not IsValid(ent) or not ent.IsCBNPC then print("[cb] aim at a cb NPC") return end
	local seq = ent:GetSequence()
	print(string.format("[cb] CLIENT %s model %s seqs %d current %d (%s)", tostring(ent), ent:GetModel(),
		ent:GetSequenceCount(), seq, ent:GetSequenceName(seq)))
	if ent.GetCBRemap and ent:GetCBRemap() then
		local map = CB.AnimMaps and CB.AnimMaps[ent:GetModel()]
		local s = ent:GetCBSeq()
		if not map then
			print("[cb] remap: no name map from the server yet")
		else
			local sname = map.names[s + 1] or "?"
			print(string.format("[cb] remap: server seq %d (%s) of %d -> client seq %d (%s)%s", s, sname, map.n,
				seq, ent:GetSequenceName(seq), sname == ent:GetSequenceName(seq) and "" or "  MISMATCH"))
			print(string.format("[cb] remap: move_x %.2f move_y %.2f gesture %d", ent:GetCBMoveX(), ent:GetCBMoveY(), ent:GetCBGest()))
		end
	end
	for i = 0, ent:GetNumPoseParameters() - 1 do
		local nm = ent:GetPoseParameterName(i)
		print(string.format("  pose %d %s = %.2f (client value is 0-1 normalised)", i, nm, ent:GetPoseParameter(nm)))
	end
end)
