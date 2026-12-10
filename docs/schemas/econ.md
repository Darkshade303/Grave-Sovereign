# Economy data (Step 50): goods.json, econ_production.json, econ_events.json

## goods.json
`{schema, basket[], rows[]}`. Row: `id`, `base_price`, `perishable` (% of stock lost per day), `bulk` (wagon units), `legal`,
`items[] {item, units}` (an item def counts as `units` of the good), `item_types[] {type, units}` (every item of the type). Row order =
saved good index: append only. `basket` = the 8 goods of the CPI.

## econ_production.json
`spec_bonus`; `food {split{good: share}, fallback_order[], fallback_eff{good: eff}}`;
`consume[] {good, per: pop|workers|plots|jobs|plot_types, rate, jobs[], plot_types[]}`;
`rows[]` (processed in order): `id`, `plots[]` (plot types; empty = plotless), `jobs{job: weight}`, then either `per_plot` + `worker_cap`
(plot row) or `per_pop` + `worker_share` (plotless row), `inputs{good: qty}`, `outputs{good: qty}` (the row runs while any output has room; each output capped at its max),
`season[4]` (spring..winter), `spec` (towns.json specialisation), `fallback {eff, per_pop}` (second tier without plots).

## econ_events.json
`rows[] {type, kind: prod|demand|price, factor, days[min,max], goods[], blocked?, weight}`.

Checked by `tools/econ_check.py` (references to goods, items, plot types, jobs) and in game by `econ_sim_init` (log_error).
