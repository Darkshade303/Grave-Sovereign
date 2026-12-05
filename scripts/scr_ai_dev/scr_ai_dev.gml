// scr_ai_dev (IDE folder Debug) — Step 21 AI dev tools: `ai on|off`, `aggro [radius]`, `debug ai`, the overlay drawing
// (state, target, vision cone, ray, leash, path) and the F3 section "ai". Docs: docs/systems/ai.md.

#macro AIDEV_OWNER "ai_dev"

/// @function ai_dev_init()
function ai_dev_init() {
    con_register("ai", "ai on|off: monster AI (off = they stand idle)", ai_dev__cmd_ai, [{ name: "on", type: "bool" }]);
    con_register("aggro", "aggro [radius]: monsters near the hero attack (default 320 px)", ai_dev__cmd_aggro,
        [{ name: "radius", type: "int", optional: true, def: 320 }]);
    con_register("debug ai", "debug ai [on|off]: states, targets, vision cones, leash, paths", ai_dev__cmd_debug,
        [{ name: "on", type: "bool", optional: true }]);
    render_register(RenderPass.WORLD_UI, AIDEV_OWNER, ai_dev__draw);
    dev_overlay_add_section("ai", ai_dev__overlay_lines);
}

/// @function ai_dev_shutdown()
function ai_dev_shutdown() {
    render_unregister_owner(AIDEV_OWNER);
}

function ai_dev__cmd_ai(_a) {
    ai_set_enabled(_a.on);
    con_ok("ai " + (_a.on ? "on" : "off"));
}

function ai_dev__cmd_aggro(_a) {
    var _h = actor_player_hero();
    if (_h == undefined) { con_error("aggro: no hero (PLAYING only)"); return; }
    var _l = actor_list_map(_h.map_id);
    var _n = 0;
    for (var _i = 0; _i < array_length(_l); _i++) {
        var _act = _l[_i];
        var _m = ai_component(_act);
        if (_m == undefined || !_act.alive || point_distance(_act.pos_x, _act.pos_y, _h.pos_x, _h.pos_y) > _a.radius) continue;
        _m.ignore_t = 0;
        ai_engage(_act, _h);
        if (ai_is_engaged(_m)) _n += 1;
    }
    con_ok(string(_n) + " monster(s) attacking");
}

function ai_dev__cmd_debug(_a) {
    var _G = global.__ai;
    _G.debug = _a[$ "on"] ?? !_G.debug;
    con_ok("debug ai " + (_G.debug ? "on" : "off"));
}

function ai_dev__overlay_lines(_L, _Cc) {
    var _G = global.__ai;
    array_push(_L, "ai " + (_G.on ? "on" : "off") + "  " + string_format(_G.us_last / 1000, 1, 3) + " ms  rays " + string(_G.rays_last)
        + "/" + string(_G.cfg.los_cap) + "  path requests " + string(_G.paths));
    array_push(_Cc, (_G.us_last > 1500) ? c_yellow : c_white);
}

function ai_dev__draw() {
    var _G = global.__ai;
    if (_G == undefined || !_G.debug) return;
    var _col = draw_get_colour(), _alpha = draw_get_alpha(), _ha = draw_get_halign();
    draw_set_halign(fa_center);
    var _l = actor_list_map(actor_current_map_id());
    for (var _i = 0; _i < array_length(_l); _i++) {
        var _a = _l[_i];
        if (_a.pending || !_a.alive || _a.ai == undefined || _a.ai.brain != ai_brain) continue;
        var _m = _a.ai[$ "m"];
        if (_m == undefined || _a.tier == ActorTier.FAR) continue;
        var _x = _a.pos_x, _y = _a.pos_y;
        var _face = ai__facing_deg(_a), _half = _G.cfg.cone_half_deg, _r = _m.sight * _G.vision_mult;
        draw_set_alpha(0.35);
        draw_set_colour(c_yellow);
        draw_line(_x, _y, _x + lengthdir_x(_r, _face - _half), _y + lengthdir_y(_r, _face - _half));
        draw_line(_x, _y, _x + lengthdir_x(_r, _face + _half), _y + lengthdir_y(_r, _face + _half));
        draw_circle(_x, _y, _G.cfg.near_aware_px, true);
        draw_set_colour(c_aqua);
        draw_circle(_m.home_x, _m.home_y, _m.leash, true);
        draw_set_alpha(1);
        var _t = actor_get(_m.target);
        if (_t != undefined) {
            draw_set_colour(_m.los ? c_red : c_gray);
            draw_line(_x, _y, _t.pos_x, _t.pos_y);
        }
        draw_set_colour(c_lime);
        for (var _p = _m.path_i; _p < _m.path_n - 1; _p++)
            draw_line(_m.path[_p * 2], _m.path[_p * 2 + 1], _m.path[_p * 2 + 2], _m.path[_p * 2 + 3]);
        draw_set_colour(c_white);
        draw_text_transformed(_x, _y - 30, ai_state_name(_m.state) + ((_m.target >= 0) ? (" >" + string(_m.target)) : ""), 0.5, 0.5, 0);
    }
    draw_set_colour(_col);
    draw_set_alpha(_alpha);
    draw_set_halign(_ha);
}
