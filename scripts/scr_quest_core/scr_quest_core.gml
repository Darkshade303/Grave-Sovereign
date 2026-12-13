// scr_quest_core (IDE folder Quests) — Step 39: quest definitions, the state machine, rewards, failure, templates and
// save module `quest` (prefix quest_). Objectives, the dispatch index and polling are in scr_quest_objectives; journal,
// tracker, toasts and markers in scr_quest_ui. Docs: docs/systems/quests.md, docs/schemas/quests.md.
// States: locked -> available -> active -> completed | failed | abandoned. "locked" is the absence of a record.
// Events: quest_started {id}, quest_updated {id, objective, count}, quest_stage {id, stage}, quest_completed
// {id, outcome}, quest_failed {id, reason}, quest_abandoned {id}, quest_signal {quest, name, value}.
// Progress is counted at once; stages advance in quest_update (never inside another system's event).

#macro QUEST_DIR    "data/quests/"
#macro QUEST_OWNER  "quest"

/// @function quest_init()
/// @description Boot, after dlg_init, hud_minimap_init, inv_init and craft_init.
function quest_init() {
    var _c = data_bal("quests", {});
    global.__quest = {
        cfg: {
            track_max: data_get(_c, "track_max", 3), toast_queue: data_get(_c, "toast_queue", 3),
            reach_hz: max(1, data_get(_c, "reach_hz", 4)), advance_delay_s: data_get(_c, "advance_delay_s", 0.8),
            cooldown_h: data_get(_c, "repeat_cooldown_h", 24)
        },
        defs: {}, ids: [], errors: 0,
        S: {}, next_instance: 1, seq: 0, collapsed: false,
        index: {}, index_dirty: true, index_n: 0, avail_dirty: true, check: {},
        t: 0, t_slow: 0, t_reach: 0, quiet: false, subscribed: {}, ev_us: 0, ev_us_max: 0, ev_n: 0, ver: 0
    };
    quest_objectives_init();          // the kinds, before the files that use them
    story_effect_register("gold", ["amount"], function(_e, _ctx) { econ_add(floor(_e.amount), "quest"); return true; });
    story_effect_register("quest_event", ["quest", "name"], function(_e, _ctx) {
        quest_signal(_e.quest, _e.name, data_get(_e, "value", true));
        return true;
    });
    quest_load_defs();                // after the effects above (rewards are checked against them)
    cut_set_quest_handler(function(_id) { quest_start(_id); });
    save_register("quest", 1, quest__save, quest__load, undefined, 170);
}

/// @function quest_shutdown()
function quest_shutdown() {
    if (!variable_global_exists("__quest") || global.__quest == undefined) return;
    evt_off_owner(QUEST_OWNER);
    global.__quest = undefined;
}

// =====================================================================================
// Definitions
// =====================================================================================

/// @function quest_load_defs()
/// @description (Re)reads every data/quests/<line>.json. Problems are logged "file :: quest :: field :: text".
/// @returns {Real} Errors found
function quest_load_defs() {
    var _Q = global.__quest;
    var _files = [];
    var _f = file_find_first(data_path(QUEST_DIR) + "*.json", 0);
    while (_f != "") {
        array_push(_files, _f);
        _f = file_find_next();
    }
    file_find_close();
    array_sort(_files, true);
    var _defs = {}, _ids = [], _errs = [];
    for (var _i = 0; _i < array_length(_files); _i++) {
        var _rel = QUEST_DIR + _files[_i];
        var _doc = data_load_json(_rel);
        if (!is_struct(_doc)) { array_push(_errs, _rel + " :: - :: - :: unreadable"); continue; }
        var _list = quest_compile_line(_doc, _rel, _errs);
        for (var _k = 0; _k < array_length(_list); _k++) {
            var _d = _list[_k];
            if (_defs[$ _d.qid] != undefined) { array_push(_errs, _rel + " :: " + _d.qid + " :: id :: duplicate quest id"); continue; }
            _defs[$ _d.qid] = _d;
            array_push(_ids, _d.qid);
        }
    }
    for (var _e = 0; _e < array_length(_errs); _e++) log_error("quest", _errs[_e]);
    _Q.defs = _defs;
    _Q.ids = _ids;
    _Q.errors = array_length(_errs);
    quest_subscribe_defs();
    _Q.index_dirty = true;
    _Q.avail_dirty = true;
    return _Q.errors;
}

