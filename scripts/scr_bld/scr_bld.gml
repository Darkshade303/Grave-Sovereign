// scr_bld (IDE folder World) — structures (Step 09): definitions from data/structures.json, compiled per mirror flag,
// placed / removed / replaced with their ruin or burnt state through the journaled map_set_* edits; a registry of
// instances for the attached map (uid -> instance, per-chunk lists), doors (closed / open / locked), roof fade for the
// tracked actor, Step 12 hooks (interior lookup, lights in a rect) and save (world_delta `buildings` + `structures`).
// Drawing, debug view and console commands: scr_bld_render. Tests: scr_bld_selftests. Docs: docs/systems/structures.md.
//
// Stamp rules (mirror of tools/structure_defs.py — change both together):
//   wall-like = wall | window | door cell. A wall cell is "exposed" (facade) when the cell south of it is not wall-like.
//   wall:   exposed -> <c>_face_m<N1|E2|W4>, else <c>_wall_m<N1|E2|S4|W8>;  window: exposed -> <c>_win_face,
//           wall-like N or S -> <c>_win_v, else <c>_win_h;  door style: exposed -> face, N/S wall-like -> v, else h.
//   floors: terrain <c>_<floor> on interior cells; furniture: <culture>_<key>, else <key>; anchor = char cell
//   (mirrored: char cell - (fw - 1)). Ruin / burnt (style row of ruin_styles, salt = rng_string_hash(style id)):
//   wall-like cell u = rng_hash(wx, wy, salt) / 2^32: not a door and u < keep -> <piece>_<op>; else u < keep + rubble ->
//   rubble_props[rng_hash(wx, wy, salt ^ BLD_SALT_PICK) mod n]; else nothing. Floors -> <floor>_<op>; furniture kept
//   when rng_hash(wx, wy, salt ^ BLD_SALT_FURN) / 2^32 < furniture_keep (-> <prop>_<op>). Doors and roofs are gone.
// Step 11: generated structures (baked into overworld.bin by the world generator) are registered by bld_attach as
// instances with `gen` = true and uid BLD_GEN_UID + y·2048 + x: their tiles are already in the map, so they are never
// stamped on attach, cannot be removed, and are left out of world_delta.buildings; their state / hp / doors are saved in
// the `structures` module and their tile edits (doors, ruin) persist through the journal like any other edit.
// Dependency rule: may call util_, log_, assert_, rng_, evt_, data_, asset_, map_, save_ (attach), dev_, con_.

#macro BLD_OWNER        "bld"
#macro BLD_INTACT       0
#macro BLD_RUIN         1
#macro BLD_BURNT        2
#macro BLD_DOOR_CLOSED  0
#macro BLD_DOOR_OPEN    1
#macro BLD_DOOR_LOCKED  2
#macro BLD_SALT_PICK    0x5BD1E995
#macro BLD_SALT_FURN    0x27D4EB2F
#macro BLD_VIS_MAX      1024        // structures processed per frame (in view); more -> WARN once, rest skipped
#macro BLD_ANIM_MAX     64          // doors animating at once
#macro BLD_MAX_SIDE     16          // footprint ≤ 16×16 cells
#macro BLD_BUILDINGS_FORMAT 1
#macro BLD_GEN_UID      2147483648  // Step 11: generated structure uid = BLD_GEN_UID + y * 2048 + x (idgen never gets there)

/// @function bld_init()
/// @description Boot (obj_game Create, after map_init: piece ids come from the tile-def registry; before save_init).
///              Loads structures.json (validated), registers the save module, console commands, render passes, events.
function bld_init() {
    global.__bld = {
        styles: {}, clear: {}, clear_names: {}, comp: {}, comp_builds: -1, id_closed: 0, id_open: 0,
        R: undefined, pending: undefined, save_src: undefined,
        bal: { fade_s: 0.25, alpha_in: 0.15, hyst: 4, reach: 24, anim_s: 0.15 },
        tracked_on: false, tracked_x: 0, tracked_y: 0,
        frame: 0, vis: array_create(BLD_VIS_MAX, undefined), vis_n: 0, vis_warned: false,
        anim_i: array_create(BLD_ANIM_MAX, undefined), anim_d: array_create(BLD_ANIM_MAX, 0), anim_n: 0,
        scr_obj: array_create(BLD_MAX_SIDE * BLD_MAX_SIDE, 0), scr_ter: array_create(BLD_MAX_SIDE * BLD_MAX_SIDE, -1),
        cand: array_create(64, undefined), us_place_check: 0,
        last_reason: "", last_cx: -1, last_cy: -1, debug: false, debug_line: "",
        flash_t: 0, flash_x: 0, flash_y: 0, flash_w: 0, flash_h: 0, flash_cx: -1, flash_cy: -1,
        us_update: 0, us_draw: 0, us_update_max: 0, us_draw_max: 0, us_place_last: 0
    };
    bld__read_balance();
    bld__load_defs();
    evt_on("asset_reloaded", BLD_OWNER, bld__on_art_reload);
    bld_register_render();
    bld_register_commands();
}

/// @function bld_shutdown()
/// @description Clean Up: frees the registry (before map_shutdown).
function bld_shutdown() {
    if (!variable_global_exists("__bld") || global.__bld == undefined) return;
    bld_detach();
    evt_off_owner(BLD_OWNER);
    render_unregister_owner(BLD_OWNER);
    global.__bld = undefined;
}

function bld__read_balance() {
    var _b = global.__bld.bal;
    _b.fade_s = max(DT, data_bal("structures.roof_fade_s", 0.25));
    _b.alpha_in = clamp(data_bal("structures.roof_alpha_inside", 0.15), 0, 1);
    _b.hyst = max(0, data_bal("structures.roof_hysteresis_px", 4));
    _b.reach = max(4, data_bal("structures.door_reach_px", 24));
    _b.anim_s = max(DT, data_bal("structures.door_anim_s", 0.15));
}

/// (Re)loads ruin_styles + rows. Rows are validated against the registry (piece / floor / roof keys).
function bld__load_defs() {
    var _G = global.__bld;
    _G.styles = {};
    var _doc = data_load_json("data/structures.json");
    var _rs = is_struct(_doc) ? data_get(_doc, "ruin_styles", []) : [];
    if (is_array(_rs)) for (var _i = 0; _i < array_length(_rs); _i++) {
        var _s = _rs[_i];
        if (is_struct(_s) && is_string(_s[$ "id"])) _G.styles[$ _s.id] = _s;
    }
    _G.clear = {};
    _G.clear_names = {};
    var _cf = is_struct(_doc) ? data_get(_doc, "clear_families", []) : [];
    if (is_array(_cf)) for (var _j = 0; _j < array_length(_cf); _j++) if (is_string(_cf[_j])) _G.clear[$ _cf[_j]] = true;
    var _cp = is_struct(_doc) ? data_get(_doc, "clear_props", []) : [];
    if (is_array(_cp)) for (var _k = 0; _k < array_length(_cp); _k++) if (is_string(_cp[_k])) _G.clear_names[$ _cp[_k]] = true;
    _G.comp = {};
    _G.comp_builds = map_defs_builds();
    _G.id_closed = map_prop_id("doorway_closed");
    _G.id_open = map_prop_id("doorway_open");
    data_register_type("structures", "data/structures.json", bld__validate);
    bld__precompile_all();
}

/// Compiles every definition (and its mirror) now, so bld_place never pays for it (budget ≤ 2 ms per placement).
/// Boot, and again when the tile-def registry is rebuilt (`reload art`).
function bld__precompile_all() {
    var _t0 = get_timer();
    var _ids = data_ids("structures");
    var _n = 0;
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _row = data_row("structures", _ids[_i]);
        if (_row == undefined) continue;
        bld__compiled(_ids[_i], false);
        _n += 1;
        if (data_get(_row, "mirror", false)) { bld__compiled(_ids[_i], true); _n += 1; }
    }
    log_info("bld", "compiled " + string(_n) + " structure layouts in " + string_format((get_timer() - _t0) / 1000, 1, 1) + " ms");
}

/// Registry rebuilt (`reload art`): prop / terrain ids may have moved -> drop compiled defs (recompiled lazily).
function bld__on_art_reload(_pl) {
    var _G = global.__bld;
    _G.comp_builds = -1;
}

function bld__check_builds() {
    var _G = global.__bld;
    if (_G.comp_builds == map_defs_builds()) return;
    _G.comp = {};
    _G.comp_builds = map_defs_builds();
    _G.id_closed = map_prop_id("doorway_closed");
    _G.id_open = map_prop_id("doorway_open");
    bld__precompile_all();
    // live instances keep their stamped tiles; they re-point to the new compilation
    var _R = _G.R;
    if (_R != undefined) for (var _i = 0; _i < array_length(_R.list); _i++) {
        var _I = _R.list[_i];
        var _C = bld__compiled(_I.def_id, _I.mirror);
        if (_C != undefined) _I.C = _C;
    }
}

// =====================================================================================
// Compile (definition row -> flat per-cell arrays, per mirror flag)
// =====================================================================================

/// 'imperial:wall' -> culture "imperial" (or the row's culture without a qualifier).
function bld__key_culture(_key, _cul) {
    var _p = string_pos(":", _key);
    return (_p > 0) ? string_copy(_key, 1, _p - 1) : _cul;
}

function bld__key_name(_key) {
    var _p = string_pos(":", _key);
    return (_p > 0) ? string_delete(_key, 1, _p) : _key;
}

/// @function bld__compiled(def_id, mirror)
/// @returns {Struct|Undefined} Compiled definition (cached per registry build)
function bld__compiled(_id, _mir) {
    bld__check_builds();
    var _G = global.__bld;
    var _key = _id + (_mir ? "|m" : "");
    var _C = _G.comp[$ _key];
    var _row = data_row("structures", _id);
    if (_row == undefined) return undefined;
    if (_C != undefined && _C.row == _row) return _C;                        // `reload data` replaces the row struct
    _C = bld__compile(_row, _mir);
    _G.comp[$ _key] = _C;
    return _C;
}

function bld__wall_like(_C, _x, _y) {
    if (_x < 0 || _y < 0 || _x >= _C.w || _y >= _C.h) return false;
    return _C.kind[_y * _C.w + _x] > 0;
}

function bld__exposed(_C, _x, _y) {
    return !bld__wall_like(_C, _x, _y + 1);
}

