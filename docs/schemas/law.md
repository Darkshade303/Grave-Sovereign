# Schema: `law`

**File:** `datafiles/data/law.json` · **Read by:** `crime_init` (`scr_law`) · **Owner step:** 52 · **Schema version:** 1

```json
{ "schema": 1, "restricted_plots": ["guard_post", "barracks", "manor", "watchtower"], "jail_plots": ["barracks", "guard_post", "watchtower"],
  "cultures": { "imperial": { "mode": "strict", "detection": 1.5, "summoning": 1.5, "heresy": "enforced" } } }
```
| Field | Meaning |
|---|---|
| `restricted_plots` | plot types (`plot_types.json` ids): the hero inside one (built or damaged) is trespassing |
| `jail_plots` | plot types whose door is where a prisoner is held, in order of preference; else the town centre |
| `cultures.<culture>` | `mode` strict / normal / tolerant / lawless (lawless: no law at all), `detection` x witness sight, `summoning` (0 = a crime only if the minions attack), `heresy` enforced / inquisitor (only if an Inquisitor saw it) / ignored; `default` is the fallback |
All numbers of the law are in `balance.json` `law.*` (matrix, bands, start standings, heat, bounty decay, escalation, jail, notoriety, Infamy). Validator: none yet.
