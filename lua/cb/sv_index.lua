-- Shared combatant index: one flat list of every live combatant (players, cb NPCs, Stoneman
-- droids, LVS vehicles with a faction) bucketed into a 2D grid, rebuilt every
-- cb_index_interval by the scheduler. Every cb NPC queries this instead of ents.FindInSphere.
--
-- Allocation-free after warm-up: flat parallel arrays, and grid cells are reused arrays with a
-- count (cell tables for map areas that empty out stay allocated, bounded by map size).

local cv_interval = CreateConVar("cb_index_interval", "0.25", FCVAR_ARCHIVE, "seconds between combatant index rebuilds", 0.05, 2)

local CELL = 2048 -- sight ranges are up to ~8000: keep a query at <= ~10x10 cells
local OFFSET = 32768 -- map coordinates are within +-32768

local I = CB.Index or {}
CB.Index = I
I.ent, I.fac, I.x, I.y, I.z = I.ent or {}, I.fac or {}, I.x or {}, I.y or {}, I.z or {}
I.n = I.n or 0
I.cells = I.cells or {}   -- key -> { n = count, [1..n] = index into the flat arrays }
I.used = I.used or {}     -- cell tables filled by the current build, to reset next time
I.nextBuild = 0

local floor = math.floor
local function cellKey(cx, cy) return (cx + OFFSET) * 65536 + (cy + OFFSET) end

local function add(ent, fac, used)
	local n = I.n + 1
	I.n = n
	local p = ent:GetPos()
	local x, y, z = p.x, p.y, p.z
	I.ent[n], I.fac[n], I.x[n], I.y[n], I.z[n] = ent, fac, x, y, z
	local key = cellKey(floor(x / CELL), floor(y / CELL))
	local c = I.cells[key]
	if not c then c = { n = 0 } I.cells[key] = c end
	if c.n == 0 then used[#used + 1] = c end
	c.n = c.n + 1
	c[c.n] = n
end

function CB.IndexRebuild(now)
	if now < I.nextBuild then return false end
	I.nextBuild = now + cv_interval:GetFloat()
	local t0 = SysTime()

	local used = I.used
	for i = 1, #used do used[i].n = 0 used[i] = nil end
	local oldN = I.n
	I.n = 0

	local FactionOf = CB.FactionOf
	local tA = SysTime()
	for _, ply in player.Iterator() do
		if ply:Alive() and not ply:IsFlagSet(FL_NOTARGET) then add(ply, FactionOf(ply), used) end
	end
	local tB = SysTime()
	for _, npc in ipairs(CB.List) do
		if npc:IsValid() and not npc.cb_dead and npc.cb_faction then add(npc, npc.cb_faction, used) end
	end
	local tC = SysTime()
	local droids = GG_STONEMAN_DROID_ARR
	if droids then
		for i = 1, #droids do
			local d = droids[i]
			if IsValid(d) and d._Dead ~= true and d:Health() > 0 then add(d, FactionOf(d), used) end
		end
	end
	local tD = SysTime()
	if LVS and LVS.GetVehicles then
		for _, veh in pairs(LVS:GetVehicles()) do
			if IsValid(veh) and (not veh.GetHP or veh:GetHP() > 0) then
				local f = FactionOf(veh)
				if f then add(veh, f, used) end
			end
		end
	end

	for i = I.n + 1, oldN do I.ent[i] = nil end -- drop references past the new end
	local st = CB.Stats
	local t1 = SysTime()
	st.indexN = I.n
	st.indexMs = (t1 - t0) * 1000
	-- Slow rebuild: keep where the time went (cb_spike_stats). Mostly expected to be a GC step.
	if st.indexMs > 1 and st.indexMs > (st.indexSlowMs or 0) then
		st.indexSlowMs = st.indexMs
		st.indexSlow = string.format("%.2f ms: reset %.2f / players %.2f / cb %.2f / droids %.2f / lvs %.2f (Lua mem %d KB)",
			st.indexMs, (tA - t0) * 1000, (tB - tA) * 1000, (tC - tB) * 1000, (tD - tC) * 1000, (t1 - tD) * 1000,
			collectgarbage("count"))
	end
	return true
end

-- Fill `out` (reused array) with indices of combatants within `radius` of (x, y, z), and return
-- the count. Callers read CB.Index.ent/fac/x/y/z[idx]. Entities can be invalid by the time
-- they're read (index is up to cb_index_interval old): IsValid before use.
function CB.IndexQuery(x, y, z, radius, out)
	local n = 0
	local r2 = radius * radius
	local cx0, cx1 = floor((x - radius) / CELL), floor((x + radius) / CELL)
	local cy0, cy1 = floor((y - radius) / CELL), floor((y + radius) / CELL)
	local cells, ix, iy, iz = I.cells, I.x, I.y, I.z
	for cx = cx0, cx1 do
		for cy = cy0, cy1 do
			local c = cells[cellKey(cx, cy)]
			if c and c.n > 0 then
				for k = 1, c.n do
					local i = c[k]
					local dx, dy, dz = ix[i] - x, iy[i] - y, iz[i] - z
					if dx * dx + dy * dy + dz * dz <= r2 then
						n = n + 1
						out[n] = i
					end
				end
			end
		end
	end
	for k = n + 1, #out do out[k] = nil end
	return n
end