/// Base piece name of a wall / window cell (stamp rules above).
function bld__wall_piece(_C, _x, _y) {
    var _i = _y * _C.w + _x;
    var _cul = _C.wcul[_i];
    var _n = bld__wall_like(_C, _x, _y - 1);
    var _e = bld__wall_like(_C, _x + 1, _y);
    var _s = bld__wall_like(_C, _x, _y + 1);
    var _w = bld__wall_like(_C, _x - 1, _y);
    if (_C.kind[_i] == 2) {
        if (bld__exposed(_C, _x, _y)) return _cul + "_win_face";
        return (_n || _s) ? (_cul + "_win_v") : (_cul + "_win_h");
    }
    if (bld__exposed(_C, _x, _y)) return _cul + "_face_m" + string((_n ? 1 : 0) | (_e ? 2 : 0) | (_w ? 4 : 0));
    return _cul + "_wall_m" + string((_n ? 1 : 0) | (_e ? 2 : 0) | (_s ? 4 : 0) | (_w ? 8 : 0));
}

function bld__door_style(_C, _x, _y) {
    if (bld__exposed(_C, _x, _y)) return "face";
    return (bld__wall_like(_C, _x, _y - 1) || bld__wall_like(_C, _x, _y + 1)) ? "v" : "h";
}

/// Prop id of a name and its _ruin / _burnt variants ([base, ruin, burnt]; 0 = unknown).
function bld__ids3(_name) {
    if (_name == "") return [0, 0, 0];
    return [map_prop_id(_name), map_prop_id(_name + "_ruin"), map_prop_id(_name + "_burnt")];
}

function bld__mirror_facing(_f, _mir) {
    if (!_mir) return _f;
    if (_f == "left") return "right";
    if (_f == "right") return "left";
    return _f;
}

/// Builds the compiled form. Never throws; problems go to C.problems (the validator reports them).
function bld__compile(_row, _mir) {
    var _fp = data_get(_row, "footprint", []);
    var _h = is_array(_fp) ? array_length(_fp) : 0;
    var _w = (_h > 0 && is_string(_fp[0])) ? string_length(_fp[0]) : 0;
    _w = min(_w, BLD_MAX_SIDE);
    _h = min(_h, BLD_MAX_SIDE);
    var _n = _w * _h;
    var _cul = data_get(_row, "culture", "peasant");
    var _leg = data_get(_row, "legend", {});
    var _C = {
        id: _row.id, row: _row, w: _w, h: _h, n: _n, mirror: _mir, culture: _cul, problems: [],
        occ: array_create(_n, false), kind: array_create(_n, 0), interior: array_create(_n, false),
        wcul: array_create(_n, ""), wall: array_create(_n, ""), wall_ids: array_create(_n, undefined),
        floor: array_create(_n, ""), floor_t: array_create(_n, -1), floor_tr: array_create(_n, -1), floor_tb: array_create(_n, -1),
        furn: array_create(_n, ""), furn_ids: array_create(_n, undefined), furn_ax: array_create(_n, -1),
        door_of: array_create(_n, -1), doors: [], anchors: [], lights: [], signs: [],
        roof_h: -1, roof_key: "", ruin_id: data_get(_row, "ruin_id", ""), burnt_id: data_get(_row, "burnt_id", ""),
        hp: data_get(_row, "hp", 100), tier: data_get(_row, "tier", 1), material: data_get(_row, "material", ""),
        flammability: data_get(_row, "flammability", 0), cells: 0
    };
    if (_n == 0) { array_push(_C.problems, ["footprint", "empty"]); return _C; }
    // cells
    for (var _y = 0; _y < _h; _y++) {
        var _rs = is_string(_fp[_y]) ? _fp[_y] : "";
        for (var _x = 0; _x < _w; _x++) {
            var _sx = _mir ? (_w - 1 - _x) : _x;
            if (_sx >= string_length(_rs)) continue;
            var _ch = string_char_at(_rs, _sx + 1);
            if (_ch == " ") continue;
            var _i = _y * _w + _x;
            _C.occ[_i] = true;
            _C.cells += 1;
            var _e = is_struct(_leg) ? _leg[$ _ch] : undefined;
            if (!is_struct(_e)) { array_push(_C.problems, ["footprint", "character '" + _ch + "' is not in the legend"]); continue; }
            var _wk = _e[$ "wall"];
            if (is_string(_wk)) {
                _C.kind[_i] = (bld__key_name(_wk) == "window") ? 2 : 1;
                _C.wcul[_i] = bld__key_culture(_wk, _cul);
            }
            if (_e[$ "door"] != undefined) _C.kind[_i] = 3;
            var _fl = _e[$ "floor"];
            if (is_string(_fl) && _fl != "") _C.floor[_i] = bld__key_culture(_fl, _cul) + "_" + bld__key_name(_fl);
            var _fu = _e[$ "furniture"];
            if (is_string(_fu) && _fu != "") _C.furn[_i] = _fu;
            _C.interior[_i] = (_e[$ "interior"] == true);
        }
    }
    // pieces, floors, furniture
    for (var _y2 = 0; _y2 < _h; _y2++) {
        for (var _x2 = 0; _x2 < _w; _x2++) {
            var _j = _y2 * _w + _x2;
            if (!_C.occ[_j]) continue;
            if (_C.kind[_j] == 1 || _C.kind[_j] == 2) {
                _C.wall[_j] = bld__wall_piece(_C, _x2, _y2);
                _C.wall_ids[_j] = bld__ids3(_C.wall[_j]);
                if (_C.wall_ids[_j][0] == 0) array_push(_C.problems, ["legend.wall", "piece '" + _C.wall[_j] + "' is not a prop in the art manifests"]);
            }
            if (_C.floor[_j] != "") {
                _C.floor_t[_j] = map_terrain_id(_C.floor[_j]);
                _C.floor_tr[_j] = map_terrain_id(_C.floor[_j] + "_ruin");
                _C.floor_tb[_j] = map_terrain_id(_C.floor[_j] + "_burnt");
                if (_C.floor_t[_j] < 0) array_push(_C.problems, ["legend.floor", "floor '" + _C.floor[_j] + "' is not a terrain (structure manifests)"]);
            }
            if (_C.furn[_j] != "") {
                var _k = _C.furn[_j];
                var _nm = "";
                if (string_pos(":", _k) > 0) _nm = bld__key_culture(_k, _cul) + "_" + bld__key_name(_k);
                else _nm = (map_prop_id(_cul + "_" + _k) > 0) ? (_cul + "_" + _k) : _k;
                _C.furn[_j] = _nm;
                _C.furn_ids[_j] = bld__ids3(_nm);
                var _pid = _C.furn_ids[_j][0];
                if (_pid == 0) { array_push(_C.problems, ["legend.furniture", "unknown piece '" + _k + "'"]); continue; }
                var _fw = global.__mapdefs.p_fw[_pid];
                var _ax = _mir ? (_x2 - (_fw - 1)) : _x2;
                if (_ax < 0) { array_push(_C.problems, ["legend.furniture", "'" + _nm + "' leaves the footprint"]); continue; }
                _C.furn_ax[_j] = _y2 * _w + _ax;
            }
        }
    }
    // doors
    var _dl = data_get(_row, "doors", []);
    if (is_array(_dl)) for (var _d = 0; _d < array_length(_dl); _d++) {
        var _dr = _dl[_d];
        var _at = is_struct(_dr) ? _dr[$ "at"] : undefined;
        if (!is_array(_at) || array_length(_at) != 2) continue;
        var _dx = _mir ? (_w - 1 - _at[0]) : _at[0];
        var _dy = _at[1];
        if (_dx < 0 || _dy < 0 || _dx >= _w || _dy >= _h || _C.kind[_dy * _w + _dx] != 3) {
            array_push(_C.problems, ["doors[" + string(_d) + "].at", "(" + string(_at[0]) + "," + string(_at[1]) + ") is not a door cell"]);
            continue;
        }
        var _style = bld__door_style(_C, _dx, _dy);
        var _dc = bld__key_culture(string(data_get(_dr, "style", "door")), _cul) + "_door";
        var _hf = array_create(4, -1);
        var _fk = ["0", "1", "2", "locked"];
        for (var _q = 0; _q < 4; _q++) _hf[_q] = asset_frame("structure/" + _dc + "/" + _style + "_" + _fk[_q]);
        if (!asset_frame_exists("structure/" + _dc + "/" + _style + "_0")) array_push(_C.problems, ["doors[" + string(_d) + "]", "door frames structure/" + _dc + "/" + _style + "_* missing"]);
        _C.door_of[_dy * _w + _dx] = array_length(_C.doors);
        array_push(_C.doors, { x: _dx, y: _dy, i: _dy * _w + _dx, style: _style, hf: _hf,
            facing: bld__mirror_facing(string(data_get(_dr, "facing", "down")), _mir),
            locked: data_get(_dr, "locked", false) == true, key_id: string(data_get(_dr, "key_id", "")),
            target_map: string(data_get(_dr, "target_map", "")), target_entrance: string(data_get(_dr, "target_entrance", "")) });
    }
    // anchors + lights (tile offsets; mirrored x = w - 1 - x)
    var _an = data_get(_row, "anchors", []);
    if (is_array(_an)) for (var _a = 0; _a < array_length(_an); _a++) {
        var _ar = _an[_a];
        if (!is_struct(_ar) || !is_array(_ar[$ "at"])) continue;
        array_push(_C.anchors, { type: string(data_get(_ar, "type", "")), x: _mir ? (_w - 1 - _ar.at[0]) : _ar.at[0], y: _ar.at[1],
            facing: bld__mirror_facing(string(data_get(_ar, "facing", "down")), _mir), job: string(data_get(_ar, "job", "")) });
    }
    var _li = data_get(_row, "lights", []);
    if (is_array(_li)) for (var _l = 0; _l < array_length(_li); _l++) {
        var _lr = _li[_l];
        if (!is_struct(_lr) || !is_array(_lr[$ "at"])) continue;
        var _col = string(data_get(_lr, "colour", "#ffffff"));
        array_push(_C.lights, { type: string(data_get(_lr, "type", "lamp")), x: _mir ? (_w - 1 - _lr.at[0]) : _lr.at[0], y: _lr.at[1],
            radius: data_get(_lr, "radius", 32), colour: bld__hex_colour(_col), flicker: data_get(_lr, "flicker", 0) });
    }
    // signs (Step 56 follow-up): a frame hung on a south wall tile, drawn by scr_bld_render with the door leaves
    var _sg = data_get(_row, "signs", []);
    if (is_array(_sg)) for (var _g = 0; _g < array_length(_sg); _g++) {
        var _sr = _sg[_g];
        if (!is_struct(_sr) || !is_array(_sr[$ "at"]) || array_length(_sr.at) != 2) continue;
        array_push(_C.signs, { x: _mir ? (_w - 1 - _sr.at[0]) : _sr.at[0], y: _sr.at[1], f: asset_frame(string(data_get(_sr, "frame", ""))) });
    }
    // roof
    var _rid = string(data_get(_row, "roof_id", "none"));
    if (_rid != "none") {
        _C.roof_key = "structure/" + _row.id + "/roof" + (_mir ? "_m" : "");
        _C.roof_h = asset_frame(_C.roof_key);
        if (!asset_frame_exists(_C.roof_key)) array_push(_C.problems, ["roof_id", "roof sprite " + _C.roof_key + " missing (build the structures art set)"]);
    }
    return _C;
}

