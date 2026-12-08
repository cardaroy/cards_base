-- Local movement: trace-picked spots near the NPC. Spots found by probe() are reachable in a
-- straight line (hull trace + floor checks), so the direct mover can walk them without an
-- engine route. Engine routes (TASK_GET_PATH_TO_LASTPOSITION) are the fallback when the line
-- toward a goal is blocked; they work without a node graph for short hops.

CB.SchedRun = ai_schedule.New("cb_run")
CB.SchedRun:EngTask("TASK_GET_PATH_TO_LASTPOSITION", 0)
CB.SchedRun:EngTask("TASK_RUN_PATH", 0)
CB.SchedRun:EngTask("TASK_WAIT_FOR_MOVEMENT", 0)

CB.SchedWalk = ai_schedule.New("cb_walk")
CB.SchedWalk:EngTask("TASK_GET_PATH_TO_LASTPOSITION", 0)
CB.SchedWalk:EngTask("TASK_WALK_PATH", 0)
CB.SchedWalk:EngTask("TASK_WAIT_FOR_MOVEMENT", 0)

-- Direct move: no engine route; ENT:OverrideMove steps along a pre-traced straight line.
CB.SchedDirect = ai_schedule.New("cb_direct")
CB.SchedDirect:AddTask("CBDirect")

local MASK = MASK_NPCSOLID
local tr, trd, trl = {}, {}, {}
local trOut, trdOut, trlOut = {}, {}, {}
tr.output = trOut
trd.output = trdOut
trd.mask = MASK_NPCSOLID -- props count as floor: some maps are built from props
-- ...but NPCs, players and nextbots don't: a crowd's heads read as ledges and magnaguards
-- leapt onto each other. (MASK_NPCSOLID_BRUSHONLY also drops physics props: no leaps at all.)
local function isCreature(ent)
	return ent:IsValid() and (ent:IsNPC() or ent:IsPlayer() or ent:IsNextBot())
end
trl.output = trlOut
trl.mask = CB.MASK_SIGHT
-- Reused vectors: no per-candidate Vector/Angle garbage.
local vStart, vEnd, vUp, vDown, vA, vB = Vector(), Vector(), Vector(), Vector(), Vector(), Vector()
local rad, cos, sin, atan2, deg, sqrt = math.rad, math.cos, math.sin, math.atan2, math.deg, math.sqrt
local STEP = 18 -- engine NPC step height

local function stats(n) CB.Stats.traces = CB.Stats.traces + n end

-- Floor height near (x, y) within [zRef - down, zRef + 20]; nil when no usable floor.
local function floorAt(npc, x, y, zRef, down)
	vUp:SetUnpacked(x, y, zRef + 20)
	vDown:SetUnpacked(x, y, zRef - down)
	trd.start, trd.endpos, trd.filter = vUp, vDown, npc
	util.TraceLine(trd)
	if trdOut.Hit and not trdOut.StartSolid and not isCreature(trdOut.Entity) then return trdOut.HitPos.z end
end

-- Probe a straight line from the NPC along (fx, fy) for up to `want` units.
-- Returns x, y, z of a reachable end point (at least minLen along), plus traces used; nil if
-- the line is blocked before minLen or the floor drops/rises more than allowed.
-- Height tolerance grows with distance (slopes, ramps): STEP + slope * distance.
local function probe(npc, px, py, pz, fx, fy, want, minLen, slope, budget)
	local mins, maxs = npc:GetCollisionBounds()
	tr.mins, tr.maxs, tr.mask, tr.filter = mins, maxs, MASK, npc
	vStart:SetUnpacked(px, py, pz + 20)
	vEnd:SetUnpacked(px + fx * want, py + fy * want, pz + 20)
	tr.start, tr.endpos = vStart, vEnd
	util.TraceHull(tr)
	local used = 1
	local len = want * trOut.Fraction - 16
	if len < minLen or budget < 3 then return nil, nil, nil, used end
	local ex, ey = px + fx * len, py + fy * len
	local ez = floorAt(npc, ex, ey, pz, 96 + slope * len)
	used = used + 1
	if not ez or math.abs(ez - pz) > STEP + slope * len then return nil, nil, nil, used end
	-- midpoint: catches gaps and seams between props
	local mz = floorAt(npc, px + fx * len * 0.5, py + fy * len * 0.5, pz, 40 + slope * len * 0.5)
	used = used + 1
	if not mz or math.abs(mz - pz) > STEP + slope * len * 0.5 then return nil, nil, nil, used end
	return ex, ey, ez, used
