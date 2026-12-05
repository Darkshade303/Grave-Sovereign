# Schema: `lighting`

**File:** `datafiles/data/lighting.json` · **Loaded by:** `scr_light::light__read_cfg` (`light_init`, after `clock_init`) · **Offline check:** `tools/validate_data.py` (`schema_lighting`) · **Owner step:** 12 · **Schema version:** 1

Single object (not the rows format). Ambient keys are relative to each season's sunrise / sunset (balance `time.dawn` / `time.dusk`), so the curve follows the seasons.

## Fields
| Field | Type | Rule | Default | Meaning |
|---|---|---|---|---|
| `schema` | number | – | 1 | file version |
| `ambient[]` | array of `{at, offset, colour}` | ≥ 2 keys; `at` "sunrise" / "sunset", `offset` −720..720 min, `colour` [r,g,b] | night (35,40,80) −75 → sunrise (230,150,110) → +90 white; sunset −90 white → (240,140,100) → +75 night | outdoor ambient keyframes, linear between keys, wrapping over midnight |
| `indoor_colour` | [r,g,b] | 0..255 | (160,145,130) (Step 16; was (70,60,55), too dark once the player walks in) | constant ambient inside interiors / indoor maps |
| `indoor_fade_s` | number | 0.01..10 | 0.4 | fade time in / out of indoors |
| `weather_mult.<state>` | number | 0..2, all 7 states | clear 1, cloudy .9, rain .85, storm .75, fog .85, snow .9, ash .8 | ambient multiplier, blended by the weather ramps |
| `moon.bonus` | number | 0..1 | 0.35 | night brightness added toward `moon.colour` at full moon |
| `moon.colour` | [r,g,b] | 0..255 | (150,165,210) | moonlight tint |
| `surface_div` | number | 1..4 | 2 | light surface = view / div (240×135) |
| `budget` | number | 1..128 | 32 | lights drawn per frame (priority, then distance) |
| `masks` | [3 numbers] | ascending, 8..512 | [32, 64, 128] | radial mask sizes (px, light-surface pixels) |
| `bands` | number | 2..32 | 8 | brightness steps of the masks (pixel-art banding) |
| `day_skip` | number | 0..255 | 250 | the pass is skipped when every ambient channel ≥ this (and no fog / flash / indoors) |
| `types.<id>` | `{cond, intensity, priority}` | cond always / night / indoor; intensity 0..2; priority integer 0..15 | window, lamp, torch, hearth, campfire, dev | structure light types (`structures.json` `lights[].type`); unknown types = night, 1, priority 1 |
| `fog.colour` / `fog.alpha` | [r,g,b] / number 0..1 | – | (175,180,190) / 0.35 | fog tint drawn under the multiply, scaled by the fog ramp |