/// '#rrggbb' -> GML colour (BGR).
function bld__hex_colour(_s) {
    if (string_length(_s) != 7) return c_white;
    var _v = 0;
    for (var _i = 2; _i <= 7; _i++) {
        var _c = string_lower(string_char_at(_s, _i));
        var _d = string_pos(_c, "0123456789abcdef") - 1;
        if (_d < 0) return c_white;
        _v = _v * 16 + _d;
    }
    return make_colour_rgb((_v >> 16) & 255, (_v >> 8) & 255, _v & 255);
}

// =====================================================================================
// Validation (data_register_type validator: file :: id :: field :: message)
// =====================================================================================

function bld__validate(_row, _errs) {
    data_check(_row, "culture", "string", true, _errs);
    data_check(_row, "roof_id", "string", true, _errs);
    data_check(_row, "material", "string", true, _errs);
    data_check(_row, "ruin_id", "string", true, _errs);
    data_check(_row, "burnt_id", "string", true, _errs);
    data_check(_row, "legend", "struct", true, _errs);
    var _cul = _row[$ "culture"];
    if (is_string(_cul) && array_get_index(["imperial", "peasant", "frontier", "bandit", "crypt", "cathedral"], _cul) < 0)
        array_push(_errs, data_err("culture", "unknown culture '" + _cul + "'"));
    if (data_check(_row, "tier", "number", true, _errs) && (_row.tier < 1 || _row.tier > 5 || _row.tier != floor(_row.tier)))
        array_push(_errs, data_err("tier", "must be an integer 1..5"));
    if (data_check(_row, "hp", "number", true, _errs) && _row.hp <= 0) array_push(_errs, data_err("hp", "must be > 0"));
    if (data_check(_row, "flammability", "number", true, _errs) && (_row.flammability < 0 || _row.flammability > 1))
        array_push(_errs, data_err("flammability", "must be 0..1"));
    var _S = global.__bld.styles;
    var _ri = _row[$ "ruin_id"], _bi = _row[$ "burnt_id"];
    if (is_string(_ri) && (_S[$ _ri] == undefined || _S[$ _ri][$ "op"] != "ruin")) array_push(_errs, data_err("ruin_id", "'" + _ri + "' is not a ruin_styles id with op 'ruin'"));
    if (is_string(_bi) && (_S[$ _bi] == undefined || _S[$ _bi][$ "op"] != "burnt")) array_push(_errs, data_err("burnt_id", "'" + _bi + "' is not a ruin_styles id with op 'burnt'"));
    if (!data_check(_row, "footprint", "array", true, _errs)) return;
    var _fp = _row.footprint;
    var _h = array_length(_fp);
    if (_h == 0 || !is_string(_fp[0])) { array_push(_errs, data_err("footprint", "must be a non-empty array of strings")); return; }
    var _w = string_length(_fp[0]);
    for (var _y = 0; _y < _h; _y++) {
        if (!is_string(_fp[_y]) || string_length(_fp[_y]) != _w) { array_push(_errs, data_err("footprint", "rows must be rectangular (row " + string(_y) + ")")); return; }
    }
    if (_w > BLD_MAX_SIDE || _h > BLD_MAX_SIDE) { array_push(_errs, data_err("footprint", "at most 16x16 cells")); return; }
    var _C = bld__compile(_row, false);
    var _np = array_length(_C.problems);
    for (var _p = 0; _p < _np; _p++) array_push(_errs, data_err(_C.problems[_p][0], _C.problems[_p][1]));
    if (_np > 0 && _C.problems[0][0] == "footprint") return;
    // doors on the perimeter (a side borders the outside), every door cell listed
    var _listed = array_create(_C.n, false);
    for (var _d = 0; _d < array_length(_C.doors); _d++) {
        var _D = _C.doors[_d];
        _listed[_D.i] = true;
        var _edge = false;
        var _dirs = [[0, -1], [1, 0], [0, 1], [-1, 0]];
        for (var _k = 0; _k < 4; _k++) {
            var _nx = _D.x + _dirs[_k][0], _ny = _D.y + _dirs[_k][1];
            if (_nx < 0 || _ny < 0 || _nx >= _C.w || _ny >= _C.h) { _edge = true; break; }
            var _ni = _ny * _C.w + _nx;
            if (!_C.occ[_ni] || (!_C.interior[_ni] && _C.kind[_ni] == 0)) { _edge = true; break; }
        }
        if (!_edge) array_push(_errs, data_err("doors[" + string(_d) + "].at", "door at (" + string(_D.x) + "," + string(_D.y) + ") is not on the perimeter"));
        if (_D.locked && _D.key_id == "") array_push(_errs, data_err("doors[" + string(_d) + "].key_id", "a locked door needs a key_id"));
    }
    for (var _c = 0; _c < _C.n; _c++) if (_C.kind[_c] == 3 && !_listed[_c])
        array_push(_errs, data_err("doors", "door cell (" + string(_c mod _C.w) + "," + string(_c div _C.w) + ") has no entry in doors"));
    // anchors inside the interior mask (door_out outside it)
    for (var _a = 0; _a < array_length(_C.anchors); _a++) {
        var _A = _C.anchors[_a];
        var _in = (_A.x >= 0 && _A.y >= 0 && _A.x < _C.w && _A.y < _C.h) && _C.interior[_A.y * _C.w + _A.x];
        if (_A.type == "door_out") { if (_in) array_push(_errs, data_err("anchors[" + string(_a) + "].at", "door_out must lie outside the interior")); }
        else if (!_in) array_push(_errs, data_err("anchors[" + string(_a) + "].at", "(" + string(_A.x) + "," + string(_A.y) + ") is outside the interior mask"));
    }
}

// =====================================================================================
// Registry (one per attached map)
// =====================================================================================

function bld__reg_create(_M) {
    var _R = { M: _M, inst: ds_map_create(), list: [], chunk: array_create(_M.n, undefined) };
    dev_count_create(DevRes.DS);
    return _R;
}

function bld__reg_destroy(_R) {
    if (_R == undefined) return;
    if (ds_exists(_R.inst, ds_type_map)) {
        ds_map_destroy(_R.inst);
        dev_count_destroy(DevRes.DS);
    }
    _R.list = [];
    _R.chunk = [];
}

/// @function bld_attach(map, [gen])
/// @description The map structures live on (the overworld, a small map, the demo). Applies records restored by a
///              load (or kept from the last detach) with checks skipped and the saved "under" tiles. Step 11: gen =
///              array of generated structures [{id, x, y, mirror}] already baked into the map's tiles (overworld.bin):
///              registered without stamping; saved state / hp / doors (structures module) are applied to them.
function bld_attach(_M, _gen = undefined) {
    var _G = global.__bld;
    if (_G.R != undefined) bld_detach();
    _G.R = bld__reg_create(_M);
    var _P = _G.pending;
    _G.pending = undefined;
    var _meta = (_P != undefined) ? _P.meta : undefined;
    if (_P != undefined) {
        var _ok = 0;
        for (var _i = 0; _i < array_length(_P.records); _i++) if (bld__apply_record(_G.R, _P.records[_i], _meta)) _ok += 1;
        if (array_length(_P.records) > 0) log_info("bld", "attach " + _M.name + ": " + string(_ok) + "/" + string(array_length(_P.records)) + " structures restored");
    }
    if (is_array(_gen)) {
        var _ng = 0;
        for (var _g = 0; _g < array_length(_gen); _g++) if (bld__add_gen(_G.R, _gen[_g], _meta)) _ng += 1;
        log_info("bld", "attach " + _M.name + ": " + string(_ng) + "/" + string(array_length(_gen)) + " generated structures registered");
    }
}

/// Registers one generated structure (tiles already in the map: no stamp, no "under" snapshot).
function bld__add_gen(_R, _e, _meta) {
    var _id = string(data_get(_e, "id", ""));
    var _C = bld__compiled(_id, data_get(_e, "mirror", false) == true);
    if (_C == undefined) { log_once("bld_gen_" + _id, LogLevel.WARN, "bld", "generated structure '" + _id + "' is not defined - skipped"); return false; }
    var _x = floor(data_get(_e, "x", 0)), _y = floor(data_get(_e, "y", 0));
    var _uid = BLD_GEN_UID + _y * WORLD_TILES + _x;
    if (ds_map_exists(_R.inst, _uid)) return false;
    var _under = { ut: array_create(_C.n, -1), uo: array_create(_C.n, 0), ua: array_create(_C.n, 0) };
    var _I = bld__new_instance(_R, _id, _x, _y, _C.mirror, _uid, _under);
    _I.gen = true;
    _I.town = data_get(_e, "town", false);
    var _st = floor(data_get(_e, "state", BLD_INTACT));     // Step 43: burnt / ruined town plots
    if (_st != BLD_INTACT) { _I.state = _st; _I.hp = 0; }
    var _m = (_meta != undefined) ? _meta[$ string(_uid)] : undefined;
    if (is_struct(_m)) bld__apply_meta(_I, _m);
    bld__reg_add(_R, _I);
    return true;
}

/// Saved hp / door states / state (Step 11) of an instance; tiles are not touched (the journal holds them).
function bld__apply_meta(_I, _m) {
    _I.hp = data_get(_m, "hp", _I.hp);
    var _st = data_get(_m, "state", undefined);
    if (is_numeric(_st)) _I.state = clamp(floor(_st), 0, 2);
    var _ds = data_get(_m, "doors", []);
    if (is_array(_ds)) for (var _d = 0; _d < min(array_length(_ds), array_length(_I.doors)); _d++) {
        _I.doors[_d].st = clamp(floor(_ds[_d]), 0, 2);
        _I.doors[_d].p = (_I.doors[_d].st == BLD_DOOR_OPEN) ? 1 : 0;
    }
}