end

-- Direction yaw offsets relative to the facing yaw: sides first, then diagonals, then back.
local OFFSETS = { 90, -90, 45, -45, 135, -135, 180, 0 }

-- Pick a reachable spot minDist..maxDist away (dodges). Returns a new Vector or nil.
-- maxTraces caps the cost (each candidate = 1 hull trace + up to 2 floor traces).
function CB.PickLocalSpot(npc, minDist, maxDist, maxTraces, faceYaw)
	local pos = npc:GetPos()
	local px, py, pz = pos.x, pos.y, pos.z
	local yaw = faceYaw or npc:GetAngles().y
	local bx, by, bz, bestLen = nil, nil, nil, 0
	local used, flip = 0, math.random(0, 1) == 1 -- alternate which side is tried first
	for i = 1, #OFFSETS do
		if used >= maxTraces then break end
		local idx = i
		if i <= 2 and flip then idx = 3 - i end
		local a = rad(yaw + OFFSETS[idx])
		local fx, fy = cos(a), sin(a)
		local ex, ey, ez, u = probe(npc, px, py, pz, fx, fy, math.Rand(minDist, maxDist), minDist, 0, maxTraces - used)
		used = used + u
		if ex then
			if i <= 2 then stats(used) return Vector(ex, ey, ez) end -- first good side spot
			local dx, dy = ex - px, ey - py
			local len = dx * dx + dy * dy
			if len > bestLen then bx, by, bz, bestLen = ex, ey, ez, len end
		end
	end
	stats(used)
	if bx then return Vector(bx, by, bz) end
end

-- Pick a reachable spot along a bearing (degrees, world yaw), trying offsets around it in
-- order. `want` = distance wanted; accepts anything >= minLen. Returns Vector or nil.
-- Used for chase (toward), retreat (away), flank (sideways), investigate.
function CB.PickAlong(npc, bearing, offsets, want, minLen, maxTraces)
	local pos = npc:GetPos()
	local px, py, pz = pos.x, pos.y, pos.z
	local used = 0
	for i = 1, #offsets do
		if used >= maxTraces then break end
		local a = rad(bearing + offsets[i])
		local ex, ey, ez, u = probe(npc, px, py, pz, cos(a), sin(a), want, minLen, 0.25, maxTraces - used)
		used = used + u
		if ex then stats(used) return Vector(ex, ey, ez) end
	end
	stats(used)
end

function CB.Bearing(from, to) return deg(atan2(to.y - from.y, to.x - from.x)) end

-- Is `pos` hidden from `threat`'s eyes, at height h above it (default 48, chest)? One LOS trace.
function CB.HiddenFrom(pos, threat, h)
	local eye = threat:IsPlayer() and threat:EyePos() or threat:WorldSpaceCenter()
	vA:Set(eye)
	vB:SetUnpacked(pos.x, pos.y, pos.z + (h or 48))
	trl.start, trl.endpos, trl.filter = vA, vB, threat
	util.TraceLine(trl)
	stats(1)
	return trlOut.Hit
end

