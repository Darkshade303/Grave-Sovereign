# Schema: cutscene scripts and markers (Step 37)

## `datafiles/data/cutscenes/<id>.json` (one script per file)
| Field | Type | Default | Meaning |
|---|---|---|---|
| `id` | string | required | equals the file name |
| `version` | number | 1 | content version (informational) |
| `skippable` | bool | true | |
| `lock_player` | bool | true | false = ambient run (max 4, no camera / input lock, lines advance by themselves) |
| `hide_hud` | array | [] | `all`, `vitals`, `taint`, `buffs`, `minions`, `minimap`, `crowns`, `target`, `banner`, `hotbar`, `feed` (only while the scene holds control) |
| `on_hero_death` | string | `abort` | `checkpoint`, `abort`, `ignore` |
| `on_missing` | string | `skip` | `skip`, `abort` (also per command) |
| `length_s` | number | 0 | over 20: a short Esc press asks before skipping |
| `cast` | object | {} | slot → `{def, at, facing?, keep?}` (spawned) or `{bind, at?}` (existing actor) |
| `tracks` | object | required | `main` plus optional named tracks for `parallel` |

**Actor refs:** `$hero`, a cast slot, `npc:<def id>`. **Positions:** `marker:<id>`, `tile:x,y`, `actor:<ref>`.
**Every command:** `op`, optional `id`, `wait` (default true), `on_missing`, `note`.

## Ops (required fields in bold)
| Op | Fields |
|---|---|
| `wait` | **s** |
| `move_actor` | **actor**, **to**, speed 40 (px/s), path true (pathfind) |
| `face` | **actor**, **to** (`down` `up` `left` `right`, a ref or a position) |
| `play_anim` | **actor**, **anim** (rig clip), s 1 |
| `spawn` | **slot**, **def**, **at**, facing, keep false, ai false (true = own brain, mortal) |
| `despawn` | **actor** |
| `dialogue` | **set**, node, npc (ref): runs a dialogue graph (docs/schemas/dialogue.md) |
| `say` | **text** (key), speaker (ref or text key), emote (shown on the name plate) |
| `choice` | **options** `[{text, cond?, then?[]}]` (1–9), default 0. Stores the index in `$choice` |
| `camera` | **mode** `pan`(to, s) `zoom`(zoom 1 or 2) `shake`(amount, s) `follow`(actor) |
| `fade` | **to** (0 clear … 1 black), s 0.5 |
| `letterbox` | **on** |
| `weather` | **state** `clear` `cloudy` `rain` `storm` `fog` `snow` `ash` or `auto`. A forced state lasts until `auto` |
| `time` | hm "HH:MM" (forward to it) or add_minutes |
| `sfx`, `music` | **name** (logged + event until Step 78) |
| `set_flag` | **key**, value true |
| `set_var` | **key** (`$name` = run variable), value or expr |
| `give_item`, `take_item` | **item**, count 1 |
| `start_quest` | **quest** (queued until Step 39) |
| `branch` | **if**, then[], else[] |
| `parallel` | **tracks** (arrays or track names), join `all` / `any` (`any`: the others jump to their end state) |
| `call` | **script**, args {} (read as `$name`) |
| `checkpoint` | **id**, autosave false. Only directly on `main` |
| `end` | ends the whole run (also from a called script) |
| `wait_reach` | **marker**, **hint**, actor `$hero`, radius 1.5 (tiles), skippable true |
| `wait_defeat` | **targets** [refs], **hint**, skippable |
| `wait_until` | **cond**, **hint**, timeout, on_timeout[], skippable |

Step 40 adds `goto`, `card`, `set_prop`, `pose`, `escort`, `throwers`, `jeer`, `road_walk`, `warp`, `grudge`, `trait`, `injure`, `march_end` (fields: header of `scr_story_prologue_ops`).

Step 41 removes `march_end` and adds `named_hit`, `slowmo`, `greywash`, `freeze_pose`, `fire_arrow`, `hud_label` and `throwers.gauntlet` (fields: header of `scr_story_gauntlet`). Part B adds `raid_volley`, `raid_fight`, `raid_strike {actor, target}`, `key_drop`, `spawn_ahead {slot, def, tiles}`, the condition `village_left()`, `hero_hidden`, `side`, `free_spots`, `free_hero`, `wound`, `aggro`, `vitals`, `toast`, `prologue_complete` (`scr_story_raid`), `tutorial`, `chevron` and the expression `tut_done()` (`scr_story_tutorial`).

## Expressions
Numbers, `'text'` / `"text"`, `true`, `false`, `$var`, `! - * / + < <= > >= == != && ||`, parentheses. Max 256 characters, depth 16. Functions: `flag(k)`, `var(k)`, `has_item(id[, n])`, `level()`, `stat(id)`, `time_hour()`, `quest_state(id)`, `rep(faction)`, `disguised()`, `talking()`. Add more with `story_expr_register(name, min, max, fn)`.

## `datafiles/data/markers.json`
`{"schema": 1, "maps": {"<map id>": [{"id", "x", "y", "facing", "tags": []}]}}`, tile coordinates. API: `world_marker(map, id)`, `world_marker_ids(map)`.