/// @function quest_compile_line(doc, file, errors)
/// @description Pure: a questline document -> array of quest defs with defaults filled. Problems are pushed to errors.
/// @returns {Array<Struct>}
function quest_compile_line(_doc, _rel, _errs) {
    var _out = [];
    var _rows = data_get(_doc, "quests", []);
    if (!is_array(_rows)) { array_push(_errs, _rel + " :: - :: quests :: must be an array"); return _out; }
    for (var _i = 0; _i < array_length(_rows); _i++) {
        var _r = _rows[_i];
        var _qid = data_get(_r, "id", "");
        if (_qid == "" || string_pos("#", _qid) > 0) { array_push(_errs, _rel + " :: " + string(_i) + " :: id :: missing or contains '#'"); continue; }
        var _at = _rel + " :: " + _qid + " :: ";
        var _type = data_get(_r, "type", "side");
        if (!array_contains(quest_types(), _type)) { array_push(_errs, _at + "type :: unknown type '" + _type + "'"); _type = "side"; }
        var _pr = data_get(_r, "prereq", {});
        var _d = {
            qid: _qid, qtype: _type, name: data_get(_r, "name", ""), summary: data_get(_r, "summary", ""),
            tags: data_get(_r, "tags", []), level_hint: data_get(_r, "level_hint", 0),
            template: data_get(_r, "template", false), params: data_get(_r, "params", []),
            giver: data_get(_r, "giver", ""), alt_giver: data_get(_r, "alt_giver", ""), turn_in: data_get(_r, "turn_in", "auto"),
            prereq: { quests: data_get(_pr, "quests", []), expr: data_get(_pr, "expr", ""), level_min: data_get(_pr, "level_min", 0) },
            stages: [], stage_by: {}, rewards: data_get(_r, "rewards", {}), failure: data_get(_r, "failure", {}),
            repeatable: data_get(_r, "repeatable", false), cooldown_h: data_get(_r, "cooldown_h", -1),
            abandonable: (_type == "main") ? false : data_get(_r, "abandonable", true),
            guild: data_get(_r, "guild", undefined)                     // Step 56: rank, risk, deadline, desk rewards (docs/schemas/guild.md)
        };
        if (!data_text_has(_d.name)) array_push(_errs, _at + "name :: unknown text key '" + _d.name + "'");
        if (!data_text_has(_d.summary)) array_push(_errs, _at + "summary :: unknown text key '" + _d.summary + "'");
        quest__check_expr(_d.prereq.expr, _at + "prereq.expr", _errs);
        quest__check_expr(data_get(_d.failure, "expr", ""), _at + "failure.expr", _errs);
        quest__check_effects(data_get(_d.failure, "on_fail", []), _at + "failure.on_fail", _errs);
        quest__check_effects(data_get(_d.rewards, "effects", []), _at + "rewards.effects", _errs);
        var _oc = data_get(_d.rewards, "outcomes", {});
        var _on = variable_struct_get_names(_oc);
        for (var _o = 0; _o < array_length(_on); _o++) quest__check_effects(_oc[$ _on[_o]], _at + "rewards.outcomes." + _on[_o], _errs);
        quest__compile_stages(_r, _d, _at, _errs);
        if (array_length(_d.stages) == 0) { array_push(_errs, _at + "stages :: a quest needs at least one stage"); continue; }
        quest__check_graph(_d, _at, _errs);
        array_push(_out, _d);
    }
    return _out;
}

/// @function quest_types()
/// @returns {Array<String>} Journal group order (main first)
function quest_types() {
    static _t = ["main", "side", "guild", "contract", "dynamic"];
    return _t;
}

function quest__check_expr(_src, _at, _errs) {
    if (_src == "") return;
    var _c = story_expr_compile(_src);
    if (!_c.ok) array_push(_errs, _at + " :: " + _c.error);
}

function quest__check_effects(_list, _at, _errs) {
    if (!is_array(_list)) return;
    for (var _i = 0; _i < array_length(_list); _i++) {
        var _e = story_effect_check(_list[_i]);
        if (_e != "") array_push(_errs, _at + " :: " + _e);
        else if ((_list[_i][$ "type"] == "give_item" || _list[_i][$ "type"] == "take_item") && item_def(_list[_i].item) == undefined)
            array_push(_errs, _at + " :: unknown item '" + _list[_i].item + "'");
    }
}

