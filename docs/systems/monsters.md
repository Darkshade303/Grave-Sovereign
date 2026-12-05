# System: monsters and wildlife (Step 20)

Status: **Part A done** (rig creatures, animals, art, data, spawnable). Part B: humanoid-layer monsters + bestiary viewer.

## Files
| Path | Role |
|---|---|
| `tools/art/rig/defs/creature_species.json` | the 18 species as parameter sets (rig, frame, ramps, variant ramps, params, specials) |
| `tools/art/creatures/families.py` | six family rigs (blob, quadruped, critter, bird, winged, arachnid) and the clips |
| `tools/art/creatures/render.py` | rasteriser on the Step 14 library; undead, rise, rot and bone-pile passes |
| `tools/art/sets/creatures.py` | sets `monsters`, `monsters_elite`, `monsters_mutant`, `monsters_undead` (lazy group `monsters_start`) |
| `tools/art/creatures/checks.py`, `previews.py`, `tools/art/gen_monsters.py` | checks (in `check_all` as `art-monsters`), previews, command |
| `datafiles/data/monsters.json`, `animals.json` | species rows (`docs/schemas/monsters.md`) |

`python tools\art\gen_monsters.py` (about 30 s; `--determinism`, `--check`). Previews: `tools/out/previews/monsters/`.

## Deviation from the step text
The family rigs are Python pose functions, not joint JSON in the Step 14 format; species are still pure data. Each
manifest carries a `creatures` slot (`frame, shadow, size, rig, clips, directions` per id).

## Art rules
- One uniform fit scale per species x variant x direction, then whole-pixel shifts so hops and lunges stay in frame.
- Elite: two bone spikes. Mutant: lopsided growth. Undead: frost ramp, bone legs, fixed notches, ghost-blue pulsing eyes, `rise` clip.
- Collapsed frames (death) of quadrupeds, critters and birds use the side view in every direction.

## Runtime
- `actor__creatures_build` (scr_actor) turns rows into sheet actor defs; kind monster / animal; brain `dummy_wander` (TODO(step-21)).
- Combat reads each def's `combat_row`. Corpse records of sheet creatures draw `corpse_fresh` (decay stages: Step 24).
- The corpse art group is referenced once per session so corpses never lose their pages.
- `def.damage` is stored but not yet applied to attacks (TODO(step-21)).
- Console: `spawn <id> [n]`, `spawn all`, `kill all`, `creature clip <clip|off>`.
- Selftests: `actor.creature_art`, `actor.creature_raise`.
- Budget: no new per-frame cost beyond one sprite draw per creature / corpse.

## Review passes (Part A) - defects fixed
1. Frames left their box (hops, lunges, long bodies, antlers) -> fit scale + shift.
2. Cow, chicken and tails read blue -> linen ramp.
3. Slime eyes invisible, bodies boxy -> dark vertical eyes, rounded dome.
4. Belly patches looked like stripes -> rounded.
5. Dead animals looked like they were standing -> side view, sprawled legs.
6. Front / back views too narrow -> wider body.
