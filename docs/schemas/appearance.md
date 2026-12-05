# Schema: appearance.json

**File:** `datafiles/data/appearance.json` · **Read by:** `dev_animtest_start` (Step 14 viewer), the character-creation shell (Step 17), `tools/art/rig/look.py` (preview tints) · **Validated by:** `tools/validate_data.py` (`schema_appearance`) · **Owner step:** 14 · **Schema version:** 1

Hero appearance choices. Every colour is a **tint colour** taken from an ART_BIBLE ramp: `hex` must equal the palette colour at `ramp[tone]` (`tools/art/palette.json`). The runtime multiplies the layer's 5-level grey ramp by it (white grey = the colour at full strength).

```json
{ "schema": 1, "rig": "humanoid", "notes": "...",
  "skins":        [ { "id": "pale", "name_key": "appearance.skin.pale", "ramp": "skin_pale", "tone": 3, "hex": "#f7dcc0" } ],
  "hair_colours": [ { "id": "black", "name_key": "appearance.hair_colour.black", "ramp": "cloth_black", "tone": 3, "hex": "#807a89" } ],
  "hair_styles":  [ { "id": "cropped", "name_key": "appearance.hair_style.cropped", "layer": "hair_cropped" } ],
  "dyes":         [ { "id": "grave_black", "name_key": "appearance.dye.grave_black", "ramp": "cloth_black", "tone": 3, "hex": "#807a89" } ],
  "robe_presets": [ { "id": "necromancer", "name_key": "appearance.robe.necromancer", "dye_a": "grave_black", "dye_b": "void_purple" } ],
  "default": { "skin": "pale", "hair_colour": "ash", "hair_style": "shoulder", "robe": "necromancer",
               "layers": ["body", "body_smallclothes", "outfit_robe", "outfit_robe_trim", "main_hand_bone_staff", "off_hand_grimoire"] } }
```

| Field | Type | Rule |
|---|---|---|
| `schema` | int | 1 |
| `rig` | string | rig id; the rig file `art/rig_<rig>.json` must exist |
| `skins[]`, `hair_colours[]`, `dyes[]` | `{id, name_key, ramp, tone, hex}` | unique snake_case ids; `name_key` exists in `text/en.json`; `ramp` is a palette ramp, `0 ≤ tone < len(ramp)`, `hex == ramp[tone]` |
| `hair_styles[]` | `{id, name_key, layer}` | `layer` exists in the rig file and sits in slot `hair` |
| `robe_presets[]` | `{id, name_key, dye_a, dye_b}` | `dye_a` / `dye_b` are dye ids (`dye_a` → robe + hood, `dye_b` → trim + cloak) |
| `default` | struct | `skin` / `hair_colour` / `hair_style` / `robe` are ids of the lists above; `layers` are rig layers, **no hair layers** (the hair layer comes from `hair_style`) |

Current content: 4 skins, 6 hair colours, 4 hair styles, 7 dyes, 5 robe presets. Text: `appearance.*` section of `text/en.json`.

## Changelog
| Version | Step | Change |
|---|---|---|
| 1 | 14 | created |