function quest__compile_stages(_r, _d, _at, _errs) {
    var _rows = data_get(_r, "stages", []);
    for (var _i = 0; is_array(_rows) && _i < array_length(_rows); _i++) {
        var _s = _rows[_i];
        var _sid = data_get(_s, "id", "");
        if (_sid == "" || _d.stage_by[$ _sid] != undefined) { array_push(_errs, _at + "stages :: missing or duplicate stage id '" + _sid + "'"); continue; }
        var _stage = {
            sid: _sid, title: data_get(_s, "title", ""), text: data_get(_s, "text", ""), objectives: [], obj_by: {},
            on_enter: data_get(_s, "on_enter", []), on_complete: data_get(_s, "on_complete", []), next: _s[$ "next"],
            index: array_length(_d.stages)
        };
        var _sat = _at + _sid + ".";
        if (_stage.title != "" && !data_text_has(_stage.title)) array_push(_errs, _sat + "title :: unknown text key '" + _stage.title + "'");
        if (_stage.text != "" && !data_text_has(_stage.text)) array_push(_errs, _sat + "text :: unknown text key '" + _stage.text + "'");
        quest__check_effects(_stage.on_enter, _sat + "on_enter", _errs);
        quest__check_effects(_stage.on_complete, _sat + "on_complete", _errs);
        var _objs = data_get(_s, "objectives", []);
        for (var _k = 0; is_array(_objs) && _k < array_length(_objs); _k++) {
            var _o = quest_objective_compile(_objs[_k], _sat, _d.template, _errs);
            if (_o == undefined) continue;
            if (_stage.obj_by[$ _o.oid] != undefined) { array_push(_errs, _sat + _o.oid + " :: duplicate objective id"); continue; }
            _stage.obj_by[$ _o.oid] = _o;
            array_push(_stage.objectives, _o);
        }
        _d.stage_by[$ _sid] = _stage;
        array_push(_d.stages, _stage);
    }
}

/// Normalises `next` to a list of {cond, stage, finish, outcome}; [] = the following stage (or completed).
function quest__next_list(_next) {
    var _out = [];
    if (_next == undefined) return _out;
    var _rows = is_array(_next) ? _next : [_next];
    for (var _i = 0; _i < array_length(_rows); _i++) {
        var _n = _rows[_i];
        if (is_string(_n)) { array_push(_out, { cond: "", stage: _n, finish: "", outcome: "" }); continue; }
        array_push(_out, { cond: data_get(_n, "if", ""), stage: data_get(_n, "stage", ""), finish: data_get(_n, "end", ""), outcome: data_get(_n, "outcome", "") });
    }
    return _out;
}

/// Every `next` target exists, every stage is reachable from the first one and some path ends the quest.
function quest__check_graph(_d, _at, _errs) {
    var _n = array_length(_d.stages);
    for (var _i = 0; _i < _n; _i++) {
        var _s = _d.stages[_i];
        _s.next = quest__next_list(_s.next);
        for (var _k = 0; _k < array_length(_s.next); _k++) {
            var _x = _s.next[_k];
            quest__check_expr(_x.cond, _at + _s.sid + ".next", _errs);
            if (_x.finish != "" && _x.finish != "completed" && _x.finish != "failed") array_push(_errs, _at + _s.sid + ".next :: end must be completed or failed");
            if (_x.finish == "" && _d.stage_by[$ _x.stage] == undefined) array_push(_errs, _at + _s.sid + ".next :: unknown stage '" + _x.stage + "'");
        }
    }
    var _seen = array_create(_n, false);
    var _queue = [0];
    var _ends = false;
    _seen[0] = true;
    while (array_length(_queue) > 0) {
        var _cur = _d.stages[array_pop(_queue)];
        var _to = [];
        var _fall = true;
        for (var _m = 0; _m < array_length(_cur.next); _m++) {
            var _e = _cur.next[_m];
            if (_e.cond == "") _fall = false;
            if (_e.finish != "") _ends = true;
            else if (_d.stage_by[$ _e.stage] != undefined) array_push(_to, _d.stage_by[$ _e.stage].index);
        }
        // no unconditional row: the following stage (or the end of the quest) is possible too
        if (_fall) { if (_cur.index + 1 < _n) array_push(_to, _cur.index + 1); else _ends = true; }
        for (var _t = 0; _t < array_length(_to); _t++) if (!_seen[_to[_t]]) { _seen[_to[_t]] = true; array_push(_queue, _to[_t]); }
    }
    for (var _u = 0; _u < _n; _u++) if (!_seen[_u]) array_push(_errs, _at + _d.stages[_u].sid + " :: stage is never reached");
    if (!_ends) array_push(_errs, _at + "stages :: no path ends the quest");
}

