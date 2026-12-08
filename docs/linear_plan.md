# vj_cards_base — Linear project plan

Paste-ready content for a Linear project: project fields, then one section per milestone with its
issues. Each issue line is `Title` followed by its description and done-when. Suggested status
and priority are in brackets.

Source of truth until migrated: Claude Doc roadmap https://claude.ai/artifact/4iJFU9ATaz1MdeWe4WGq6j
(status 2026-12-07).

---

## Project

**Name:** vj_cards_base

**Summary (one line):** Lightweight, clean-room NPC base for agile units on an 80-player GMod server.

**Description:**

vj_cards_base (cb) is a new NPC base for agile units that fight around the map: Magnaguards, BX
droids and humanoids. It's built for an 80-player Star Wars RP server. It buys movement and
behaviour quality per NPC, not NPC count: a few dozen units that run, take cover, dodge and leap,
at a cost the server barely notices.

Ground rules:
- Clean room. The VJ licence forbids copying, so only VJ-compatible interfaces are kept
  (anim specs, PlayAnim argument order, VJ_NPC_Class). No VJ code.
- Engine "ai" entities with Lua schedules; one global Think scheduler with time, trace and route
  budgets; far NPCs sleep at engine level.
- Works on every map, including maps built mostly from props and maps with no node graph. No
  long-range pathfinding in this project (a separate system will come later).
- Staff tools gated by gmodadminsuite OpenPermissions (spawn / command / debug), trial moderator
  and up. Cap 250 NPCs (cb_max_npcs).

Goals: 24 active NPCs on an 80-player server with no measurable tick loss; almost no client cost;
units defined mostly as data; fit with Stoneman droids, droidgrid, LVS, ArcCW, Droid Popper, RDV
XP, SAM.

Non-goals: replacing Stoneman droids for mass infantry or LVS for vehicles; matching VJ feature
for feature; supporting VJ Base addons.

**Suggested labels:** `runtime`, `animation`, `movement`, `perception`, `combat`, `client`,
`units`, `integration`, `perf`, `test`, `decision`, `bug`

---

## Milestone 0: Groundwork and spikes  [Done, closed 2026-12-05]

Done when: the four spikes pass and a stress test holds 16 tick at 96 NPCs. Met.

- **Spike A: local moves without a node graph** [Done] `movement` `test`
  Engine path tasks on a map with no node graph; goto and dodge work.
- **Spike B: native-model activities and animation-event inputs (Magnaguard)** [Done] `animation` `test`
  Private activities and event-1100 inputs play correctly.
- **Spike C: player-model animation set** [Done] `animation` `test`
  ACT_HL2MP_* translation and move_x/move_y leg blending; strafing legs confirmed.
- **Spike D: engine sleep for far NPCs** [Done] `runtime` `perf` `test`
  sleepstate 3 stops RunAI entirely (0 calls while asleep); wakes on approach and damage.
- **Stress test 24 / 48 / 96 NPCs** [Done] `perf` `test`
  Holds 16 tick at 96. Garbage cut from 5.7 to 2.35 KB per tick.

## Milestone 1: Core runtime  [Done, closed 2026-12-07]

Done when: 48 NPCs (asleep and active) run within budget with no Lua errors. Met; the 30-minute
soak was skipped by decision (cover it in Milestone 8).

