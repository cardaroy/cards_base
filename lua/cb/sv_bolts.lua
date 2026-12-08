-- Moving blaster bolts (Phase 4): weapons with Bolt = true (cb/sh_weapons.lua) fire a bolt that
-- flies at BoltSpeed and does its damage where it lands, so a player can step out of the way.
--
-- No entity per bolt: a bolt is a pooled table here, moved by the scheduler's Think with one
-- MASK_SHOT trace per bolt per tick along the step it moves. When the step hits an entity, the
-- damage goes through a 24-unit FireBullets from the shooter at the impact point, so hit groups,
-- armour, flinches and player damage hooks work as for instant shots. Clients draw the bolt
-- themselves from the one cb_shot message sent at the shot (effects/cb_bolt traces its own path,
-- so it stops where it hits too); nothing else is networked.

local cv_max = CreateConVar("cb_bolt_max", "256", FCVAR_ARCHIVE, "max cb blaster bolts in flight; past it, bolt weapons hit instantly", 16, 4096)

CB.Bolts = CB.Bolts or {}
local live = CB.Bolts
local pool = {}

local tr, out = { mask = MASK_SHOT }, {}
tr.output = out
local vEnd, vSrc = Vector(), Vector()
local NO_FX = { effects = false, damage = true }
local bullet = { Num = 1, Force = 1, Tracer = 0, HullSize = 0, Spread = Vector(0, 0, 0), AmmoType = "", Distance = 24 }
bullet.Callback = function() return NO_FX end -- the client's bolt draws the impact

local function count(k, n)
	local s = CB.Stats
	s[k] = (s[k] or 0) + (n or 1)
end

-- Room for one more bolt? (Checked before the shot's effect is sent.)
function CB.BoltRoom()
	return #live < cv_max:GetInt()
end

-- att = shooter, w = weapon def, src/dir = muzzle and unit direction (copied), dmg = damage on
-- arrival, maxDist = how far it can fly.
function CB.FireBolt(att, w, src, dir, dmg, maxDist)
	local b = pool[#pool]
	if b then pool[#pool] = nil else b = { pos = Vector(), dir = Vector() } end
	b.pos:Set(src)
	b.dir:Set(dir)
	b.att, b.w, b.dmg = att, w, dmg
	b.left = maxDist
	b.speed = w.BoltSpeed
	live[#live + 1] = b
	count("bolts")
	local n = #live
	if n > (CB.Stats.boltsMax or 0) then CB.Stats.boltsMax = n end
end

local function hit(b, ent, pos)
	local att, w = b.att, b.w
	-- An ally in the way stops the bolt but takes nothing (cb_friendly_fire off): skip the
	-- damage call and every hook it would run.
	if IsValid(att) and not GetConVar("cb_friendly_fire"):GetBool() and CB.Friendly(att.cb_faction, CB.FactionOf(ent)) then
		count("boltAlly")
		return
	end
	count("boltHits")
	if not (ent:IsPlayer() or ent:IsNPC() or ent:IsNextBot()) then count("boltProps") end
	if IsValid(att) then
		vSrc:Set(b.dir)
		vSrc:Mul(-12)
		vSrc:Add(pos)
		bullet.Attacker = att
		bullet.Src = vSrc
		bullet.Dir = b.dir
		bullet.Damage = b.dmg
		bullet.IgnoreEntity = att
		att:FireBullets(bullet)
		bullet.Attacker, bullet.IgnoreEntity = nil, nil
	else
		-- The shooter died while the bolt was in flight: plain damage, no hit group.
		local d = DamageInfo()
		d:SetDamage(b.dmg)
		d:SetDamageType(w.DamageType)
		d:SetAttacker(game.GetWorld())
		d:SetInflictor(game.GetWorld())
		d:SetDamagePosition(pos)
		d:SetDamageForce(b.dir * 100)
		ent:TakeDamageInfo(d)
	end
end

local lastT
-- Called by the scheduler's Think every tick, even with no cb NPC alive (bolts outlive their
-- shooter).
function CB.BoltsThink(now)
	local dt = lastT and math.min(now - lastT, 0.25) or engine.TickInterval()
	lastT = now
	local n = #live
	if n == 0 or dt <= 0 then return end
	local traces, hitT = 0, 0
	local i = 1
	while i <= n do
		local b = live[i]
		local step = b.speed * dt
		local final = step >= b.left
		if final then step = b.left end
		vEnd:Set(b.dir)
		vEnd:Mul(step)
		vEnd:Add(b.pos)
		tr.start, tr.endpos = b.pos, vEnd
		tr.filter = IsValid(b.att) and b.att or nil
		util.TraceLine(tr)
		traces = traces + 1
		local done = final
		if out.Hit then
			local e = out.Entity
			if IsValid(e) then
				local t = SysTime()
				local cls = e:GetClass()
				hit(b, e, out.HitPos)
				t = SysTime() - t
				hitT = hitT + t
				local s = CB.Stats
				if t * 1000 > (s.boltHitOneMax or 0) then
					s.boltHitOneMax = t * 1000
					s.boltHitOne = cls .. ((not IsValid(e) or (e.Health and e:Health() <= 0 and e:GetMaxHealth() > 0)) and " (killed or broken)" or "")
				end
			end
			done = true
		end
		if done then
			b.att, b.w = nil, nil
			pool[#pool + 1] = b
			live[i] = live[n]
			live[n] = nil
			n = n - 1
		else
			b.pos:Set(vEnd)
			b.left = b.left - step
			i = i + 1
		end
	end
	count("boltTraces", traces)
	-- Time spent applying hits this tick (damage hooks, deaths); the rest of the tick is traces.
	if hitT * 1000 > (CB.Stats.boltHitMsMax or 0) then CB.Stats.boltHitMsMax = hitT * 1000 end
end

-- Map cleanup removes everything the bolts could hit; drop them too.
hook.Add("PostCleanupMap", "cb_bolts", function()
	for k in pairs(live) do live[k] = nil end
end)