/// @function bld_set_save_source(fn)
/// @description Step 11: while the overworld is stashed (a small map is active), world_delta.buildings and the
///              structures module must save the overworld's records: fn() -> {records, meta} (undefined = live).
function bld_set_save_source(_fn) {
    global.__bld.save_src = _fn;
}

/// @function bld_take_pending()
/// @description Step 11: hands the pending records (left by bld_detach / a load) to the caller and clears them, so
///              a map switch can keep each map's structures apart. Returns undefined when none.
/// @returns {Struct|Undefined} {records, meta}
function bld_take_pending() {
    var _P = global.__bld.pending;
    global.__bld.pending = undefined;
    return _P;
}

/// @function bld_set_pending(snapshot)
/// @description Step 11: records the next bld_attach applies (a small map's saved structures). undefined = none.
function bld_set_pending(_P) {
    global.__bld.pending = _P;
}

/// @function bld_snapshot_now()
/// @description Step 11: records of the attached map's structures (allocates; save / map switch only).
/// @returns {Struct} {records, meta}
function bld_snapshot_now() {
    var _R = global.__bld.R;
    return (_R == undefined) ? { records: [], meta: {} } : bld__snapshot(_R);
}

/// @function bld_place_unchecked(id, x, y, [mirror])
/// @description Step 11: places a structure without the placement rules (small-map files place their structures on
///              the first visit). Stamped, registered, `structure_placed`. Returns the uid, or -1 (unknown id / no map).
/// @returns {Real}
function bld_place_unchecked(_id, _x, _y, _mir = false) {
    var _G = global.__bld;
    if (_G.R == undefined || data_row("structures", _id) == undefined) return -1;
    var _I = bld__new_instance(_G.R, _id, floor(_x), floor(_y), _mir, util_idgen_next(global.idgen), undefined);
    bld__stamp(_G.R, _I, BLD_INTACT);
    bld__reg_add(_G.R, _I);
    bld__emit_struct("structure_placed", _I);
    return _I.uid;
}

/// @function bld_detach()
/// @description Drops the registry (the map is going away). Its instances become pending records, so the next
///              attach (re-entering the demo, Step 11 chunk streaming) restores them; a load replaces them.
function bld_detach() {
    var _G = global.__bld;
    if (_G.R == undefined) return;
    _G.pending = bld__snapshot(_G.R);
    bld__reg_destroy(_G.R);
    _G.R = undefined;
    _G.vis_n = 0;
    _G.anim_n = 0;
}

/// @function bld_attached()
/// @returns {Bool}
function bld_attached() {
    return global.__bld.R != undefined;
}

function bld__chunk_range(_R, _I) {
    return [max(0, _I.x) >> 5, max(0, _I.y) >> 5, min(_R.M.pw - 1, _I.x + _I.w - 1) >> 5, min(_R.M.ph - 1, _I.y + _I.h - 1) >> 5];
}

function bld__reg_add(_R, _I) {
    ds_map_set(_R.inst, _I.uid, _I);
    array_push(_R.list, _I);
    var _c = bld__chunk_range(_R, _I);
    for (var _cy = _c[1]; _cy <= _c[3]; _cy++) for (var _cx = _c[0]; _cx <= _c[2]; _cx++) {
        var _ci = _cy * _R.M.cw + _cx;
        if (_R.chunk[_ci] == undefined) _R.chunk[_ci] = [];
        array_push(_R.chunk[_ci], _I);
    }
}

function bld__reg_remove(_R, _I) {
    ds_map_delete(_R.inst, _I.uid);
    for (var _i = array_length(_R.list) - 1; _i >= 0; _i--) if (_R.list[_i] == _I) { array_delete(_R.list, _i, 1); break; }
    var _c = bld__chunk_range(_R, _I);
    for (var _cy = _c[1]; _cy <= _c[3]; _cy++) for (var _cx = _c[0]; _cx <= _c[2]; _cx++) {
        var _L = _R.chunk[_cy * _R.M.cw + _cx];
        if (_L == undefined) continue;
        for (var _j = array_length(_L) - 1; _j >= 0; _j--) if (_L[_j] == _I) array_delete(_L, _j, 1);
    }
}

/// @function bld_instance(uid)
/// @returns {Struct|Undefined} Instance (read-only for callers)
function bld_instance(_uid) {
    var _R = global.__bld.R;
    if (_R == undefined) return undefined;
    return _R.inst[? _uid];
}

/// @function bld_count()
/// @returns {Real} Structures on the attached map
function bld_count() {
    var _R = global.__bld.R;
    return (_R == undefined) ? 0 : array_length(_R.list);
}

/// @function bld_list()
/// @returns {Array} The instances (shared: do not modify)
function bld_list() {
    var _R = global.__bld.R;
    return (_R == undefined) ? [] : _R.list;
}

/// @function bld_at(x, y)
/// @description Structure occupying tile (x, y) (any state), via the per-chunk lists.
/// @returns {Real} uid, or -1
function bld_at(_x, _y) {
    var _I = bld__at(global.__bld.R, _x, _y);
    return (_I == undefined) ? -1 : _I.uid;
}

function bld__at(_R, _x, _y) {
    if (_R == undefined || _x < 0 || _y < 0 || _x >= _R.M.pw || _y >= _R.M.ph) return undefined;
    var _L = _R.chunk[(_y >> 5) * _R.M.cw + (_x >> 5)];
    if (_L == undefined) return undefined;
    for (var _i = 0; _i < array_length(_L); _i++) {
        var _I = _L[_i];
        var _lx = _x - _I.x, _ly = _y - _I.y;
        if (_lx < 0 || _ly < 0 || _lx >= _I.w || _ly >= _I.h) continue;
        if (_I.C.occ[_ly * _I.w + _lx]) return _I;
    }
    return undefined;
}

/// @function bld_interior_uid(x, y)
/// @description Step 12 hook: the intact structure whose interior covers tile (x, y).
/// @returns {Real} uid, or -1
function bld_interior_uid(_x, _y) {
    var _I = bld__at(global.__bld.R, _x, _y);
    if (_I == undefined || _I.state != BLD_INTACT) return -1;
    return _I.C.interior[(_y - _I.y) * _I.w + (_x - _I.x)] ? _I.uid : -1;
}

/// @function bld_furniture(out)
/// @description Step 34 hook: furniture of intact structures on the attached map, appended to `out` as
///              {uid, cell, name, tx, ty}. Allocates; call on map changes, not per frame.
function bld_furniture(_out) {
    var _list = bld_list();
    for (var _i = 0; _i < array_length(_list); _i++) {
        var _I = _list[_i];
        if (_I.state != BLD_INTACT) continue;
        if (_I.town && string_pos("house", _I.def_id) > 0) continue;     // Step 43: not every town stove is a station
        var _C = _I.C;
        for (var _j = 0; _j < _C.n; _j++) {
            if (_C.furn[_j] == "") continue;
            array_push(_out, { uid: _I.uid, cell: _j, name: _C.furn[_j], tx: _I.x + (_j mod _I.w), ty: _I.y + (_j div _I.w) });
        }
    }
}

/// @function bld_lights_in_rect(x0, y0, x1, y1, out)
/// @description Step 12 hook: light emitters (world px) of intact structures within the pixel rect. Fills `out`
///              (caller-owned array, grown as needed) with shared light structs {type, px, py, radius, colour,
///              flicker, uid} (read-only). No allocation once `out` is large enough.
/// @returns {Real} Count
function bld_lights_in_rect(_x0, _y0, _x1, _y1, _out) {
    var _R = global.__bld.R;
    if (_R == undefined) return 0;
    var _n = 0;
    var _cx0 = max(0, floor(_x0 / TILE)) >> 5, _cy0 = max(0, floor(_y0 / TILE)) >> 5;
    var _cx1 = min(_R.M.cw - 1, floor(_x1 / TILE) >> 5), _cy1 = min(_R.M.ch - 1, floor(_y1 / TILE) >> 5);
    global.__bld.frame += 1;
    var _stamp = global.__bld.frame;
    for (var _cy = _cy0; _cy <= _cy1; _cy++) for (var _cx = _cx0; _cx <= _cx1; _cx++) {
        var _L = _R.chunk[_cy * _R.M.cw + _cx];
        if (_L == undefined) continue;
        for (var _i = 0; _i < array_length(_L); _i++) {
            var _I = _L[_i];
            if (_I.seen == _stamp) continue;
            _I.seen = _stamp;
            if (_I.state != BLD_INTACT) continue;
            for (var _k = 0; _k < array_length(_I.lights); _k++) {
                var _l = _I.lights[_k];
                if (_l.px < _x0 || _l.px > _x1 || _l.py < _y0 || _l.py > _y1) continue;
                _out[@ _n] = _l;
                _n += 1;
            }
        }
    }
    return _n;
}

// =====================================================================================
// Place / remove / state
// =====================================================================================

/// True if a placement may clear prop id (its family is in structures.json `clear_families`: flowers, grass…, or
/// its name is in `clear_props`: boulder_small).
/// Cleared props stay in the "under" snapshot and come back when the structure is removed.
function bld__clearable(_id) {
    if (_id <= 0) return false;
    var _G = global.__bld;
    return _G.clear[$ map_prop_family(_id)] == true || _G.clear_names[$ map_prop_name(_id)] == true;
}

/// Why a non-buildable footprint cell blocks, or "" if only clearable props anchored inside the footprint cover it.
function bld__cell_block(_M, _C, _x0, _y0, _wx, _wy) {
    var _D = global.__mapdefs;
    if ((_D.t_flags[map_get_terrain(_M, _wx, _wy)] & MAP_F_BUILDABLE) == 0)
        return "cell (" + string(_wx) + "," + string(_wy) + ") has terrain '" + map_terrain_name(map_get_terrain(_M, _wx, _wy)) + "', which is not buildable";
    for (var _ay = _wy; _ay < _wy + _D.max_fh; _ay++) {
        for (var _ax = _wx - _D.max_fw + 1; _ax <= _wx; _ax++) {
            var _p = map_get_object(_M, _ax, _ay);
            if (_p == 0) continue;
            var _known = (_p <= _D.p_count);
            var _pw = _known ? _D.p_fw[_p] : 1;
            var _ph = _known ? _D.p_fh[_p] : 1;
            if (_ax + _pw - 1 < _wx || _ay - _ph + 1 > _wy) continue;          // does not cover this cell
            var _lx = _ax - _x0, _ly = _ay - _y0;
            var _inside = (_lx >= 0 && _ly >= 0 && _lx < _C.w && _ly < _C.h) && _C.occ[_ly * _C.w + _lx];
            if (!_known || !bld__clearable(_p) || !_inside)
                return "cell (" + string(_wx) + "," + string(_wy) + ") is blocked by " + map_prop_name(_p);
        }
    }
    return "";
}

