// scr_dlg_runtime (IDE folder Story) — Step 38: conversations (prefix dlg_). One at a time. The runtime walks the graph;
// scr_dlg_ui shows it. Sources: "talk" (Talk verb: DIALOGUE input context, world + clock paused), "cut" (cutscene
// `dialogue` op: the executor keeps running), "dev" (console `dlg`, behaves like talk). Docs: docs/systems/dialogue.md.
// Events: dialogue_started {npc, set}, dialogue_ended {npc, node}, dialogue_choice {node, choice}. Consumes actor_died.

#macro DLG_OWNER     "dlg"
#macro DLG_CLOCK     "dialogue"
#macro DLG_TALK_PX   28

/// @function dlg_init()
/// @description Boot, after cut_init, shop_init and ui_init.
function dlg_init() {
    var _c = data_bal("dialogue", {});
    global.__dlg = {
        conv: undefined, talkers: [], dbg: [], debug: false, pause_world: data_get(_c, "pause_world", true),
        bands: data_get(_c, "bands", { hated: -60, hostile: -30, wary: -10, friendly: 10, trusted: 40, revered: 70 }),
        cam_lean: data_get(_c, "camera_lean", 0.5),
        over: {}                                                    // Step 56: aid -> {set, name} (dlg_override_set)
    };
    dlg_data_init();
    story_expr_register("trait", 1, 1, function(_a) { return dlg_actor_has_trait(story_ctx_actor(), string(_a[0])); });
    actor_interact_handler_register("talk", dlg__do_talk);
    evt_on("actor_spawned", DLG_OWNER, dlg__on_spawned);
    evt_on("actor_died", DLG_OWNER, dlg__on_died);
    dlg_ui_init();
    dlg_bark_init();
}

/// @function dlg_shutdown()
function dlg_shutdown() {
    if (!variable_global_exists("__dlg") || global.__dlg == undefined) return;
    evt_off_owner(DLG_OWNER);
    actor_interact_unregister_owner(DLG_OWNER);
    dlg_ui_shutdown();
    dlg_bark_shutdown();
    global.__dlg = undefined;
}

/// @function dlg_actor_has_trait(aid, trait)
/// @returns {Bool} The NPC record's traits (Step 44); actors without a record use their def
function dlg_actor_has_trait(_aid, _trait) {
    var _a = (_aid < 0) ? undefined : actor_get(_aid);
    if (_a == undefined) return false;
    var _rec = npc_has_trait(_aid, _a.def_id, _trait);
    if (_rec != undefined) return _rec;
    var _def = actor_def(_a.def_id);
    return _def != undefined && array_contains(_def.traits, _trait);
}

/// @function dlg_band(rep, bands)
/// @description Step 52: bands hated <= -60, hostile <= -30, wary <= -10, neutral, friendly >= 10, trusted >= 40, revered >= 70.
///              `hated` / `revered` are optional keys of `bands` (older tables without them still work).
/// @returns {String} hated | hostile | wary | neutral | friendly | trusted | revered
function dlg_band(_rep, _b) {
    var _rv = _b[$ "revered"];
    var _hd = _b[$ "hated"];
    if (_rv != undefined && _rep >= _rv) return "revered";
    if (_hd != undefined && _rep <= _hd) return "hated";
    if (_rep <= _b.hostile) return "hostile";
    if (_rep <= _b.wary) return "wary";
    if (_rep >= _b.trusted) return "trusted";
    if (_rep >= _b.friendly) return "friendly";
    return "neutral";
}