-- Cover: a reachable spot hidden from `threat` at height h (default 48, standing chest;
-- crouching units pass a lower one so crates count). Returns spot, how ("prop"/"ray"), and a
-- summary of what was tried (for cb_debug).
--
-- 1. Props near the unit (crates, containers, physboxes) big enough to hide behind, nearest
--    first: the spot just behind each, opposite the threat, then 35 degrees round either side.
--    Reached by a straight walk from the unit (probe), so it's walkable.
-- 2. Rays (brush walls, static props, which FindInSphere can't see): each direction runs to the
--    first thing in the way and stops just short of it; only directions that met something
--    are checked for sight. Toward the threat and to the sides first.
local COVER_OFFSETS = { 180, 150, -150, 120, -120, 90, -90, 60, -60 } -- from "away from threat"
local PROP_OFFS = { 0, 40, -40, 80, -80 } -- round the prop from "straight behind it"
local COVER_CLASSES = { prop_physics = true, prop_physics_multiplayer = true, prop_physics_override = true,
	prop_dynamic = true, prop_dynamic_override = true, func_physbox = true }
local props = {}

-- Props that can hide a unit standing (or crouching) at floor height pz: world bounds (so a
-- rotated or tipped prop measures right), resting near our level, top at least h + 8 above our
-- floor, 24+ units wide. Nearest first.
local function coverProps(pos, maxDist, h)
	local n = 0
	local pz = pos.z
	for _, e in ipairs(ents.FindInSphere(pos, maxDist)) do
		if COVER_CLASSES[e:GetClass()] then
			local mn, mx = e:WorldSpaceAABB()
			local sx, sy = mx.x - mn.x, mx.y - mn.y
			if mx.z >= pz + h + 8 and mn.z <= pz + 24 and math.max(sx, sy) >= 24 then
				n = n + 1
				props[n] = props[n] or {}
				local p = props[n]
				p.x, p.y = (mn.x + mx.x) * 0.5, (mn.y + mx.y) * 0.5
				p.r = 0.5 * math.max(sx, sy) -- AABB half-width: the spot sits just past the box
				p.d = (p.x - pos.x) ^ 2 + (p.y - pos.y) ^ 2
			end
		end
	end
	for i = n + 1, #props do props[i] = nil end
	table.sort(props, function(a, b) return a.d < b.d end)
	return n
end

-- Walk from (px, py, pz) to (sx, sy): straight, or round the prop's side (either side, nearer to
-- us first). Returns ex, ey, ez, via (Vector or nil), traces used; nil when neither works.
local function reachSpot(npc, px, py, pz, sx, sy, p, budget)
	local dx, dy = sx - px, sy - py
	local d = sqrt(dx * dx + dy * dy)
	if d < 24 then return px, py, pz, nil, 0 end -- already there
	local ex, ey, ez, used = probe(npc, px, py, pz, dx / d, dy / d, d + 16, d - 24, 0.25, budget)
	if ex then return ex, ey, ez, nil, used end
	-- Side points: off the prop, perpendicular to our line to the spot.
	local nx, ny = -dy / d, dx / d
	local first = (nx * (px - p.x) + ny * (py - p.y)) >= 0 and 1 or -1
	for _, sgn in ipairs({ first, -first }) do
		if used + 6 > budget then break end
		local vx, vy = p.x + nx * sgn * (p.r + 30), p.y + ny * sgn * (p.r + 30)
		local wx, wy = vx - px, vy - py
		local wd = sqrt(wx * wx + wy * wy)
		if wd > 24 then
			local ax, ay, az, u = probe(npc, px, py, pz, wx / wd, wy / wd, wd + 16, wd - 24, 0.25, budget - used)
			used = used + u
			if ax then
				local tx, ty = sx - ax, sy - ay
				local td = sqrt(tx * tx + ty * ty)
				if td < 24 then return ax, ay, az, nil, used end
				local bx, by, bz, u2 = probe(npc, ax, ay, az, tx / td, ty / td, td + 16, td - 24, 0.25, budget - used)
				used = used + u2
				if bx then return bx, by, bz, Vector(ax, ay, az), used end
			end
		end
	end
	return nil, nil, nil, nil, used
end

