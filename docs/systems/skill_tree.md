# System: skill tree (Step 26)

Prefix `tree_` (+ `ui_tree_` for the screen). Scripts: `scr_tree` (Magic: data, rules, stage, recompute, systems, save),
`scr_tree_ui` (UI: the screen), `scr_tree_dev` (Debug: console), `scr_tree_selftests` (Magic). Data: `data/skill_tree.json`
(225 nodes, 7 branches: Step 28), `data/text/en_tree.json`, balance `tree.*`. Schema: `docs/schemas/skill_tree.md`.

## 1. Model
- **Ranks** (`id -> rank`) are the only state. Everything else (stat modifiers, spell modifiers, known spells, legion bonuses, passives,
  perks) is derived by `tree_recompute()`, which removes everything tagged `tree:` and applies the aggregate of `tree_expected(ranks)`
  again. It is idempotent and runs on commit, reset, load (fix-up), level-up, hero (re)spawn (`tree_update`) and system registration.
- **Rules are pure over a ranks struct** (the live one or a staged copy): `tree_buy_check`, `tree_refund_check`, `tree_eval`.
  Buy needs: live (system registered), prerequisites (`requires_all` / `requires_any`, `id:min_rank`), gate (branch points spent
  EXCLUDING the node's own ranks), exclusion group free, below max rank, points. A refund is allowed only when every learned node still
  qualifies afterwards; otherwise `tree_refund_check` returns the blocking node's id and the UI names it.
- **Points.** The Step 18 record (`stats_skill_points`) is the single pool. Earned = 1 per level from L2 + 1 per 10th (109 at L100,
  `tree_points_earned`), granted = `tree_grant(n)` (quests, rituals, dev `points skill`). Invariant: earned + granted = spent + available
  (`tree_audit`, selftest). `tree learn` (dev) counts the cost as granted so the invariant holds.
- **Respec.** Free while the hero is level <= 10 (balance `tree.respec_free_until`); above, `ceil(level / 5)` Souls per refunded point
  (`tree_respec_price`, balance `tree.respec_souls_div`, the Step 24 price). "Reset all" stages every rank as refunded; the price is the
  sum. Gold: `TODO(step-35)`.
- **Staging** (`tree_stage_*`): a copy of the ranks + undo / redo history. Buy, refund, swap (one history entry), clear all, reset;
  commit validates the whole staged state, pays Souls, applies ranks and points, recomputes once, emits events. A refused commit changes nothing.
- **Planned nodes** are grey and refuse with "Requires <system>"; `tree_system_register(name)` makes them live at once (no restart).
- **Effects through hooks only**: `stats_mod_add` (Step 18 stack, <= 64 per actor, one modifier per (stat, op)), `spell_mod_set` +
  `spell_source_set` (new in scr_spell: source-keyed modifiers on the hero's version of a spell; known-spell sources), `legion_bonus_set`
  (Step 25), `tree_has_passive` / `tree_has_perk` tables.

## 2. Starter Reanimation branch (29 nodes, gates 0 / 3 / 7 / 12)
Spells: Raise Dead (root, cost 1: the very first point; owner wish) and Soul Harvest. Capacity and limits (6): Command Training, Bone Servants
I-III, Greater Binding I-II. Minion strength (8): Sturdy Bones I-II, Undying Vigor, Vicious Strikes I-II, Growing Dead (level cap), Shared
Spoils (XP share), Unbreakable Bond (bond gain). Raising craft (10): Swift Raising / Efficient Raising (exclusion pair), Reaping Rhythm,
Soul Siphon, Reanimator's Study (spell XP), Steady Hands I-II (fail reduction), Grave Artisan (quality), Slow Decay, Master Reanimator.
Planned (3): Soul Vessel Affinity, Necropolis Crew, Raise Fallen Link. Names and numbers are tunable; Step 28 extends, never renames ids.
`spells.json` defaults no longer list Raise Dead / Soul Harvest (tree-gated; an older save that listed them loses them until the tree
unlocks them again; the spent points are unspent in that save).

## 2b. Full tree (Step 28)
225 nodes (Reanimation 39, Death Magic 36, Blood & Life 30, Curses & Hexes 30, Spirit & Shadow 30, Survival & Craft 31, Dominion 29), gate tiers
0 / 3 / 7 / 12 / 18 / 26 / 34 (a node's gate follows its column: x 0-2 = 0, 3-5 = 3, 6-8 = 7, 9-11 = 12, 12-14 = 18, 15-17 = 26, 18+ = 34). Every
branch has a root (a `<school> Attunement` stat node, Reanimation: Raise Dead) and a capstone. 45 spells come from the tree: NO spell is known at level 1 (owner decision; `spells.json` defaults are empty, the hotbar starts empty,
the first skill point arrives at level 2). The seven former starters (Bone Shard, Life Drain, Curse of Weakness, Bone Spike, Corpse Explosion,
Grave Chill, Spectral Ward) have a 1-point unlock node at gate 0 under their branch root (`<spell>_node`); their mastery nodes now need it. Learned
spells are NOT slotted automatically: open the Skill Book (B) and assign. Their other tree nodes are improvements (power / cost / cooldown / range / duration). Total cost is about 750 points against about 130 earnable
(~17%, the design wants ~40% fillable): balance debt, tune by lowering rank counts or raising points per level in `balance.json`.
New systems in `balance.json tree.known_systems`: `minion_lines` (Bone Golem, Call Wraith, Army of the Dead) and `soul_sight`.
Survival & Craft is mostly `system_perk` nodes waiting for the Step 66-70 crafts; its live nodes are stat mods and Necrotic Salve.
Content was generated once by a throw-away script; `skill_tree.json` / `spells.json` are the source of truth. Ids are never renamed.

## 3. Screen (K; action `skill_tree`, pad RB + Back)
- Seven branch tabs (Q / E, LB / RB); the empty ones show a note and a node count. One canvas per branch: drag to pan (right stick),
  wheel (triggers) zoom 0.5x-2x in 0.25 steps, eased and clamped to the branch; overview minimap (cached surface, rebuilt when lost) with the
  viewport box, click / drag to jump; search + filter dim non-matching nodes.
- Node states differ by frame shape and overlay icon: locked (octagon, padlock), available (rounded square, plus), learned (chamfered double
  border, check), maxed (spiked gold frame, star), excluded (dashed hexagon, cross), planned (dashed square, gear). Rank pips under multi-rank
  nodes; connectors lit when the prerequisite is met. Focus moves to the nearest node in the pressed direction.
- Left click / Accept = buy one rank (staged); right click / `R` / pad X = refund one; buying into an exclusion group offers a swap.
  `F` / pad Y or the Confirm button commits; `Z` / `Y` undo / redo; closing with staged changes asks Apply / Discard / Keep editing.
- Tooltip: rank n/max, cost, "now -> next" values, prerequisites with check / cross icons, gate progress, exclusions, the first unmet reason,
  and what blocks a refund. A toast announces unspent points on level-up.
- Layout fits 640 x 360 (BODY font only).

## 4. Budget
Recompute <= 2 ms for 250 nodes (selftest asserts < 6 ms in the VM; `tree` reports the last value). Screen draw <= 1.5 ms per frame for 250
nodes (bucket-grid culled, no allocation per frame, text built on change only); F3 line `tree:` shows nodes, last recompute and the screen's
frame ms + visible nodes. `tree stress 250` builds a 250-node synthetic tree in one branch. The staged state is evaluated once per change
(`tree_eval`), never per frame. Minimap surface: one per screen, freed on pop.

## 5. Console (DEBUG)
`tree`, `tree learn <id> [rank]` (free), `tree reset`, `tree validate`, `tree hash`, `tree grant <n>`, `tree stress <n>` (0 = real),
`tree system <name>`. `points skill <n>` is a grant.

## 6. Selftests
`tree.data`, `prereqs`, `gates`, `exclusion`, `refund_blocking`, `stage_history`, `points_invariant`, `respec_costs`, `planned_live`,
`effects`, `idempotent_walk` (200 random buy / refund commits: hash == fresh recompute, registry readback, invariant), `save_roundtrip`
(including a removed node id), `validator`, `text`; `ui.tree_flow`.

## 7. Art (`tools/art/sets/skill_tree.py`, `gen_skill_tree.py --check`, preview `skill_tree_preview.py`)
Node frames x 6 states (32x32), overlay icons (10x10), pips (5x5), emblems x 7 (16x16), 25 glyph icons x 7 branch tints (24x24).
Review log (2026-12-06): defects found in the first sheet and fixed: (1) hand read as a boot (now four separated fingers, palm, thumb), (2) door read
as a battery (now an arched doorway with planks), (3) link read as a no-entry sign (now two chain links), (4) the excluded frame was too dark
(brighter dashed border), (5) the Reanimation emblem was a blob (now an ankh). Still weak: the fang reads as a funnel at 1x.
Deviations: connectors are drawn as thick rectangles in code (no connector tiles); the art keys are `ui/tree_*` and `icons/tree_<branch>/<glyph>`
(the art validator allows three-part keys).

## 8. Debt
- Learning a spell does not auto-slot it on the hotbar (`spell_learn` is shared with the selftests); a "slot it now?" prompt on learn is a later nicety.
- TODO(step-35): gold respec. TODO(step-27): Skill Book, evolution choice, loadouts.
- Passive `master_reanimator` and every `system_perk` have no reader yet (their own steps). `spell_mod` fields other than `extra.xp_bonus` of an `extra.*` key are unread (none used).
- The screen is unverified in GameMaker (layout at 640 x 360, pad focus / zoom, minimap surface, perf with 250 nodes); the Python side is verified.
