# GAME DESIGN BIBLE — Project NM ("Grave Sovereign", working title)

Canonical source for numbers, rules and content scope. Every step prompt follows this. Numbers marked *(tunable)* start here but must live in `balance.json` / data files, never in code. All names are placeholders. Tone: dark fantasy; **no explicit gore** (ichor/dust instead of blood, torture is implied and off-screen), **no sexual content, no child characters** anywhere in the game.

---

## 1. Vision and pillars

**One-liner:** From condemned heretic to calamity of the Holy Empire — build a legion of the dead in a world that keeps living, trading, fighting and remembering without you.

1. **From Condemned to Calamity** — a power-fantasy arc driven by revenge, from a shackled prisoner to a continent-shaking necromancer.
2. **Command the Dead** — collect, grow and *risk* a legion. Minions that die in the field are gone forever, so every fight is a decision.
3. **A World That Lives Without You** — NPCs, monsters, towns and economies simulate on their own; the player is one actor among many.
4. **Do Anything, Face Consequences** — fish, cook, hunt, craft, join the guild, murder, burn a town. The world remembers and reacts.
5. **Mastery Through Use** — everything levels by doing: character, each spell, each life skill, each minion, each NPC.

## 2. Story skeleton (proposal — edit freely before Step 72)

- **Premise:** a soul is reborn into the body of a young necromancer in the Holy Aurelian Empire, which executes dark-class users on sight. Captured in **Halvern** (Inquisition cells), interrogated by **Inquisitor Vane**, and marched many days to **Mournvale** (execution on Gallows Hill, far from holy soil). Villagers pelt the prisoner with rotten vegetables and rocks. As the blade rises, **bandits raid Mournvale**; in the chaos the prisoner escapes into the **Greymoor Marches** with hate in his heart.
- **Cast (placeholders):** Inquisitor Vane (early antagonist) · Brother Corwin (jailer) · Marek (executioner) · Ser Haldane (guard captain) · Old Tobin (cellmate) · **Maera**, an echo of a dead witch bound to the Hollow Crypt who mentors you · High Cardinal Seraphiel · Saintess Elowen · Emperor Solanus VII · the **Pale King** (ancient lich sealed beneath the Empire).
- **Twist for later acts:** the Empire's holy relics are bound souls; the founding Saints were necromancers who sealed the Pale King. The Empire's hatred hides its own necromancy.
- **Acts:** Prologue (Halvern → Mournvale → escape) · **I Ashes** (L1–15: survive, awaken, Hollow Crypt hideout) · **II Grave Whispers** (L15–35: guild in disguise, the Veiled Hand cult, first grudge kills) · **III The Pale Crusade** (L35–60: the Empire hunts you; war on the frontier) · **IV Crown of Ash** (L60–85: take the fight to the heartlands) · **V The Hollow Throne** (L85–100: siege of Solenne, the Emperor, the Pale King; multiple endings: Sovereign, Liberator, Ash, Lich, Redemption).
- **Grudge List:** created in the prologue (jailer, inquisitor, executioner, guard captain, the named villagers who hit hardest) and extended later. Each entry tracks alive/dead/location rumours and gives unique revenge rewards. Adults only; no child targets.

## 3. Long-term engagement design (months to years)

| Timescale | Loop |
|---|---|
| ~5 min | fight → corpse → loot → raise/harvest → level a spell |
| ~30 min | clear a nest / finish a quest / explore a POI / craft a batch |
| ~2 h | dungeon + boss, a town's story, a region push |
| ~10–20 h | a region/act: new tier of spells, minions, gear, a town you changed |
| 100+ h | mastery builds, conquest of the Empire, home base, New Game+ |

Longevity levers (all must be designed in, not bolted on): **(1)** a build space far larger than one playthrough (tree fill ≈ 40%, spell evolutions, legion composition); **(2)** emergent stories from the living world, readable through the **World Chronicle** and rumours; **(3)** Nemesis monsters and the Grudge List; **(4)** home base (Necropolis) and Legion Hall with Hall of the Fallen; **(5)** collections (bestiary, recipes, fish, lore pages, trophies, titles, achievements); **(6)** mastery tracks (spells 1–10, life skills 1–100); **(7)** endgame: Abyssal Rifts (scaling dungeons), world bosses, escalating Empire Crusades, **Dark Ascension** (New Game+ with world tiers/modifiers, carry-over of skills/titles/one legacy minion); **(8)** seeds and "World Decrees" (yearly modifiers) so each world differs; **(9)** data-driven content so new regions/monsters/spells can be added with repeatable prompts (`prompts/repeatable/`).

