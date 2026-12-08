# data/actions.json

`{schema 1, facts [name] (bit order, append only, <= 62), rows: [{id, pre [fact], no [fact], add [fact], del [fact],
cost, duration (game min), requires (work, bed, home, social, altar, market, post, gate), detailed (activity id),
abstract (resolver of ai_action_apply), xp (skill key), risk 0..1, interruptible, classes [class id] (empty = all)}]}`.
`xp`, `risk` and `interruptible` are read but not used yet (Step 48).

Class behaviour fields in `npc_classes.json`: `role` (tank, healer, damage), `risk` (0 < r <= 1), `action_weights`
{action id: weight > 0}, `typical_day` (text).