/// @function quest_def(id)
/// @description An instance id "<template>#<n>" gives its template.
/// @returns {Struct|Undefined}
function quest_def(_id) {
    var _p = string_pos("#", _id);
    return global.__quest.defs[$ (_p > 0) ? string_copy(_id, 1, _p - 1) : _id];
}

/// @function quest_def_ids()
/// @returns {Array<String>} Every loaded quest (templates included), file order
function quest_def_ids() { return global.__quest.ids; }

// =====================================================================================
// Queries
// =====================================================================================

/// @function quest_get(id)
/// @returns {Struct|Undefined} The saved record (read only outside this module)
function quest_get(_id) { return global.__quest.S[$ _id]; }

/// @function quest_state(id)
/// @returns {String} locked | available | active | completed | failed | abandoned
function quest_state(_id) {
    var _s = global.__quest.S[$ _id];
    return (_s == undefined) ? "locked" : _s.state;
}

/// @function quest_stage(id)
/// @returns {String} Current stage id of an active quest, else ""
function quest_stage(_id) {
    var _s = global.__quest.S[$ _id];
    return (_s == undefined || _s.state != "active") ? "" : _s.stage;
}

/// @function quest_is_ready(id)
/// @returns {Bool} Every stage done, waiting for the turn-in
function quest_is_ready(_id) {
    var _s = global.__quest.S[$ _id];
    return _s != undefined && _s.state == "active" && _s.ready;
}

/// @function quest_outcome(id)
/// @returns {String}
function quest_outcome(_id) {
    var _s = global.__quest.S[$ _id];
    return (_s == undefined) ? "" : _s.outcome;
}

/// @function quest_list(state)
/// @returns {Array<String>} Ids of every quest in a state, grouped by type (main first), oldest first
function quest_list(_state) {
    var _Q = global.__quest;
    var _names = variable_struct_get_names(_Q.S);
    var _rows = [];
    for (var _i = 0; _i < array_length(_names); _i++) {
        var _s = _Q.S[$ _names[_i]];
        var _d = quest_def(_names[_i]);
        if (_s.state != _state || _d == undefined) continue;
        array_push(_rows, { qid: _names[_i], k: array_get_index(quest_types(), _d.qtype) * 1000000 + _s.seq });
    }
    array_sort(_rows, function(_a, _b) { return _a.k - _b.k; });
    var _out = array_create(array_length(_rows), "");
    for (var _j = 0; _j < array_length(_rows); _j++) _out[_j] = _rows[_j].qid;
    return _out;
}

/// @function quest_args(id)
/// @returns {Struct|Undefined} Template parameters, passed to every text of an instance
function quest_args(_id) {
    var _s = global.__quest.S[$ _id];
    return (_s == undefined) ? undefined : _s.params;
}

/// @function quest_title(id)
/// @returns {String}
function quest_title(_id) {
    var _d = quest_def(_id);
    return (_d == undefined) ? _id : dlg_text(_d.name, quest_args(_id));
}

/// @function quest_reward_lines(id, [outcome])
/// @description Presentation of the reward effects (xp, crowns, items, recipes) for the toast and the Journal.
/// @returns {Array<String>}
function quest_reward_lines(_id, _outcome = "") {
    var _out = [];
    var _d = quest_def(_id);
    if (_d == undefined) return _out;
    var _lists = [data_get(_d.rewards, "effects", [])];
    if (_outcome != "") array_push(_lists, data_get(data_get(_d.rewards, "outcomes", {}), _outcome, []));
    for (var _l = 0; _l < array_length(_lists); _l++) {
        var _list = _lists[_l];
        for (var _i = 0; is_array(_list) && _i < array_length(_list); _i++) {
            var _e = _list[_i];
            switch (data_get(_e, "type", "")) {
                case "grant_xp": array_push(_out, dlg_text("quest.reward.xp", { n: _e.amount })); break;
                case "gold": array_push(_out, dlg_text("quest.reward.crowns", { n: _e.amount })); break;
                case "give_item": array_push(_out, dlg_text("quest.reward.item", { n: data_get(_e, "count", 1), name: item_def_name(_e.item) })); break;
                case "learn_recipe": array_push(_out, dlg_text("quest.reward.recipe", { name: craft_recipe_name(_e.recipe) })); break;
            }
        }
    }
    return _out;
}

