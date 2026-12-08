-- Player-anim remap for AnimSet "player" units.
--
-- DynaBase merges animation packs into the shared player animation models separately on the
-- server and on each client, so sequence and pose-parameter NUMBERS differ between them (465
-- vs 3221 sequences seen on this server). The engine networks numbers, so clients play
-- whatever sequence has the server's number in their own model.
--
-- Fix: the server keeps animating with its own numbers (movement and timing come from there)
-- and also networks them in NetworkVars (CBSeq, CBGest) plus the move_x/move_y values
-- (CBMoveX/Y). Each client asks once per model for the server's sequence-name list and
-- translates server number -> name -> its own number in ENT:Draw (see npc_cb_base/cl_init).
-- Names mean the same thing on every side; ACTs would not cover vjseq_ specs or pinned
-- direct-move sequences.

local NET = "cb_animmap"

if SERVER then
	util.AddNetworkString(NET)

	local cache = {} -- model -> { data = compressed names, n = sequence count }

	local function build(ent)
		local mdl = ent:GetModel()
		local c = cache[mdl]
		if c then return c end
		local n = ent:GetSequenceCount()
		local names = {}
		for i = 0, n - 1 do names[i + 1] = ent:GetSequenceName(i) end
		c = { data = util.Compress(table.concat(names, "\n")), n = n }
		cache[mdl] = c
		CB.Debug(1, "anim map for %s: %d sequences, %d bytes compressed", mdl, n, #c.data)
		return c
	end

	net.Receive(NET, function(_, ply)
		local ent = net.ReadEntity()
		if not IsValid(ent) or not ent.IsCBNPC or not ent.cb_remap then return end
		local mdl = ent:GetModel()
		local sent = ply.cb_animMapsSent
		if not sent then sent = {} ply.cb_animMapsSent = sent end
		local now = CurTime()
		if sent[mdl] and now - sent[mdl] < 10 then return end -- one per model per 10 s
		sent[mdl] = now
		local c = build(ent)
		net.Start(NET)
			net.WriteString(mdl)
			net.WriteUInt(c.n, 16)
			net.WriteUInt(#c.data, 32)
			net.WriteData(c.data, #c.data)
		net.Send(ply)
	end)
else
	CB.AnimMaps = CB.AnimMaps or {} -- model -> { names = {[i+1] = name}, trans = {[serverSeq] = clientSeq} }
	local pending = {}

	net.Receive(NET, function()
		local mdl = net.ReadString()
		local n = net.ReadUInt(16)
		local len = net.ReadUInt(32)
		local raw = util.Decompress(net.ReadData(len))
		if not raw then return end
		CB.AnimMaps[mdl] = { names = string.Explode("\n", raw), n = n, trans = {} }
		pending[mdl] = nil
	end)

	function CB.RequestAnimMap(ent)
		local mdl = ent:GetModel()
		local now = CurTime()
		if pending[mdl] and now < pending[mdl] then return end
		pending[mdl] = now + 5 -- retry if the reply never comes
		net.Start(NET)
			net.WriteEntity(ent)
		net.SendToServer()
	end

	-- Server sequence number -> this client's number for the same name. A name this client
	-- doesn't have keeps the server number (wrong, but visible in cb_spike_clanim as a miss).
	function CB.ClientSeq(ent, map, s)
		local c = map.trans[s]
		if c then return c end
		local name = map.names[s + 1]
		c = name and ent:LookupSequence(name) or -1
		if c < 0 then c = s end
		map.trans[s] = c
		return c
	end
end
