# Schema: manifest slots `font` and `ui` (Step 17)

**Files:** `datafiles/art/font_manifest.json` (slot `font`), `datafiles/art/ui_manifest.json` (slot `ui`) — ordinary art manifests (`docs/schemas/art_manifest.md`) with one extra top-level slot each · **Written by:** `tools/art/gen_font.py` / `gen_ui.py` (sets `tools/art/sets/font.py`, `ui.py`, glyph tables `tools/art/font_glyphs.py`) · **Read by:** `scr_font::font__read_slot`, `scr_ui::ui__read_kit_slot` · **Owner step:** 17 · **Schema version:** 1 · **Check:** `python tools/art/gen_font.py --check`, `gen_ui.py --check` (in `check_all`), `--determinism` rebuilds twice and compares bytes.

## Slot `font`
```json
"font": { "schema": "font", "version": 1, "order": ["small", "body", "title"],
  "sizes": { "body": { "line_h": 10, "ascent": 8, "cap_h": 7, "x_h": 5, "space": 3, "spacing": 1, "oy": 9, "cell_h": 11,
                       "fallback": 63, "glyphs": { "65": { "w": 5, "adv": 6 }, ... } } } }
```
| Field | Meaning |
|---|---|
| `line_h` | line height in px (line pitch) |
| `ascent` | baseline offset from the line top |
| `cap_h`, `x_h` | cap / x height (layout hints) |
| `space` | advance of U+0020 (no frame) |
| `spacing` | letter spacing already included in `adv` (informational) |
| `oy` | frame origin y = baseline inside the glyph cell; frames draw at `baseline − oy` |
| `cell_h` | glyph frame height (ascent + descender rows) |
| `fallback` | code drawn for a missing glyph (63 `?`) |
| `glyphs` | `{decimal code point: {w, adv}}`: ink width and pen advance in px |

Frames: `font/<size>/c%05d` (code point, 5 digits), tint slot `text` (white pixels, tinted at draw time), origin `(0, oy)`. Sizes: `small` 3×5 caps, `body` 5×7 caps (digits tabular, 5 wide), `title` = body ×2. 170 glyphs per size: ASCII 32–126, Latin-1 letters and punctuation incl. accents (composed from base + mark), `× · … – — ‘ ’ “ ” ° « » ¡ ¿`, `æ Æ œ Œ ß ø Ø ı`.

## Slot `ui`
```json
"ui": { "schema": "ui_kit", "version": 1,
  "nine": { "button": { "states": { "normal": "ui/button/normal", ... }, "l": 4, "t": 4, "r": 4, "b": 4,
                        "pad": [6, 3, 6, 3], "w": 16, "h": 16 }, ... },
  "slot": { "size": 28, "icon": 24, "icon_off": 2, "states": { "empty": "ui/slot/empty", ... } },
  "bar": { "frame": "bar_frame", "frame_thin": "bar_frame_thin", "fill_h": 6, "fill_h_thin": 2,
           "fills": { "hp": "ui/bar_fill/hp", ... }, "fills_thin": { ... } },
  "divider": "ui/divider/base", "cursors": { "arrow": "ui/cursor/arrow", ... }, "icon_size": 12,
  "icons": { "close": "ui/icon/close", ... }, "demo_icons": { "potion": "icon/ui_demo_potion/base", ... } }
```
| Field | Meaning |
|---|---|
| `nine.<name>` | 9-slice: `states` (state → frame key; single-state slices use `base`), insets `l t r b` (corners drawn 1:1), `pad` [l, t, r, b] content padding, source `w h` |
| 9-slice names | `panel_stone`, `panel_parchment`, `panel_glass`, `button` (normal hover pressed focused disabled), `focus_ring`, `input` (normal focused), `tab` (normal hover active), `bar_frame`, `bar_frame_thin`, `scroll_track`, `scroll_thumb` (normal hover) |
| `slot` | 28×28 slot frames: empty, hover, selected, locked, drop_ok, drop_bad; item icon (24) drawn at `icon_off` |
| `bar` | frames + 1-px-wide fill strips (hp, mana, stamina, xp, soul, taint, white, enemy) stretched horizontally |
| `cursors` | arrow, hand, text, crosshair; frame origin = hotspot |
| `icons` | 23 status / UI icons 12×12 |
| `demo_icons` | 24×24 item icons for UI_DEMO only (Step 31 brings real item icons) |

Rules: 9-slice edges and centres are flat (no detail outside the corners) so any stretch is clean; every key in the slot must exist in `frames` (checked by `check_ui_doc` / `check_font_doc`).