/// @function bld_last_reason()
/// @returns {String} Why the last bld_place / bld_set_state / door action failed ("" = it did not)
function bld_last_reason() {
    return global.__bld.last_reason;
}

/// @function bld_can_place(def_id, x, y, [mirror])
/// @description Placement checks only: every footprint cell inside the map, resident, buildable terrain, not part of
///              another structure, and no object on it except clearable ones (`clear_families`) anchored inside.
/// @returns {String} "" if it can be placed, else the reason
function bld_can_place(_id, _x, _y, _mir = false) {
    var _R = global.__bld.R;
    if (_R == undefined) return "no map attached (try: map demo)";
    var _row = data_row("structures", _id);
    if (_row == undefined) return "unknown structure '" + string(_id) + "' (bld list)";
    if (_mir && !data_get(_row, "mirror", false)) return "'" + _id + "' cannot be mirrored (mirror: false)";
    var _C = bld__compiled(_id, _mir);
    if (_C.n == 0) return "'" + _id + "' has an empty footprint";
    var _M = _R.M;
    var _G = global.__bld;
    // structures whose bounding box meets this one (usually none): the per-cell overlap test only looks at these
    var _cand = _G.cand;
    var _nc = 0;
    _G.frame += 1;
    var _stamp = _G.frame;
    var _bx1 = _x + _C.w - 1, _by1 = _y + _C.h - 1;
    for (var _ky = max(0, _y) >> 5; _ky <= (min(_M.ph - 1, max(0, _by1)) >> 5); _ky++) {
        for (var _kx = max(0, _x) >> 5; _kx <= (min(_M.pw - 1, max(0, _bx1)) >> 5); _kx++) {
            var _L = _R.chunk[_ky * _M.cw + _kx];
            if (_L == undefined) continue;
            for (var _li = 0; _li < array_length(_L); _li++) {
                var _J = _L[_li];
                if (_J.seen == _stamp) continue;
                _J.seen = _stamp;
                if (_J.x > _bx1 || _J.y > _by1 || _J.x + _J.w - 1 < _x || _J.y + _J.h - 1 < _y) continue;
                _cand[@ _nc] = _J;
                _nc += 1;
            }
        }
    }
    for (var _cy = 0; _cy < _C.h; _cy++) {
        for (var _cx = 0; _cx < _C.w; _cx++) {
            if (!_C.occ[_cy * _C.w + _cx]) continue;
            var _wx = _x + _cx, _wy = _y + _cy;
            _G.last_cx = _wx;                  // the cell a refusal names (console flash)
            _G.last_cy = _wy;
            if (_wx < 0 || _wy < 0 || _wx >= _M.w || _wy >= _M.h) return "cell (" + string(_wx) + "," + string(_wy) + ") is outside the map";
            if (!map_chunk_resident(_M, _wx >> 5, _wy >> 5)) return "cell (" + string(_wx) + "," + string(_wy) + ") is not loaded";
            for (var _k = 0; _k < _nc; _k++) {
                var _o = _cand[_k];
                var _lx = _wx - _o.x, _ly = _wy - _o.y;
                if (_lx < 0 || _ly < 0 || _lx >= _o.w || _ly >= _o.h || !_o.C.occ[_ly * _o.w + _lx]) continue;
                return "overlaps structure " + string(_o.uid) + " (" + _o.def_id + ") at (" + string(_wx) + "," + string(_wy) + ")";
            }
            if ((map_get_flags(_M, _wx, _wy) & MAP_F_BUILDABLE) == 0) {
                var _why = bld__cell_block(_M, _C, _x, _y, _wx, _wy);
                if (_why != "") return _why;
            }
        }
    }
    _G.last_cx = -1;
    _G.last_cy = -1;
    return "";
}

/// @function bld_place(def_id, x, y, [mirror])
/// @description Places a structure with its top-left footprint cell at tile (x, y): checks, "under" snapshot,
///              stamp through map_set_* (journaled), registry, `structure_placed`. Budget ≤ 2 ms.
/// @returns {Real} uid, or -1 (reason: bld_last_reason())
function bld_place(_id, _x, _y, _mir = false) {
    var _G = global.__bld;
    var _t0 = get_timer();
    _x = floor(_x); _y = floor(_y);
    var _why = bld_can_place(_id, _x, _y, _mir);
    _G.last_reason = _why;
    _G.us_place_check = get_timer() - _t0;
    if (_why != "") return -1;
    var _I = bld__new_instance(_G.R, _id, _x, _y, _mir, util_idgen_next(global.idgen), undefined);
    bld__stamp(_G.R, _I, BLD_INTACT);
    bld__reg_add(_G.R, _I);
    bld__emit_struct("structure_placed", _I);
    _G.us_place_last = get_timer() - _t0;
    return _I.uid;
}

/// Instance struct + "under" snapshot (taken from the map unless given). Doors start as defined (locked or closed).
function bld__new_instance(_R, _id, _x, _y, _mir, _uid, _under) {
    var _C = bld__compiled(_id, _mir);
    var _n = _C.n;
    var _I = {
        uid: _uid, def_id: _id, x: _x, y: _y, w: _C.w, h: _C.h, mirror: _mir, C: _C, hp: _C.hp, state: BLD_INTACT, gen: false, town: false,
        doors: array_create(array_length(_C.doors), undefined), roof_alpha: 1, inside: false, seen: -1,
        ut: array_create(_n, -1), uo: array_create(_n, 0), ua: array_create(_n, 0), lights: []
    };
    for (var _d = 0; _d < array_length(_C.doors); _d++) {
        _I.doors[_d] = { st: _C.doors[_d].locked ? BLD_DOOR_LOCKED : BLD_DOOR_CLOSED, p: 0, dir: 0 };
    }
    for (var _i = 0; _i < _n; _i++) {
        if (!_C.occ[_i]) continue;
        var _wx = _x + (_i mod _C.w), _wy = _y + (_i div _C.w);
        if (_under != undefined && array_length(_under.ut) == _n) {
            _I.ut[_i] = _under.ut[_i]; _I.uo[_i] = _under.uo[_i]; _I.ua[_i] = _under.ua[_i];
        } else {
            _I.ut[_i] = map_get_terrain(_R.M, _wx, _wy);
            _I.uo[_i] = map_get_object(_R.M, _wx, _wy);
            _I.ua[_i] = map_get_above(_R.M, _wx, _wy);
        }
    }
    for (var _l = 0; _l < array_length(_C.lights); _l++) {
        var _L = _C.lights[_l];
        array_push(_I.lights, { type: _L.type, px: (_x + _L.x + 0.5) * TILE, py: (_y + _L.y + 0.5) * TILE, radius: _L.radius,
                                colour: _L.colour, flicker: _L.flicker, uid: _uid });
    }
    return _I;
}

/// Writes the instance's tiles for a state (intact / ruin / burnt) through map_set_* (journaled, idempotent).
function bld__stamp(_R, _I, _state) {
    bld__compose(_I, _state);
    var _G = global.__bld;
    map_set_block(_R.M, _I.x, _I.y, _I.C.w, _I.C.h, _G.scr_ter, _G.scr_obj);
    _I.state = _state;
    _I.inside = false;
    _I.roof_alpha = 1;
}

/// @function bld_compose(def_id, x, y, state)
/// @description Step 43: the tiles a structure would stamp at (x, y) over bare ground, without touching a map.
///              ter / obj are -1 = keep. The arrays are shared scratch: read them before the next bld call.
/// @returns {Struct|Undefined} {w, h, culture, occ, ter, obj}
function bld_compose(_id, _x, _y, _state) {
    var _C = bld__compiled(_id, false);
    if (_C == undefined) return undefined;
    var _G = global.__bld;
    var _I = { C: _C, x: _x, y: _y, def_id: _id, doors: array_create(array_length(_C.doors), undefined),
               ut: array_create(_C.n, -1), uo: array_create(_C.n, 0) };
    bld__compose(_I, _state);
    return { w: _C.w, h: _C.h, culture: _C.culture, occ: _C.occ, ter: _G.scr_ter, obj: _G.scr_obj };
}

/// @function bld_gen_add(entry)
/// @description Step 43: registers one town building whose tiles come from the town overlay {id, x, y, mirror, state}.
/// @returns {Bool}
function bld_gen_add(_e) {
    var _R = global.__bld.R;
    if (_R == undefined || !bld__add_gen(_R, _e, undefined)) return false;
    bld__emit_struct("structure_placed", _R.list[array_length(_R.list) - 1]);      // nav closes its doors
    return true;
}

/// @function bld_gen_remove(uid)
/// @description Step 43: unregisters a town building (the tiles are refreshed by the town system).
/// @returns {Bool}
function bld_gen_remove(_uid) {
    var _I = bld_instance(_uid);
    if (_I == undefined || !_I.gen) return false;
    bld__anim_drop(_I);
    bld__reg_remove(global.__bld.R, _I);
    bld__emit_struct("structure_removed", _I);
    return true;
}

