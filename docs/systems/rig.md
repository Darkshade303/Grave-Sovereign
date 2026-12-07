# System: pixel-puppet rig renderer + layered humanoid animation (Step 14)

## Design (written before the code)
1. **Rig spec = data** (`tools/art/rig/defs/*.json`): a skeleton (joints with parent + per-direction rest offset, FK with optional angle inheritance), parts (primitive `ellipse`/`rect`/`capsule`/`poly`/`line` or a small pixel `template`; parent joint or joint-bound points; tone/ramp role; per-direction visibility + z), clips (keyframes per direction: joint offsets/angles, `linear`/`ease`, per-frame flags for part swaps, per-frame slot z, events). Frame size and origin come from the rig (16–96 px); the humanoid is 16×24, origin (8, 23).
2. **Directions:** `down`, `up`, `right` are authored; `left` = runtime mirror of `right` (`mirror_of`, anchors `-dx`); a layer may set `native_left`. A clip direction may alias another with `mirror_x` (x negated, `_l`/`_r` joints swapped).
3. **Part order per direction:** inside a layer, parts sort by their per-direction `z`; between layers, the rig's slot order table per direction decides (cloak before body for down/left/right, after everything for up; hands before body facing up). Weapon/off-hand slots may carry per-frame `behind`/`front` flags.
4. **No-AA rasterisation:** joint positions are computed in float, then snapped to whole pixels once per frame; every part is rasterised from an 8×8-supersampled mask (rotated templates sample nearest) and majority-voted down, then orphan pixels (no 8-neighbour) are removed and 1-px holes filled. Pure translation therefore reproduces identical pixels (no shimmer).
5. **Shading:** each part is shaded on its own mask with its ramp (dark, mid, light, highlight; light from the top-left; pillow / flat / column modes). Detail parts (eyes, folds) are drawn after shading, clipped to the layer.
6. **Per-layer outlines composite:** each layer is outlined around its own silhouette (lit top/left side = the part's darkest ramp tone, shadow side = palette `outline`, never pure black; tint layers use grey 0). Upper layers cover lower layers' outlines; `clip_to` layers (trim) are clipped to another layer's interior and have no outline; parts with `edge` get an inner contour where they overlap earlier parts of the same layer.
7. **Grey ramp:** tint layers use only the 5 tint-grey levels (#303030 outline, #6c6c6c dark, #a4a4a4 mid, #d4d4d4 light, #ffffff highlight); the runtime multiplies by the slot colour (`skin`, `hair`, `dye_a`, `dye_b`; `none` = fixed palette colours).
8. **One set per layer** (`hero_<layer>`: own atlas + manifest, so a missing PNG affects one layer); keys `humanoid/<layer>/<clip>_<dir>_<n>`; the `body` layer is the timeline: it alone carries animations, events, hit-frames and the anchors (`hand_r`, `hand_l`, `head`, `feet`, `cast_origin`, from joints).
9. **Manifest additions:** per-layer `rig` slot `{kind: humanoid_layer, rig, layer, slot, tint, clips, hides, frame_z, native_left, outline}`; shared `datafiles/art/rig_humanoid.json` (schema `art_rig`: slots, order per direction, clips with frames/fps/loop/hold/events, anchors, layer list) listed in `index.json` `rigs`.
10. **Failure modes:** palette leak (validator: palette or 5 greys only, alpha 0/255), jitter (snapped joints, cached rasters, check: feet ≤ 1 px), layer misalignment (all layers render from the same pose objects; checks compare anchors and frame counts), missing layer/PNG (magenta placeholder, logged once per layer, no crash), loop seams (check: seam diff ≤ largest inner step).

## Files
| Path | Role |
|---|---|
| `tools/art/rig/model.py` | rig / clip loading, FK (`_fk`), pose targets (`"@hand_r": [x, y, deg]` solved at load: elbow takes half, hand the rest), `flip_x` / `mirror_x` aliases, clip `tags` (`feet_free`) |
| `tools/art/rig/raster.py`, `render.py` | 8×8 supersampled no-AA parts, ramp shading, per-layer outline, `clip_to`, orphan removal after clipping, world-space points (`["joint", dx, dy, "world"]`) |
| `tools/art/rig/look.py`, `previews.py` | preview looks (tints from `appearance.json`), contact sheets + GIFs in `tools/out/previews/hero/` |
| `tools/art/rig/checks.py` | automated rig checks (below); `--selftest` (5 cases) |
| `tools/art/rig/defs/humanoid.json` | skeleton, slots, order per direction, anchors |
| `tools/art/rig/defs/humanoid_clips.json` | the 19 clips (canonical) |
| `tools/art/rig/defs/hero_layers.json` | the 15 hero layers (parts, tint, clips, hides, frame z) |
| `tools/art/gen_hero.py` | one command: build `hero` + rig file, checks, `--determinism` (second build, hash compare), budget 60 s |
| `datafiles/art/hero_<layer>_atlas_0.png` + `_manifest.json` | one set per layer (15) |
| `datafiles/art/rig_humanoid.json` | the runtime rig file (schema `art_rig`, listed in `index.json` `rigs`) |
| `datafiles/data/appearance.json` | skins, hair colours / styles, dyes, robe presets, default look (`docs/schemas/appearance.md`) |
| `scripts/scr_anim_rig` (Assets) | runtime `anim_` helper |
| `scripts/scr_anim_selftests` (Assets) | `anim.rig_order`, `anim.rig_events`, `anim.rig_manifest` |
| `scripts/scr_dev_anim_test` (Debug) | ANIM_TEST viewer + `animtest` command |

Regenerate: `python tools\art\gen_hero.py` (≈ 20 s; `--determinism` builds twice and compares hashes; `--no-checks`). Then `reload art` in game.

## Layers (rig `humanoid`, frame 16×24, origin (8, 23))
| Layer | Slot / sub | Tint | Clips | Notes |
|---|---|---|---|---|
| `body` | body / 0 | skin | all 19 | timeline layer: animations, events, hit-frames, anchors |
| `body_smallclothes` | body / 1 | none | all | |
| `outfit_robe`, `outfit_robe_trim` | outfit / 0, 1 | dye_a, dye_b | all | trim is clipped to the robe (`clip_to`) |
| `outfit_shackles` | outfit / 2 | none (iron) | shackled_walk, kneel, lying | prologue |
| `cloak_plain` | cloak / 0 | dye_b | all | |
| `hair_cropped`, `hair_ponytail`, `hair_shoulder`, `hair_swept` | hair / 0 | hair | all | one at a time |
| `headgear_hood_up` | headgear / 0 | dye_a | all | hides `hair` |
| `main_hand_bone_staff` | main_hand / 0 | none | 12 (not fishing_*, gather_swing, shackled_walk, kneel, lying) | spark / flare on `glow` / `flare` frames |
| `main_hand_fishing_rod` | main_hand / 0 | none | fishing_cast, fishing_wait, fishing_reel | line + bobber (world-space points) |
| `main_hand_pick` | main_hand / 0 | none | gather_swing | |
| `off_hand_grimoire` | off_hand / 0 | none | idle, walk, hurt, cast, channel, attack_melee, attack_melee_2 | opens (`book_open`) in cast / channel |

Draw order per direction (slots): down `cloak body outfit hair headgear off_hand main_hand`; right / left `off_hand cloak body outfit hair headgear main_hand`; up `main_hand off_hand body outfit cloak hair headgear`. `main_hand` and `off_hand` are z slots: per frame `behind` (drawn just before the body slot) or `front` (after everything), from the clip's `z` keys.

## Clips
| Clip | Frames @ fps | Loop / hold | Events |
|---|---|---|---|
| `idle` | 4 @ 4 | loop | |
| `walk` | 6 @ 10 | loop | `footstep` f0 foot r, f3 foot l |
| `hurt` | 2 @ 10 | once | |
| `death` | 5 @ 8 | once, holds (last frame = corpse) | |
| `dodge_roll` | 4 @ 12 | once | (feet_free) |
| `attack_melee`, `attack_melee_2`, `attack_melee_3` | 4 @ 14 | once | hit f2 |
| `cast` | 4 @ 12 | once | `cast_release` f2 |
| `channel` | 2 @ 8 | loop | |
| `interact`, `pickup` | 2 @ 6 | once | |
| `gather_swing` | 4 @ 10 | once | hit f2 |
| `fishing_cast` | 3 @ 8 | once | |
| `fishing_wait` | 2 @ 3 | loop | |
| `fishing_reel` | 3 @ 8 | loop | |
| `shackled_walk` | 4 @ 6 | loop | `footstep` f0 r, f2 l |
| `kneel` | 2 @ 4 | once, holds | |
| `lying` | 1 @ 1 | holds | |

## Runtime API (`scr_anim_rig`)
- `anim_init()` / `anim_shutdown()` — boot after `asset_init`; compiles every rig in `index.json` `rigs` against the loaded manifests (frame handles resolved once). Frame handles belong to one asset state, so the rig registry remembers the state struct and `asset_reload_count()` it was built from and recompiles **lazily on next use** when either changed (`reload art`; the asset selftests swap a fake state in and out, and nothing draws meanwhile). Looks notice the new rig struct and recompile themselves on next use. (First version listened to `asset_reloaded`: it compiled against the selftests' fake state and kept those handles → walk_down drew walk_up; `anim.rig_manifest` now checks every handle resolves to its own key.)
- Lookups: `anim_rig_exists(rig)`, `anim_rig_ids()`, `anim_clip(rig, name)` → index or -1, `anim_dir(rig, name)`, `anim_clip_count`, `anim_dir_count`, `anim_clip_name`, `anim_dir_name`, `anim_clip_frames`, `anim_clip_fps`, `anim_clip_loop`, `anim_rig_layers`, `anim_rig_anchors`, `anim_layer_supports(rig, layer, ci)`.
- Looks: `anim_look_create(rig, layer_ids[], tints{slot: colour})`, `anim_look_set_layer(L, id, on)`, `anim_look_has_layer`, `anim_look_set_tint(L, slot, colour)`. Changing a look recompiles it (allocates; do it on equip / appearance change, not per frame). Unknown layer ids are skipped and logged once.
- Drawing: `anim_draw(L, ci, di, f, x, y, [alpha], [scale])` draws every layer of the look in order at the feet point; left frames are the manifest's mirrored frames. `anim_look_order(L, ci, di, f, out[])` writes the layer ids in draw order (tests / debug). Step 15: `anim_draw_parts(L, ci, di, f, out)` resolves the same draw calls into `out` (`ANIM_PART_STRIDE` = 9 slots per layer: sprite, rx, ry, w, h, dx, dy, xscale, colour) for renderers that cache them (key: frame + `L.rev` + `asset_draw_gen()`); returns -1 when a frame is missing or pending. Looks carry `rev` (bumped by compile and `anim_look_set_tint`). `anim_anchor_x/y(L, ci, di, f, name)` read the timeline layer's anchors (left already negated).
- Player: `anim_player_create(L)` → `{look, clip, dir, ticks, rate, frame, finished, looping, on_event}`; `anim_player_play(P, ci, [restart])`, `anim_player_set_dir`, `anim_player_update(P)` (one Step × `rate`), `anim_player_advance(P, steps)`, `anim_player_seek(P, f, [fire])`, `anim_player_draw(P, x, y, [alpha], [scale])`. `on_event(name, frame, ev)` fires every event and every hit-frame (`name "hit"`) exactly once per pass, also when a Step skips frames. Once clips end with `finished = true` on the last frame.
- No hidden global state beyond `global.__anim` (rig registry); everything else lives in the look / player structs the caller owns.

## Budget
- `anim_draw`: no allocation; one `asset_draw` per visible layer (hero today: 6–8 layers ⇒ 6–8 draw calls), plus an integer sort-free walk over the precompiled order (`look.buf`, filled per frame from the compiled per-clip/direction table + 2 z slots). Target < 0.02 ms per character; 250 detailed actors ≈ 2000 draws — revisit with batching in Step 15 if the profiler disagrees.
- Look compile: O(layers × clips) small arrays, on change only. Rig compile at boot / reload: 2832 frame lookups (< 10 ms expected; not measured in game yet).

## ANIM_TEST viewer (`animtest`)
`animtest [clip] [dir]` enters GameState.ANIM_TEST (or jumps when already there), `animtest off` returns to MENU. Big character (zoom 2–8×, mouse wheel) + the 4 directions at 2×. Keys: Up/Down clip, Left/Right direction, +/- speed 0.25–2×, Space pause, `,` `.` step a frame (pauses), 1–9 layer toggles (9 = tools: rod, pick, shackles), H hair style, S skin, C hair colour, R robe preset, A anchors (crosses + values), G frame box + pixel grid. Events show as `EVENT name (frame n, foot r)` lines that fade. `reload art` keeps the clip by name.

## Automated checks (`tools/art/rig/checks.py`, in `check_all` as `art-rig`)
Structure (every layer × clip × direction × frame key, timeline animation lengths / fps), pixels (alpha 0/255, declared grey levels or palette only, no orphan pixels, outline is 1 px: every outline pixel touches a fill pixel), bounds (rendered with 6 px padding: nothing outside the frame except one row below the feet), motion (feet jitter ≤ 1 px unless `feet_free`, no identical consecutive frames, loop seam ≤ 1.5 × the largest inner step). Current: 1 rig, 15 layers, 2832 frames, 0 errors (~12 s).

## Review pass 1 — defects found and fixed
1. Many poses left the 16×24 frame (attacks, death, dodge) → poses refitted; `attack_melee_3` f1 head raise removed; `death` up f3 root set by hand.
2. Rotated body in `lying` / `death` too long for the frame → pelvis 6, chest 2, head 2, knees / hems −2.
3. Trim (`clip_to`) left single orphan pixels → orphans removed after clipping.
4. The first edge check flagged frames that only touched the edge → replaced by the padded bounds check.
5. The first thick-outline check flagged two parts' outlines meeting → redefined (outline pixel must touch fill).

## Review pass 2 — defects found and fixed
1. Overhead staff hidden behind the body in the down view of `attack_melee` / `attack_melee_3` → z override removed (up view draws it `front` on f0–1).
2. Shackles too low-contrast against the robe → tones raised (chain m, cuffs h / l).
3. Staff skull and flare clipped at the frame top in `cast` / `channel` → shorter grip (`staff_top` [0, 3]), flare / spark offsets lowered.
4. Robe hems below the ground line in `walk` / `pickup` → lifted.

## Known issues (accepted)
- The grimoire is not drawn in `interact` / `pickup` (hand busy); it reappears afterwards.
- The death corpse reads as a dark lump at 1×; fine at 2×+.
- `cast` down view: the staff partly covers the face on f1–2.
- `interact`: the reaching hand barely shows out of the sleeve.
- The outline under the feet is cut at the frame's bottom row (one row below the frame is allowed by the check and lost at runtime).
- A mirrored anchor may sit at x = 8 (one past the right edge of the left frame).
- The old scratch script `clipsB.py` (scratch dir, not in the repo) is out of date; `humanoid_clips.json` is canonical.

## Gear layers (Step 33 B)
`tools/art/rig/gear.py` adds 62 layers (set `gear_layers`) rendered on a padded frame and cropped to 16×24; long weapons and wide shields lose a few pixels at the frame edge in some swings. New part field `max_span` (draw a line only while its ends are close). `gen_hero.py` budget is now 180 s. Rules: `docs/systems/gear.md`.