/// @function dlg_situation(set, name, [vars])
/// @returns {String} Node id of the highest-priority row whose condition holds, "" if none
function dlg_situation(_set, _name, _vars = undefined) {
    var _list = _set.situations[$ _name];
    if (_list == undefined) return "";
    var _best = "", _bp = -infinity;
    for (var _i = 0; _i < array_length(_list); _i++) {
        var _r = _list[_i];
        if (_r.priority <= _bp) continue;
        var _ok = story_expr_test(_r.cond, _vars, _set.id + "." + _name);
        dlg__note(_name + " > " + _r.node + ((_r.cond == "") ? "" : " [" + _r.cond + "]") + " = " + (_ok ? "yes" : "no"));
        if (_ok) { _best = _r.node; _bp = _r.priority; }
    }
    return _best;
}

/// Which node a Talk opens: busy, first_meeting (actor flag dlg.met), greeting_<band>, else the entry.
function dlg__opening(_set, _aid) {
    var _node = dlg_situation(_set, "busy");
    if (_node != "") return _node;
    if (!story_flag_get("dlg.met")) {
        _node = dlg_situation(_set, "first_meeting");
        if (_node != "") return _node;
    }
    var _a = (_aid < 0) ? undefined : actor_get(_aid);
    var _def = (_a == undefined) ? undefined : actor_def(_a.def_id);
    var _fac = (_set[$ "faction"] ?? "") != "" ? _set.faction : ((_def == undefined) ? "" : _def.faction);   // Step 56: set faction first
    var _rep = (_fac == "") ? 0 : story_expr_eval("rep('" + _fac + "')");
    var _band = dlg_band(_rep, global.__dlg.bands);
    _node = dlg_situation(_set, "greeting_" + _band);
    if (_node == "" && _band == "hated") _node = dlg_situation(_set, "greeting_hostile");      // Step 52: sets without a hated / revered greeting
    if (_node == "" && _band == "revered") _node = dlg_situation(_set, "greeting_trusted");
    if (_node == "") _node = dlg_situation(_set, "greeting_neutral");
    return (_node == "") ? _set.entry : _node;
}

/// The settlement an actor stands in ("" = none). Overworld only.
function dlg__town_of(_a) {
    if (_a == undefined || _a.map_id != "overworld" || !world_loaded()) return "";
    var _s = world_settlement_at(_a.pos_x / TILE, _a.pos_y / TILE);
    return (_s == undefined) ? "" : _s.id;
}

/// @function dlg_override_set(aid, set, [name])
/// @description Step 56: gives an actor without a dialogue def (a generic townsperson) a dialogue set for barks and a name
///              plate; set "" removes it. The Talk prompt itself is registered by the owner (handler "talk").
function dlg_override_set(_aid, _set, _name = "") {
    if (!variable_global_exists("__dlg") || global.__dlg == undefined) return;
    if (_set == "") variable_struct_remove(global.__dlg.over, string(_aid));
    else global.__dlg.over[$ string(_aid)] = { set: _set, name: _name };
}

/// @function dlg_override_get(aid)
/// @returns {Struct|Undefined} {set, name}
function dlg_override_get(_aid) {
    if (!variable_global_exists("__dlg") || global.__dlg == undefined) return undefined;
    return global.__dlg.over[$ string(_aid)];
}

/// @function dlg_actor_set(actor)
/// @returns {String} The actor's dialogue set: its def's, else an override ("" = none)
function dlg_actor_set(_a) {
    var _def = actor_def(_a.def_id);
    if (_def != undefined && _def.dialogue != "") return _def.dialogue;
    var _ov = dlg_override_get(_a.aid);
    return (_ov == undefined) ? "" : _ov.set;
}

/// @function dlg_active()
/// @returns {Struct|Undefined} The running conversation
function dlg_active() { return (!variable_global_exists("__dlg") || global.__dlg == undefined) ? undefined : global.__dlg.conv; }

/// @function dlg_world_paused()
/// @returns {Bool} A talk holds actors and clock (balance dialogue.pause_world)
function dlg_world_paused() {
    var _c = dlg_active();
    return _c != undefined && _c.holds;
}