/// Fills scr_ter / scr_obj with the instance's tiles for a state.
function bld__compose(_I, _state) {
    var _G = global.__bld;
    var _C = _I.C;
    var _obj = _G.scr_obj;
    var _st = undefined;
    var _op = "";
    if (_state == BLD_RUIN) { _st = _G.styles[$ _C.ruin_id]; _op = "_ruin"; }
    else if (_state == BLD_BURNT) { _st = _G.styles[$ _C.burnt_id]; _op = "_burnt"; }
    var _salt = 0, _keep = 1, _rub = 0, _fkeep = 1, _rp = [], _rpn = 0;
    if (_st != undefined) {
        _salt = rng_string_hash(_st.id);
        _keep = data_get(_st, "keep", 0.5);
        _rub = data_get(_st, "rubble", 0.3);
        _fkeep = data_get(_st, "furniture_keep", 0.5);
        _rp = data_get(_st, "rubble_props", []);
        _rpn = is_array(_rp) ? array_length(_rp) : 0;
    } else if (_state != BLD_INTACT) {
        log_once("bld_nostyle_" + _I.def_id, LogLevel.WARN, "bld", _I.def_id + ": ruin/burnt style missing - state stamped as bare ground");
    }
    var _si = (_state == BLD_RUIN) ? 1 : ((_state == BLD_BURNT) ? 2 : 0);
    for (var _i = 0; _i < _C.n; _i++) _obj[_i] = 0;
    for (var _i2 = 0; _i2 < _C.n; _i2++) {
        if (!_C.occ[_i2]) continue;
        var _wx = _I.x + (_i2 mod _C.w), _wy = _I.y + (_i2 div _C.w);
        var _k = _C.kind[_i2];
        if (_state == BLD_INTACT) {
            if (_k == 1 || _k == 2) _obj[_i2] = _C.wall_ids[_i2][0];
            else if (_k == 3) {
                var _ds = _I.doors[_C.door_of[_i2]];
                _obj[_i2] = (_ds != undefined && _ds.st == BLD_DOOR_OPEN) ? _G.id_open : _G.id_closed;
            }
        } else if (_k > 0) {
            var _u = rng_hash(_wx, _wy, _salt) / 4294967296;
            if (_k != 3 && _u < _keep) _obj[_i2] = _C.wall_ids[_i2][_si];
            else if (_u < _keep + _rub && _rpn > 0) _obj[_i2] = map_prop_id(_rp[rng_hash(_wx, _wy, _salt ^ BLD_SALT_PICK) mod _rpn]);
        }
        if (_C.furn_ax[_i2] >= 0) {
            var _fid = _C.furn_ids[_i2][0];
            if (_state != BLD_INTACT) {
                _fid = (rng_hash(_wx, _wy, _salt ^ BLD_SALT_FURN) / 4294967296 < _fkeep) ? _C.furn_ids[_i2][_si] : 0;
            }
            if (_fid != 0) _obj[_C.furn_ax[_i2]] = _fid;
        }
    }
    var _ter = _G.scr_ter;
    for (var _j = 0; _j < _C.n; _j++) {
        if (!_C.occ[_j]) { _ter[_j] = -1; _obj[_j] = -1; continue; }
        var _t = _I.ut[_j];
        if (_C.floor_t[_j] >= 0) {
            var _ft = (_si == 0) ? _C.floor_t[_j] : ((_si == 1) ? _C.floor_tr[_j] : _C.floor_tb[_j]);
            if (_ft >= 0) _t = _ft;
        }
        _ter[_j] = _t;                                                        // -1 = keep
        if (_obj[_j] == 0) _obj[_j] = bld__clearable(_I.uo[_j]) ? 0 : _I.uo[_j];   // flowers / grass under the footprint go
    }
}

/// @function bld_remove(uid)
/// @description Restores the tiles under the footprint (terrain, object, above), unregisters, `structure_removed`.
/// @returns {Bool}
function bld_remove(_uid) {
    var _G = global.__bld;
    var _I = bld_instance(_uid);
    if (_I == undefined) { _G.last_reason = "no structure with uid " + string(_uid); return false; }
    if (_I.gen) { _G.last_reason = "generated structure (part of the world file): ruin it instead"; return false; }
    var _R = _G.R;
    var _C = _I.C;
    var _ter = _G.scr_ter, _obj = _G.scr_obj;
    for (var _j = 0; _j < _C.n; _j++) {
        if (!_C.occ[_j]) { _ter[_j] = -1; _obj[_j] = -1; continue; }
        _ter[_j] = _I.ut[_j];
        _obj[_j] = _I.uo[_j];
        if (map_get_above(_R.M, _I.x + (_j mod _C.w), _I.y + (_j div _C.w)) != _I.ua[_j])
            map_set_above(_R.M, _I.x + (_j mod _C.w), _I.y + (_j div _C.w), _I.ua[_j]);
    }
    map_set_block(_R.M, _I.x, _I.y, _C.w, _C.h, _ter, _obj);
    bld__anim_drop(_I);
    bld__reg_remove(_R, _I);
    bld__emit_struct("structure_removed", _I);
    _G.last_reason = "";
    return true;
}

/// @function bld_set_state(uid, state)
/// @description BLD_INTACT / BLD_RUIN / BLD_BURNT: re-stamps the footprint (ruin: hash-eroded walls + rubble, no
///              roof, no doors; burnt: charred pieces + beams). Ruin/burnt emit `structure_ruined`.
///              Fire is scr_fire (Step 54).
/// @returns {Bool}
function bld_set_state(_uid, _state) {
    var _G = global.__bld;
    var _I = bld_instance(_uid);
    if (_I == undefined) { _G.last_reason = "no structure with uid " + string(_uid); return false; }
    if (_I.state == _state) { _G.last_reason = "already in that state"; return false; }
    bld__anim_drop(_I);
    bld__stamp(_G.R, _I, _state);
    if (_state != BLD_INTACT) {
        _I.hp = 0;
        var _p = bld__struct_payload(_I);
        _p.state = (_state == BLD_RUIN) ? "ruin" : "burnt";
        evt_emit("structure_ruined", _p);
    } else {
        _I.hp = _I.C.hp;
    }
    _G.last_reason = "";
    return true;
}

function bld__struct_payload(_I) {
    var _p = evt_scratch();
    _p.uid = _I.uid; _p.def_id = _I.def_id;
    _p.x0 = _I.x; _p.y0 = _I.y; _p.x1 = _I.x + _I.w - 1; _p.y1 = _I.y + _I.h - 1;
    return _p;
}

function bld__emit_struct(_event, _I) {
    evt_emit(_event, bld__struct_payload(_I));
}

// =====================================================================================
// Doors
// =====================================================================================

/// @function bld_door_action(uid, door, action)
/// @description action: "open" | "close" | "toggle" | "lock" | "unlock". Collision changes at the start of the
///              animation (doorway_closed / doorway_open object, no re-bake); `door_changed` {uid, door, state}.
///              Locked doors refuse "open"; the interaction handler checks the key and unlocks first (Step 32).
/// @returns {String} "" on success, else the reason
function bld_door_action(_uid, _d, _action) {
    var _G = global.__bld;
    var _I = bld_instance(_uid);
    var _why = "";
    if (_I == undefined) _why = "no structure with uid " + string(_uid);
    else if (_I.state != BLD_INTACT) _why = "the structure is a ruin";
    else if (_d < 0 || _d >= array_length(_I.doors)) _why = "no door " + string(_d);
    if (_why != "") { _G.last_reason = _why; return _why; }
    var _S = _I.doors[_d];
    var _D = _I.C.doors[_d];
    var _wx = _I.x + _D.x, _wy = _I.y + _D.y;
    if (_action == "toggle") _action = (_S.st == BLD_DOOR_OPEN) ? "close" : "open";
    switch (_action) {
        case "open":
            if (_S.st == BLD_DOOR_LOCKED) { _why = "locked (needs key '" + _D.key_id + "')"; break; }
            if (_S.st == BLD_DOOR_OPEN) { _why = "already open"; break; }
            _S.st = BLD_DOOR_OPEN;
            map_set_object(_G.R.M, _wx, _wy, _G.id_open, false, false);
            bld__anim_start(_I, _d, 1);
            break;
        case "close":
            if (_S.st != BLD_DOOR_OPEN) { _why = "already closed"; break; }
            if (_G.tracked_on && floor(_G.tracked_x / TILE) == _wx && floor(_G.tracked_y / TILE) == _wy) { _why = "blocked (someone stands in the doorway)"; break; }
            _S.st = BLD_DOOR_CLOSED;
            map_set_object(_G.R.M, _wx, _wy, _G.id_closed, false, false);
            bld__anim_start(_I, _d, -1);
            break;
        case "lock":
            if (_S.st == BLD_DOOR_OPEN) { _why = "close it first"; break; }
            if (_S.st == BLD_DOOR_LOCKED) { _why = "already locked"; break; }
            _S.st = BLD_DOOR_LOCKED;
            break;
        case "unlock":
            if (_S.st != BLD_DOOR_LOCKED) { _why = "not locked"; break; }
            _S.st = BLD_DOOR_CLOSED;
            break;
        default:
            _why = "unknown door action '" + string(_action) + "'";
    }
    _G.last_reason = _why;
    if (_why != "") return _why;
    var _p = evt_scratch();
    _p.uid = _I.uid; _p.door = _d;
    _p.state = (_S.st == BLD_DOOR_OPEN) ? "open" : ((_S.st == BLD_DOOR_LOCKED) ? "locked" : "closed");
    evt_emit("door_changed", _p);
    // Step 16: the player uses doors via scr_interact; TODO(step-21): NPCs open doors on their path
    return "";
}

/// @function bld_door_near(px, py, [reach])
/// @description Nearest door (centre within `reach` px, default door_reach_px) of an intact structure around (px, py).
/// @returns {Array} [uid, door] or [-1, -1]  (allocates: interaction / console only)
function bld_door_near(_px, _py, _reach = -1) {
    var _G = global.__bld;
    var _R = _G.R;
    if (_reach < 0) _reach = _G.bal.reach;
    var _best = [-1, -1];
    if (_R == undefined) return _best;
    var _bd = _reach * _reach;
    var _tx0 = floor((_px - _reach) / TILE), _ty0 = floor((_py - _reach) / TILE);
    var _tx1 = floor((_px + _reach) / TILE), _ty1 = floor((_py + _reach) / TILE);
    for (var _cy = max(0, _ty0) >> 5; _cy <= min(_R.M.ph - 1, max(0, _ty1)) >> 5; _cy++) {
        for (var _cx = max(0, _tx0) >> 5; _cx <= min(_R.M.pw - 1, max(0, _tx1)) >> 5; _cx++) {
            var _L = _R.chunk[_cy * _R.M.cw + _cx];
            if (_L == undefined) continue;
            for (var _i = 0; _i < array_length(_L); _i++) {
                var _I = _L[_i];
                if (_I.state != BLD_INTACT) continue;
                for (var _d = 0; _d < array_length(_I.C.doors); _d++) {
                    var _D = _I.C.doors[_d];
                    var _dx = (_I.x + _D.x) * TILE + 8 - _px;
                    var _dy = (_I.y + _D.y) * TILE + 8 - _py;
                    var _dd = _dx * _dx + _dy * _dy;
                    if (_dd <= _bd) { _bd = _dd; _best = [_I.uid, _d]; }
                }
            }
        }
    }
    return _best;
}

