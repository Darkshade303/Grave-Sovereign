// scr_story_tutorial (IDE folder Story) — Step 41 part B: the prompt panel and the "this way" chevron
// (prefix story_tutorial_). A prompt shows a text and the player's live binding in a key cap, watches for the action
// and then fades. Steps: equip, move, dodge, attack, cast ("" hides). Below half health a bandage in the bag replaces
// the text with the bandage prompt. Scene op `tutorial {step}`, op `chevron {at, after}`, expression tut_done(), and
// the non-blocking story effect {type: "tutorial", step} (Step 42 quest stages).

#macro TUT_OWNER     "tutorial"
#macro TUT_MOVE_PX   96          // 6 tiles
#macro TUT_HOLD_S    1.2         // the finished prompt stays this long

/// @function story_tutorial_init()
/// @description Boot, after story_effects_init, render_init and evt_init.
function story_tutorial_init() {
    global.__tut = {
        step: "", done: false, done_t: 0, travel: 0, last_x: 0, last_y: 0, chain: 0, cast: false,
        key: "", run: undefined, cap: undefined,
        chev_on: false, chev_x: 0, chev_y: 0, chev_after: 0, chev_t: 0
    };
    evt_on("ui_screen_opened", TUT_OWNER, function(_p) {
        var _T = global.__tut;
        if (string_pos("gm_", _T.step) == 1 && _p.screen == story_tutorial_action(_T.step)) _T.done = true;
    });
    evt_on("spell_cast_completed", TUT_OWNER, story_tutorial__on_cast);
    render_register(RenderPass.GUI, TUT_OWNER, story_tutorial__draw, 458);
}

/// @function story_tutorial_ops_register()
function story_tutorial_ops_register() {
    story_effect_register("tutorial", ["step"], function(_e, _ctx) {
        if (string_pos("gm_", _e.step) != 1 || story_greymoor_knob("tutorial_enabled", true)) story_tutorial_show(_e.step);
        return true;
    });
    story_expr_register("tut_done", 0, 0, function(_a) { return story_tutorial_done(); });
    cut_op_register("tutorial", { extra: true, args: { step: ["string", false, ""] },
        start: function(R, trk, c, st) { if (!R.headless) story_tutorial_show(c.a.step); return true; },
        skip: function(R, trk, c, st) { if (!R.headless) story_tutorial_show(""); return true; } });
    cut_op_register("chevron", { extra: true, args: { at: ["pos", false, ""], after: ["number", false, 120] },
        start: story_tutorial__op_chevron, skip: story_tutorial__op_chevron });
}

function story_tutorial__op_chevron(R, trk, c, st) {
    if (R.headless) return true;
    if (c.a.at == "" || !cut_pos(R, c.a.at, st)) { story_tutorial_chevron_off(); return true; }
    var _T = global.__tut;
    _T.chev_on = true;
    _T.chev_x = st.px;
    _T.chev_y = st.py;
    _T.chev_after = c.a.after;
    _T.chev_t = 0;
    return true;
}

/// @function story_tutorial_chevron_off()
function story_tutorial_chevron_off() { global.__tut.chev_on = false; }

/// @function story_tutorial_show(step)
/// @param {String} _step equip | move | dodge | attack | cast, or "" to hide
function story_tutorial_show(_step) {
    var _T = global.__tut;
    _T.step = _step;
    _T.done = false;
    _T.done_t = 0;
    _T.travel = 0;
    _T.cast = false;
    _T.key = "";
    _T.chain = combat_hero_chain();
    var _h = actor_player_hero();
    if (_h != undefined) { _T.last_x = _h.pos_x; _T.last_y = _h.pos_y; }
}

/// @function story_tutorial_done()
/// @returns {Bool} No prompt is waiting
function story_tutorial_done() { return global.__tut.step == "" || global.__tut.done; }

/// @function story_tutorial_action(step)
/// @returns {String} Input action whose binding the prompt shows
function story_tutorial_action(_step) {
    switch (_step) {
        case "equip":   return "inventory";
        case "move":    return "move";
        case "dodge":   return "dodge";
        case "attack":  return "primary";
        case "cast":    return "hotbar_1";
        case "bandage": return "hotbar_5";
        case "gm_tree":      return "skill_tree";          // Step 42: done when that screen opens
        case "gm_book":      return "skill_book";
        case "gm_legion":    return "legion";
        case "gm_character": return "character";
        case "gm_inventory": return "inventory";
    }
    return "";
}

/// @function story_tutorial_clear()
/// @description Hides prompt and chevron (scene end, load).
function story_tutorial_clear() {
    story_tutorial_show("");
    story_tutorial_chevron_off();
}

function story_tutorial__on_cast(_p) {
    if (global.__tut.step == "cast" && _p.spell_id == "bone_shard") global.__tut.cast = true;
}