/// @function dlg_start(set_id, [opts])
/// @param {String} _set_id
/// @param {Struct} _o {npc: aid, node: id, source: "talk"|"cut"|"dev", headless, undo: journal, met: bool}
/// @returns {Struct|Undefined} The conversation
function dlg_start(_set_id, _o = {}) {
    var _D = global.__dlg;
    var _set = dlg_set(_set_id);
    if (_set == undefined) return undefined;
    if (_D.conv != undefined) dlg_end("replaced");
    var _aid = _o[$ "npc"] ?? -1;
    var _a = (_aid < 0) ? undefined : actor_get(_aid);
    if (_a == undefined) _aid = -1;
    var _source = _o[$ "source"] ?? "talk";
    var _headless = _o[$ "headless"] ?? false;
    var _conv = {
        set: _set, npc: _aid, town: dlg__town_of(_a), source: _source, headless: _headless, node: "", last_node: "",
        vars: {}, open: [], text: "", name: "", token: -1, undo: _o[$ "undo"], pending_shop: undefined, waiting_shop: "",
        in_shop: false, holds: false, ctx: false, prev_facing: -1, map_id: actor_current_map_id()
    };
    _D.conv = _conv;
    array_resize(_D.dbg, 0);
    story_ctx_set(_aid, _conv.town);
    var _node = _o[$ "node"] ?? "";
    if (_node == "") _node = dlg__opening(_set, _aid);
    if (_aid >= 0 && _source != "cut") story_flag_set("dlg.met", true);
    var _p = evt_scratch();
    _p.npc = _aid;
    _p.set = _set_id;
    evt_emit("dialogue_started", _p);
    if (!_headless) dlg__hold(_conv, true);
    dlg__enter(_conv, _node);
    return (_D.conv == _conv) ? _conv : undefined;
}

/// Input context, pause and facing of a conversation the player controls.
function dlg__hold(_c, _on) {
    var _own = (_c.source != "cut");
    if (_on) {
        if (!_own) return;
        dlg__take_input(_c);
        if (global.__dlg.pause_world) { _c.holds = true; clock_pause(DLG_CLOCK); }
        var _a = actor_get(_c.npc), _h = actor_player_hero();
        if (_a != undefined && _h != undefined) {
            _h.vel_x = 0; _h.vel_y = 0;
            _c.prev_facing = _a.facing;
            dlg__face(_a, _h.pos_x, _h.pos_y);
        }
        return;
    }
    if (_c.ctx) { input_ctx_remove(DLG_OWNER); _c.ctx = false; }
    if (_c.holds) { clock_resume(DLG_CLOCK); _c.holds = false; }
    var _npc = actor_get(_c.npc);
    if (_npc != undefined && _npc.alive && _c.prev_facing >= 0) actor_turn(_npc, _c.prev_facing);
    _c.prev_facing = -1;
}

/// Pushes the DIALOGUE context, but never above an open console (`talk` / `dlg`): dlg_update retries once it closed.
function dlg__take_input(_c) {
    if (_c.ctx || _c.source == "cut" || con_is_open()) return;
    input_ctx_push(InputCtx.DIALOGUE, DLG_OWNER);
    _c.ctx = true;
}

function dlg__face(_a, _x, _y) {
    var _dx = _x - _a.pos_x, _dy = _y - _a.pos_y;
    actor_turn(_a, (abs(_dx) > abs(_dy)) ? ((_dx >= 0) ? ActorFacing.RIGHT : ActorFacing.LEFT) : ((_dy >= 0) ? ActorFacing.DOWN : ActorFacing.UP));
}

function dlg__note(_s) {
    var _l = global.__dlg.dbg;
    array_push(_l, _s);
    if (array_length(_l) > 14) array_delete(_l, 0, 1);
}

function dlg__run_effects(_c, _list, _label) {
    if (!is_array(_list) || array_length(_list) == 0) return;
    var _ctx = story_effect_ctx(_label, _c.vars, _c.undo);
    for (var _i = 0; _i < array_length(_list); _i++) {
        var _ok = story_effect_run(_list[_i], _ctx);
        dlg__note("effect " + data_get(_list[_i], "type", "?") + (_ok ? "" : " FAILED"));
    }
    if (_ctx.shop != undefined) _c.pending_shop = _ctx.shop;
}