/// @function bld_doors_in_rect(x0, y0, x1, y1, out_uid, out_door, [max])
/// @description Step 16: doors of intact structures whose tile centre lies in the world px rect, written to the
///              caller arrays (no allocation; arrays grow only if needed). Interaction registers them as interactables.
/// @returns {Real} Count
function bld_doors_in_rect(_x0, _y0, _x1, _y1, _ou, _od, _max = 64) {
    var _G = global.__bld;
    var _R = _G.R;
    if (_R == undefined) return 0;
    var _n = 0;
    var _tx0 = floor(_x0 / TILE), _ty0 = floor(_y0 / TILE), _tx1 = floor(_x1 / TILE), _ty1 = floor(_y1 / TILE);
    for (var _cy = max(0, _ty0) >> 5; _cy <= min(_R.M.ph - 1, max(0, _ty1)) >> 5; _cy++) {
        for (var _cx = max(0, _tx0) >> 5; _cx <= min(_R.M.pw - 1, max(0, _tx1)) >> 5; _cx++) {
            var _L = _R.chunk[_cy * _R.M.cw + _cx];
            if (_L == undefined) continue;
            for (var _i = 0; _i < array_length(_L); _i++) {
                var _I = _L[_i];
                if (_I.state != BLD_INTACT) continue;
                for (var _d = 0; _d < array_length(_I.C.doors); _d++) {
                    var _D = _I.C.doors[_d];
                    var _px = (_I.x + _D.x) * TILE + 8, _py = (_I.y + _D.y) * TILE + 8;
                    if (_px < _x0 || _py < _y0 || _px > _x1 || _py > _y1) continue;
                    if (_n >= _max) return _n;
                    _ou[@ _n] = _I.uid;
                    _od[@ _n] = _d;
                    _n += 1;
                }
            }
        }
    }
    return _n;
}

/// @function bld_door_state(uid, door)
/// @description Step 16: BLD_DOOR_CLOSED / OPEN / LOCKED, or -1 (unknown structure / door, or not intact).
/// @returns {Real}
function bld_door_state(_uid, _d) {
    var _I = bld_instance(_uid);
    if (_I == undefined || _I.state != BLD_INTACT || _d < 0 || _d >= array_length(_I.doors)) return -1;
    return _I.doors[_d].st;
}

/// @function bld_door_tile(uid, door, out)
/// @description Step 16: door tile -> out[0], out[1] (world tiles). False if unknown.
/// @returns {Bool}
function bld_door_tile(_uid, _d, _out) {
    var _I = bld_instance(_uid);
    if (_I == undefined || _d < 0 || _d >= array_length(_I.C.doors)) return false;
    _out[@ 0] = _I.x + _I.C.doors[_d].x;
    _out[@ 1] = _I.y + _I.C.doors[_d].y;
    return true;
}

/// @function bld_interact(px, py)
/// @description `interact`: toggles the nearest door within door_reach_px.
/// @returns {String} What happened (for the demo readout)
function bld_interact(_px, _py) {
    var _n = bld_door_near(_px, _py);
    if (_n[0] < 0) return "no door within " + string(global.__bld.bal.reach) + " px";
    var _why = bld_door_action(_n[0], _n[1], "toggle");
    if (_why != "") return "door: " + _why;
    var _I = bld_instance(_n[0]);
    return "door " + string(_n[1]) + " of " + _I.def_id + " #" + string(_I.uid) + " " + ((_I.doors[_n[1]].st == BLD_DOOR_OPEN) ? "opened" : "closed");
}

function bld__anim_start(_I, _d, _dir) {
    var _G = global.__bld;
    var _S = _I.doors[_d];
    _S.dir = _dir;
    for (var _k = 0; _k < _G.anim_n; _k++) if (_G.anim_i[_k] == _I && _G.anim_d[_k] == _d) return;
    if (_G.anim_n >= BLD_ANIM_MAX) { _S.p = (_dir > 0) ? 1 : 0; _S.dir = 0; return; }   // too many: snap
    _G.anim_i[_G.anim_n] = _I;
    _G.anim_d[_G.anim_n] = _d;
    _G.anim_n += 1;
}

function bld__anim_drop(_I) {
    var _G = global.__bld;
    for (var _k = _G.anim_n - 1; _k >= 0; _k--) {
        if (_G.anim_i[_k] != _I) continue;
        _G.anim_n -= 1;
        _G.anim_i[_k] = _G.anim_i[_G.anim_n];
        _G.anim_d[_k] = _G.anim_d[_G.anim_n];
        _G.anim_i[_G.anim_n] = undefined;
    }
}

/// Door frame index for drawing: 0 closed, 1 half, 2 open, 3 locked (3 frames over door_anim_s).
function bld__door_frame(_S) {
    if (_S.st == BLD_DOOR_LOCKED) return 3;
    if (_S.dir != 0) return min(2, floor(_S.p * 3));
    return (_S.st == BLD_DOOR_OPEN) ? 2 : 0;
}

// =====================================================================================
// Per frame: visible set, roof fade, door animation
// =====================================================================================

/// @function bld_set_tracked(px, py, [on])
/// @description The actor whose position fades roofs (the hero in PLAYING since Step 16; the demo walker / crosshair in the test scenes).
function bld_set_tracked(_px, _py, _on = true) {
    var _G = global.__bld;
    _G.tracked_x = _px;
    _G.tracked_y = _py;
    _G.tracked_on = _on;
}

/// @function bld_tracked_on()
/// @returns {Bool} True while a tracked point is set (Step 12 reads it for indoor lighting)
function bld_tracked_on() { return global.__bld.tracked_on; }

/// @function bld_tracked_x()
/// @returns {Real} Tracked point x (world px)
function bld_tracked_x() { return global.__bld.tracked_x; }

/// @function bld_tracked_y()
/// @returns {Real} Tracked point y (world px)
function bld_tracked_y() { return global.__bld.tracked_y; }

/// True if pixel (px, py) is an interior cell of instance I.
function bld__interior_px(_I, _px, _py) {
    var _lx = floor(_px / TILE) - _I.x;
    var _ly = floor(_py / TILE) - _I.y;
    if (_lx < 0 || _ly < 0 || _lx >= _I.w || _ly >= _I.h) return false;
    return _I.C.interior[_ly * _I.w + _lx];
}

/// Inside state with hysteresis: enter when all 4 points (±h px) are interior, leave when all 4 are outside.
function bld__inside_step(_I, _px, _py, _hy) {
    var _a = bld__interior_px(_I, _px - _hy, _py - _hy);
    var _b = bld__interior_px(_I, _px + _hy, _py - _hy);
    var _c = bld__interior_px(_I, _px - _hy, _py + _hy);
    var _d = bld__interior_px(_I, _px + _hy, _py + _hy);
    if (!_I.inside && _a && _b && _c && _d) _I.inside = true;
    else if (_I.inside && !_a && !_b && !_c && !_d) _I.inside = false;
    return _I.inside;
}

/// One Step of roof alpha towards its target: full fade (1 -> roof_alpha_inside) in roof_fade_s.
function bld__roof_step(_I, _inside) {
    var _B = global.__bld.bal;
    var _target = _inside ? _B.alpha_in : 1;
    var _rate = (1 - _B.alpha_in) / _B.fade_s * DT;
    if (_I.roof_alpha < _target) _I.roof_alpha = min(_target, _I.roof_alpha + _rate);
    else if (_I.roof_alpha > _target) _I.roof_alpha = max(_target, _I.roof_alpha - _rate);
}

/// @function bld_update()
/// @description Every Step after the camera: visible set (per-chunk lists of the view + 2 tiles), roof fade of
///              in-view structures for the tracked actor, door animations. Budget (with draw) ≤ 0.3 ms / 100 structures.
function bld_update() {
    var _G = global.__bld;
    var _R = _G.R;
    if (_G.flash_t > 0) _G.flash_t -= 1;
    if (_R == undefined) { _G.vis_n = 0; return; }
    var _t0 = get_timer();
    bld__check_builds();
    _G.frame += 1;
    var _stamp = _G.frame;
    var _M = _R.M;
    var _vx = cam_view_x(), _vy = cam_view_y();
    var _cx0 = max(0, floor(_vx / TILE) - 2) >> 5, _cy0 = max(0, floor(_vy / TILE) - 2) >> 5;
    var _cx1 = min(_M.cw - 1, (floor((_vx + VIEW_W) / TILE) + 2) >> 5);
    var _cy1 = min(_M.ch - 1, (floor((_vy + VIEW_H) / TILE) + 2) >> 5);    // +2: roofs rise 1 tile above their footprint
    var _n = 0;
    var _tx = _G.tracked_x, _ty = _G.tracked_y, _hy = _G.bal.hyst, _on = _G.tracked_on;
    for (var _cy = _cy0; _cy <= _cy1; _cy++) for (var _cx = _cx0; _cx <= _cx1; _cx++) {
        var _L = _R.chunk[_cy * _M.cw + _cx];
        if (_L == undefined) continue;
        var _ln = array_length(_L);
        for (var _i = 0; _i < _ln; _i++) {
            var _I = _L[_i];
            if (_I.seen == _stamp) continue;
            _I.seen = _stamp;
            if (_n >= BLD_VIS_MAX) {
                if (!_G.vis_warned) { _G.vis_warned = true; log_warn("bld", "more than " + string(BLD_VIS_MAX) + " structures in view - rest skipped"); }
                continue;
            }
            _G.vis[_n] = _I;
            _n += 1;
            if (_I.state == BLD_INTACT && _I.C.roof_h != -1) {
                var _in = _on && bld__inside_step(_I, _tx, _ty, _hy);
                bld__roof_step(_I, _in);
            }
        }
    }
    for (var _k = _n; _k < _G.vis_n; _k++) _G.vis[_k] = undefined;
    _G.vis_n = _n;
    // door animations (swap-remove finished ones)
    var _da = DT / _G.bal.anim_s;
    for (var _a = _G.anim_n - 1; _a >= 0; _a--) {
        var _S = _G.anim_i[_a].doors[_G.anim_d[_a]];
        _S.p = clamp(_S.p + _S.dir * _da, 0, 1);
        if ((_S.dir > 0 && _S.p >= 1) || (_S.dir < 0 && _S.p <= 0) || _S.dir == 0) {
            _S.dir = 0;
            _G.anim_n -= 1;
            _G.anim_i[_a] = _G.anim_i[_G.anim_n];
            _G.anim_d[_a] = _G.anim_d[_G.anim_n];
            _G.anim_i[_G.anim_n] = undefined;
        }
    }
    _G.us_update = get_timer() - _t0;
    _G.us_update_max = max(_G.us_update_max * 0.995, _G.us_update);
}

