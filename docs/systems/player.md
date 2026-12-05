# System: player controller (Step 16)

The hero is an ordinary `Actor` (kind PLAYER, def `hero`, Step 15) driven by `scr_player`. The controller math is a pure
function (`actor_pc_step`) over a controller struct `C` and an input struct `I`, so selftests run it without the game.

## Files
| File | Folder | Purpose |
|---|---|---|
| `scripts/scr_player/scr_player.gml` | Actors | controller, spawn, world follow, camera, footsteps, save module `player`, pause + help overlays |
| `scripts/scr_interact/scr_interact.gml` | Actors | interaction framework → `docs/systems/interaction.md` |
| `scripts/scr_player_dev/scr_player_dev.gml` | Debug | `testobjects`, `speedtest`, `debug interact`, `footsteps`, F3 section `player` |
| `scripts/scr_player_selftests/scr_player_selftests.gml` | Actors | 11 selftests (`player.*` 7, `interact.*` 4) |

## Frame flow (obj_game Step, state PLAYING)
1. `actor_player_update()` (inside `dev_prof "player"`): needs `world_maps_active()` and no world job. Spawns the hero if
   missing → follows the world (teleport / map change) → samples input → `actor_pc_step` → writes `vel_x/y`, `facing`,
   `aim_angle`, stamina → consumes the buffered dodge → DODGE state + i-frames → hold cancel on hp drop → `actor_interact_update`.
2. `actor_update` moves every actor (the hero included, `nav_move` collision).
3. `actor_player_post_update()`: unstick (inside a solid → nearest free spot ≤ `player.unstick_tiles`), `world_set_focus`,
   `bld_set_tracked` (roof fade, doors), `cam_set_bounds` to the map, camera target with look-ahead, `speedtest` report.
`actor_player_ui_update(state)` runs in PLAYING and PAUSED (pause toggle, F1 help).

## Spawn (new game)
`load_fn(undefined)` clears the hero id; the first PLAYING frame with the chunk under the focus loaded spawns it:
1. the world focus (= the `world_meta` start set by `maps` on new game; logged "world_meta start POI" when it matches);
2. a free spot within 4 tiles of it;
3. Mournvale's settlement centre, nudged up to `player.start_search_tiles`.
The chosen tile and the rule used are logged (`player` category). Created with `no_nudge` (the controller already chose).

## Movement (pure, `actor_pc_step`)
- Walk 80 px/s × `actor_get_move_mult(a)` (stat `move_mult`, default 1; Step 18 owns the stat). Diagonals normalised; stick
  magnitude scales speed (dead zone in input).
- Accelerate to full speed in `accel_frames` (4), brake in `stop_frames` (3): rate = speed / frames per frame.
- Rooted (`ACTOR_F_ROOTED`) → no walking; stunned (`ACTOR_F_STUNNED`) → no input at all.
- Sprint only if `player.sprint_enabled` (false): × `sprint_mult`, `sprint_cost` stamina/s.
- Facing: aim source priority **right stick** (deflected) > **mouse** (moved/pressed in the last `aim_mouse_s` s, KBM active,
  cursor in the window) > **movement**. `aim_angle` is continuous; the 4-way facing changes only past ±(45° + `aim_hysteresis_deg`).

## Dodge roll
- Buffered 150 ms (`input.json`). Starts when not rolling, cooldown ≤ 0 and stamina ≥ 20; below cost the press is consumed and
  "Not enough stamina" goes to the HUD feed and the stamina bar flashes (Step 17 part B; sound TODO(step-78)).
- Direction = movement, else facing. Distance 48 px with ease-out over the `dodge_roll` clip length (0.33 s, read from the rig;
  fallback 0.33). The roll's velocity per frame = eased distance delta / DT; the frame after the roll returns to walk speed (`post_roll`).
- I-frames from 0.05 to 0.25 s of the roll via `actor_set_invuln(a, s)`; `actor_is_invuln(a)` is the public query (Step 19).
- Cooldown 0.15 s after the roll ends. Stamina regenerates 20/s after 0.8 s without spending.
- Actor state DODGE (the generic state machine leaves it alone); roll cancels any interaction hold.

## Camera
`cam_set_follow_k(1 / camera.player_follow_s)` (0.12 s). Target = hero + look-ahead toward `aim_angle`, at most
`camera.lookahead_px` (24): mouse → scaled by cursor distance / `lookahead_mouse_px`; stick → by deflection; movement → none.
Snap (`cam_snap`) on teleport / map change / load / new game (`actor_pc__follow_world`).

## Footsteps
Rig animation event `footstep` → `actor_pc__on_frame_event` → bus event `footstep` {actor_id, surface, pos_x, pos_y}
(reused payload; copy what you keep). Surface = terrain `t_foot` (`map_terrain_footstep`) under the feet anchor, else "default".
Only the hero emits for now.

## Pause and help
`pause` (Esc / Start) toggles PLAYING ↔ PAUSED and opens the pause menu (Step 17 part B; Esc / B in the menu resumes). `help` (F1)
toggles the controls overlay: bindings from `input_action_label(id, dev)` for the active device, refreshed on
`input_device_changed`. Both respect input contexts (console open → no gameplay input).

## Save module `player` (v1, order 140, after `actors`)
`{format 1, aid}`. Fix-up adopts the saved hero (old save without the module → the first PLAYER actor); missing → a new one
spawns at the saved focus. Stamina is saved by the `stats` module (Step 18); cooldowns and the roll are not saved.

## Budgets
`actor_player_update` + `actor_interact_update` ≤ **0.05 ms** typical, refresh frames ≤ 0.1 ms with ≤ 64 candidates
(F3 `player:` line shows the refresh time). No per-frame allocation (controller structs, payloads and candidate arrays are reused).

## Dev tools
`testobjects [clear]`, `speedtest`, `debug interact [on|off]`, `footsteps [on|off]`; F3 two `player:` lines (pos, vel, speed,
state, facing, aim + source; stamina, invuln, roll time, selection + score, candidates + refresh ms, last footstep, unsticks).

## Tuning (balance `player.*`, `camera.player_follow_s|lookahead_px|lookahead_mouse_px`)
See `docs/schemas/balance.md` § Step 16 keys.

## Step 19 additions (combat)
`actor_player_update` calls `combat_hero_pre(hero, input)` before `actor_pc_step` (buffers `primary` 0.2 s, refuses a roll during a windup, returns ×0.35 while attacking) and `combat_hero_post(hero, control)` after the roll handling (a roll cancels the swing's recovery, chain reset 0.5 s, next combo swing toward the aim, gamepad aim assist, facing locked to the swing). `actor_pc__on_frame_event` forwards the rig `hit` event to `combat_swing_event`. Damage to the hero: 0.35 s i-frames after a hit (`combat.hero_iframes_s`); death freezes the hero on its last frame (console `revive`). Docs: docs/systems/combat.md §6.
