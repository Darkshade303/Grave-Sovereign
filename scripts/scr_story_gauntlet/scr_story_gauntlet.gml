// scr_story_gauntlet (IDE folder Story) — Step 41 part A: Mournvale (prefix story_gauntlet_, plus the sim gate
// story_slowmo_gate). Scene state that lives only while a scene runs: slow motion, the grey wash and the flaming
// arrow. Nothing here is saved; the scripts set it again after their checkpoints.
// Ops (registered by story_prologue_ops_register):
//   named_hit {actor, entry}   a named villager's rock: grudge at once, 2x zoom and shake (use wait: false)
//   slowmo {scale, s}          the simulation runs on a fractional accumulator for s real seconds
//   greywash {on, s}           grey overlay (no shader)
//   freeze_pose {actor, anim, s}  plays a rig clip for s seconds, then holds that frame
//   fire_arrow {at, s}         a flaming arrow flies into the beam at `at` and stays there
//   hud_label {text}           the health bar is relabelled ("" restores)

#macro GAUNTLET_OWNER    "gauntlet"
#macro GAUNTLET_ZOOM_S   0.9
#macro ARROW_RISE_PX     36        // the beam above the marker tile
#macro ARROW_FROM_X      150       // where the arrow enters, relative to the target
#macro ARROW_FROM_Y      -70

/// @function story_gauntlet_init()
/// @description Boot, after render_init and story_pelt_init.
function story_gauntlet_init() {
    var _G = {
        scale: 1, acc: 0, grey: 0, grey_to: 0, grey_rate: 0,
        arrow_on: false, arrow_t: 0, arrow_s: 0.45, arrow_x: 0, arrow_y: 0, arrow_map: "",
        anim_fly: -1, anim_stuck: -1, drawer: -1
    };
    _G.drawer = rq_drawer_register("story_arrow", story_gauntlet__draw_arrow);
    global.__gauntlet = _G;
    render_register(RenderPass.ENTITIES, GAUNTLET_OWNER, story_gauntlet__submit, 22);
}

/// @function story_gauntlet_clear()
/// @description Normal speed, no wash, no arrow (scene end, `goto`, load).
function story_gauntlet_clear() {
    var _G = global.__gauntlet;
    _G.scale = 1;
    _G.acc = 0;
    _G.grey = 0;
    _G.grey_to = 0;
    _G.arrow_on = false;
    hud_set_hp_label("");
}

/// @function story_slowmo_step(accumulator, scale)
/// @description Pure: whether the simulation steps this frame, and the new accumulator.
/// @returns {Array} [step (Bool), accumulator (Real)]
function story_slowmo_step(_acc, _scale) {
    _acc += clamp(_scale, 0, 1);
    if (_acc >= 1) return [true, _acc - 1];
    return [false, _acc];
}

/// @function story_slowmo_gate()
/// @description obj_game Step: false on the frames slow motion holds the simulation. DT never changes.
/// @returns {Bool}
function story_slowmo_gate() {
    var _G = global.__gauntlet;
    if (_G.scale >= 1) return true;
    if (cut_active() == undefined) { _G.scale = 1; return true; }
    var _r = story_slowmo_step(_G.acc, _G.scale);
    _G.acc = _r[1];
    return _r[0];
}

/// @function story_gauntlet_update(playing)
/// @description Real time (story_prologue_update): the wash fades, the arrow flies.
function story_gauntlet_update(_playing) {
    var _G = global.__gauntlet;
    if (!_playing) return;
    if (_G.grey != _G.grey_to) {
        var _d = _G.grey_to - _G.grey;
        _G.grey += clamp(_d, -_G.grey_rate * DT, _G.grey_rate * DT);
    }
    if (_G.arrow_on) _G.arrow_t += DT;
}

/// @function story_gauntlet_draw_wash(gui_w, gui_h)
function story_gauntlet_draw_wash(_gw, _gh) {
    var _G = global.__gauntlet;
    if (_G.grey <= 0) return;
    render_rect(0, 0, _gw, _gh, make_colour_rgb(110, 112, 118), 0.6 * _G.grey);
    for (var _i = 0; _i < 5; _i++) {                    // vignette: darker bands towards the edges
        var _b = (5 - _i) * 14, _al = 0.16 * _G.grey;
        render_rect(0, 0, _gw, _b, c_black, _al);
        render_rect(0, _gh - _b, _gw, _b, c_black, _al);
        render_rect(0, _b, _b, _gh - 2 * _b, c_black, _al);
        render_rect(_gw - _b, _b, _b, _gh - 2 * _b, c_black, _al);
    }
}

function story_gauntlet__submit() {
    var _G = global.__gauntlet;
    if (_G == undefined || !_G.arrow_on || _G.arrow_map != actor_current_map_id()) return;
    if (_G.anim_fly < 0) {
        _G.anim_fly = asset_anim("fx/fire_arrow/fly");
        _G.anim_stuck = asset_anim("fx/fire_arrow/stuck");
    }
    rq_submit(render_rq(), _G.arrow_y + ARROW_RISE_PX + 12, 0, _G.drawer, 0);
}