**Difficulty & modes:** Normal / Hard / Hardcore (permadeath after 3 *Soul Fractures*) / Ironman (autosave only). Sliders: *Learning Intensity* (Off, Low, Normal, High, Brutal), *World Aggression* (Peaceful, Normal, Hostile), *Death Penalty* (Light, Normal, Harsh). Peaceful-sim option lets people just live in the world.

## 4. World

- One seamless overworld: **2048×2048 tiles**, 64×64 chunks of 32×32 tiles, generated offline with a fixed seed from a hand-editable blueprint (`world_blueprint.json`) plus overrides (`world_overrides.json`). Crossing the map on foot ≈ 6–8 minutes; roads, shrines and fast travel shorten trips.
- Dungeons, crypts, mines, castles and special scenes are separate maps entered through portals. Small buildings and house interiors are on the overworld (roof fades). Level bands are guides, not walls: danger and a few story gates keep you honest.

| # | Region | Macro position | Theme | Monster levels |
|---|---|---|---|---|
| 1 | **Greymoor Marches** | SW | moors, cairns, farms; Mournvale, Hollow Crypt (**start**) | 1–10 |
| 2 | Thornwood | S | dense forest, goblin tribes | 5–14 |
| 3 | Brookfen | S-centre | marsh, bog hags, rats, mosquito swarms | 8–16 |
| 4 | Saltcoast | SE coast | fishing towns, smugglers, crabs | 12–24 |
| 5 | **Aurelian Heartlands** | centre | rich farmland, holy cities, capital Solenne; heavily patrolled | 15–50 (no ambient monsters: elite guard patrols and rare outlaw bands) |
| 6 | Stonemark Foothills | centre-W | hills, quarries, ogres | 14–24 |
| 7 | Hollow Forest | W | ancient forest, treants, trolls, ghouls (hostile druids come later as NPCs) | 22–35 |
| 8 | Ironvein Mountains | centre-N | mines, dwarf ruins, golems | 25–38 |
| 9 | Sunken Marsh | SE | drowned ruins, lizardfolk | 30–42 |
| 10 | Cinder Barrens | E | badlands, canyons, fire things | 35–50 |
| 11 | Frostmarch | NW | tundra, ice giants, wyverns | 40–55 |
| 12 | Gloamwood | W-NW | cursed forest, vampires, banshees, werewolves | 45–60 |
| 13 | Bonefields | E-SE | ancient battlefield, undead, corpse piles | 50–65 |
| 14 | Ashen Wastes | NE | volcanic ash desert, demons | 60–75 |
| 15 | Drowned Coast | far E | sunken city, leviathans | 65–80 |
| 16 | Wyrmspine Peaks | N | dragon mountains | 75–90 |
| 17 | **Void Reach** (outback) | far NE | reality-torn wastes, apex horrors | 90–100 |

Settlements (target, tunable): 1 capital (Solenne) + 5 cities + 9 towns + 12 villages + 8 hamlets = 35, plus ~12 outlaw camps, ~60 dungeons/POIs, ~400 spawn zones/nests, ~40 Grave Shrines (waystones). Halvern (holy town) is a tier-3 town; Mournvale a tier-1/2 village.

## 5. Progression

