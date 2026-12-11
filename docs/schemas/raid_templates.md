# Schema: `raid_templates`

**File:** `datafiles/data/raid_templates.json` (written by `tools/raid/build_raid_data.py`) · **Read by:** `raid_init` (`scr_raid`) · **Owner step:** 53 · **Schema version:** 1

```json
{ "schema": 1, "rows": [ { "id": "bandit_raid", "family": "bandit", "name_key": "raid.tpl.bandit_raid", "roles": [
  { "id": "thug", "w": 50, "min_level": 1, "species": "bandit_thug", "lvl_off": 0 },
  { "id": "leader", "w": 5, "min_level": 1, "species": "bandit_cutthroat", "lvl_off": 2, "leader": true } ] } ] }
```
| Field | Type | Rule |
|---|---|---|
| `id` | id | unique; used by `threats.json` |
| `family` | string | informational (the family tag the species were picked from) |
| `roles[].id` | id | unique inside the template |
| `roles[].w` | number > 0 | weight; the weights of a template add up to 100 (the validator warns otherwise) |
| `roles[].min_level` | int >= 1 | the role is left out of raids of a lower level (the first role always stays) |
| `roles[].species` | id of `monsters.json` | never an invented species (the validator reports an unknown id) |
| `roles[].lvl_off` | int | level of the raider = source level + offset (chief / leader +2..+3) |
| `roles[].leader` | bool | a raid of 5 or more always has at least one of this role |
Validator: `tools/validate_data.py` schema `raid_templates`.