// =====================================================================================
// State changes
// =====================================================================================

function quest__emit(_event, _payload) {
    global.__quest.ver += 1;
    evt_emit(_event, _payload);
}

function quest__record(_state) {
    var _Q = global.__quest;
    _Q.seq += 1;
    return { state: _state, stage: "", stage_i: 0, ready: false, prog: {}, done: {}, shown: {}, history: [], started_at: 0,
             ended_at: 0, outcome: "", reason: "", tracked: false, seq: _Q.seq, again_at: -1, expires_at: -1, params: undefined,
             talked: false, advance_at: -1 };
}

function quest__effects(_id, _list, _label) {
    if (is_array(_list) && array_length(_list) > 0) story_effects_run(_list, story_effect_ctx("quest " + _id + " " + _label));
}

/// @function quest_start(id)
/// @description Starts a quest that is not already running or finished (a repeatable one may start again).
///              Prerequisites are the giver's business: an effect or the console may start any quest.
/// @returns {Bool}
function quest_start(_id) {
    var _Q = global.__quest;
    var _d = quest_def(_id);
    if (_d == undefined) { log_warn("quest", "start: unknown quest '" + _id + "'"); return false; }
    var _old = _Q.S[$ _id];
    if (_d.template && string_pos("#", _id) == 0) { log_warn("quest", "start: '" + _id + "' is a template (use quest_instantiate)"); return false; }
    if (_old != undefined && _old.state != "available" && !(_d.repeatable && _old.state != "active")) {
        log_info("quest", "start: '" + _id + "' is already " + _old.state);
        return false;
    }
    var _s = quest__record("active");
    if (_old != undefined) { _s.params = _old.params; _s.expires_at = _old.expires_at; }
    _s.started_at = clock_total();
    _Q.S[$ _id] = _s;
    quest__auto_track(_id);
    quest__emit("quest_started", { id: _id });
    quest__enter_stage(_id, _d.stages[0].sid);
    return true;
}

/// Sets the stage, runs on_enter and counts what is already true.
function quest__enter_stage(_id, _sid) {
    var _Q = global.__quest;
    var _s = _Q.S[$ _id], _d = quest_def(_id);
    var _stage = (_d == undefined) ? undefined : _d.stage_by[$ _sid];
    if (_s == undefined || _stage == undefined) return;
    _s.stage = _sid;
    _s.stage_i = _stage.index;
    _s.ready = false;
    _s.prog = {};
    _s.done = {};
    _s.shown = {};
    _s.advance_at = -1;
    _Q.index_dirty = true;
    quest__effects(_id, _stage.on_enter, _sid + ".on_enter");
    if (_Q.S[$ _id] != _s || _s.state != "active" || _s.stage != _sid) return;       // an effect moved the quest on
    quest_objectives_enter(_id);
    quest__emit("quest_stage", { id: _id, stage: _sid });
    _Q.check[$ _id] = true;
}

/// @function quest_set_stage(id, stage)
/// @description Dev / scripts: jump to a stage of an active quest.
/// @returns {Bool}
function quest_set_stage(_id, _sid) {
    var _d = quest_def(_id);
    if (quest_state(_id) != "active" || _d == undefined || _d.stage_by[$ _sid] == undefined) return false;
    quest__enter_stage(_id, _sid);
    return true;
}