function dlg__once_key(_c, _index) { return "dlg.once." + _c.set.id + "." + _c.node + "." + string(_index); }

function dlg__once_scope(_c) { return (_c.npc >= 0) ? "actor:" + string(_c.npc) : STORY_GLOBAL; }

/// @function dlg_choices_of(conv)
/// @returns {Array<Struct>} Shown choices of the current node: {index, text, enabled, reason}
function dlg_choices_of(_c) {
    var _out = [];
    var _n = _c.set.nodes[$ _c.node];
    if (_n == undefined) return _out;
    for (var _i = 0; _i < array_length(_n.choices) && array_length(_out) < DLG_MAX_CHOICES; _i++) {
        var _o = _n.choices[_i];
        if (_o.once && story_flag_get_in(dlg__once_scope(_c), dlg__once_key(_c, _i))) continue;
        // a situation link with nothing to say is not offered (e.g. no quest_hook)
        if (string_char_at(_o.next, 1) == "@" && dlg_situation(_c.set, string_delete(_o.next, 1, 1), _c.vars) == "") continue;
        var _ok = story_expr_test(_o.cond, _c.vars, _c.set.id + "." + _c.node);
        if (_o.cond != "") dlg__note("choice " + string(_i) + " [" + _o.cond + "] = " + (_ok ? "yes" : "no"));
        if (!_ok && !_o.show_disabled) continue;
        array_push(_out, { index: _i, text: dlg_text(_o.text), enabled: _ok, reason: (_ok || _o.reason == "") ? "" : dlg_text(_o.reason) });
    }
    return _out;
}

/// @function dlg_node_text_key(node, vars)
/// @returns {String} First matching variant, else the node's text
function dlg_node_text_key(_n, _vars) {
    for (var _i = 0; _i < array_length(_n.variants); _i++) {
        var _v = _n.variants[_i];
        if (story_expr_test(data_get(_v, "if", ""), _vars, _n.id)) return data_get(_v, "text", _n.text);
    }
    return _n.text;
}

function dlg__speaker_name(_c, _n) {
    var _s = (_n.speaker == "") ? _c.set.speaker : _n.speaker;
    if (_s == "$npc") return dlg_actor_name(_c.npc);
    if (_s == "$hero") { var _h = actor_player_name(); return (_h == "") ? T("dlg.token.stranger") : _h; }
    return (_s == "") ? "" : T(_s);
}

/// Enters a node (or "@situation"): effects once, then the line and its choices.
function dlg__enter(_c, _to) {
    if (_to != "" && string_char_at(_to, 1) == "@") _to = dlg_situation(_c.set, string_delete(_to, 1, 1), _c.vars);
    var _n = (_to == "") ? undefined : _c.set.nodes[$ _to];
    if (_n == undefined) {
        log_warn("dlg", _c.set.id + ": no node '" + string(_to) + "' (after '" + _c.node + "'), conversation ends");
        dlg_end("missing node");
        return;
    }
    _c.node = _to;
    _c.last_node = _to;
    dlg__note("node " + _to);
    story_ctx_set(_c.npc, _c.town);
    dlg__run_effects(_c, _n.effects, _c.set.id + "." + _to);
    _c.name = dlg__speaker_name(_c, _n);
    _c.text = dlg_text(dlg_node_text_key(_n, _c.vars));
    _c.open = dlg_choices_of(_c);
    if (array_length(_n.choices) > 0 && array_length(_c.open) == 0) log_warn("dlg", _c.set.id + "." + _to + ": no choice is available");
    _c.token = _c.headless ? -1 : dlg_ui_open(_c.name, _c.text, _n.emote, _c.open);
}