/// @function story_tutorial_update(tick)
/// @description From story_prologue_update. tick = the simulation runs.
function story_tutorial_update(_tick) {
    var _T = global.__tut;
    if (!_tick) return;
    if (_T.chev_on) _T.chev_t += DT;
    if (_T.step == "") return;
    var _h = actor_player_hero();
    if (_h == undefined) return;
    if (_T.done) {
        _T.done_t += DT;
        if (_T.done_t >= TUT_HOLD_S) _T.step = "";
        return;
    }
    _T.travel += min(8, point_distance(_h.pos_x, _h.pos_y, _T.last_x, _T.last_y));
    _T.last_x = _h.pos_x;
    _T.last_y = _h.pos_y;
    var _chain = combat_hero_chain();
    switch (_T.step) {
        case "equip":  _T.done = equip_get(equip_slot_index("main_hand")) != undefined; break;
        case "move":   _T.done = _T.travel >= TUT_MOVE_PX; break;
        case "dodge":  _T.done = _h.state == ActorState.DODGE; break;
        case "attack": _T.done = _chain == 0 && _T.chain == 2 && _h.state == ActorState.ATTACK; break;    // third swing
        case "cast":   _T.done = _T.cast; break;
        default:       _T.done = (string_pos("gm_", _T.step) != 1);      // gm_*: story_tutorial__on_screen
    }
    _T.chain = _chain;
}

/// The text and key cap to show now; rebuilt when the step, the device or the bandage state changes.
function story_tutorial__refresh(_gw) {
    var _T = global.__tut;
    var _show = _T.step;
    var _h = actor_player_hero();
    if (!_T.done && _h != undefined && actor_get_hp(_h) < actor_get_hp_max(_h) * 0.5 && inv_count_def(inv_backpack(), "bandage") > 0)
        _show = "bandage";
    var _dev = (input_device_active() == InputDevice.PAD) ? "pad" : "kbm";
    var _key = _show + _dev;
    if (_key == _T.key) return;
    _T.key = _key;
    var _label = input_action_label(story_tutorial_action(_show), _dev);
    _T.cap = (_label == "") ? undefined : ui_text_build(_label, FontSize.BODY, 0);
    _T.run = ui_text_build(T("prologue.tut." + _show), FontSize.BODY, min(300, _gw - 80));
}

function story_tutorial__draw() {
    var _T = global.__tut;
    if (_T == undefined || !instance_exists(obj_game) || obj_game.state != GameState.PLAYING) return;
    var _gw = render_gui_w(), _gh = render_gui_h();
    if (_T.step != "") {
        story_tutorial__refresh(_gw);
        var _lh = font_line_h(FontSize.BODY);
        var _cw = (_T.cap == undefined) ? 0 : _T.cap.w + 12;
        var _w = _T.run.w + _cw + 24, _hh = max(_lh + 8, _T.run.lines * _lh) + 12;
        var _x = (_gw - _w) div 2, _y = _gh - _hh - 64;
        ui_nine_draw("panel_glass", "base", _x, _y, _w, _hh, 0.9);
        var _tx = _x + 12;
        if (_T.cap != undefined) {
            var _cy = _y + (_hh - _lh - 6) div 2;
            render_rect(_tx - 2, _cy, _cw - 4, _lh + 6, ui_theme_colour("muted"), 1);
            render_rect(_tx - 1, _cy + 1, _cw - 6, _lh + 3, ui_theme_colour("shadow"), 1);
            ui_text_draw_run(_T.cap, _tx + 2, _cy + 3, ui_theme_colour("accent"), 1, 0, 0, UiFx.SHADOW, ui_theme_colour("shadow"));
            _tx += _cw;
        }
        ui_text_draw_run(_T.run, _tx, _y + (_hh - _T.run.lines * _lh) div 2, ui_theme_colour(_T.done ? "accent" : "text"), 1, 0, 0,
            UiFx.SHADOW, ui_theme_colour("shadow"));
    }
    if (_T.chev_on && _T.chev_t >= _T.chev_after) {
        var _h = actor_player_hero();
        if (_h == undefined || point_distance(_h.pos_x, _h.pos_y, _T.chev_x, _T.chev_y) < 32) return;
        var _dir = point_direction(_h.pos_x, _h.pos_y, _T.chev_x, _T.chev_y);
        var _r = 56 + sin(_T.chev_t * 6) * 5;
        var _cx = _gw / 2 + lengthdir_x(_r, _dir), _cy2 = _gh / 2 + lengthdir_y(_r, _dir);
        draw_set_colour(ui_theme_colour("accent"));
        draw_triangle(_cx + lengthdir_x(9, _dir), _cy2 + lengthdir_y(9, _dir),
            _cx + lengthdir_x(8, _dir + 130), _cy2 + lengthdir_y(8, _dir + 130),
            _cx + lengthdir_x(8, _dir - 130), _cy2 + lengthdir_y(8, _dir - 130), false);
        draw_set_colour(c_white);
    }
}