/// The current stage is done: on_complete, then the branch.
function quest__finish_stage(_id) {
    var _Q = global.__quest;
    var _s = _Q.S[$ _id], _d = quest_def(_id);
    var _stage = _d.stage_by[$ _s.stage];
    array_push(_s.history, _s.stage);
    quest__effects(_id, _stage.on_complete, _stage.sid + ".on_complete");
    if (_Q.S[$ _id] != _s || _s.state != "active" || _s.stage != _stage.sid) return;
    var _pick = undefined;
    for (var _i = 0; _i < array_length(_stage.next); _i++) {
        if (story_expr_test(_stage.next[_i].cond, undefined, "quest " + _id)) { _pick = _stage.next[_i]; break; }
    }
    if (_pick != undefined && _pick.outcome != "") _s.outcome = _pick.outcome;
    if (_pick != undefined && _pick.finish == "failed") { quest_fail(_id, "branch"); return; }
    if (_pick != undefined && _pick.finish == "" ) { quest__enter_stage(_id, _pick.stage); return; }
    if (_pick == undefined && _stage.index + 1 < array_length(_d.stages)) { quest__enter_stage(_id, _d.stages[_stage.index + 1].sid); return; }
    if (_d.turn_in == "auto" || _d.turn_in == "" || _s.talked) { quest_complete(_id); return; }
    _s.ready = true;
    _Q.index_dirty = true;
    quest__emit("quest_stage", { id: _id, stage: "" });
}

/// @function quest_complete(id, [outcome])
/// @description Rewards (common + the outcome's) and the completed state.
/// @returns {Bool}
function quest_complete(_id, _outcome = "") {
    var _Q = global.__quest;
    var _s = _Q.S[$ _id], _d = quest_def(_id);
    if (_s == undefined || _s.state != "active" || _d == undefined) return false;
    if (_outcome != "") _s.outcome = _outcome;
    _s.state = "completed";
    quest__close(_id, _s, _d);
    quest__effects(_id, data_get(_d.rewards, "effects", []), "rewards");
    if (_s.outcome != "") quest__effects(_id, data_get(data_get(_d.rewards, "outcomes", {}), _s.outcome, []), "rewards." + _s.outcome);
    quest__emit("quest_completed", { id: _id, outcome: _s.outcome });
    return true;
}

/// @function quest_fail(id, [reason])
/// @param {String} _reason timeout | condition | giver_died | hero_died | expired | branch | script | dev
/// @returns {Bool}
function quest_fail(_id, _reason = "script") {
    var _s = global.__quest.S[$ _id], _d = quest_def(_id);
    if (_s == undefined || _s.state != "active" || _d == undefined) return false;
    _s.state = "failed";
    _s.reason = _reason;
    quest__close(_id, _s, _d);
    quest__effects(_id, data_get(_d.failure, "on_fail", []), "on_fail");
    quest__emit("quest_failed", { id: _id, reason: _reason });
    return true;
}

/// @function quest_abandon(id)
/// @returns {Bool} False for main quests and quests that are not active
function quest_abandon(_id) {
    var _s = global.__quest.S[$ _id], _d = quest_def(_id);
    if (_s == undefined || _s.state != "active" || _d == undefined || !_d.abandonable) return false;
    _s.state = "abandoned";
    quest__close(_id, _s, _d);
    quest__emit("quest_abandoned", { id: _id });
    return true;
}

function quest__close(_id, _s, _d) {
    var _Q = global.__quest;
    _s.ended_at = clock_total();
    _s.ready = false;
    _s.tracked = false;
    _s.talked = false;
    _s.advance_at = -1;
    if (_d.repeatable && string_pos("#", _id) == 0) _s.again_at = _s.ended_at + 60 * ((_d.cooldown_h >= 0) ? _d.cooldown_h : _Q.cfg.cooldown_h);
    _Q.index_dirty = true;
    _Q.avail_dirty = true;
}

/// @function quest_reset(id)
/// @description Forgets a quest (dev): it is locked / available again.
function quest_reset(_id) {
    var _Q = global.__quest;
    if (_Q.S[$ _id] != undefined) variable_struct_remove(_Q.S, _id);
    _Q.index_dirty = true;
    _Q.avail_dirty = true;
    _Q.ver += 1;
}

/// @function quest_signal(quest, name, [value])
/// @description The `quest_event` effect. "outcome" records the outcome, "fail" fails the quest; every signal is also the
///              bus event quest_signal, which `event` objectives can count.
function quest_signal(_id, _name, _value = true) {
    var _s = global.__quest.S[$ _id];
    if (_s != undefined && _s.state == "active") {
        if (_name == "outcome") _s.outcome = string(_value);
        else if (_name == "fail") { quest_fail(_id, "script"); return; }
    }
    quest__emit("quest_signal", { quest: _id, name: _name, value: _value });
}

