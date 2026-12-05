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

Current rows: `player`, `monsters`, `wildlife`, `commoners`.

## Changelog
| Version | Step | Change |
|---|---|---|
| 1 | 15 | created |