- **Levels 1–100.** `xp_next(L) = round(60 × L^1.85)` *(tunable)* ≈ 10.5 M total. Target kills per level: ~8 (L1–10), ~25 (L30), ~60 (L60), ~120 (L90). Kill XP shrinks for monsters ≥ 5 levels below you (×0.1 at −10) and grows for higher ones (cap ×1.5).
- **Per level:** +5 attribute points, +1 skill point (from L2). **Every 10th level:** +3 extra attribute points, +1 extra skill point, a new Title, and the next spell tier becomes available. Totals ≈ 525 attribute points, ≈ 110 skill points (+≈ 20 from quests/rituals).
- **Attributes (6):** Might (melee/physical damage), Vigor (max HP, regen, poison/disease resist), Agility (move/attack speed, crit, stamina), Intellect (spell power, max mana, spell XP gain), Willpower (mana regen, curse/mind resist, cast stability), Command (legion capacity, minion strength, quality of raised dead, active minion limit).
- **Per-point effects (starting values, tunable):** Might +1.5% physical dmg · Vigor +8 HP, +0.05 HP/s · Agility +0.4% move speed (cap +40%), +0.4% attack speed, +0.25% crit, +1 stamina · Intellect +1.5% spell dmg, +5 mana, +0.8% spell XP · Willpower +2% mana regen, +0.5% status resist, +0.3% interrupt resist · Command +1 legion capacity per 2 pts, +1% minion HP/dmg, +1 active minion per 25 pts.
- **Milestones:** every 10 points invested in an attribute (10, 20, 30 …) grants a milestone bonus whose size escalates (`base × k` at 10k points) and named perks at 25/50/75/100. This is how "at every 10 levels it gives more" is honoured both per attribute and per character level.
- **Resources:** HP, Mana (*Essence*), Stamina (dodge/sprint), **Souls** (spendable necromancy currency), **Taint** (0–100 meter, see §6).
- **Death:** respawn at the last activated Grave Shrine; your *Remains* (50% of your carried crowns) wait at the death spot for 3 game days; stored/summoned minions are auto-stored unharmed; Hardcore = permadeath after 3 Soul Fractures.
- **Time to reach (hours of play, tunable):** prologue + L1–10: 3 · L10–25: 10 · L25–40: 15 · L40–60: 30 · L60–80: 40 · L80–100: 60+.

## 6. Necromancy

**Spells:** ~45 at launch in 7 schools. Each spell has levels 1–10 with its own XP bar, `xp_next ≈ 40 × 1.45^(n−1)` use-points *(tunable)*; use-points per cast = 1 + hits (≤ 3) + kill bonus 2, scaled by target level vs spell tier. Spell levels raise damage/healing, lower cost/cooldown, extend range/duration. **Mastery milestones** at levels 5 and 10 (a choice of 1 of 2 evolutions for ~20 key spells). Targets: level 5 after ~2–3 h of regular use, level 10 after ~15–20 h.

**Skill tree:** 7 branches, ~220 nodes, max-rank 1–5 each; the player can fill ≈ 40%. Nodes: unlock spell, passive, stat mod, spell mod, legion mod, system perk. Nodes tied to systems not yet built are `planned` and auto-enable when that system registers. Respec: free until L10, then costs Souls/crowns.

| Branch | Theme | Examples |
|---|---|---|
| Reanimation | raise & strengthen the dead | Raise Dead, Legion capacity, minion evolutions, Bone Golem, Wraith, Army of the Dead (capstone) |
| Death Magic | offence | Bone Shard, Bone Spike, Corpse Explosion, Death Coil, Grave Chill, Soul Rend, Reap |
| Blood & Life | drain/vitality | Life Drain, Blood Pact, Transfusion, Hemorrhage, Crimson Veil |
| Curses & Hexes | debuffs | Weakness, Decay, Fear, Doom, Plague spread, Blood Moon Ritual (capstone) |
| Spirit & Shadow | utility/defence/stealth | Spectral Ward, Shadow Step, Shadow Cloak, Soul Sight, Disguise, Possess |
| Survival & Craft | life-skill perks | fishing/cooking/hunting/mining/herbalism/alchemy/bone-craft perks |
| Dominion | infamy/late-game | Terror aura, Raise Fallen (NPC corpses), Siege Legion, Necropolis upgrades, Apotheosis |

**Corpses & souls:** every kill leaves a corpse (decays: fresh → rotting → bones → gone; 1–6 game days depending on size, weather, scavengers). Souls are harvested from fresh corpses (spell or perk) and spent on high-tier raising, evolutions, respec, crafting and rituals.

**Raise Dead:** needs a valid corpse, Mana, free legion capacity and (tier ≥ 4) Souls. Minion level ≈ `clamp(floor(corpse_level × (0.6 + 0.04 × raise_spell_level)), 1, hero_level)` *(tunable)*. Quality from corpse freshness. Failure chance at low spell level. Humanoid/NPC corpses are only raisable after the Dominion perk (Step 55).

