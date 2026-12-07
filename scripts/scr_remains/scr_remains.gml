// scr_remains (IDE folder World) — Step 29: the Remains (prefix world_remains_). Dying leaves a share of the carried
// crowns at the place you fell: {id, map_id, pos {x, y}, gold, created_at, expires_at (game minutes)}. Held gold =
// floor(carried x pct) (balance death.penalty.<setting>.pct: light 25 % / normal 50 % / harsh 75 %), no gold = no Remains.
// One Remains at a time: dying again forfeits the old one. Retrieve by hold-to-interact (balance death.remains_hold_s,
// 1.5 s) through the purse (TODO(step-35): the currency API). A light beam marks the spot (drawn additively with a
// dithered sprite), the HUD shows an edge arrow with the distance (world_remains_arrow). Expiry uses game time, is
// applied lazily on load and works across maps. Save module `remains` (order 150). Events: remains_created,
// remains_retrieved, remains_expired (reason expired | forfeit). Docs: docs/systems/death_and_rules.md.

#macro REMAINS_OWNER   "remains"

/// @function world_remains_init()
/// @description Boot, after actor_interact_init, asset_init and save_init.
function world_remains_init() {
    global.__remains = {
        rec: undefined, next_id: 1, iid: -1,
        hold: data_bal("death.remains_hold_s", 1.5), range: data_bal("death.remains_range_px", 20),
        beam_alpha: data_bal("death.beam_alpha", 0.55), margin: data_bal("death.arrow_margin", 14),
        h_mound: asset_anim("fx/remains_mound/play"), h_beam: asset_anim("fx/remains_beam/loop"),
        drawer: rq_drawer_register("death_remains", world_remains__draw_mound),
        arrow: { show: false, x: 0, y: 0, ang: 0, tiles: 0, far: false },
        created: 0, retrieved: 0, expired: 0, forfeited: 0, quiet: false          // quiet: selftests (no toasts / feed lines)
    };
    actor_interact_handler_register("remains", world_remains__do);
    save_register("remains", 1, world_remains__save, world_remains__load, world_remains__migrate, 150);
    render_register(RenderPass.ENTITIES, REMAINS_OWNER, world_remains__submit, 23);
    render_register(RenderPass.WORLD_UI, REMAINS_OWNER, world_remains__draw_beam, 40);
    log_info("remains", "init: hold " + string(global.__remains.hold) + " s, range " + string(global.__remains.range) + " px");
}

/// @function world_remains_shutdown()
function world_remains_shutdown() {
    if (!variable_global_exists("__remains") || global.__remains == undefined) return;
    render_unregister_owner(REMAINS_OWNER);
    global.__remains = undefined;
}

// =====================================================================================
// Pure maths
// =====================================================================================

/// @function world_remains_held(carried_gold, pct)
/// @description Pure: the crowns left in the Remains = floor(carried x pct), never more than carried.
/// @returns {Real}
function world_remains_held(_gold, _pct) {
    return clamp(floor(max(0, _gold) * clamp(_pct, 0, 1)), 0, max(0, _gold));
}

// =====================================================================================
// Reads
// =====================================================================================

/// @function world_remains_get()
/// @returns {Struct|Undefined} The Remains record (read only), undefined when there is none
function world_remains_get() { return global.__remains.rec; }

/// @function world_remains_active()
/// @returns {Bool}
function world_remains_active() { return global.__remains.rec != undefined; }

/// @function world_remains_minutes_left()
/// @returns {Real} Game minutes until it crumbles (0 without a Remains)
function world_remains_minutes_left() {
    var _r = global.__remains.rec;
    return (_r == undefined) ? 0 : max(0, _r.expires_at - clock_total());
}

// =====================================================================================
// Create / retrieve / expire
// =====================================================================================

