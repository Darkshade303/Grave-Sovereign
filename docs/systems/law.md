# Law, crime, reputation (Step 52, Part A)

Status: **Part A compiled and selftested by the owner (14 / 14, 2026-12-10); Part B written 2026-12-11, not compiled or played** (KI-057).
Part B adds `scr_law_seen` (suspicion, disguise, minions in town) and `scr_law_hunt` (bounty hunters), HUD concealment pips, `rep()` / `disguised()` in dialogue. Art (12 x 12 icons, wanted poster) is not drawn.

## Scripts
| Script (IDE folder) | What |
|---|---|
| `scr_law` (Society) | state, standings, town deeds, notoriety, Infamy, pure rules, daily hook, save module `law` |
| `scr_law_crime` (Society) | `crime_commit`, witness scan, reports, bounty / heat, Empire couriers, the hero hitting somebody |
| `scr_law_guard` (Society) | guard stages, relation hook, warnings, arrest countdown, arrest choice, jail (pay / serve / escape), knock-down |
| `scr_law_dev` (Debug) | console and the 14 `law.*` selftests |
Data: `crimes.json`, `law.json`, `factions.json` (extended), balance `law.*`, text `en_law.json`; all written by `tools/law/build_law_data.py`
(re-run is safe). `tools/npc/build_memory_data.py` gained four memory types (appended, so saved type indices do not move): `trespass`, `arson`,
`grave_robbing`, `summoning` (heresy uses `necromancy_seen`).
Prefixes: `rep_` (standings, town reputation, notoriety, Infamy), `crime_` (crimes, bounty, guards, jail), helpers `crime__`. No new prefix.

