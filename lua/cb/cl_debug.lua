-- Client side of the staff debug overlay (see sv_debug.lua). Draws the last snapshot; drops it
-- if the server stops sending (overlay turned off, permission lost).

local snap -- { header = {...}, npcs = { {ent, tier, state, hp, fails, target} } , t = CurTime() }
local TIER_COL = { Color(120, 255, 120), Color(255, 220, 90), Color(150, 150, 150) }
local TIER_NAME = { "near", "mid", "asleep" }

net.Receive("cb_overlay", function()
	if not net.ReadBool() then snap = nil return end
	local h = {
		total = net.ReadUInt(10), near = net.ReadUInt(10), mid = net.ReadUInt(10), asleep = net.ReadUInt(10),
		ms = net.ReadFloat(), msMax = net.ReadFloat(), budgetHits = net.ReadUInt(16),
	}
	local npcs = {}
	for i = 1, net.ReadUInt(7) do
		local e = { ent = net.ReadEntity(), tier = net.ReadUInt(2), state = net.ReadString(),
			faction = net.ReadString(), enemy = net.ReadEntity(), enemyVis = net.ReadBool(),
			hp = net.ReadUInt(16), fails = net.ReadUInt(8) }
		if net.ReadBool() then e.target = net.ReadVector() end
		npcs[i] = e
	end
	snap = { header = h, npcs = npcs, t = CurTime() }
end)

local function text(str, x, y, col)
	draw.SimpleTextOutlined(str, "DermaDefault", x, y, col, TEXT_ALIGN_CENTER, TEXT_ALIGN_BOTTOM, 1, color_black)
end

hook.Add("HUDPaint", "cb_overlay", function()
	if not snap then return end
	if CurTime() - snap.t > 2 then snap = nil return end
	local h = snap.header
	draw.SimpleTextOutlined(string.format("cb: %d NPCs (near %d, mid %d, asleep %d) | sched avg %.3f ms max %.3f ms | budget cuts %d",
		h.total, h.near, h.mid, h.asleep, h.ms, h.msMax, h.budgetHits), "DermaDefaultBold", 16, 16, color_white,
		TEXT_ALIGN_LEFT, TEXT_ALIGN_TOP, 1, color_black)
	for _, e in ipairs(snap.npcs) do
		local ent = e.ent
		if IsValid(ent) then
			local top = ent:GetPos() + Vector(0, 0, ent:OBBMaxs().z + 8)
			local sp = top:ToScreen()
			if sp.visible then
				local col = TIER_COL[e.tier] or color_white
				text(string.format("%s  %s  [%s]", TIER_NAME[e.tier] or "?", e.state, e.faction), sp.x, sp.y, col)
				text(string.format("hp %d  fails %d", e.hp, e.fails), sp.x, sp.y + 14, col)
			end
			-- Enemy: red line while visible, grey while only remembered.
			if IsValid(e.enemy) then
				local a, b = ent:WorldSpaceCenter():ToScreen(), e.enemy:WorldSpaceCenter():ToScreen()
				if a.visible and b.visible then
					if e.enemyVis then surface.SetDrawColor(255, 60, 60) else surface.SetDrawColor(140, 140, 140) end
					surface.DrawLine(a.x, a.y, b.x, b.y)
				end
			end
			if e.target then
				local a, b = ent:GetPos():ToScreen(), e.target:ToScreen()
				if a.visible and b.visible then
					surface.SetDrawColor(255, 160, 40)
					surface.DrawLine(a.x, a.y, b.x, b.y)
				end
			end
		end
	end
end)
