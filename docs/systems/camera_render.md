# System: camera, scaling and render pipeline (Step 03)

## Files
| Script asset (IDE folder) | Prefix | May call |
|---|---|---|
| `scr_render` (Render) | `render_` | util, log/assert, evt, input (fullscreen action), cam (view position), rq |
| `scr_render_rq` (Render) | `rq_` | util, log/assert |
| `scr_cam` (Render) | `cam_` | util, log/assert, rng (cosmetic stream only) |
| `scr_dev_render_test` (Debug) | `dev_rtest_`, `dev_bench_render` | everything (test scene) |
| `scr_render_selftests` (Render) | `selftest_render_*`, `selftest_rq_*`, `selftest_cam_*`, `selftest_input_*` | everything |

obj_game events: **Draw** → `render_draw_world()`, **Post Draw** → `render_present()`, **Draw GUI** → `render_draw_gui()`, **Async – System** → `input_on_async_system()`.
Step order: `sched_update` → `input_update` → `render_update_window` → state logic → `cam_update` → `render_update_mouse` → (`dev_rtest_post_cam`) → `evt_flush` → `log_update`.

## Scaling policy
- **World:** the room view is 480×270 and renders into `application_surface`, kept at exactly 480×270. Automatic drawing is off (`application_surface_draw_enable(false)`); `render_present()` (Post Draw) clears the window black and draws the surface at integer scale **S = max(1, min(floor(W/480), floor(H/270)))**, offset `((W − 480·S) div 2, (H − 270·S) div 2)`, texture filtering **off**, blending off (opaque copy). Leftover space = black letterbox bars.
- **GUI:** designed for a 960×540 reference but drawn at its own integer scale **gui_scale = max(1, floor(min(W/960, H/540)))** (override: `render_set_gui_scale_override(n)`, settings UI `TODO(step-79)`). Applied with `display_set_gui_maximise(gs, gs, 0, 0)`: the GUI layer covers the **whole window** (bars included), origin top-left, 1 GUI px = gs window px. Logical size = `W div gs × H div gs` (`render_gui_w/h()`).
- **Consequences:** UI pixels are always whole window pixels (never 1.5×); the logical GUI size changes with the window (1440×810 → 1440×810 logical; 2560×1440 → 1280×720), so **UI must anchor to edges/centre of `render_gui_w/h()`**, never to 960×540, and must work for any logical size ≥ 640×360. World and GUI pixels are not aligned to each other (world S and GUI gs are independent).
- Window: windowed sizes are integer multiples of 480×270 (`render_window_set_multiple(k)`, initial = largest of 1–4× fitting 90% of the desktop, applied on LOADING frame 2, centred 2 frames later). F11 (`fullscreen` action) toggles fullscreen; Alt+Enter is handled by the runner (Game Options). The window size is **polled every Step**; any change recomputes the layout, reapplies the GUI scale and emits `render_scale_changed`. Dragging/resizing by the user is off (Game Options) for now.

| Window | S | Bars (x/y) | gui_scale | Logical GUI |
|---|---|---|---|---|
| 1920×1080 | 4 | 0/0 | 2 | 960×540 |
| 2560×1440 | 5 | 80/45 | 2 | 1280×720 |
| 1366×768 | 2 | 203/114 | 1 | 1366×768 |
| 1280×720 | 2 | 160/90 | 1 | 1280×720 |
| 800×600 | 1 | 160/165 | 1 | 800×600 |
| 3440×1440 | 5 | 520/45 | 2 | 1720×720 |
| 1440×810 | 3 | 0/0 | 1 | 1440×810 |
| 3840×2160 | 8 | 0/0 | 4 | 960×540 |