/// @function world_remains_create(map_id, x, y, gold, days)
/// @description Leaves `gold` crowns at (x, y) on a map for `days` game days. The spot is snapped to the nearest walkable
///              tile when it is solid or water (only on the current map, where the chunk is resident). An older Remains
///              is forfeited (toast). Emits `remains_created`. Gold <= 0 creates nothing.
/// @returns {Struct|Undefined} The record
function world_remains_create(_map, _x, _y, _gold, _days) {
    var _R = global.__remains;
    if (_gold <= 0) return undefined;
    if (_R.rec != undefined) world_remains__drop("forfeit");
    var _pos = world_remains__snap(_map, _x, _y);
    var _now = clock_total();
    _R.rec = { id: _R.next_id, map_id: _map, pos: { x: _pos[0], y: _pos[1] }, gold: floor(_gold), created_at: _now,
               expires_at: _now + floor(max(0.1, _days) * CLOCK_DAY) };
    _R.next_id += 1;
    _R.created += 1;
    world_remains__register();
    var _p = evt_scratch();
    _p[$ "id"] = _R.rec.id; _p.map_id = _map; _p.pos_x = _pos[0]; _p.pos_y = _pos[1]; _p.gold = _R.rec.gold; _p.expires_at = _R.rec.expires_at;
    evt_emit("remains_created", _p);
    log_info("remains", "created #" + string(_R.rec.id) + ": " + string(_R.rec.gold) + " crowns on " + _map + " at tile "
        + string(floor(_pos[0] / TILE)) + "," + string(floor(_pos[1] / TILE)) + ", lasts " + string(floor(_days * 10) / 10) + " days");
    return _R.rec;
}

/// Nearest walkable tile centre within 12 tiles (the tile itself first); the input spot when nothing qualifies, the
/// map is not the current one or the chunk is not resident.
function world_remains__snap(_map, _x, _y) {
    var _M = (world_maps_active() && _map == world_maps_current_id()) ? world_maps_map() : undefined;
    if (_M == undefined) return [_x, _y];
    var _tx = floor(_x / TILE), _ty = floor(_y / TILE);
    if (!map_chunk_resident(_M, _tx >> 5, _ty >> 5)) return [_x, _y];
    if (world_remains__walkable(_M, _tx, _ty)) return [_x, _y];
    var _best = undefined, _bd = 1000000;
    for (var _r = 1; _r <= 12; _r++) {
        for (var _dy = -_r; _dy <= _r; _dy++) {
            for (var _dx = -_r; _dx <= _r; _dx++) {
                if (max(abs(_dx), abs(_dy)) != _r) continue;
                if (!world_remains__walkable(_M, _tx + _dx, _ty + _dy)) continue;
                var _d = _dx * _dx + _dy * _dy;
                if (_d < _bd) { _bd = _d; _best = [_tx + _dx, _ty + _dy]; }
            }
        }
        if (_best != undefined) break;
    }
    if (_best == undefined) return [_x, _y];
    return [world_tile_center_px(_best[0]), world_tile_center_px(_best[1])];
}

function world_remains__walkable(_M, _tx, _ty) {
    if (_tx < 0 || _ty < 0 || _tx >= _M.w || _ty >= _M.h) return false;
    return (map_get_flags(_M, _tx, _ty) & (MAP_F_SOLID | MAP_F_WATER)) == 0 && map_cost_in(_M, _tx, _ty) < MAP_COST_BLOCKED;
}

/// Registers the retrieve interactable (map + position of the record).
function world_remains__register() {
    var _R = global.__remains;
    if (_R.iid >= 0) { actor_interact_unregister(_R.iid); _R.iid = -1; }
    if (_R.rec == undefined) return;
    var _v = actor_interact_verb("recover", "remains.verb", "remains", _R.hold, 0, "");
    _R.iid = actor_interact_register(InteractKind.GENERIC, _R.rec.map_id, _R.rec.pos.x, _R.rec.pos.y, [_v],
        { range_px: _R.range, priority: 3, owner: REMAINS_OWNER, data: { id: _R.rec.id } });
}