**Legion rules:** capacity points `= 6 + floor(Command/2) + node bonuses + Soul Vessel gear`. Tier costs T1…T10 = 1,2,3,5,8,12,18,26,38,55. Active (summoned) limit starts at 2, +1 per 25 Command and perks, ≈ 10–12 max. Stored minions are safe; **an active minion that dies is deleted forever** (it goes to the Hall of the Fallen). Hero death auto-stores the active minions. Minions level by fighting (XP shared), evolve along lines (e.g., Skeleton → Skeleton Warrior at 10 → Bone Knight at 25), have stances (aggressive/defensive/support/passive), focus-fire, hold, recall.

**Taint & disguise:** Taint rises with necromancy use, decays slowly; high Taint is visible to clerics/inquisitors. Disguises (hooded robe, illusion spell, items) lower suspicion. Summoned minions in towns provoke guards; stored ones are hidden. Holy towns are strict; frontier towns tolerant.

## 7. Combat

Real-time. WASD/left-stick move, mouse/right-stick aim, primary attack, 8-slot hotbar (spells/items), dodge roll (stamina, i-frames), interact, minion commands. Damage types: physical, fire, frost, shock, poison, necrotic, holy. Armor and resists reduce by `100/(100+x)`. Status effects (data-driven): bleed, burn, poison, slow, stun, fear, weakness, vulnerability, regen, shield, curse stacks. Knockback, hit-stop, i-frames, light stagger/poise. Kill credit is tracked (player, minion, NPC, environment) for XP, quests and monster learning.

## 8. Items and economy

- **Rarities:** Common, Uncommon, Rare, Epic, Legendary, Relic. Item level 1–100; affixes (prefix/suffix pools by slot/ilvl); gear tiers T1–T10; ~20 legendary uniques; sets.
- **Slots:** main hand, off-hand/focus (grimoire), head, chest, legs, boots, gloves, cloak, amulet, ring ×2, **Soul Vessel** (legion capacity), bag. **Backpack = slots, not weight:** start 20, bags up to 60. Stash in towns and home.
- **Currency:** crowns (the `gold` field/function name in code means crowns). Prices = `base × rarity × condition × region index × town prosperity × reputation × haggling`. Shopkeepers have crown budgets and restock; black market via the Veiled Hand.
- **Crafting skills:** smithing, alchemy, enchanting, leatherwork/tailoring, bone-craft, cooking, jewelry. Quality poor → masterwork. Repair/salvage.

## 9. NPCs

**Tiers:** *Generic* (randomly generated, replaceable) · *Notable* (named, successor on death) · *Essential* (story-protected until their arc ends). NPC = **Class + Job + Personality traits + Faction + Home/Work + Memories + Relationships**.

**Random generation:** every generic NPC is generated at random, never copied from a fixed list: name, age (18–75), body, appearance (skin, hair, beard, headgear, outfit, dyes), three personality traits, class and job within the town's class weights, starting level and gold, household links. A new game draws a fresh random `world_seed` (or uses one the player types), so each playthrough, and each Dark Ascension world, has different inhabitants; the same seed reproduces the same people. Replacements (apprentices, immigrants, settlers) are generated the same way. Notable and essential NPCs are authored, not random.

**Ten classes (data in `npc_classes.json`):**

| Class | Role | Levels by | Typical jobs |
|---|---|---|---|
| Knight | heavy melee tank, escort | fighting monsters/bandits | guard, captain, caravan escort, paladin |
| Ranger | bow/traps, wilderness | hunting animals & monsters | hunter, scout, forester |
| Mage | arcane ranged | casting at monsters, research | adventurer, court mage, scribe |
| Cleric | healer, holy smite, anti-undead | healing, praying, smiting undead | priest, healer, inquisitor |
| Rogue | stealth, daggers, locks | scouting, stealing, assassination | informant, thief, bounty hunter |
| Merchant | trade, haggling | profitable trades | shopkeeper, caravan master, fence |
| Blacksmith | forging, repair | crafting/repairing | smith, armorer |
| Alchemist | herbs → potions/poisons | brewing, gathering | apothecary, herbalist |
| Farmer | crops, livestock, fishing, cooking | producing food | farmer, fisher, cook, innkeeper |
| Bard | morale, rumours, news | performing, spreading news | tavern bard, town crier |

