# UI kit, text engine, widgets (Step 17)

## Design (read first)
1. **Layers.** `scr_font` (bitmap glyphs from art set `font`, TTF fallback) → `scr_ui_text` (runs: decode, tags, wrap, cache) → `scr_ui` (theme, kit, screens, input, focus, drag-and-drop, tooltips, toasts, cursor) → `scr_ui_widgets` (UiWidget kinds, layout, drawing, modal / context prefabs). HUD + menus = Step 17 part B on top.
2. **Screens.** `UiScreen(name, flags)` on a stack. `ui_push / ui_pop / ui_replace / ui_clear` are **queued** and applied at the end of `ui_update` (or by `ui_flush`). Lifecycle: push → `on_push(S)` builds widgets into `S.root` → layout → previous top `on_blur` → `on_focus`. Pop → `on_blur` → `on_pop` → widgets freed → new top `on_focus`. A screen with `input_ctx` gets an `InputCtx.UI` context (gameplay actions stop). Contexts go through `ui__ctx_sync`: the input stack is owner-checked, so the UI never pushes above an open console (a screen opened by a console command gets its context when the console closes) and pops only its own top entry (otherwise it waits). Re-pushing a popped screen rebuilds its tree.
3. **Input routing.** `ui_update` runs after the console, before the state logic. Only the topmost input screen gets input; modal or opaque screens block hits below. Mouse: hover → focus (pointer mode), press / release on the same widget = activate, right-click → `on_context`, wheel → nearest LIST / SCROLL. Keys / pad: `ui_nav`, `ui_accept`, `ui_back`, `ui_focus_next` (Tab, Shift+Tab back), `ui_tab_prev/next` (Q / E, LB / RB → the screen's first TABS widget).
4. **Focus.** Order: explicit `widget.nav[dir]` → grid reading order (`wrap_nav`: right at a row end → next row) → spatial search (gap along the direction + 2 × gap across; +1000 if the ranges across do not overlap). No candidate = stay. Disabled and hidden widgets are never targets. Tab order = tree order. Focus ring (9-slice `focus_ring`) only in nav mode (last input pad / keys); pointer mode shows hover states.
5. **Drag-and-drop contract** (Step 31 inventories build on it): source `drag_source(w)` → payload `{type, id, count, icon}` or undefined. Mouse: starts after 4 px (`drag.threshold_px`); keyboard / pad: accept on a source picks up, accept on a target drops. Target `drop_accepts(w, payload)` → bool (green / red hint), `on_drop(w, payload, source)` → bool **does the move itself**; the UI never moves data. Cancel (Esc / B / right-click / drop on nothing / refusal / popping the source's screen) → `on_drag_end(source, false)`; success → `on_drag_end(source, true)`.
6. **Text-run cache.** `ui_text_run(str, size, max_w)` → LRU cache of 256 runs keyed `size|max_w|str` (building the key allocates: call it on change, not per frame). Widgets hold their runs; layout re-measures only when a screen is dirty; list rows build once when they first come into view; HUD numbers use `ui_text_num_*` (rebuild on value change only). Steady frames: 0 runs built, 0 misses (selftest `ui.zero_alloc_proxy`).
7. **Dirty rules.** A screen relayouts when: pushed, `render_scale_changed` (window / GUI scale), `asset_reloaded` of `ui` / `font` (also drops runs), text change of a label / button, show / hide, size / anchor change, child added / removed, scroll of a SCROLL panel. Lists scroll without relayout.
8. **Failure modes.** Missing kit → flat rectangles + one ERROR; missing font → `font_ready()` false, glyphs draw as magenta boxes, F3 line red; unknown glyph → `?` (fallback 63); unknown colour token → text colour + one WARN; screen popped during a drag / edit → drag cancelled, edit reverted; a widget freed under the pointer → hover / press references dropped; ops loop guard 64.

## Files
| Script (IDE folder) | Contents |
|---|---|
| `scr_font` (UI) | manifest slot `font` → per size LUT + glyph arrays, UTF-8 decode buffer, `font_draw_glyph` (draw_sprite_part_ext per glyph), TTF backend (`fnt_ui_small/body/title`, optional IDE fonts) |
| `scr_ui_text` (UI) | runs, tags `[c=token]`, `[c=#rrggbb]`, `[/c]`, `[[`, `\n`, greedy word wrap with long-word char break, shadow / outline fx, number caches, input filter |
| `scr_ui` (UI) | theme, kit, 9-slice / bar / icon helpers, screens, update, hit test, focus, DnD, text input, tooltips, toasts, cursor, draw passes, F3 section |
| `scr_ui_widgets` (UI) | `UiWidget`, builders, layout, kind behaviour + drawing, `ui_modal_open`, `ui_context_open` |
| `scr_ui_selftests` (UI) | 10 selftests |
| `scr_ui_demo` (Debug) | UI_DEMO scene, `fonttest` screen, commands |

## Widgets
Builders (all return the widget; the parent gives it its screen): `ui_box(parent, layout, [style], [gap], [pad])` (PANEL), `ui_grid(parent, cols, [gap], [wrap_nav])`, `ui_scroll(parent, [gap], [pad])`, `ui_label(parent, text, [font], [colour], [wrap_w])` (wrap −1 = parent width), `ui_button(parent, text, fn, [icon])`, `ui_icon_w(parent, handle, [size], [colour])`, `ui_slot(parent, [icon], [count])`, `ui_list(parent, items, [fn])`, `ui_tabs(parent, labels, [fn])`, `ui_bar(parent, fill, value, [thin], [width])`, `ui_input(parent, text, max_len, [placeholder], [width])`, `ui_spacer(parent, w, h)`, `ui_divider(parent)`.
Sizes: `req_w/req_h` > 0 fixed, −1 fill (stacks share the remaining space), 0 auto. Anchors: `ui_set_anchor(w, ax, ay, off_x, off_y)` with 0 / 0.5 / 1 inside the parent's content box (layout NONE) or as cross-axis alignment in a stack. Layouts: NONE, HSTACK, VSTACK, GRID. Rect after layout: `wx, wy, ww, wh`, `clip`. Visibility field is `shown` (built-in `visible` is reserved).
Callbacks (script functions or methods): `on_activate(w)`, `on_change(w, value)`, `on_context(w, x, y)`, `on_draw(w, x, y)`, `drag_source`, `drop_accepts`, `on_drop`, `on_drag_end`, `filter(w, str)` (INPUT). Screen: `on_push`, `on_focus`, `on_blur`, `on_update(S, dt)`, `on_back(S)` → true if handled (else a `closable` screen pops), `on_pop`. Flags: `modal`, `transparent`, `pauses_game`, `input_ctx` (default true), `closable`, `close_outside`, `dim`.

## Theme and kit
Theme `data/ui_theme.json` (`docs/schemas/ui_theme.md`): colour tokens, spacing, fonts, styles (button, tooltip, toast, modal, list, …), animation (`open_s` 0.15 fade + 8 px slide on push, bars ease at `bar_rate` per second), drag threshold, `gui_scale` (0 = auto; settings.json takes over in part B). Kit: art set `ui` (manifest slot `ui`, `docs/schemas/font_manifest.md`): 9-slices `panel_stone`, `panel_parchment`, `panel_glass`, `button` (normal hover pressed focused disabled), `focus_ring`, `input`, `tab`, `bar_frame(_thin)`, `scroll_track`, `scroll_thumb`; slots 28×28 (6 states); bar fills; 23 icons 12×12; 4 cursors; 6 demo item icons 24×24. 9-slice art has flat edges / centres so stretching never smears detail.

## Rendering, budget
GUI passes: screens `UI_GUI_ORDER` 500, tooltip / toasts / drag ghost 800, custom cursor 1100 (above the console; OS cursor hidden only while a UI screen takes input with KBM). SCROLL / LIST clip with `gpu_set_scissor` (GUI × gui_scale), reset to the full window after each screen tree. Text draws one `draw_sprite_part_ext` per glyph (shadow doubles it). Budget (VM): `ui_update` ≤ 0.3 ms and `ui_draw` ≤ 1.0 ms for the full UI_DEMO; HUD part B ≤ 0.3 ms. F3 lines `ui:` (widgets, draws, glyphs, update / draw ms), `ui text:` (runs, hits, misses, built, backend), `ui focus:` (focused widget, mode, stack, drag / typing). Not measured yet.

## Events
`ui_feedback` {kind: `focus` | `accept` | `back` | `error`} (scratch payload, synchronous) — Step 78 attaches sounds.

## Console (DEBUG)
`uidemo [off]`, `uiscale <0-4>`, `fonttest`, `toast <text>`. While a text field is edited the console key, quicksave / quickload and every action are blocked (InputCtx.CONSOLE pushed by the field).

## UI_DEMO
Column 1 (scroll panel, parchment): tagged wrapping text, small font, Accept / Disabled buttons, icon row, five bars with Hit / Heal, tabs (Q / E) with three pages, name input, Modal, Toast, Scale (cycles 1–3), Menu (context menu, also on right-click), Font (fonttest). Column 2: Bag 5×4 and Stash 5×4 slot grids + "Potions only" row (refuses other types: red) + locked slot; drag with the mouse or pick up / drop with accept; right-click an item → context menu; same item ids merge. Column 3: 200-row virtualised list with selection label. Esc / B on the demo → MENU.

## Selftests
`ui.theme_hex`, `ui.text_measure`, `ui.text_wrap`, `ui.anchors` (9 anchors + offset + fill at 640×360, 960×540, 1280×720, 1440×810), `ui.stacks`, `ui.focus_grid`, `ui.focus_connectivity` (every enabled focusable reaches every other; disabled never a target), `ui.dnd` (accept, refuse, wrong type, cancel, empty source, pop cancels), `ui.list_virtual`, `ui.zero_alloc_proxy`, `ui.ctx_sync`.

## Deviations from the step prompt
- Art files stay flat in `datafiles/art/` (`ui_*`, `font_*`) instead of `art/ui/` and `art/fonts/`: the art pipeline, index and validators are flat (decision log).
- Font metrics live in the manifest slot `font` (no separate font JSON).