/// Removes the record (retrieved / expired / forfeited / reset) and its interactable.
function world_remains__drop(_reason) {
    var _R = global.__remains;
    var _rec = _R.rec;
    if (_rec == undefined) return;
    if (_R.iid >= 0) { actor_interact_unregister(_R.iid); _R.iid = -1; }
    _R.rec = undefined;
    if (_reason == "expired" || _reason == "forfeit") {
        if (_reason == "expired") _R.expired += 1; else _R.forfeited += 1;
        var _p = evt_scratch();
        _p[$ "id"] = _rec.id; _p.reason = _reason; _p.gold = _rec.gold;
        evt_emit("remains_expired", _p);
        if (!_R.quiet) ui_toast(T((_reason == "expired") ? "death.toast_expired" : "death.toast_forfeit"), "warn");
        log_info("remains", "#" + string(_rec.id) + " " + _reason + " (" + string(_rec.gold) + " crowns lost)");
    }
}

/// @function world_remains_clear(reason)
/// @description Drops the Remains without events or toasts (new game, load, dev `remains expire` uses "expired").
function world_remains_clear(_reason = "reset") {
    world_remains__drop(_reason);
}

/// @function world_remains_retrieve()
/// @description The hero recovers the Remains: the crowns go back into the purse, `remains_retrieved` {gold}.
/// @returns {Real} Crowns recovered (0 = none)
function world_remains_retrieve() {
    var _R = global.__remains;
    var _rec = _R.rec;
    if (_rec == undefined) return 0;
    var _g = _rec.gold;
    spawn_purse_gold_add(_g);                             // TODO(step-35): currency API
    world_remains__drop("retrieved");
    _R.retrieved += 1;
    var _p = evt_scratch();
    _p[$ "id"] = _rec.id; _p.gold = _g;
    evt_emit("remains_retrieved", _p);
    if (!_R.quiet) {
        hud_feed(T("ui.hud.loot_gold", [_g]));
        ui_toast(T("death.toast_recovered", [_g]), "good");
    }
    return _g;
}

function world_remains__do(_I, _V, _a) {
    world_remains_retrieve();
    return "";
}

/// @function world_remains_update()
/// @description obj_game Step (every state): applies the expiry in game time (lazily after a load / time jump, any map).
function world_remains_update() {
    var _R = global.__remains;
    if (_R == undefined || _R.rec == undefined) return;
    if (_R.iid < 0) world_remains__register();            // loaded record
    if (clock_total() >= _R.rec.expires_at) world_remains__drop("expired");
}

// =====================================================================================
// HUD arrow + drawing
// =====================================================================================

/// @function world_remains_arrow()
/// @description The HUD edge arrow: {show, x, y (GUI px of the arrow tip, clamped to the screen edge), ang (degrees,
///              GameMaker, the direction to the spot), tiles (distance), far (the Remains lie on another map)}. The
///              struct is reused (read it at once). `show` is false while the spot is on screen (the beam marks it).
/// @returns {Struct}
function world_remains_arrow() {
    var _R = global.__remains;
    var _o = _R.arrow;
    _o.show = false;
    var _rec = _R.rec;
    var _h = actor_player_hero();
    if (_rec == undefined || _h == undefined) return _o;
    if (_rec.map_id != _h.map_id) { _o.show = true; _o.far = true; _o.tiles = 0; _o.x = render_gui_w() / 2; _o.y = _R.margin + 16; _o.ang = 90; return _o; }
    _o.far = false;
    var _gw = render_gui_w(), _gh = render_gui_h();
    var _sx = render_world_to_gui_x(_rec.pos.x), _sy = render_world_to_gui_y(_rec.pos.y);
    _o.tiles = floor(point_distance(_h.pos_x, _h.pos_y, _rec.pos.x, _rec.pos.y) / TILE);
    var _m = _R.margin;
    if (_sx >= _m && _sx <= _gw - _m && _sy >= _m && _sy <= _gh - _m) return _o;      // on screen
    var _cx = _gw / 2, _cy = _gh / 2;
    var _dx = _sx - _cx, _dy = _sy - _cy;
    var _k = min((_cx - _m) / max(0.001, abs(_dx)), (_cy - _m) / max(0.001, abs(_dy)));
    _o.x = _cx + _dx * _k;
    _o.y = _cy + _dy * _k;
    _o.ang = point_direction(0, 0, _dx, _dy);               // GameMaker angle (0 = right, 90 = up) of a GUI-space offset
    _o.show = true;
    return _o;
}