**Personality traits (3 per NPC from ~24):** brave, cowardly, greedy, generous, pious, skeptical, curious, lazy, diligent, vengeful, forgiving, gossip, secretive, loyal, ambitious, kind, cruel, superstitious, rational, drunkard, honest, thieving, protective, proud.

**Autonomy:** needs (hunger, energy, social, safety, comfort, wealth, purpose) + schedule + utility AI + goal planner with ~40 actions. NPCs level like the player: adventurers by killing monsters, tradespeople by trading/crafting. They remember events, hold relationships, gossip and react (flee/fight/report/forgive). Detailed AI near the player, abstract elsewhere.

**Death & replacement:** a town has population slots by prosperity. When an NPC dies the slot stays vacant for a delay (generic: 1–3 game days × tier factor; notable successors: 5–10 days; essential: only by story), then a replacement arrives (immigrant from a neighbour with surplus or a settler/apprentice) so towns recover but not instantly. Killing too many collapses a town's economy.

## 10. Towns and prosperity

| Tier | Name | Prosperity pts | Population | Guards (gear tier) | Unlocks |
|---|---|---|---|---|---|
| 1 | Hamlet | 0–199 | 6–12 | 2 militia (T1) | houses, well, stall |
| 2 | Village | 200–599 | 14–30 | 4–6 (T2) | smithy, inn, chapel |
| 3 | Town | 600–1,399 | 35–70 | 10–16 + captain (T3) | guild branch, temple, alchemist, palisade |
| 4 | City | 1,400–2,999 | 80–160 | 24–40 + knights (T4) | stone walls, barracks, mage tower, bank |
| 5 | Metropolis | 3,000+ | 180–250 | 50+ with paladins/battle-mages (T5) | cathedral, arena, university |

No settlement ever holds more than **250** NPCs, guards included; only a tier-5 metropolis (Solenne, or a city that has grown into one) gets near that cap. Prosperity rises with successful trade, food security, safety, quests done, buildings, donations; falls with raids, fire, crime, famine, plague, deaths, blockades. Changes are visible: buildings appear/upgrade/decay, guards increase/desert, shop stock changes. Tier changes use hysteresis. Ruined towns can be rebuilt by NPCs (or claimed by the player in late game).

## 11. Guild and quests

**Adventurers' Guild** (halls in tier ≥ 2 towns, HQ in a city): ranks **F, E, D, C, B, A, S** via points and trials; the hero registers under an alias class (e.g. "Mage") to hide necromancy. Quest sources: guild board, story, NPC requests, contracts (Veiled Hand), dynamic world-state quests. Types: slay, hunt rare, clear nest, gather, deliver, escort, investigate, rescue, defend, bounty, assassinate, ritual, fetch corpse. NPC adventurers take the same quests and can **beat you to them**; outcomes are posted. Rewards scale with rank/risk; repeatables have diminishing returns.

## 12. Law, reputation, factions

Factions: **Holy Empire**, **Adventurers' Guild**, **Outlaws**, **The Veiled Hand** (secret necromancer network), **Commoners** (per town), wildlife/monsters. Per faction: standing −100…+100; per town: reputation + notoriety; global **Infamy**. Crimes: assault, murder, theft, trespass, arson, grave-robbing, heresy (necromancy), summoning in town. Witnesses (LOS + memory) → bounty → guards escalate (warn → arrest → attack). Jail: pay fine / serve time / escape. Bounty hunters appear at high bounties. Empire Crusades escalate with Infamy (Step 75).

## 13. Monsters