## Coordinates
window = client-area pixels (`window_mouse_get_x/y`, never `mouse_x`); view = 0..480 × 0..270; world = view + applied camera; GUI = window / gui_scale.
`render_win_to_view_x/y`, `render_view_to_win_x/y`, `render_win_to_gui_x/y`, `render_gui_to_win_x/y`, `render_world_to_win_x/y`, `render_win_to_world_x/y`, `render_world_to_gui_x/y`, `render_win_outside(wx, wy)`.
Mouse (once per Step after the camera): `render_mouse_win_x/y`, `render_mouse_view_x/y`, `render_mouse_world_x/y`, `render_mouse_gui_x/y`, `render_mouse_outside()` (true over the bars: world coordinates invalid; GUI coordinates are valid everywhere).
Examples: 1440×810, mouse (720, 405) → view (240, 135) → GUI (720, 405). 1920×1080, mouse (960, 540) → view (240, 135) → GUI (480, 270).

## Camera (`scr_cam`)
- Works on the view **centre**. Follow: `c += (target − c)·(1 − e^(−k·DT))`, k = `camera.follow_k` (10). `cam_set_smoothing(false)` snaps.
- Bounds: `cam_set_bounds(x0, y0, x1, y1)` keeps the view inside; on an axis where the map is smaller than the view the camera centres.
- Shake: `cam_shake(amount)` adds trauma (clamped 0..1); decay `camera.shake_decay` (1.5/s); offset = `camera.shake_max_px` (6) × trauma² × uniform[−1, 1] per axis from `global.rng.cosmetic`.
- **Pixel snapping:** the final top-left (centre − half view + shake) is rounded to whole pixels (`floor(v + 0.5)`) and applied with `camera_set_view_pos(view_camera[0], …)`. The world is never shifted by a fraction of a pixel, so a shake can never show a half-pixel picture. Entities should draw at whole pixels too (`floor(x + 0.5)`).
- Zoom is locked at 1×; any future zoom is integer-only.
- API: `cam_init(k, decay, max_px)`, `cam_update()`, `cam_step(C)` (pure), `cam_set_target`, `cam_snap`, `cam_set_bounds`, `cam_clear_bounds`, `cam_set_smoothing`, `cam_get_smoothing`, `cam_shake`, `cam_trauma`, `cam_view_x/y()` (applied, whole px), `cam_center_x/y()`, `cam_update_us()`.

## Render passes (`scr_render`)
Fixed order (`enum RenderPass`, append only before `COUNT`):
1. `GROUND` — terrain (Step 08). 2. `SHADOWS`. 3. `ENTITIES` — callbacks **only `rq_submit`**; the queue draws them y-sorted. 4. `ABOVE` — roofs/canopies over entities. 5. `LIGHTING` — Step 12 `light__pass` (light surface multiplied over the scene; [time_weather.md](time_weather.md) §4). 6. `WORLD_UI` — world-space UI (aim line, bars over heads). 7. `GUI` — Draw GUI event, logical GUI coordinates.
`render_register(pass, owner, fn, [order=0])` (lower order first, then registration order), `render_unregister_owner(owner)`, `render_pass_count(pass)`. Register once at init; callbacks restore any draw state they change (Brief §7.7). Helpers: `render_rect`, `render_rect_outline` (exact pixels via the 1×1 white `render_px_sprite()`, owned by render, freed in `render_shutdown`).

## Y-sort queue (`scr_render_rq`)
- Preallocated parallel arrays (`render.rq_capacity` 4,096): feet y (integer), id, drawer index, data. `rq_begin(q, view_y0, view_y1)` sets the accepted range = view ± `render.rq_margin` (160); `rq_submit` culls outside it and drops past capacity (WARN once per queue).
- `rq_submit` also appends a packed key `(y − y0)·65536 + index` to the queue's ds_list; `rq_sort` = native `ds_list_sort` (ascending). The index inside the key makes it stable: equal y keeps submission order. Submitters iterate entities in **id-ascending** order, so order is a pure function of (feet y, id) → no flicker. Capacity is clamped to 65,535.
- Why not a GML counting sort (first version): in the VM each loop pass costs ~0.4 µs and it walked all ~590 y rows twice per frame — 0.50 ms measured with only 59 entries (2026-12-03).
- `rq_dispatch`: calls `drawer(data)` in order. Drawers are registered once (`rq_drawer_register(name, fn)` → index), so no closures per frame.
- The ds_list is owned by the queue: `rq_destroy(q)` (the game queue in `render_shutdown`; tests and the bench destroy theirs).
- API: `rq_create`, `rq_destroy`, `rq_begin`, `rq_submit`, `rq_sort`, `rq_dispatch`, `rq_drawer_register`, `rq_count`, `rq_sorted_entry`, `rq_entry_y`, `rq_entry_id`; game queue: `render_rq()`, last-frame timings `render_rq_us()` → `{submit, sort, dispatch}` µs.

