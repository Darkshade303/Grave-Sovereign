# Schema: titles.json

**File:** `datafiles/data/titles.json` (data type `titles`) · **Read by:** `stats__prog_build` (`scr_stats_prog`) · **Validated by:** GML `stats__validate_title`, `tools/validate_data.py` (`schema_titles`) · **Owner step:** 18 · **Schema version:** 1

Player titles. Step 18 grants the rows with `source: "level"` at their level (every 10th level); the current title is the highest level title reached (`stats_title`). Later steps add rows with their own source (infamy 55, fishing 67, story 72–74, achievements 77).

```json
{ "schema": 1, "rows": [ { "id": "title_l10", "name_key": "stats.title.title_l10", "source": "level", "level": 10 } ] }
```

| Field | Type | Req | Rule |
|---|---|---|---|
| `id` | id | yes | unique |
| `name_key` | text key | yes | key in `text/en.json` |
| `source` | string | yes | `level` \| `infamy` \| `kills` \| `grudge` \| `fishing` \| `story` \| `achievement` |
| `level` | number | for `level` | 1–100, one title per level |
| `at` | number | for `infamy` / `kills` | Infamy or murder count that grants it (Step 55) |
| `note` | string | no | free text |

## Changelog
| Version | Step | Change |
|---|---|---|
| 1 | 18 | created (10 level titles, placeholder names) |