// =====================================================================================
// Save: world_delta `buildings` section + `structures` module (doors, hp)
// =====================================================================================

/// Instances -> records (allocates; save / detach only). Generated structures (Step 11) have meta only.
function bld__snapshot(_R) {
    var _out = { records: [], meta: {} };
    for (var _i = 0; _i < array_length(_R.list); _i++) {
        var _I = _R.list[_i];
        var _ds = array_create(array_length(_I.doors), 0);
        for (var _d = 0; _d < array_length(_I.doors); _d++) _ds[_d] = _I.doors[_d].st;
        if (!_I.gen) {
            array_push(_out.records, { def: _I.def_id, uid: _I.uid, x: _I.x, y: _I.y, mirror: _I.mirror, state: _I.state,
                w: _I.w, h: _I.h, ut: util_deep_copy(_I.ut), uo: util_deep_copy(_I.uo), ua: util_deep_copy(_I.ua) });
        }
        // Step 43: an untouched generated structure needs no entry (hundreds of town buildings)
        var _plain = _I.gen && _I.state == BLD_INTACT && _I.hp == _I.C.hp;
        for (var _q = 0; _plain && _q < array_length(_ds); _q++) _plain = (_ds[_q] == (_I.C.doors[_q].locked ? BLD_DOOR_LOCKED : BLD_DOOR_CLOSED));
        if (!_plain) _out.meta[$ string(_I.uid)] = { hp: _I.hp, doors: _ds, state: _I.state };
    }
    return _out;
}

function bld__records_now() {
    var _G = global.__bld;
    if (is_callable(_G.save_src)) {
        var _S = _G.save_src();
        if (is_struct(_S)) return _S;
    }
    if (_G.R != undefined) return bld__snapshot(_G.R);
    return (_G.pending != undefined) ? _G.pending : { records: [], meta: {} };
}

/// @function bld_save_buildings()
/// @description world_delta `buildings` section: u32 format, u32 count, per record: string def, u32 uid, u16 x, u16 y,
///              u8 mirror, u8 state, u8 w, u8 h, then per cell u8 occupied (+ u8 terrain, u16 object, u16 above
///              "under" ids, remapped by the section's name tables on load). Caller frees with save__buf_free.
/// @returns {Id.Buffer}
function bld_save_buildings() {
    var _P = bld__records_now();
    var _b = save__buf_create(256, buffer_grow);
    buffer_seek(_b, buffer_seek_start, 0);
    buffer_write(_b, buffer_u32, BLD_BUILDINGS_FORMAT);
    buffer_write(_b, buffer_u32, array_length(_P.records));
    for (var _i = 0; _i < array_length(_P.records); _i++) {
        var _r = _P.records[_i];
        buffer_write(_b, buffer_string, _r.def);
        buffer_write(_b, buffer_u32, _r.uid);
        buffer_write(_b, buffer_u16, _r.x);
        buffer_write(_b, buffer_u16, _r.y);
        buffer_write(_b, buffer_u8, _r.mirror ? 1 : 0);
        buffer_write(_b, buffer_u8, _r.state);
        buffer_write(_b, buffer_u8, _r.w);
        buffer_write(_b, buffer_u8, _r.h);
        for (var _c = 0; _c < _r.w * _r.h; _c++) {
            var _occ = (_c < array_length(_r.ut)) && _r.ut[_c] >= 0;
            buffer_write(_b, buffer_u8, _occ ? 1 : 0);
            if (!_occ) continue;
            buffer_write(_b, buffer_u8, _r.ut[_c]);
            buffer_write(_b, buffer_u16, _r.uo[_c]);
            buffer_write(_b, buffer_u16, _r.ua[_c]);
        }
    }
    return _b;
}

/// @function bld_load_buildings(buffer, terrain_names, object_names)
/// @description Reads the section into pending records (applied by the next bld_attach; the current registry, if
///              any, is dropped first: the caller is a load). Undefined buffer = no structures.
/// @returns {Real} Records read (-1 malformed)
function bld_load_buildings(_b, _tn, _on) {
    var _G = global.__bld;
    if (_G.R != undefined) { bld__reg_destroy(_G.R); _G.R = undefined; _G.vis_n = 0; _G.anim_n = 0; }
    _G.pending = { records: [], meta: {} };
    if (_b == undefined || _b == -1 || !buffer_exists(_b) || buffer_get_size(_b) < 8) return 0;
    var _D = global.__mapdefs;
    var _tmap = undefined, _omap = undefined;
    if (is_array(_tn)) { _tmap = array_create(array_length(_tn), -1); for (var _i = 0; _i < array_length(_tn); _i++) _tmap[_i] = _D.t_index[$ string(_tn[_i])] ?? -1; }
    if (is_array(_on)) { _omap = array_create(array_length(_on), 0); for (var _j = 1; _j < array_length(_on); _j++) _omap[_j] = _D.p_index[$ string(_on[_j])] ?? 0; }
    try {
        buffer_seek(_b, buffer_seek_start, 0);
        var _fmt = buffer_read(_b, buffer_u32);
        if (_fmt != BLD_BUILDINGS_FORMAT) { log_warn("bld", "buildings section format " + string(_fmt) + " unknown - no structures restored"); return -1; }
        var _n = buffer_read(_b, buffer_u32);
        for (var _r = 0; _r < _n; _r++) {
            // one read per statement: GML does not guarantee left-to-right evaluation inside a struct literal
            var _def = buffer_read(_b, buffer_string);
            var _uid = buffer_read(_b, buffer_u32);
            var _rx = buffer_read(_b, buffer_u16);
            var _ry = buffer_read(_b, buffer_u16);
            var _rm = buffer_read(_b, buffer_u8);
            var _rs = buffer_read(_b, buffer_u8);
            var _rw = buffer_read(_b, buffer_u8);
            var _rh = buffer_read(_b, buffer_u8);
            var _rec = { def: _def, uid: _uid, x: _rx, y: _ry, mirror: _rm == 1, state: _rs, w: _rw, h: _rh };
            var _cells = _rec.w * _rec.h;
            _rec.ut = array_create(_cells, -1); _rec.uo = array_create(_cells, 0); _rec.ua = array_create(_cells, 0);
            for (var _c = 0; _c < _cells; _c++) {
                if (buffer_read(_b, buffer_u8) == 0) continue;
                var _t = buffer_read(_b, buffer_u8);
                var _o = buffer_read(_b, buffer_u16);
                var _a = buffer_read(_b, buffer_u16);
                _rec.ut[_c] = (_tmap != undefined) ? ((_t < array_length(_tmap)) ? _tmap[_t] : -1) : _t;
                _rec.uo[_c] = (_omap != undefined) ? ((_o < array_length(_omap)) ? _omap[_o] : 0) : _o;
                _rec.ua[_c] = (_omap != undefined) ? ((_a < array_length(_omap)) ? _omap[_a] : 0) : _a;
            }
            array_push(_G.pending.records, _rec);
        }
        return _n;
    } catch (_ex) {
        log_error("bld", "buildings section unreadable: " + log_exception_text(_ex));
        _G.pending = { records: [], meta: {} };
        return -1;
    }
}

/// Places one record (checks skipped, saved "under", saved state + doors + hp). Generated structures are not records:
/// bld__add_gen registers them (Step 11).
function bld__apply_record(_R, _rec, _meta) {
    var _row = data_row("structures", _rec.def);
    if (_row == undefined) { log_warn("bld", "restore: structure '" + _rec.def + "' no longer defined - uid " + string(_rec.uid) + " dropped"); return false; }
    var _C = bld__compiled(_rec.def, _rec.mirror);
    var _under = (_C.w == _rec.w && _C.h == _rec.h) ? _rec : undefined;
    if (_under == undefined) log_warn("bld", "restore: '" + _rec.def + "' footprint changed - uid " + string(_rec.uid) + " re-snapshots the map");
    var _I = bld__new_instance(_R, _rec.def, _rec.x, _rec.y, _rec.mirror, _rec.uid, _under);
    var _m = (_meta != undefined) ? _meta[$ string(_rec.uid)] : undefined;
    if (is_struct(_m)) bld__apply_meta(_I, _m);
    bld__stamp(_R, _I, clamp(_rec.state, 0, 2));
    bld__reg_add(_R, _I);
    return true;
}

/// Save module `structures` (order 110): per uid hp + door states (the placements are in world_delta.buildings).
function bld__save_module() {
    var _P = bld__records_now();
    var _items = [];
    var _keys = variable_struct_get_names(_P.meta);
    array_sort(_keys, true);
    for (var _i = 0; _i < array_length(_keys); _i++) {
        var _m = _P.meta[$ _keys[_i]];
        array_push(_items, { uid: real(_keys[_i]), hp: _m.hp, doors: util_deep_copy(_m.doors), state: data_get(_m, "state", 0) });
    }
    return { format: 1, items: _items };
}

function bld__load_module(_d, _bufs) {
    var _G = global.__bld;
    if (_G.pending == undefined) _G.pending = { records: [], meta: {} };
    _G.pending.meta = {};
    if (_d == undefined) return;
    var _items = data_get(_d, "items", []);
    if (!is_array(_items)) throw ("structures: malformed data");
    for (var _i = 0; _i < array_length(_items); _i++) {
        var _it = _items[_i];
        if (!is_struct(_it) || !is_numeric(_it[$ "uid"])) continue;
        _G.pending.meta[$ string(_it.uid)] = { hp: data_get(_it, "hp", 0), doors: data_get(_it, "doors", []), state: data_get(_it, "state", undefined) };
    }
}

/// @function bld_register_save()
/// @description obj_game Create, right after save_init (loads after world_delta, order 30).
function bld_register_save() {
    save_register("structures", 1, bld__save_module, bld__load_module, undefined, 110, ["world_delta"]);
}

/// @function bld_door_key(uid, door)
/// @returns {String} The key item id a locked door needs ("" = none)
function bld_door_key(_uid, _d) {
    var _I = bld_instance(_uid);
    return (_I == undefined || _d < 0 || _d >= array_length(_I.C.doors)) ? "" : _I.C.doors[_d].key_id;
}