/// ENTITIES pass: the mound, y-sorted at its spot.
function world_remains__submit() {
    var _R = global.__remains;
    var _rec = (_R == undefined) ? undefined : _R.rec;
    if (_rec == undefined || _rec.map_id != actor_current_map_id()) return;
    if (_rec.pos.x < cam_view_x() - 32 || _rec.pos.x > cam_view_x() + VIEW_W + 32 || _rec.pos.y < cam_view_y() - 32 || _rec.pos.y > cam_view_y() + VIEW_H + 32) return;
    rq_submit(render_rq(), _rec.pos.y + 6, 0, _R.drawer, 0);
}

function world_remains__draw_mound(_i) {
    var _R = global.__remains;
    var _rec = _R.rec;
    if (_rec == undefined) return;
    var _f = asset_anim_frame_at(_R.h_mound, current_time / 1000);
    if (_f >= 0) asset_draw(_f, _rec.pos.x, _rec.pos.y + 6);
}

/// WORLD_UI pass (after lighting): the light column, additive, shimmering between its two frames.
function world_remains__draw_beam() {
    var _R = global.__remains;
    var _rec = (_R == undefined) ? undefined : _R.rec;
    if (_rec == undefined || _rec.map_id != actor_current_map_id()) return;
    var _vx = cam_view_x(), _vy = cam_view_y();
    if (_rec.pos.x < _vx - 8 || _rec.pos.x > _vx + VIEW_W + 8 || _rec.pos.y < _vy - 4 || _rec.pos.y > _vy + VIEW_H + 100) return;
    var _f = asset_anim_frame_at(_R.h_beam, current_time / 1000);
    if (_f < 0) return;
    var _pulse = 0.85 + 0.15 * sin(current_time * 0.004);
    gpu_set_blendmode(bm_add);
    asset_draw(_f, _rec.pos.x, _rec.pos.y + 6, false, c_white, _R.beam_alpha * _pulse, 1);
    gpu_set_blendmode(bm_normal);
}

// =====================================================================================
// Save module `remains` (order 150): {format 1, next_id, rec}
// =====================================================================================

function world_remains__save() {
    var _R = global.__remains;
    var _rec = undefined;
    if (_R.rec != undefined) _rec = { id: _R.rec.id, map_id: _R.rec.map_id, x: _R.rec.pos.x, y: _R.rec.pos.y, gold: _R.rec.gold,
                                      created_at: _R.rec.created_at, expires_at: _R.rec.expires_at };
    return { format: 1, next_id: _R.next_id, rec: _rec };
}

function world_remains__load(_d, _bufs) {
    var _R = global.__remains;
    world_remains__drop("reset");
    _R.next_id = 1;
    if (!is_struct(_d)) return;                              // new game / a save from before Step 29
    _R.next_id = is_numeric(_d[$ "next_id"]) ? max(1, floor(_d.next_id)) : 1;
    var _r = _d[$ "rec"];
    if (!is_struct(_r) || !is_string(_r[$ "map_id"]) || !is_numeric(_r[$ "gold"]) || _r.gold <= 0) return;
    var _ca = is_numeric(_r[$ "created_at"]) ? _r.created_at : 0;
    _R.rec = { id: is_numeric(_r[$ "id"]) ? _r.id : _R.next_id, map_id: _r.map_id,
               pos: { x: is_numeric(_r[$ "x"]) ? _r.x : 0, y: is_numeric(_r[$ "y"]) ? _r.y : 0 }, gold: floor(_r.gold),
               created_at: _ca, expires_at: is_numeric(_r[$ "expires_at"]) ? _r.expires_at : _ca + CLOCK_DAY };
    // the interactable is registered by world_remains_update (the registry is rebuilt after every load); expiry applies there
}

function world_remains__migrate(_d, _from, _bufs) {
    return _d;
}