function CB.FindCover(npc, threat, minDist, maxDist, maxTraces, h)
	h = h or 48
	local pos = npc:GetPos()
	local tp = threat:GetPos()
	local px, py, pz = pos.x, pos.y, pos.z
	local used = 0
	local nProps, tried, blocked, seen = coverProps(pos, maxDist, h), 0, 0, 0
	local vSpot = Vector()

	-- 1. behind props: sight first (1 trace), walking only for spots that hide
	for i = 1, nProps do
		local p = props[i]
		local ax, ay = p.x - tp.x, p.y - tp.y
		if ax * ax + ay * ay > 1 then
			local base = deg(atan2(ay, ax))
			for k = 1, #PROP_OFFS do
				if used + 2 > maxTraces then break end
				local a = rad(base + PROP_OFFS[k])
				local sx, sy = p.x + cos(a) * (p.r + 28), p.y + sin(a) * (p.r + 28)
				tried = tried + 1
				vSpot:SetUnpacked(sx, sy, pz)
				used = used + 1 -- HiddenFrom counts itself in CB.Stats
				if not CB.HiddenFrom(vSpot, threat, h) then
					seen = seen + 1
				else
					local ex, ey, ez, via, u = reachSpot(npc, px, py, pz, sx, sy, p, maxTraces - used)
					used = used + u
					stats(u)
					if ex then
						return Vector(ex, ey, ez), via and "prop (round the side)" or "prop", "", via
					end
					blocked = blocked + 1
				end
			end
		end
		if used + 2 > maxTraces then break end
	end

	-- 2. rays
	local away = CB.Bearing(tp, pos)
	local flip = math.random(0, 1) == 1 -- vary left/right preference
	local rays, open = 0, 0
	for i = 1, #COVER_OFFSETS do
		if used + 2 > maxTraces then break end
		local off = COVER_OFFSETS[i]
		if flip then off = -off end
		local a = rad(away + off)
		local ex, ey, ez, u = probe(npc, px, py, pz, cos(a), sin(a), maxDist, minDist, 0.25, maxTraces - used)
		used = used + u
		stats(u)
		rays = rays + 1
		if ex and trOut.Hit then -- trOut: probe's hull trace (its floor checks use their own)
			used = used + 1 -- HiddenFrom counts itself in CB.Stats
			local spot = Vector(ex, ey, ez)
			if CB.HiddenFrom(spot, threat, h) then return spot, "ray", "" end
		elseif ex then
			open = open + 1
		end
	end
	return nil, nil, string.format("%d props near, %d spots tried (%d not walkable, %d still seen), %d rays (%d open), %d traces",
		nProps, tried, blocked, seen, rays, open, used)
end

-- Entity directly ahead of the NPC within `dist` along (fx, fy), for pushing props.
function CB.BlockerAhead(npc, fx, fy, dist)
	local pos = npc:GetPos()
	local mins, maxs = npc:GetCollisionBounds()
	tr.mins, tr.maxs, tr.mask, tr.filter = mins, maxs, MASK, npc
	vStart:SetUnpacked(pos.x, pos.y, pos.z + 20)
	vEnd:SetUnpacked(pos.x + fx * dist, pos.y + fy * dist, pos.z + 20)
	tr.start, tr.endpos = vStart, vEnd
	util.TraceHull(tr)
	stats(1)
	return trOut.Hit and trOut.Entity or nil
end

---------------------------------------------------------------------------
-- Leaps (Phase 3 batch 2): a landing walking can't reach along a bearing, either a ledge up to
-- maxUp above the NPC or floor on the far side of a gap, with a clear jump arc. Only tried after
-- the straight-line pick toward a goal failed, so it costs nothing in open ground.
---------------------------------------------------------------------------
CB.SchedLeap = ai_schedule.New("cb_leap")
CB.SchedLeap:AddTask("CBLeap")

