# System: interaction framework (Step 16, `scr_interact`, prefix `actor_interact_`)

Anything the hero can use (doors, chests, NPCs, nodes, shrines, signs, corpses) is an `Interactable` in a registry; what a
verb *does* is a handler registered by id, so content steps add handlers and register objects without touching this module.

## Data model
- `InteractKind` { DOOR, CHEST, NPC, NODE, SHRINE, SIGN, CORPSE, GENERIC } (append only).
- `Interactable`: `iid`, `kind`, `map_id`, `pos_x/y`, `follow_aid` (moves with an actor), `range_px` (default `interact.range_px` 24),
  `priority` (int), `enabled`, `verbs[]`, `owner` (string, bulk removal), `data` (handler-owned struct), foot rect (tiles ignored
  by LOS), cell indices.
- Verb (`actor_interact_verb(vid, label_key, handler, [hold_s], [cooldown_s], [reason_key])`): `vid`, `label_key` (text key),
  `handler`, `hold_time`, `cooldown`, `reason_key` (static "why not"), `cd_until` (interaction ticks).

## API
- lifecycle `actor_interact_init(cfg)`, `actor_interact_shutdown()`
- handlers `actor_interact_handler_register(id, do_fn(I,V,actor) → message string, [query_fn(I,V,out)])`, `actor_interact_handler_exists(id)`.
  `query_fn` may set `out.label_key`, `out.reason_key`, `out.reason_arg` (non-empty reason = unavailable, shown greyed).
- registry `actor_interact_register(kind, map_id, px, py, verbs[], [opts {owner, priority, range_px, data, follow_aid, enabled, foot [x0,y0,x1,y1]}])` → iid,
  `actor_interact_unregister(iid)`, `actor_interact_unregister_owner(owner)` → count, `actor_interact_get(iid)`, `actor_interact_count()`,
  `actor_interact_set_enabled(iid, on)`, `actor_interact_set_pos(iid, px, py)`
- selection (pure, tested) `actor_interact_score(prio, dist)`, `actor_interact_eval(I, M, ax, ay, aim, face)` → score or -infinity,
  `actor_interact_pick(n, ids, scores, cur, keep)` → iid or -1
- runtime `actor_interact_update(actor)`, `actor_interact_selected()`, `actor_interact_cancel(reason)`, `actor_interact_clear(reason)`,
  `actor_interact_message(text, wx, wy)`, `actor_interact_labels_dirty()` (a handler's label changed)

## Selection (20 Hz, `interact.refresh_hz`)
Candidates: registry cells (`interact.cell` 64 px, one `ds_map` per map) within `query_px` 64 of the hero, plus followers.
A candidate is valid when enabled, on the hero's map, within its `range_px`, **in front** (inside an 80° cone around the aim, or
closer than `near_px` 10) and has **line of sight** (`nav_los_tiles`: SOLID tiles block; the start tile and the target's own foot
rect are ignored). Score = `priority × 16 − distance`; ties → lowest iid. Hysteresis: the current target is kept unless another
beats it by `keep_margin` (15 %) × max(|current score|, 16).

## Prompt, verbs, holds
- GUI prompt near the target: "E: Open" (binding of `interact` for the active device + verb label); unavailable → greyed with
  the reason ("Locked", "Empty", "Wait 2 s"). Rebuilt only when its signature changes (no per-frame strings).
- Several verbs: `verb_next` / `verb_prev` (wheel / RB, X) cycle; the prompt shows "< Examine >".
- Hold verbs: progress ring; cancelled by release, target / verb change, leaving range / LOS, dodge, damage (any hp drop), death.
- Cooldown counts gameplay frames (`ticks`), so pause and console do not run it down.
- Completion: cooldown set → handler (unknown handler → WARN once + message, never a crash; exceptions caught) → message → bus event
  `interact_done` {interactable_id, verb_id, actor_id} (reused payload).

## Built-in handlers and adapters
- `door`: Step 09 doors near the hero (`interact.door_scan_px` 48, owner `door`, key uid × 256 + door) are registered lazily on each
  refresh and removed when out of range or the building is gone. Label Open / Close from `bld_door_state`; Locked → reason
  (TODO(step-32): key check); action `bld_door_action`.
- `sign`: shows `T(data.text_key)`.
- Dev handlers (`scr_player_dev`): `dev_chest`, `dev_examine`, `dev_take`, `dev_lever`.

## Events
`interact_done` {interactable_id, verb_id, actor_id} — quests (Step 39), loot (32), chronicle.

## Budgets
Refresh ≤ 0.1 ms with ≤ 64 candidates (`IA_CAND_CAP`); other frames only the selected target and input are checked.
No per-frame allocation. `debug interact` draws ranges and LOS rays.

## Save
Not saved: interactables are re-registered by their owners (doors lazily, content steps at load). Handler `data` that must
persist belongs to the owning system's save module.

## Limits / TODO
- Since Step 17 part B the HUD pass draws the prompt, messages and hold bar (`actor_interact_draw_gui`; no own pass). TODO(step-79): UI-kit fonts and frames.
- TODO(step-32): locked doors open with keys; chests become real.
- Only the hero interacts; NPC use of doors goes through `bld_door_action` directly (Step 21+).
