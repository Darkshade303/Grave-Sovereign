# Schema: `towns`
`datafiles/data/towns.json` (written by `town_catalogue.py --towns`). `{schema 1, rows[]}`, one row per settlement:
`id`, `name`, `world_id` (world_meta settlement), `culture` imperial|peasant|frontier|outlaw, `pos` [x, y] (must match
world_meta), `layout` organic|radial|grid|walled, `start_tier`, `max_tier`, `faction` holy_empire|commoners|outlaws,
`treasury_seed`, `specialisations` [mining|fishing|farming|trade|holy|forestry], `ore` (rock + cliff tiles within 50 tiles; >= 800 gives `mining`), `wood` (trees within 60 tiles, written by `town_catalogue.py --towns`; >= 100 gives `forestry`), `pinned_plots` (unused: pinned plots are read
from world_meta structures with source `scene:<id>`).
Tier numbers: `balance.json` `town.tiers[]` {tier, name, points, band_max, population [min, max], guards, gear_tier,
guard_posts}.