local LEAP_OFFS = { 0, 20, -20 }
local LEAP_SAMPLE = 48   -- spacing of floor samples along the bearing
local LEAP_DROP = 240    -- deepest drop accepted on the far side of a gap
local LEAP_CLEAR = 40    -- arc apex above the higher of start and landing

-- Floor below (x, y) searching down from zTop: z, false when the start is inside solid (a wall
-- taller than the leap), nil when there's no floor within `down`; nil, true when someone (NPC,
-- player, nextbot) stands there: occupied, neither a landing nor a gap.
local function floorScan(npc, x, y, zTop, down)
	vUp:SetUnpacked(x, y, zTop)
	vDown:SetUnpacked(x, y, zTop - down)
	trd.start, trd.endpos, trd.filter = vUp, vDown, npc
	util.TraceLine(trd)
	if trdOut.StartSolid then return false end
	if trdOut.Hit and isCreature(trdOut.Entity) then return nil, true end
	if trdOut.Hit then return trdOut.HitPos.z end
end

-- Hull path up, across, down (a box around the real arc, so a clear box means a clear arc).
local function arcClear(npc, px, py, pz, x, y, z, apex)
	local mins, maxs = npc:GetCollisionBounds()
	tr.mins, tr.maxs, tr.mask, tr.filter = mins, maxs, MASK, npc
	tr.start, tr.endpos = vStart, vEnd
	vStart:SetUnpacked(px, py, pz + 4) vEnd:SetUnpacked(px, py, apex)
	util.TraceHull(tr)
	if trOut.Hit then return false, 1 end
	vStart:SetUnpacked(px, py, apex) vEnd:SetUnpacked(x, y, apex)
	util.TraceHull(tr)
	if trOut.Hit then return false, 2 end
	vStart:SetUnpacked(x, y, apex) vEnd:SetUnpacked(x, y, z + 4)
	util.TraceHull(tr)
	return not trOut.Hit, 3
end