// =====================================================================================
// Tracking
// =====================================================================================

/// @function quest_tracked()
/// @returns {Array<String>} Tracked active quests, main first, oldest first (at most quests.track_max)
function quest_tracked() {
    var _list = quest_list("active");
    var _out = [];
    for (var _i = 0; _i < array_length(_list); _i++) if (global.__quest.S[$ _list[_i]].tracked) array_push(_out, _list[_i]);
    return _out;
}

/// Frees a tracker slot by dropping the oldest tracked non-main quest.
function quest__untrack_one(_keep) {
    var _list = quest_tracked();
    for (var _i = 0; _i < array_length(_list); _i++) {
        if (_list[_i] == _keep || quest_def(_list[_i]).qtype == "main") continue;
        global.__quest.S[$ _list[_i]].tracked = false;
        return true;
    }
    return false;
}

function quest__auto_track(_id) {
    var _Q = global.__quest;
    var _full = array_length(quest_tracked()) >= _Q.cfg.track_max;
    if (quest_def(_id).qtype == "main") { if (!_full || quest__untrack_one(_id)) _Q.S[$ _id].tracked = true; }
    else if (!_full) _Q.S[$ _id].tracked = true;
}

/// @function quest_track(id, on, [make_room])
/// @param {String} id Quest id
/// @param {Bool} on Track or untrack
/// @param {Bool} [make_room] When the tracker is full, drop the oldest tracked non-main quest first (Step 56: a quest the player just took)
/// @returns {Bool} False when the tracker is full (and no room could be made) or the quest is not active
function quest_track(_id, _on, _make_room = false) {
    var _Q = global.__quest;
    var _s = _Q.S[$ _id];
    if (_s == undefined || _s.state != "active") return false;
    if (_on && !_s.tracked && array_length(quest_tracked()) >= _Q.cfg.track_max
        && !(_make_room && quest__untrack_one(_id))) return false;
    _s.tracked = _on;
    _Q.ver += 1;
    return true;
}

// =====================================================================================
// Availability, templates
// =====================================================================================

/// @function quest_prereq_ok(def)
/// @returns {Bool}
function quest_prereq_ok(_d) {
    var _p = _d.prereq;
    for (var _i = 0; _i < array_length(_p.quests); _i++) if (quest_state(_p.quests[_i]) != "completed") return false;
    if (_p.level_min > 0) {
        var _h = actor_player_hero();
        if (_h == undefined || stats_level(_h) < _p.level_min) return false;
    }
    return story_expr_test(_p.expr, undefined, "quest " + _d.qid);
}

/// Recomputes availability when something relevant changed and a hero exists.
function quest__avail_flush() {
    var _Q = global.__quest;
    if (!_Q.avail_dirty || actor_player_hero() == undefined) return;
    quest_refresh();
}

/// @function quest_refresh()
/// @description Marks quests with an NPC giver available (or takes that back), starts `giver: auto` quests whose
///              prerequisites hold, re-offers repeatable ones after their cooldown and purges expired instances.
function quest_refresh() {
    var _Q = global.__quest;
    _Q.avail_dirty = false;
    var _now = clock_total();
    var _names = variable_struct_get_names(_Q.S);
    for (var _n = 0; _n < array_length(_names); _n++) {
        var _r = _Q.S[$ _names[_n]];
        if (_r.expires_at >= 0 && _now >= _r.expires_at) {
            if (_r.state == "active") quest_fail(_names[_n], "expired");
            else quest_purge(_names[_n]);
        } else if (_r.again_at >= 0 && _now >= _r.again_at) {
            variable_struct_remove(_Q.S, _names[_n]);
            _Q.ver += 1;
        }
    }
    for (var _i = 0; _i < array_length(_Q.ids); _i++) {
        var _id = _Q.ids[_i];
        var _d = _Q.defs[$ _id];
        if (_d.template || _d.giver == "") continue;
        var _s = _Q.S[$ _id];
        if (_s != undefined && _s.state != "available") continue;
        var _ok = quest_prereq_ok(_d);
        if (_d.giver == "auto") { if (_ok) quest_start(_id); continue; }
        if (_ok && _s == undefined) { _Q.S[$ _id] = quest__record("available"); _Q.ver += 1; }
        else if (!_ok && _s != undefined) { variable_struct_remove(_Q.S, _id); _Q.ver += 1; }
    }
}