- **Ecology:** species have habitats, diets, packs, territories. **Spawn sources** (nests, dens, lairs, graveyards, portals) keep spawning up to a cap; unchecked sources grow, raise **monster pressure**, level-drift upward and trigger raids on nearby towns. Destroying a source silences it for a long recolonisation delay. Monsters roam within home ranges, hunt each other, scavenge corpses.
- **Learning model (5 layers):** (1) *Instincts*: senses, memory, morale/fear; (2) *Pack tactics*: weighted tactics (charge, flank, surround, kite, ambush, retreat-to-heal, call help, focus weak, bait minions, break LOS) updated by fight outcomes; (3) *Experience ranks*: Rookie → Veteran → Elite → Champion → Warlord with traits and visible marks; (4) *Nemesis*: named monsters/bandits who remember you, flee when beaten and return stronger; (5) *Species wariness per zone*: counters your habits (kiting, minion-spam, AoE, fire, stealth) within capped limits. Intensity is a setting; adaptation is hinted to the player (shouts, tells, codex notes).
- **Bosses:** multi-phase, telegraphed, scripted intros, unique drops; raising a boss needs a special ritual.
- **Content targets:** ~110 species (≈14 at L1–10, ≈25 at L10–35, ≈28 at L35–70, ≈25 at L70–100, plus ≈25 bosses/uniques and ≈20 animals). Every raisable species has an undead variant and an evolution line.

## 14. Activities and "do anything"

Gathering (mining, woodcutting, herbalism, grave-digging), fishing (mini-game, ~40 fish), hunting & skinning (stealth, tracking, traps), cooking (~60 recipes, buffs), farming-lite at home, crafting (see §8), pickpocketing/lockpicking, stealth, guild quests, fire & destruction (flammable buildings, spreading fire, ruins, rebuilding), killing NPCs (consequences, grudges, raising the fallen), home base Necropolis (undead workers, graveyard corpse farm, legion hall). All activities share one framework: *verb + target + tool + skill + duration + outcome table + XP*.

## 15. UI screens

Main menu · New game/character creation · Pause · Settings (video, audio, controls, gameplay, accessibility) · HUD (HP/Mana/Stamina/XP, hotbar, minion bars, minimap, clock/weather, buffs, notifications, target frame, quest tracker) · Inventory + Equipment · Character (attributes, derived stats, milestones) · Skill Tree · Skill Book (spells with level bars) · Legion · Journal (quests, grudges, rumours, chronicle) · World Map · Crafting · Shop · Dialogue · Guild board · Bestiary/Compendium · Town info · Home management · Death screen · Save/Load · Dev console.

## 16. Simulation architecture (summary)

| Tier | Area | Update | What runs |
|---|---|---|---|
| Active | ≤ 400 px of player | 60 Hz | full AI, collision, animation, drawing |
| Near | ≤ 1,280 px (≈ 2.5 chunks) | ~10 Hz | simplified AI, tile collision only |
| Far | everywhere else | 1 Hz → 1/min, time-sliced | abstract actions with ETAs and outcome resolvers |

Hysteresis on tier changes; **materialisation** places an abstract agent plausibly (interpolated along its route/at its activity) when the player approaches. After sleep/fast-travel the sim **catches up** in coarse steps with a progress indicator. Budgets (mid-range PC, VM during dev): sim ≤ 3.5 ms/frame, pathfinding ≤ 1 ms, chunk baking ≤ 2 chunks/frame, ≤ 250 detailed actors, particles ≤ 1,500. All sim randomness through seeded streams. The **World Chronicle** logs notable sim events (raids, deaths, promotions, price crashes) for the player and for debugging.

## 17. Content scale targets (launch)

~110 monster species · ~45 spells (≈ 220 skill nodes) · ~600 item definitions + affix system · ~60 recipes (food) + ~150 other recipes · ~40 fish · ~35 settlements · ~60 dungeons/POIs (≥ 8 hand-tuned) · ~250 base quests/templates + dynamic generator · 10 NPC classes × ~12 outfits · ~30 hours of main story. After launch: content packs via repeatable prompts.

## 18. Scope control and risks

| Risk | Mitigation |
|---|---|
| AI cannot run the game | test hooks, console commands, selftests, precise checklists, small steps, static lint tool |
| Simulation too slow | LOD tiers, budgets, time slicing, inspector overlays, perf pass (Step 81) |
| Procedural art looks rough | consistent style, replaceable manifests, preview loop, polish steps |
| Saves break as the game grows | versioned saves, per-module migration, golden fixtures, save audit (Step 82) |
| Scope creep / AI context limits | one step per chat, `PROJECT_STATE.md`, per-system docs, Debt list |
| Design never feels fun | milestone playtests at Steps 21, 29, 42, 55, 65 with explicit "fun checks" |
