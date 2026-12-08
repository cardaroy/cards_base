-- Animation layer. Accepts VJ-style anim specs as an interface (own implementation):
--   number            activity (ACT_*)
--   "vjseq_<name>"    sequence by name
--   "vjges_<name>"    gesture from sequence name
--   "vjges_<number>"  gesture from activity
--   "<name>"          activity name if the model has it, else sequence name
--   { spec, ... }     random pick, then resolved as above
-- Resolve results are cached per model so repeated calls cost a table lookup.

local KIND_ACT, KIND_SEQ, KIND_GES_ACT, KIND_GES_SEQ = 1, 2, 3, 4
CB.ANIM_ACT, CB.ANIM_SEQ, CB.ANIM_GES_ACT, CB.ANIM_GES_SEQ = KIND_ACT, KIND_SEQ, KIND_GES_ACT, KIND_GES_SEQ

local cache = {} -- [model][spec] = { kind, id, seq } or false

local function resolveOne(ent, spec)
	local t = type(spec)
	if t == "number" then
		local seq = ent:SelectWeightedSequence(spec)
		if seq < 0 then return nil end
		return KIND_ACT, spec, seq
	end
	if t ~= "string" then return nil end

	local pre = spec:sub(1, 6)
	if pre == "vjseq_" then
		local seq = ent:LookupSequence(spec:sub(7))
		if seq < 0 then return nil end
		return KIND_SEQ, seq, seq
	elseif pre == "vjges_" then
		local rest = spec:sub(7)
		local act = tonumber(rest)
		if act then
			local seq = ent:SelectWeightedSequence(act)
			if seq < 0 then return nil end
			return KIND_GES_ACT, act, seq
		end
		local seq = ent:LookupSequence(rest)
		if seq < 0 then return nil end
		return KIND_GES_SEQ, seq, seq
	end

	-- Plain string: activity name first (model-private ACTs register on model load), then sequence.
	local act = util.GetActivityIDByName(spec)
	if act and act > 0 then
		local seq = ent:SelectWeightedSequence(act)
		if seq >= 0 then return KIND_ACT, act, seq end
	end
	local seq = ent:LookupSequence(spec)
	if seq < 0 then return nil end
	return KIND_SEQ, seq, seq
end

-- Returns kind, id, seq (seq is the concrete sequence for duration) or nil.
function CB.ResolveAnim(ent, spec)
	if type(spec) == "table" then
		if #spec == 0 then return nil end
		spec = spec[math.random(#spec)]
	end
	-- Activities can map to several weighted sequences: don't cache those, the pick should vary.
	if type(spec) == "number" then return resolveOne(ent, spec) end

	local mdl = ent:GetModel()
	local mc = cache[mdl]
	if not mc then mc = {} cache[mdl] = mc end
	local hit = mc[spec]
	if hit == nil then
		local k, id, seq = resolveOne(ent, spec)
		hit = k and { k, id, seq } or false
		mc[spec] = hit
	end
	if not hit then return nil end
	if hit[1] == KIND_ACT or hit[1] == KIND_GES_ACT then
		-- re-pick the weighted sequence for activities
		return hit[1], hit[2], ent:SelectWeightedSequence(hit[2])
	end
	return hit[1], hit[2], hit[3]
end

function CB.AnimDuration(ent, spec, rate)
	local k, _, seq = CB.ResolveAnim(ent, spec)
	if not k then return 0 end
	return ent:SequenceDuration(seq) / (rate or 1)
end

-- Gestures play on an overlay layer; returns the layer id or nil.
function CB.PlayGesture(ent, kind, id, rate)
	local layer
	if kind == KIND_GES_ACT or kind == KIND_ACT then
		layer = ent:AddGesture(id, true)
	else
		layer = ent:AddGestureSequence(id, true)
	end
	if layer and layer >= 0 then
		ent:SetLayerPriority(layer, 1)
		if rate then ent:SetLayerPlaybackRate(layer, rate) end
		return layer
	end
end

-- Lua schedule that holds a sequence until it ends. The task (ENT:TaskStart_CBPlaySeq /
-- ENT:Task_CBPlaySeq in npc_cb_base) reads its data from the NPC, since schedules are shared.

CB.SchedPlay = ai_schedule.New("cb_play")
CB.SchedPlay:AddTask("CBPlaySeq")

-- Player-model anim set (ACT_HL2MP_*), e.g. SW clones via glcwanims $includemodel and the
-- BX playermodel. Engine NPC activities are translated by hold type in ENT:TranslateActivity.
local function hl2mp(base, hold)
	if hold == "normal" then return _G["ACT_HL2MP_" .. base] end
	return _G["ACT_HL2MP_" .. base .. "_" .. hold:upper()]
end

local playerMaps = {}
function CB.PlayerActMap(hold)
	hold = hold or "ar2"
	if playerMaps[hold] then return playerMaps[hold] end
	local idle    = hl2mp("IDLE", hold)
	local walk    = hl2mp("WALK", hold)
	local run     = hl2mp("RUN", hold)
	local cidle   = hl2mp("IDLE_CROUCH", hold)
	local cwalk   = hl2mp("WALK_CROUCH", hold)
	local jump    = hl2mp("JUMP", hold)
	local m = { cb_idle = idle }
	local function set(k, v) if k and v then m[k] = v end end
	set(ACT_IDLE, idle)
	set(ACT_IDLE_ANGRY, idle)
	set(ACT_IDLE_RELAXED, idle)
	set(ACT_IDLE_STIMULATED, idle)
	set(ACT_IDLE_AIM_RELAXED, idle)
	set(ACT_IDLE_AIM_STIMULATED, idle)
	set(ACT_RANGE_ATTACK1, idle)
	set(ACT_WALK, walk)
	set(ACT_WALK_AIM, walk)
	set(ACT_WALK_RELAXED, walk)
	set(ACT_WALK_STIMULATED, walk)
	set(ACT_RUN, run)
	set(ACT_RUN_AIM, run)
	set(ACT_RUN_RELAXED, run)
	set(ACT_RUN_STIMULATED, run)
	set(ACT_CROUCHIDLE, cidle)
	set(ACT_COVER_LOW, cidle)
	set(ACT_RANGE_ATTACK1_LOW, cidle)
	set(ACT_WALK_CROUCH, cwalk)
	set(ACT_WALK_CROUCH_AIM, cwalk)
	set(ACT_RUN_CROUCH, cwalk)
	set(ACT_RUN_CROUCH_AIM, cwalk)
	set(ACT_JUMP, jump)
	set(ACT_GLIDE, jump)
	set(ACT_LAND, idle)
	set(ACT_GESTURE_RANGE_ATTACK1, hl2mp("GESTURE_RANGE_ATTACK", hold))
	set(ACT_GESTURE_RELOAD, hl2mp("GESTURE_RELOAD", hold))
	playerMaps[hold] = m
	return m
end