/// @function quest_instantiate(template, params, [expire_hours])
/// @description An instance "<template>#<n>" of a `template: true` quest, state available. params are stored in the
///              save, fill "$name" objective fields and are the text arguments. expire_hours > 0: it fails (if
///              running) or disappears after that long.
/// @returns {String} The instance id, "" on error
function quest_instantiate(_template, _params, _expire_h = 0) {
    var _Q = global.__quest;
    var _d = _Q.defs[$ _template];
    if (_d == undefined || !_d.template) { log_warn("quest", "instantiate: '" + _template + "' is not a template"); return ""; }
    for (var _i = 0; _i < array_length(_d.params); _i++) {
        if (!is_struct(_params) || _params[$ _d.params[_i]] == undefined) { log_warn("quest", "instantiate " + _template + ": missing param '" + _d.params[_i] + "'"); return ""; }
    }
    var _id = _template + "#" + string(_Q.next_instance);
    _Q.next_instance += 1;
    var _s = quest__record("available");
    _s.params = util_deep_copy(_params);
    if (_expire_h > 0) _s.expires_at = clock_total() + _expire_h * 60;
    _Q.S[$ _id] = _s;
    _Q.ver += 1;
    return _id;
}

/// @function quest_purge(id)
/// @returns {Bool} Removes a finished or unstarted template instance
function quest_purge(_id) {
    if (string_pos("#", _id) == 0 || quest_state(_id) == "active" || quest_get(_id) == undefined) return false;
    quest_reset(_id);
    return true;
}

// =====================================================================================
// Save
// =====================================================================================

function quest__save() {
    var _Q = global.__quest;
    return { quests: util_deep_copy(_Q.S), next_instance: _Q.next_instance, seq: _Q.seq, collapsed: _Q.collapsed };
}

/// Unknown quests stay inert (kept for the next save); a removed stage falls back to the one at the same position.
function quest__load(_data, _bufs) {
    var _Q = global.__quest;
    _Q.S = (is_struct(_data) && is_struct(_data[$ "quests"])) ? util_deep_copy(_data.quests) : {};
    _Q.next_instance = is_struct(_data) ? data_get(_data, "next_instance", 1) : 1;
    _Q.seq = is_struct(_data) ? data_get(_data, "seq", 0) : 0;
    _Q.collapsed = is_struct(_data) ? data_get(_data, "collapsed", false) : false;
    _Q.check = {};
    _Q.index_dirty = true;
    _Q.avail_dirty = true;
    _Q.ver += 1;
    var _names = variable_struct_get_names(_Q.S);
    for (var _i = 0; _i < array_length(_names); _i++) {
        var _id = _names[_i];
        var _s = _Q.S[$ _id];
        var _d = quest_def(_id);
        if (_d == undefined) { log_warn("quest", "save: unknown quest '" + _id + "' stays inert"); continue; }
        if (_s.state != "active") continue;
        if (_d.stage_by[$ _s.stage] == undefined) {
            var _to = _d.stages[clamp(_s.stage_i, 0, array_length(_d.stages) - 1)];
            log_warn("quest", "save: " + _id + " has no stage '" + _s.stage + "' any more, falling back to '" + _to.sid + "'");
            _s.stage = _to.sid;
            _s.stage_i = _to.index;
            _s.prog = {};
            _s.done = {};
            _s.ready = false;
        }
        _s.advance_at = -1;
        _s.talked = false;
        _Q.check[$ _id] = true;
    }
}

/// @function quest_giver(id)
/// @returns {String} Who gives the quest now (the alt_giver after a death)
function quest_giver(_id) {
    var _s = quest_get(_id), _d = quest_def(_id);
    if (_s != undefined && _s[$ "giver"] != undefined) return _s.giver;
    return (_d == undefined) ? "" : _d.giver;
}

/// @function quest_turn_in(id)
/// @returns {String} Who takes it back: the alt_giver when the dead giver was also the turn-in
function quest_turn_in(_id) {
    var _s = quest_get(_id), _d = quest_def(_id);
    if (_d == undefined) return "";
    return (_s != undefined && _s[$ "giver"] != undefined && _d.turn_in == _d.giver) ? _s.giver : _d.turn_in;
}
