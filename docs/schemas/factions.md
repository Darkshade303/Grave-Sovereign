# Schema: factions.json

**File:** `datafiles/data/factions.json` (data type `factions`) · **Read by:** `actor__factions_build` (`scr_actor`) · **Validated by:** GML `actor__validate_faction`, `tools/validate_data.py` (`schema_factions`) · **Owner step:** 15 · **Schema version:** 1

Relation matrix used by the relation hook (`actor_relation`). Each row says how its faction regards the listed factions. A missing pair is `neutral`; a faction towards itself is `friendly` unless the row says otherwise. Per-actor overrides (charm, minion ownership) live on the actor (`actor_set_faction_override`); standings and reputation are Step 52.

```json
{ "schema": 1, "rows": [
  { "id": "player", "relations": { "player": "friendly", "monsters": "hostile", "wildlife": "neutral", "commoners": "neutral" } } ] }
```

| Field | Type | Req | Rule |
|---|---|---|---|
| `id` | id | yes | unique |
| `relations` | {faction id: `hostile` \| `neutral` \| `friendly`} | yes | keys are faction ids of this file |
| `note` | string | no | free text |

Current rows: `player`, `monsters`, `wildlife`, `commoners` (Step 15) and `holy_empire`, `adventurers_guild`, `outlaws`, `veiled_hand` (Step 52). Every row lists all eight factions. The Step 15 pairs are unchanged; the new columns follow the numeric matrix of `balance.json law.matrix` (<= -30 hostile, >= 20 friendly, else neutral; everything towards monsters hostile). The standing of the hero with each faction (-100..100, bands hated / hostile / wary / neutral / friendly / trusted / revered) is state of the law module (`rep_standing`, docs/systems/law.md); this file only decides who attacks whom.

## Changelog
| Version | Step | Change |
|---|---|---|
| 1 | 15 | created |
| 1 | 52 | four factions added (`holy_empire`, `adventurers_guild`, `outlaws`, `veiled_hand`), written by `tools/law/build_law_data.py` |
