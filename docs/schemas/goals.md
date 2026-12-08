# data/goals.json

`{schema 1, autonomous_jobs [job id], free_activities [activity id], rows: [{id, want [fact], weight, cooldown_min,
actions [action id]}]}`. At most 8 rows; `maintain_life` is required. `weight` is used only by `maintain_life` (others
use the class `goal_weights`). `actions` are the ones a plan for this goal may use.
