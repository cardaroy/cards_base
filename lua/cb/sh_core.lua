-- Shared core: registry, debug convar, logging.
CB.Active = CB.Active or {}   -- [ent] = true, server only in practice

CB.cv_max = CreateConVar("cb_max_npcs", "250", bit.bor(FCVAR_ARCHIVE, FCVAR_REPLICATED), "maximum cb NPCs alive at once", 0, 1000)
CB.cv_debug = CreateConVar("cb_debug", "0", FCVAR_REPLICATED, "vj_cards_base debug output (0/1/2)", 0, 2)

function CB.Log(fmt, ...)
	MsgC(Color(120, 200, 255), "[cb] ", color_white, string.format(fmt, ...), "\n")
end

function CB.Debug(level, fmt, ...)
	if CB.cv_debug:GetInt() >= level then CB.Log(fmt, ...) end
end

-- Sight: what blocks AI line of sight, plus windows and debris-content props, so "can see" agrees
-- with what stops a bullet (MASK_SHOT). With MASK_BLOCKLOS alone, NPCs saw through some prop walls
-- and then shot into them.
CB.MASK_SIGHT = bit.bor(MASK_BLOCKLOS, CONTENTS_WINDOW, CONTENTS_DEBRIS)

-- Per-tick counters the spikes read (traces, routes). Reset by the scheduler.
CB.Stats = CB.Stats or { traces = 0, routes = 0, tick = 0 }