## Test scene (DEBUG, `GameState.RENDER_TEST`)
Entered automatically after LOADING in DEBUG builds; console `rtest off` leaves it (state MENU), `rtest on` re-enters. 1280×720 checkered map, player square, orbiting square around a 4-square cluster, 64 random squares (private RNG stream), translucent canopy (ABOVE), aim line + crosshair (WORLD_UI), readouts (GUI). Keys: hotbar 1 shake, 2 smoothing, 3 window 2×/3×/4×, 4 push UI context (pop with Esc/Backspace/B), 5 +200 squares, 6 clear; LMB flash, Space dash, E counter.

## Events
| Event | Payload | When |
|---|---|---|
| `render_scale_changed` | `scale`, `off_x`, `off_y`, `win_w`, `win_h`, `gui_scale`, `gui_w`, `gui_h` | window size changed (first at init) |

## Budgets (VM, debug run)
| Item | Budget | Measured |
|---|---|---|
| `input_update` | ≤ 0.1 ms | v1 0.330 ms → v2 (flat binding table, no calls in loops, idle fast path) **0.24–0.26 ms — MISSED** (2026-12-03, VM). Remaining cost ≈ 300 struct-field reads/frame; next lever = per-action state in parallel arrays (SoA) or YYC. ≈ 1.5 % of a frame: accepted for now, see PROJECT_STATE KI-004 |
| `cam_update` | ≤ 0.05 ms | **0.007–0.018 ms** (2026-12-03) ✓ |
| rq sort, 56–59 entries | — | v1 counting sort 0.504 ms → v2 native `ds_list_sort` **0.007–0.008 ms** ✓ |
| rq submit, 70 squares (one call each) | — | 0.16 ms (~2.3 µs per `rq_submit` call: VM call overhead) |
| rq sort + dispatch, 500 entries (queue overhead, no-op drawer) | ≤ 0.5 ms | **0.488 ms** (sort 0.068 + dispatch 0.420) ✓ (2026-12-03 boot bench) |
| rq submit, 500 entries | — | 1.12 ms (~2.2 µs per call; VM call overhead) — see debt: batch submit |
| 470 squares live (423 accepted) | 60 FPS | **60 FPS**, fps_real 172; submit 1.14 + sort 0.06 + dispatch/draw 2.95 ms |
| rq dispatch + drawing, 56–59 squares | report only | 0.37–0.39 ms |
| frame | 60 FPS | 60, fps_real 582–608 with 70 squares (v2) |
Per frame, no allocations in `input_update`, `cam_update`, `rq_*`, `render_draw_world/present`. The test scene's readout strings are rebuilt 15×/s (debug only).

## Limits / TODO
- `TODO(step-12)`: lighting pass content. `TODO(step-79)`: GUI scale override + window options in settings. `TODO(step-05)`: the asset system may take over the 1×1 pixel sprite.
- If `display_set_gui_maximise` ever behaves differently (GUI width ≠ window/gui_scale), `render__apply_gui` logs one WARN.
- A windowed multiple larger than the desktop (e.g. 4× = 1920×1080 on a 1080p monitor) is allowed with a WARN; the title bar then sits off-screen — use F11 instead.