- **Unit registry** [Done] `runtime`
  A unit is a data table plus overrides (lua/cb/units/*.lua) and becomes class npc_cb_<id>;
  spawnmenu listing gated by the spawn permission.
- **Central scheduler with tiers and budgets** [Done] `runtime` `perf`
  One Think hook; round-robin processing; per-tick ms budget (cb_proc_budget_ms 0.5) plus trace
  and route budgets; near / mid / asleep tiers by distance and PVS. No budget cuts at 48 NPCs.
- **Dormancy** [Done] `runtime` `perf`
  No player in range: no AI at all; wake on damage or approach.
- **Lifecycle and cleanup** [Done] `runtime`
  Removal cleanup (timers, sounds, registry), map cleanup, undo, cap check on every spawn path.
- **Server convars and staff debug overlay** [Done] `runtime`
  cb_overlay (debug permission) draws tier, state, HP, fails, move target; README lists every convar.
- **Prop-built maps** [Done] `movement` `perf`
  Dodge and goto on prop-built maps; floor traces count props; fail backoff.
- **Direct dodge (no engine route builds)** [Done] `movement` `perf`
  Dodges step along a traced line; 206 moves, 0 blocked, no routes. Default on (cb_direct_dodge 1).
- **Staff permissions via OpenPermissions** [Done] `runtime`
  spawn / command / debug, trial moderator and up; spawnmenu gated.
- **Player-animation remap between server and clients** [Done] `animation` `bug`
  DynaBase builds a different merged player animation model on server and clients, so sequence
  and pose numbers differ. Server sends its sequence-name list; clients translate by name.
  Confirmed: no mismatch on models/ct_trp/pm_ct_trp.mdl.

## Milestone 2: Factions and perception  [Done, closed 2026-12-07; hearing pinned]

Done when: in a 12 v 12 skirmish targets are chosen correctly and the LOS cap is never exceeded.
Met: LOS peaked at 15 of 16 per tick; scheduler averaged 0.23 ms at 24 NPCs.

- **Faction table and player faction** [Done] `perception`
  republic / cis / mando / hostile / neutral. Players are cb_player_faction (republic); staff
  override with `cb_faction <name|^|me> <faction|reset>` (session only). Stoneman droids: cis, or
  republic if IsFriendly. LVS: driver's faction, else AI team.
- **Shared combatant index** [Done] `perception` `perf`
  Grid of players, cb NPCs, Stoneman droids and LVS vehicles, rebuilt every 0.25 s, no garbage.
- **Target choice** [Done] `perception`
  Score by distance, attacker bonus (5 s), heard bonus; keep current target unless a new one is
  clearly better (cb_target_switch 0.7); remember unseen targets 8 s.
- **Budgeted line of sight** [Done] `perception` `perf`
  At most cb_los_budget (16) traces per tick, per-pair cache 0.5 s; vision cone and range per unit.
- **Hearing from events** [Todo, pinned] `perception` `bug`
  Doesn't trigger in game. Suspects: ArcCW physical bullets bypass EntityFireBullets, or an
  earlier EntityFireBullets hook (14 addons) returns a value. Likely fix: ArcCW's own fire hook.
  Gunfire (throttled per shooter) and blast damage into a ring buffer; no per-sound hooks.
- **Milestone 2 in-game test** [Done] `test`
  12 clones vs 12 magnaguards with cb_overlay: red lines to visible enemies, grey when remembered,
  turn to face; hearing from behind; `cb_faction me cis` flips sides; cb_spike_stats LOS max <= 16.

## Milestone 3: Movement  [Done 2026-12-08]

Done when: units reach targets on both test maps with fewer than 1 hard stuck per NPC-hour.

- **Combat moves: chase, keep range, flank, retreat, investigate** [Done] `movement`
  Short local routes to trace-picked points; engine routes only where needed.
- **Cover** [In Progress] `movement`
  Find cover against the current enemy with budgeted traces; hold, peek, move to the next cover.
  Finding and moving to cover done; peeking moves to Milestone 4 (needs shooting).
- **Agile moves** [Done] `movement` `animation`
  Strafe while shooting, sidestep when aimed at, leap gaps, climb to targets on ledges.
  Climb / drop / gap leaps (magnaguard 320 up, 600 across; clones 160 / 400); misses 16-30%.
- **Stuck detection and escalation** [Done] `movement`
  Re-route, sidestep, then teleport only when no player can see it.
- **Doors and props** [Todo] `movement`
  Open doors if the unit can; push or avoid props. Prop pushing in; doors not tested yet.

## Milestone 4: Combat  [Backlog]

Done when: each weapon type works in a duel and combat stays in budget with 24 units fighting.

- **Weapons as data** [Backlog] `combat`
  Damage, rate, burst, spread, range, tracer, sound; fired by the base with FireBullets; no per-weapon Think.
- **Projectile weapons on one shared projectile entity** [Backlog] `combat`
- **Melee** [Backlog] `combat`
  Hit windows from animation events or timers, cone checks, knockback.
- **Damage response** [Backlog] `combat`
  Flinch with cooldown, armour by hit group, death handling.
- **Grenades and stun support** [Backlog, Low] `combat` `integration`
  Optional grenades; honour DroidStunnedUntil from the Droid Popper.

## Milestone 5: Presentation (client)  [Backlog]

Done when: client frame cost (PerfProbe) stays in budget with 24 visible NPCs.

- **Muzzle flashes, tracers, impacts through client effects** [Backlog] `client`
- **Client ragdolls, gibs, fade convar** [Backlog] `client`
- **Sounds: footsteps by anim event, throttled voice lines, sane levels** [Backlog] `client`
- **Aim pose parameters, lower rate when far** [Backlog] `client` `animation`
- **Client draw distance and LOD** [Backlog] `client` `perf`

## Milestone 6: First units  [Backlog]

Done when: each unit is playtested with players and feels fair at the default difficulty.

- **Magnaguard** [Backlog] `units`
  Electrostaff melee, dodges, leaps onto targets, optional staff throw.
- **BX commando droid** [Backlog] `units`
  Fast; rolls and flips to dodge; blaster plus vibroblade melee.
- **Humanoid rifleman with data variants** [Backlog] `units`
  Mercenary, bounty hunter, clone (models/ct_trp/pm_ct_trp.mdl).

## Milestone 7: Integration  [Backlog]

Done when: a staff event runs with mixed Stoneman, LVS and cb units and no cross-addon errors.

- **Stoneman droids: shared classes, no CIS friendly fire** [Backlog] `integration`
  Includes the known gap: Stoneman droids don't target cb NPCs (their target list is players and
  friendly droids only); needs a change in the Stoneman base.
- **droidgrid: can cb units follow planned paths?** [Backlog] `integration` `decision`
- **LVS: vehicles as targets or threats; avoid being run over** [Backlog] `integration`
- **RDV XP on kills, ArcCW suppression, SAM/CAMI permissions** [Backlog] `integration`
- **Event tools: spawn points or spawners for event managers** [Backlog] `integration`

## Milestone 8: Hardening and load test  [Backlog]

Done when: peak-hour numbers are in budget and the release is tagged.

- **Bot load test, then live peak-hour perfprobe_sv capture at 70-80 players** [Backlog] `perf` `test`
- **3-hour soak, no leaks (edicts, timers, hooks, memory)** [Backlog] `perf` `test`
  Also covers the 30-minute soak skipped in Milestone 1.
- **Final convar defaults and admin guide** [Backlog] `runtime`
- **Handoff notes** [Backlog]
- **Remove or gate the Phase 0 spike commands** [Backlog, Low] `runtime`
  cb_spike_* are still live (permission-gated); replace with staff tools or drop.

## Milestone 9: Kyber Core saber NPCs  [Backlog, Low priority, end goal]

Done when: a saber NPC trades blows with a player, the player's blocks and parries register, the
NPC blocks some hits with animation, NPC swings land through Kyber damage, no Lua errors, under
0.1 ms server per engaged NPC. Depends on Milestone 4.

Decision (2026-12-07): interop layer, not NPCs holding weapon_lscs (its hit detection runs on the
attacker's client and input is player-only). Animations play client-side only: the server's
merged player model lacks the WILTOS packs (465 sequences; vanguard_b_s3_t1 = -1).

- **Read stance data from Kyber (LSCS:GetStance)** [Backlog] `units` `integration`
  Attack anim names, Delay, Duration, Rate, hold type, block points.
- **Client-side attack animations by name** [Backlog] `animation` `client`
  Server networks the attack name and start time; clients play it on a gesture layer.
- **Server swing hit detection: swept arc over the swing window** [Backlog] `combat`
  Counted against the trace budget; damage reaches players through Kyber's block hook.
- **NPC blocking and block feedback** [Backlog] `combat`
  Block chance from block points and facing; WILTOS block anim; attacker's OnBlock / OnPerfectBlock.
- **Client saber blade render from Kyber's hilt and blade registry** [Backlog] `client`
- **Optional: fix the server's DynaBase merge** [Backlog, Low] `animation` `decision`
  Would let the server resolve WILTOS animations; also helps the Stoneman droids.

---

## Open decisions (one issue each, label `decision`, no milestone or Milestone 3)

- **Which maps must cb support?** Several RP maps (rp_kamino_bana, rp_geonosis, rp_hoth_v2) have empty node graphs. Partly answered: all maps, including prop-built ones.
- **Expected peak NPC count and server tickrate.** Partly answered: cap 250, server at 16 tick.
- **Models: depend on vj_star_wars_clone_wars_era_snpcs for magnaguard.mdl, or move to a content addon?**
- **Will VJ Base stay installed long term?** It forces sv_pvsskipanimation 0 and scans every entity on each NPC spawn.
- **Who spawns cb NPCs: event managers from the spawn menu, map spawners, an ambient spawner, or all three?**