## Design (the 🧠 note)
**Pipeline.** `crime_commit(type, perp, victim, px, py, map, args)` -> jurisdiction = the town whose plan covers the position (none: nothing happens; lawless
culture: nothing happens) -> witnesses (`crime_scan`: an NPC with a body, tile line of sight within 12 tiles by day / 7 at night x culture detection, or inside the
crime's hearing radius; cap 32) -> Step 49 memories through `npc_witness` -> a **guard** among them registers it at once, otherwise every civilian queues a **report**
(10-60 game minutes, hash of (witness, minute)). A report is dropped when the witness is dead or gone, when the town has no living guard, or when another report of the
same case (`cid`) was filed first. Registering adds bounty, heat (severity x 8, cap 100), a negative deed to the town, a faction standing hit (the town's faction),
a prosperity modifier (`town_mod_add "crime"`), and a notoriety / Infamy gain at witness time (severity x 2, crime infamy x2 for a notable victim).
**Jurisdiction state** (per town, saved): bounty, heat, `sent` (last bounty carried by couriers); transient: stage, warning, arrest countdown, attack-until.
**Stage** (= the town alert level, `crime_stage_calc`, pure): ATTACK when a guard was struck / the hero resisted (30 game minutes) or heat >= 25 and bounty >= 400;
ARREST when heat >= 25 and bounty >= 1; WARN while a warning runs; else NONE.
**Guards.** All guards of a town share the stage (the spec's per-guard FSM is per town here). WARN: warn-first crimes (trespass, summoning) seen by a guard start an
8 s countdown with a toast; leave and nothing happens; stay and the crime is registered and the heat raised to 25 so the guards act. ARREST: a guard with a body within 10
tiles (7 at night) and line of sight starts a 6 s "surrender" countdown (resets when nobody sees the hero); at 0 the arrest choice opens. ATTACK: `actor_set_relation_hook`
makes every guard of that town hostile to the hero, so Step 47's fighters attack with no new AI. A hero death caused by such a guard with a bounty under 1,000 is
an arrest (Step 37 death intercept: revive at 10 %, no Remains).
**Jail.** Arrest choice (`ui_modal_open`): pay the fine (= the bounty, Commoners standing -5, bounty cleared, nothing confiscated), serve (`clamp(bounty / 100, 1, 7)` game
days through `sim_catch_up(..., "jail")`, stolen / `illegal` items go to `evidence[town]`, the hero is placed at the door of a barracks / guard post / watchtower, bounty and heat
cleared at the end), or resist (attack stage). Escape: `crime_jail_escape()` (console `jail escape`; the jailer's key / lockpick is a Step 58 stub) ends the term with +30 heat
and +100 bounty.
**Save** (module `law` v1, order 165, after towns / npcs / sim): standings, deeds, notoriety, Infamy, bounty / heat / sent per town with a record, pending reports, couriers,
filed case ids (3 days), next case id, jail state, evidence, hunters (empty until Part B). Suspicion and guard timers are transient.
**Failure modes handled.** Bounty / heat desync: both live in one state and every change goes through `crime_set`, `crime_apply`, `crime__clear`, `crime_day`. Endless pursuit:
the ATTACK flag expires after 30 game minutes unless the bounty is >= 400 *with heat >= 25*, and heat falls every day. Witness spam: one case id per act, a report per witness
but one registration per case; `actor_damaged` makes one assault case per victim per 10 game minutes. Unwinnable jail: pay, serve and (stub) escape all exist; poor hero is
offered the other two. Every guard hostile: only the guards of the one town in ATTACK, only while the stage lasts, never other towns.

## First offence (caution)
A crime row with `caution: true` (theft) that a guard witnesses is not registered at once when the town has no bounty on the hero and no caution was given there in the last `law.caution.days` (7):
a modal asks the hero to hand back the stolen items (stack meta `stolen`) and pay a fine equal to the bounty, which goes to the town treasury (`town_log` entry, event `caution_paid`).
Refusing, or not having the crowns, registers the crime as normal. Either answer starts the 7-day clock (`caution_day`, saved). Civilian reports are never cautions.

## Part B: being recognised, disguise, minions, hunters
**Suspicion (`scr_law_seen`, 10 Hz, only in a town with law).** Every observer with a body (Active needs a tile line of sight, Near the radius) keeps a transient suspicion 0-100 of the hero. Per second it rises by
`3 x band factor (tainted 0.5 / marked 1 / defiled 2) x (1 - 0.8 x disguise / 100) x culture detection x perception x role (Cleric 2, Inquisitor 2.5)`; `perception` is 0.6-1.4 spread over npc ids
(golden-ratio sequence, no dice); the disguise is the Step 29 strength x (1 - notoriety / 100). Who notices: tainted (25-49) only Clerics and Inquisitors within 4 tiles, marked (50-74) also guards within 8, defiled (75+) anyone within 12
(all x detection: imperial 1.5, frontier 0.8). Visible minions add +10 a second to everyone who sees them (inside sight); a necromantic cast (`spell_cast_completed` of a spell with Taint, or `raise_performed`) adds +30 once to everyone who sees it and, if anybody did,
breaks the disguise. Out of sight it falls 5 a second. 40 = suspicious, 70 = alerted, 100 = exposed: the crime `heresy` (witnesses = the exposers plus the scan) and, with a guard among them, an arrest; one exposure per town per 30 game minutes.
The hero's **concealment** (highest suspicion: hidden / suspicious / alerted / exposed, exposed is held 10 s) is `crime_conceal()`, event `concealment_changed {state}`, four pips beside the Taint icon on the HUD.
Odds table (1,000 observers, a Cleric 3 tiles away, 20 s, imperial town; console `law table`, held to +-3 % by `law.disguise_table`): Taint 0: 0 / 0 / 0 %; Taint 30 (tainted): 36 / 0 / 0 %; Taint 60 (marked): 100 / 59 / 0 %; Taint 90 (defiled): 100 / 100 / 1 % (disguise 0 / 50 / 100).
**Disguise.** Sources by id: `cloth:<item>` from equipped hoods (`law.json disguise_items`: linen / rag / leather / hangman's hood, 30; tabards have no item yet), `illusion*` for the Step 28 spell (70, a placeholder spell today), `dev`. `disguised()` is true at strength >= 30.
A witnessed fight (assault / murder case with a witness) or necromancy in view removes `cloth:*` and halves `illusion*` for 5 game minutes (then it returns to full if it had time left). The `disguise` tree system is registered, so planned disguise nodes are live.
**Minions in town.** An active minion in a town with law starts a `summoning_in_town` case: seen by a guard it is an 8 s warning (store the minion and nothing happens); seen only by civilians the report is dropped if the minion is gone by then. Frontier towns do not mind unless a minion attacked
somebody in the last 10 game minutes; outlaw camps (lawless culture) have no law; stored minions are never counted.
**Bounty hunters (`scr_law_hunt`).** Daily hook, on every 7th day: an Empire-wide bounty (the highest in an Empire town) of 1,000+, heat 40+, the last crime 5+ days old: 25 % (hash of the week) -> 1-3 Rogue / Ranger people (job `bounty_hunter`, level hero +-3)
are made in the Empire town nearest the hero's last known place (`lk`: where a crime was last registered). They travel as a record (150 tiles an hour), wait while the hero is in a town, then are placed near the hero (`sim_agent_place`). Under 1,500 crowns they offer surrender (the arrest choice);
at 1,500+ or after a refusal they attack (relation hook). A party ends after 10 days or when all are dead. Console `hunters`, `hunters spawn`.
**Reputation effects.** Dialogue `rep()` and the `rep` effect, shop prices and refusal (`shop_rep`), fast travel (`crime_wanted`) are wired (part A). Quests need no new field: an availability condition can say `rep('commoners') >= 10` (the Step 37 expression).

## Standings and bands
Factions: `player, monsters, wildlife, commoners` (Step 15, relations unchanged) + `holy_empire, adventurers_guild, outlaws, veiled_hand`. `factions.json` keeps the Step 15
words (hostile <= -30, friendly >= 20, else neutral); the numeric matrix is `balance.json law.matrix` (`rep_faction_value`). Standing -100..100 per faction, the hero starts at
`holy_empire` -40. Bands (`rep_band`): hated <= -60, hostile <= -30, wary <= -10, neutral < 10, friendly >= 10, trusted >= 40, revered >= 70. **Step 38's dialogue bands were
updated to match** (`balance.json dialogue.bands`, `dlg_band`): hostile -40 -> -30, plus `hated` and `revered`; a set without `greeting_hated` falls back to `greeting_hostile`,
without `greeting_revered` to `greeting_trusted`. Dialogue `rep('<faction or town id>')` and the effect `rep` now read / change standings (`crime_rep_value`, `crime_rep_add`).
Town reputation = `rep_town_total(town)` = Step 49's `rep_town(town, hero)` + the deeds of the law (cap +-60, they fade 0.5 a day toward 0). Notoriety 0-100 per town (-0.5 a day, crackdown at
70: `rep_crackdown`). Infamy 0-1000, -0.5 a day, tiers by `rep_infamy_tier` (unknown / known / notorious / feared / calamity).

## Bounty, heat, couriers
Bounty per crime: `crimes.json` (base + per victim level + per item value). Heat decays 3 a day (6 while the hero is in no town), the bounty 1.5 % a day only while the heat at the
start of the day is under 25 (400 at heat 20 reads 344 after 10 days). A bounty of 500 or more in an Empire town (`faction holy_empire`) sends a courier to each other Empire town,
arriving in 3-6 game days (`crime_courier_delay`, hash of town and minute); on arrival that town's bounty becomes max(own, carried) and its heat at least 25. Another courier is sent
when the bounty grows by 100 beyond the last one. (Step 49's carriers carry memories only, so these are records of their own.)

## Differences from the step text
- `restricted` is a list in `law.json` (`restricted_plots`, `jail_plots`), not a flag in `plot_types.json` (that file has a strict schema); Step 46's "house locked for the night" trespass has
  no hook yet (`TODO(step-52)`).
- The guard stage is per town, not per guard body. Guards do not walk to the hero for an arrest: the countdown runs while one sees the hero within 10 tiles (`TODO(step-52)`).
- Warn-first applies to trespass and summoning; non-fatal assault registers at once (a guard who sees it is a witness).
- The law collects its own witnesses (`crime_scan`) and does not consume `npc_report_filed` (Step 49's reaction event stays informational).
- A guard-less town files nothing (reports are dropped). Murder is not detected from damage events: Step 55 calls `crime_commit("murder", ...)`; the killing blow raises no assault.
- Cells: the hero is held at a plot door, not in a cell interior (Halvern's Step 40 cells map is not reused; `TODO(step-52)`).
- `weapons`: no knock-down damage type exists, so "guards use knock-down damage" is the death intercept described above, not a damage mode.

## Events
Emits `crime_committed {type, perp, victim, town_id, pos_x, pos_y}`, `crime_witnessed {type, town_id, count, guard}`, `crime_reported {type, town_id, cid, amount}`, `npc_reported {npc_id, town_id, type}`,
`bounty_changed {town_id, bounty, heat}`, `guard_alert {town_id, level}`, `guard_warn_cleared {town_id}`, `arrested {town_id, bounty, how}`, `jailed {town_id, days, bounty}`, `released {town_id, how fine|served|escaped}`,
`rep_changed {scope faction|town, id, old, value}`, `infamy_changed {old, value, tier, tier_old}` (`new` is a GML keyword, so the payload field is `value`). Consumes `npc_died`, `actor_damaged`, `sim_catchup_finished`. Part B adds `concealment_changed`, `legion_*`,
`spell_cast_completed`, `raise_performed`, `taint_band_changed`, `disguise_changed`, `town_tier_changed`.

## Console
`crime <type> [victim]`, `bounty [town]`, `bounty set <town> <crowns>`, `heat`, `heat set <n>`, `rep <faction|town>` (Step 49's command, now also for factions), `rep add <faction|town> <delta>`,
`infamy [n]`, `jail <town>`, `jail escape`, `evidence [town]`, `hunters`, `law`. (The spec's `bounty [town] [set n]` / `heat [set n]` are split into two-word commands: the console allows at most two words.)

## Budget (unmeasured)
`crime_update` runs at 10 Hz: a loop over towns with a record (<= 35) and, in a town, one plot scan (restricted plots) and, when ARREST, one actor query. A crime: one actor query + `npc_witness`
(Step 49) + <= 32 records. Daily hook (Sim order 500): one pass over the towns with a record, notoriety and deed maps, `crime_day` target <= 1 ms (`law` prints the max).

## Debt / TODO
`TODO(step-52)` guard bodies approach and cuff the hero, cell interior, Halvern's cells, trespass into a house locked at night; art for the concealment states / wanted / jail / alert / suspicion icons and a wanted poster; hunters are placed in the Sim near the hero and fight through the normal NPC combat (unverified in play); tabards and the guild / Empire disguise items do not exist yet; `TODO(step-54)` arson calls `crime_commit("arson", ...)`; `TODO(step-55)` murder, avengers; `TODO(step-58)` pickpocket / lockpick, the jailer's key;
`TODO(step-66)` grave-digging; stolen items need the `stolen` stack flag (`meta.stolen`) set by whatever steals them; evidence is stored but cannot be reclaimed except by hand yet.

## HUD hover (2026-12-11)
Hovering the taint icon, the disguise mask or the suspicion pips (top left, under the bars) shows a tooltip with the value and what it means
(`hud__taint_tip`, text keys `law.hud.*`, thresholds from `law.seen.t_susp / t_alert / t_expose`). Unverified in game (KI-057).
