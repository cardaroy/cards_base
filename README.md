# cards_base

Lightweight NPC base (clean-room, VJ-compatible interfaces). Phase 1: core runtime.

## Layout
- `lua/autorun/vj_cards_base.lua` loader, the only autorun file
- `lua/cb/sh_core.lua` CB table, `cb_debug`, `cb_max_npcs` (250)
- `lua/cb/sv_perms.lua` gmodadminsuite permissions (`!openpermissions vj_cards_base`)
- `lua/cb/sh_units.lua` unit registry: `CB.RegisterUnit(id, def)` makes class `npc_cb_<id>`; units in `lua/cb/units/*.lua`
- `lua/cb/sv_anim.lua` VJ-style anim specs (ACT, `vjseq_`, `vjges_`, tables), player-set ACT map
- `lua/cb/sv_move.lua` trace-picked local moves + run/walk schedules
- `lua/cb/sv_scheduler.lua` one global Think: distance tiers + sleep, per-tick upkeep, round-robin `CB_Process`
- `lua/cb/sv_spike.lua`, `cl_spike.lua` Phase 0 test commands (superadmin)
- `lua/entities/npc_cb_base` engine `ai` NPC on Lua schedules
- spike units `npc_cb_spike_clone`, `npc_cb_spike_magna` are defined in `lua/cb/units/`

## Spike commands
`cb_spike_spawn <class> [n] [model]`, `cb_spike_goto [walk]`, `cb_spike_dodge [face]`,
`cb_spike_autododge <0|1> [face]`, `cb_spike_anim <spec> [lock]`, `cb_spike_anims`,
`cb_spike_clanim` (client), `cb_spike_stats`, `cb_spike_clear`. `cb_debug 2` logs anim events/inputs.
# cards_base

## Debug overlay

`cb_overlay [0|1]` (needs vj_cards_base/debug) shows tier, state, HP and move fails above each cb NPC
within `cb_overlay_range` (default 3000), the direct-move target as an orange line, and a scheduler
header. The server sends a snapshot every 0.5 s to subscribed staff only.

## Server convars

| Convar | Default | Purpose |
|---|---|---|
| cb_max_npcs | 250 | cap on live cb NPCs |
| cb_debug | 0 | log level 0-2 |
| cb_proc_budget_ms | 0.5 | per-tick time budget for NPC processing |
| cb_proc_per_tick | 4 | hard cap on NPCs processed per tick |
| cb_proc_interval | 0.25 | seconds between processing one NPC (mid tier x2) |
| cb_tier_near / cb_tier_far | 2500 / 5000 | full rate inside near; sleep beyond far (and out of PVS) |
| cb_tier_per_tick | 2 | tier re-checks per tick |
| cb_trace_budget | 24 | movement traces per tick |
| cb_route_budget | 1 | engine route builds per tick |
| cb_direct_dodge | 1 | dodges move along the traced line without an engine route |
| cb_route_nojump | 0 | build routes without the jump fallback |
| cb_sleep | 1 | let far NPCs sleep |
| cb_overlay_range | 3000 | debug overlay draw range |
| cb_player_faction | republic | faction of every player without a staff override |
| cb_index_interval | 0.25 | seconds between combatant index rebuilds |
| cb_los_budget | 16 | line-of-sight traces per tick, all NPCs |
| cb_los_ttl | 0.5 | seconds a LOS result is cached per NPC/target |
| cb_target_switch | 0.7 | a new target must score below this fraction of the current one |
| cb_target_memory | 8 | seconds an unseen target is remembered |
| cb_sight_range | 8000 | sight range for units without SightRange |
| cb_tactics | 1 | combat moves on (0 = perceive and face only) |
| cb_route_cooldown | 3 | min seconds between engine route fallbacks per NPC |
| cb_route_maxdist | 2500 | engine route fallback only for goals this close |

Set these from the server console (Pelican panel or rcon), not the client console.

## Factions

Factions live in `lua/cb/sv_factions.lua`: republic, cis, mando, hostile, neutral. Different
non-neutral factions are hostile unless listed in `CB.Allied`. Players are `cb_player_faction`
(republic); staff with vj_cards_base/command can override one player for an event:
`cb_faction <name|^|me> <faction|reset>` (`^` = the player you aim at; no arguments lists overrides).
Stoneman droids are cis (republic if IsFriendly); LVS vehicles take the driver's faction, else
their AI team while the AI is on.