function story_gauntlet__draw_arrow(_ix) {
    var _G = global.__gauntlet;
    var _k = clamp(_G.arrow_t / max(0.01, _G.arrow_s), 0, 1);
    var _fr = asset_anim_frame_at((_k < 1) ? _G.anim_fly : _G.anim_stuck, _G.arrow_t);
    if (_fr < 0) return;
    asset_draw(_fr, floor(_G.arrow_x + ARROW_FROM_X * (1 - _k)), floor(_G.arrow_y + ARROW_FROM_Y * (1 - _k)));
}

// =====================================================================================
// Scene ops
// =====================================================================================

/// @function story_gauntlet_ops_register()
function story_gauntlet_ops_register() {
    cut_op_register("named_hit", { extra: true, mutates: true, args: { actor: ["ref", true, ""], entry: ["string", true, ""] },
        start: story_gauntlet__op_hit,
        update: function(R, trk, c, st) { if (st.t < GAUNTLET_ZOOM_S) return false; story_gauntlet__unzoom(); return true; },
        skip: function(R, trk, c, st) {
            story_grudge_add(c.a.entry);
            if (st.begun && !R.headless) story_gauntlet__unzoom();
            return true;
        } });
    cut_op_register("slowmo", { extra: true, args: { scale: ["number", true, 1], s: ["number", false, 2] },
        start: function(R, trk, c, st) { if (R.headless) return true; global.__gauntlet.scale = c.a.scale; return c.a.s <= 0; },
        update: function(R, trk, c, st) { if (st.t < c.a.s) return false; global.__gauntlet.scale = 1; return true; },
        skip: function(R, trk, c, st) { if (!R.headless) global.__gauntlet.scale = 1; return true; } });
    cut_op_register("greywash", { extra: true, args: { on: ["bool", true, true], s: ["number", false, 1] },
        start: story_gauntlet__op_grey, skip: story_gauntlet__op_grey });
    cut_op_register("freeze_pose", { extra: true, args: { actor: ["ref", true, ""], anim: ["string", true, ""], s: ["number", false, 0.1] },
        start: story_gauntlet__op_pose,
        update: function(R, trk, c, st) { if (st.t < c.a.s) return false; story_gauntlet__freeze(R, c); return true; },
        skip: function(R, trk, c, st) {
            if (!st.begun) story_gauntlet__op_pose(R, trk, c, st);
            story_gauntlet__freeze(R, c);
            return true;
        } });
    cut_op_register("fire_arrow", { extra: true, args: { at: ["pos", true, ""], s: ["number", false, 0.45] },
        start: story_gauntlet__op_arrow,
        update: function(R, trk, c, st) { return st.t >= c.a.s; },
        skip: cut_op__nothing });
    cut_op_register("hud_label", { extra: true, args: { text: ["string", false, ""] },
        start: function(R, trk, c, st) { if (!R.headless) hud_set_hp_label(c.a.text); return true; },
        skip: cut_op__nothing });
}

function story_gauntlet__op_hit(R, trk, c, st) {
    story_grudge_add(c.a.entry);
    if (R.headless) return true;
    var _a = cut_actor(R, c.a.actor);
    var _h = actor_player_hero();
    if (_a == undefined || _h == undefined) return true;
    _a.facing = cut__facing_to(_h.pos_x - _a.pos_x, _h.pos_y - _a.pos_y);
    story_pelt_named(_a.aid, c.a.entry);
    story_pelt_throw(_a.aid, _h, true, PELT_ROCK);
    var _row = dlg_bark_pick(_a.aid, ["pelting"]);
    if (_row != undefined) dlg_bark_show(_a.aid, _row);
    cut_view_cam_follow(_h.aid);
    cut_view_cam_zoom(2);
    cam_shake(0.5);
    return false;
}

function story_gauntlet__unzoom() {
    cut_view_cam_zoom(1);
    cut_view_cam_release();
}

function story_gauntlet__op_grey(R, trk, c, st) {
    if (R.headless) return true;
    var _G = global.__gauntlet;
    _G.grey_to = c.a.on ? 1 : 0;
    _G.grey_rate = 1 / max(0.01, c.a.s);
    if (R.skipping) _G.grey = _G.grey_to;
    return true;
}

function story_gauntlet__op_pose(R, trk, c, st) {
    if (R.headless) return true;
    var _a = cut_actor(R, c.a.actor);
    if (_a == undefined || !_a.def.layered) return true;
    cut__take(R, _a);
    _a.anim_rate = 1;
    _a.clip_ovr = anim_clip(_a.def.rig, c.a.anim);
    return c.a.s <= 0;
}

function story_gauntlet__freeze(R, c) {
    if (R.headless) return;
    var _a = cut_actor(R, c.a.actor);
    if (_a != undefined) _a.anim_rate = 0;
}

function story_gauntlet__op_arrow(R, trk, c, st) {
    if (R.headless) return true;
    if (!cut_pos(R, c.a.at, st)) {
        cut__missing(R, c, "position '" + c.a.at + "'");
        return true;
    }
    var _G = global.__gauntlet;
    _G.arrow_on = true;
    _G.arrow_t = 0;
    _G.arrow_s = c.a.s;
    _G.arrow_x = st.px;
    _G.arrow_y = st.py - ARROW_RISE_PX;
    _G.arrow_map = R.map_id;
    return c.a.s <= 0;
}