/// @function dlg_advance()
/// @description The line was read (no choices): follow next, open the shop, or end.
function dlg_advance() {
    var _c = dlg_active();
    if (_c == undefined || _c.in_shop || array_length(_c.open) > 0) return;
    var _n = _c.set.nodes[$ _c.node];
    if (_c.pending_shop != undefined) { dlg__to_shop(_c); return; }
    if (_n.next != "") dlg__enter(_c, _n.next);
    else dlg_end("end");
}

/// @function dlg_choose(shown_index)
/// @returns {Bool} False if that line cannot be picked
function dlg_choose(_shown) {
    var _c = dlg_active();
    if (_c == undefined || _c.in_shop || _shown < 0 || _shown >= array_length(_c.open) || !_c.open[_shown].enabled) return false;
    var _ix = _c.open[_shown].index;
    var _o = _c.set.nodes[$ _c.node].choices[_ix];
    var _p = evt_scratch();
    _p.node = _c.node;
    _p.choice = _ix;
    evt_emit("dialogue_choice", _p);
    if (!_c.headless) dlg_ui_history_add(T("dlg.ui.you"), _c.open[_shown].text);
    story_ctx_set(_c.npc, _c.town);
    if (_o.once) story_flag_set_in(dlg__once_scope(_c), dlg__once_key(_c, _ix), true);
    _c.open = [];                                    // a choice acts once
    dlg__run_effects(_c, _o.effects, _c.set.id + "." + _c.node + "[" + string(_ix) + "]");
    if (_c.pending_shop != undefined) {
        if (_c.pending_shop.after == "") _c.pending_shop.after = _o.next;
        dlg__to_shop(_c);
    } else dlg__enter(_c, _o.next);
    return true;
}

/// Closes the conversation box and opens the shop; the talk resumes at `after` when the shop closes.
function dlg__to_shop(_c) {
    var _s = _c.pending_shop;
    _c.pending_shop = undefined;
    if (_c.source == "cut" || _c.headless) {
        log_warn("dlg", _c.set.id + ": open_shop is ignored inside a cutscene");
        if (_s.after != "") dlg__enter(_c, _s.after); else dlg_end("end");
        return;
    }
    dlg_ui_close(_c.token);
    dlg__hold(_c, false);
    _c.in_shop = true;
    _c.waiting_shop = _s.after;
    ui_shop_open(_s.shop);
}

/// @function dlg_end([reason])
/// @description The one way out: box closed, input, clock and facing restored.
function dlg_end(_reason = "end") {
    var _D = global.__dlg;
    var _c = _D.conv;
    if (_c == undefined) return;
    _D.conv = undefined;
    if (!_c.headless) { dlg_ui_close(_c.token); dlg__hold(_c, false); }
    story_ctx_set(-1, "");
    dlg__note("end: " + _reason);
    var _p = evt_scratch();
    _p.npc = _c.npc;
    _p.node = _c.last_node;
    evt_emit("dialogue_ended", _p);
}

/// @function dlg_update()
/// @description obj_game Step, before cut_update: UI input, results, shop hand-off, vanished NPC.
function dlg_update() {
    var _D = global.__dlg;
    var _st = obj_game.state;
    if (_st != GameState.PLAYING && _st != GameState.PAUSED) {
        if (_D.conv != undefined) dlg_end("left the game");
        dlg_ui_reset();
        return;
    }
    var _c = _D.conv;
    if (_c != undefined && !_c.headless) {
        if (_c.npc >= 0) {
            var _a = actor_get(_c.npc);
            if (_a == undefined || !_a.alive || _a.map_id != actor_current_map_id()) { dlg_end("npc gone"); _c = undefined; }
        }
        if (_c != undefined && actor_current_map_id() != _c.map_id) { dlg_end("map changed"); _c = undefined; }
        if (_c != undefined && _c.source != "cut" && cut_hero_locked()) { dlg_end("cutscene"); _c = undefined; }
    }
    if (_c != undefined && !_c.headless && !_c.in_shop) dlg__take_input(_c);
    dlg_ui_update(DT);
    _c = _D.conv;
    if (_c != undefined && !_c.headless) {
        if (_c.in_shop) {
            if (ui_find_screen("shop") == undefined) {
                _c.in_shop = false;
                if (_c.waiting_shop == "") dlg_end("shop closed");
                else { dlg__hold(_c, true); dlg__enter(_c, _c.waiting_shop); }
            }
        } else {
            var _res = dlg_ui_result(_c.token);
            if (_res >= 0) {
                if (array_length(_c.open) > 0) dlg_choose(_res);
                else dlg_advance();
            }
        }
    }
    dlg__talkers_update();
}

