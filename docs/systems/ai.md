# System: monster AI v1 (Step 21 part A)

## 0. Design
| State | Does | Leaves to |
|---|---|---|
| idle | stands 1-3 s | wander; chase (sees/hit); investigate (noise); flee (skittish) |
| wander | walks to a point within home_range | idle; same triggers as idle |
| investigate | walks to noise / last-known point, looks 2 s | chase (sees); return |
| chase | direct if LOS, else nav path | attack; investigate (no LOS 5 s); flee; return (leash, stuck) |
| attack | windup -> hit -> recovery (Step 19 swing) | chase; flee |
| flee | runs away 3-6 s | return; chase (cornered) |
| return | walks home, no aggro 3 s, no heal | idle (<=16 px); full hp after 5 s home |
| special | howl, boar charge | chase |

- Think 10 Hz phased by `aid`; steering every tick. Near tier: no cone, no pack alerts.
- Senses: cone (half angle 70 deg) up to sight x weather, 24 px all round, symmetric tile ray; hearing = one `noise_made` listener.
- Pack: struct {members (aids), target, lkx, lky}; each newly engaged member alerts once after 0.5 s (one hop).
- Hooks: `ai_set_tactic(fn)` (step-60), pack struct is extendable, `ai_tick_abstract` (step-45/59), stealth multiplier (step-58).
- Culling record format: Part B.
- Failure modes: stale target id -> `actor_get` undefined -> investigate; path thrash -> repath >= 0.5 s and target moved > 48 px;
  aggro chains -> one hop, pack members only; spawn in sight / double spawn -> Part B.

## 1. Data
- Species `ai` block + `attacks` (`monsters.json`, `animals.json`); balance `ai.*`.
- Effective leash = min(species leash, `ai.leash_max_px`). Damage = species `damage` x attack `mult` (attack `base` is not used by monsters).
- `attacks.json` optional: `ai_weight` (1), `ai_min_range` (0), `hp_below` (1).

## 2. Budget
AI <= 1.5 ms with 120 monsters, <= `ai.los_per_frame` (100) rays per frame (over it the last result is reused). F3 section `ai`. Measured 2026-12-06 (121 Active slimes): 4.2 ms, 23 rays, 50 FPS; accepted by the owner.
The travel ray runs every `ai.travel_ray_s` (0.25 s); noise from monsters is ignored (so a monster death draws nobody).

## 3. Dev
`ai on|off`, `aggro [radius]`, `debug ai [on|off]`. `spawn <def> n` (n > 1) makes one pack. Selftests `ai.*`.