-- Returns a landing Vector or nil. maxTraces caps the cost (floor samples + 3 arc traces).
-- goalZ (optional): when the goal is 40+ below, lower floor down to 2 x maxUp is a landing too
-- (drop to a lower ledge), as long as it isn't more than 64 below the goal (a pit stays a gap).
function CB.FindLeap(npc, bearing, maxUp, maxDist, maxTraces, goalZ)
	local pos = npc:GetPos()
	local px, py, pz = pos.x, pos.y, pos.z
	local zTop = pz + maxUp + 20
	local dropOK = goalZ ~= nil and goalZ < pz - 40
	local down = maxUp + 20 + (dropOK and math.max(LEAP_DROP, maxUp * 2) or LEAP_DROP)
	local used = 0
	for o = 1, #LEAP_OFFS do
		if used + 4 > maxTraces then break end
		local a = rad(bearing + LEAP_OFFS[o])
		local fx, fy = cos(a), sin(a)
		local gap = false
		local L = LEAP_SAMPLE
		while L <= maxDist and used + 4 <= maxTraces do
			local z, occupied = floorScan(npc, px + fx * L, py + fy * L, zTop, down)
			used = used + 1
			if z == false then break end -- wall taller than we can leap
			local low = z ~= nil and z < pz - STEP * 2
			local dropLand = low and dropOK and z >= goalZ - 64
			if occupied then
				-- someone stands here (often the enemy on its ledge): look past them
			elseif (z == nil or low) and not dropLand then
				gap = true -- no floor, or a drop: keep looking for the far side
			elseif dropLand or z - pz > STEP or gap then
				-- Land well past the edge (a hull's width or more) when the floor there is the
				-- same height: a landing at the lip slides back off.
				-- Edge the arc must clear: this sample (the change is somewhere before it), at the
				-- higher of the two levels (drop: our own ledge's lip).
				local edgeL, edgeTop = L, dropLand and pz or math.max(z, pz)
				local lz = floorScan(npc, px + fx * (L + 40), py + fy * (L + 40), zTop, down)
				used = used + 1
				if lz and math.abs(lz - z) <= STEP then L, z = L + 40, lz end
				local x, y = px + fx * L, py + fy * L
				local ok, u = arcClear(npc, px, py, pz, x, y, z, math.max(pz, z) + LEAP_CLEAR)
				used = used + u
				if ok then stats(used) return Vector(x, y, z), edgeL, edgeTop end
				break -- arc blocked on this bearing
			end
			L = L + LEAP_SAMPLE
		end
	end
	stats(used)
end

---------------------------------------------------------------------------
-- Ground: MOVETYPE_STEP only applies gravity while FL_ONGROUND is clear, and nothing clears it
-- for an NPC standing idle (no navigator movement): physgunned up or with its floor removed,
-- it hangs in the air. CB.CheckGround clears the flag when there's no floor under the hull.
---------------------------------------------------------------------------
function CB.CheckGround(npc)
	if not npc:IsOnGround() then return end
	local pos = npc:GetPos()
	local mins, maxs = npc:GetCollisionBounds()
	tr.mins, tr.maxs, tr.mask, tr.filter = mins, maxs, MASK, npc
	vStart:SetUnpacked(pos.x, pos.y, pos.z + 2)
	vEnd:SetUnpacked(pos.x, pos.y, pos.z - 6)
	tr.start, tr.endpos = vStart, vEnd
	util.TraceHull(tr)
	stats(1)
	if not trOut.Hit and not trOut.StartSolid then
		npc:SetGroundEntity(NULL)
		return true
	end
end

hook.Add("PhysgunDrop", "cb_ground", function(_, ent)
	if IsValid(ent) and ent.CB_Tick then
		ent:SetGroundEntity(NULL) -- fall from wherever it was dropped
		ent:CB_Wake()
		ent.cb_tickWork = true
	end
end)

-- Climb / drop to an enemy on another level: try landings right beside it first (56 units out,
-- on our side, then 45 and 90 degrees round), level with its feet. 1 floor + 3 arc traces each.
local NEAR_OFFS = { 0, 45, -45, 90, -90 }
function CB.FindLeapNear(npc, ep, maxUp, maxDist, maxTraces)
	local pos = npc:GetPos()
	local px, py, pz = pos.x, pos.y, pos.z
	local back = deg(atan2(py - ep.y, px - ep.x))
	local used = 0
	for i = 1, #NEAR_OFFS do
		if used + 4 > maxTraces then break end
		local a = rad(back + NEAR_OFFS[i])
		local x, y = ep.x + cos(a) * 56, ep.y + sin(a) * 56
		local dx, dy = x - px, y - py
		if dx * dx + dy * dy <= maxDist * maxDist then
			local z = floorScan(npc, x, y, ep.z + 40, 104)
			used = used + 1
			if z and math.abs(z - ep.z) <= 24 and z - pz <= maxUp and pz - z <= maxUp * 2 then
				local ok, u = arcClear(npc, px, py, pz, x, y, z, math.max(pz, z) + LEAP_CLEAR)
				used = used + u
				if ok then
					-- Find the ledge edge on the way (a landing beside the enemy can be well
					-- past it): first sample whose floor left our level, up to 8 samples.
					local D = sqrt(dx * dx + dy * dy)
					local ux, uy = dx / D, dy / D
					local hi = math.max(pz, z)
					local edgeL, climb = D - 40, z > pz
					local s = 48
					while s < D - 24 and s <= 384 do
						local fz, occ = floorScan(npc, px + ux * s, py + uy * s, hi + 40, hi - math.min(pz, z) + 80)
						used = used + 1
						if not occ then
							if climb then
								if fz == false or (fz and fz > pz + STEP * 2) then edgeL = s break end
							elseif fz == nil or (fz and fz < pz - STEP * 2) then
								edgeL = s break
							end
						end
						s = s + 48
					end
					stats(used)
					return Vector(x, y, z), edgeL, hi
				end
			end
		end
	end
	stats(used)
end