/// @function dlg_camera_apply()
/// @description obj_game Step after the player set the camera target: lean toward the speaker (zoom untouched).
function dlg_camera_apply() {
    var _c = dlg_active();
    if (_c == undefined || _c.source == "cut" || _c.npc < 0) return;
    var _a = actor_get(_c.npc), _h = actor_player_hero();
    if (_a == undefined || _h == undefined) return;
    cam_set_target(lerp(_h.pos_x, _a.pos_x, global.__dlg.cam_lean), lerp(_h.pos_y, _a.pos_y, global.__dlg.cam_lean));
}

// ---- Talk verb --------------------------------------------------------------------------------------------------

function dlg__on_spawned(_p) {
    var _def = actor_def(_p.def_id);
    if (_def == undefined || _def.dialogue == "") return;
    var _a = actor_get(_p.aid);
    if (_a == undefined) return;
    var _list = global.__dlg.talkers;
    for (var _i = array_length(_list) - 1; _i >= 0; _i--) {
        if (_list[_i].aid != _a.aid) continue;
        actor_interact_unregister(_list[_i].iid);
        array_delete(_list, _i, 1);
    }
    var _v = actor_interact_verb("talk", "dlg.verb.talk", "talk");
    var _iid = actor_interact_register(InteractKind.NPC, _a.map_id, _a.pos_x, _a.pos_y, [_v],
        { owner: DLG_OWNER, data: { set: _def.dialogue, aid: _a.aid }, follow_aid: _a.aid, range_px: DLG_TALK_PX });
    array_push(_list, { aid: _a.aid, iid: _iid });
}

function dlg__talkers_update() {
    var _list = global.__dlg.talkers;
    for (var _i = array_length(_list) - 1; _i >= 0; _i--) {
        var _a = actor_get(_list[_i].aid);
        if (_a != undefined && _a.alive) continue;
        actor_interact_unregister(_list[_i].iid);
        array_delete(_list, _i, 1);
    }
}

function dlg__do_talk(_I, _V, _hero) {
    if (cut_hero_locked() || dlg_active() != undefined) return "";      // Step 40: talking is allowed in a scene's free part
    dlg_start(_I.data.set, { npc: _I.data.aid, source: "talk" });
    return "";
}

function dlg__on_died(_p) {
    var _c = dlg_active();
    if (_c != undefined && _c.npc == _p.aid) dlg_end("npc died");
}

// ---- cutscene `dialogue` op -------------------------------------------------------------------------------------

/// @function dlg_run_through(conv)
/// @description Skip / headless: reads on, taking the first enabled choice, until the talk ends (at most 64 steps).
function dlg_run_through(_c) {
    var _guard = 0;
    while (dlg_active() == _c && _guard < 64) {
        _guard += 1;
        if (array_length(_c.open) == 0) { dlg_advance(); continue; }
        var _pick = -1;
        for (var _i = array_length(_c.open) - 1; _i >= 0; _i--) if (_c.open[_i].enabled) _pick = _i;
        if (_pick < 0) break;
        dlg_choose(_pick);
    }
    if (dlg_active() == _c) dlg_end("run through");
}
