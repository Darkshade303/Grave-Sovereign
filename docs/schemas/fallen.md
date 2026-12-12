# Schema: fallen.json

**File:** `datafiles/data/fallen.json` - **Read by:** `npc_fallen_init` - **Owner step:** 55 - **Version:** 1

| Field | Type | Rule |
|---|---|---|
| `id` | id | an NPC class id |
| `raise.allowed` | bool | false = this class can never rise |
| `raise.undead_def` | actor def id | `fallen_<class>` (kind `minion`) |
| `raise.tier_base` | number | class bonus added to 2 + floor(level / 12) |
| `raise.soul_cost` | number | 0 = the Step 24 table by tier |
