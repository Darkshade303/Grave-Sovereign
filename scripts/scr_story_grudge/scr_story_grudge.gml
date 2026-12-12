// scr_story_grudge (IDE folder Story) — Steps 40 / 55: the Grudge List (prefix story_grudge_) and the titles earned by
// grudges, Infamy and killing (prefix story_title_). Rows come from data/grudges.json; an entry is added when the story
// wrongs the hero. Step 55 adds leads (last_known), rewards, the revenge quest and who did the killing. Save module
// `grudge` v2: the entries, earned titles and the Step 55 consequence state (scr_npc_fallout, scr_npc_avenger,
// scr_npc_fallen). Adults only. Docs: docs/systems/grudges.md. Journal tab: scr_story_grudge_ui.

#macro GRUDGE_OWNER "grudge"
#macro GRUDGE_QUEST "grudge_revenge"

/// @function story_grudge_init()
/// @description Boot, after save_init, data_init and quest_init.
function story_grudge_init() {
    global.__grudge = { defs: {}, ids: [], list: [], titles: [], ver: 0, t: 0,
        decay: data_bal("grudge.confidence_decay", 0.05), rumour_conf: data_bal("grudge.rumour_confidence", 0.6),
        half: data_bal("grudge.minion_reward_mult", 0.5) };
    var _G = global.__grudge;
    var _doc = data_load_json("data/grudges.json");
    var _rows = is_struct(_doc) ? data_get(_doc, "rows", []) : [];
    for (var _i = 0; _i < array_length(_rows); _i++) {
        var _r = _rows[_i];
        var _id = data_get(_r, "id", "");
        if (_id == "") { log_error("grudge", "data/grudges.json :: " + string(_i) + " :: id :: missing"); continue; }
        _G.defs[$ _id] = _r;
        array_push(_G.ids, _id);
    }
    evt_on("actor_died", GRUDGE_OWNER, story_grudge__on_actor_died);
    evt_on("infamy_changed", GRUDGE_OWNER, story_grudge__on_infamy);
    save_register("grudge", 2, story_grudge__save, story_grudge__load, story_grudge__migrate, 410, []);
}

/// @function story_grudge_shutdown()
function story_grudge_shutdown() {
    if (variable_global_exists("__grudge")) evt_off_owner(GRUDGE_OWNER);
}

/// @function story_grudge_add(id)
/// @description Adds the seed entry once (adding it again changes nothing).
/// @returns {Bool} False for an unknown id
function story_grudge_add(_id) {
    var _G = global.__grudge;
    var _d = _G.defs[$ _id];
    if (_d == undefined) { log_warn("grudge", "unknown grudge '" + string(_id) + "'"); return false; }
    if (story_grudge_get(_id) != undefined) return true;
    array_push(_G.list, story_grudge__entry(_id, _d, data_get(_d, "status", "alive")));
    _G.ver += 1;
    var _p = evt_scratch();
    _p[$ "id"] = _id;
    evt_emit("grudge_added", _p);
    return true;
}

/// A GrudgeEntry from its definition row.
function story_grudge__entry(_id, _d, _status) {
    var _rw = data_get(_d, "reward", {});
    var _e = {
        name: data_get(_d, "name_key", ""), role: data_get(_d, "role_key", ""), reason: data_get(_d, "reason_key", ""),
        status: _status, location_hint: data_get(_d, "location_hint_key", ""), reward_hint: data_get(_d, "reward_hint_key", ""),
        source_step: data_get(_d, "source_step", 0), damage_dealt: 0,
        npc: data_get(_d, "npc", ""),
        reward: { title_id: data_get(_rw, "title_id", ""), item_id: data_get(_rw, "item_id", ""), xp: data_get(_rw, "xp", 0),
                  flag: data_get(_rw, "flag", "") },
        last_known: { town: "", region: "", confidence: 0, day: -1, source: "" },
        quest_id: "", killed_by: ""
    };
    _e[$ "id"] = _id;
    return _e;
}

/// @function story_grudge_get(id)
/// @returns {Struct|Undefined} GrudgeEntry
function story_grudge_get(_id) {
    var _l = global.__grudge.list;
    for (var _i = 0; _i < array_length(_l); _i++) if (_l[_i][$ "id"] == _id) return _l[_i];
    return undefined;
}

/// @function story_grudge_list()
/// @returns {Array<Struct>} In the order they were added (read only)
function story_grudge_list() { return global.__grudge.list; }

/// @function story_grudge_version()
/// @returns {Real} Changes whenever the list does
function story_grudge_version() { return global.__grudge.ver; }

/// @function story_grudge_set_status(id, status)
/// @param {String} _status alive | dead | exiled
/// @returns {Bool}
function story_grudge_set_status(_id, _status) {
    var _e = story_grudge_get(_id);
    if (_e == undefined || !array_contains(["alive", "dead", "exiled"], _status)) return false;
    _e.status = _status;
    story_grudge__touch(_e);
    return true;
}

function story_grudge__touch(_e) {
    global.__grudge.ver += 1;
    var _p = evt_scratch();
    _p[$ "id"] = _e[$ "id"];
    _p.status = _e.status;
    evt_emit("grudge_updated", _p);
}

/// @function story_grudge_damage(id, hp)
/// @description Step 41: counts the health this person took from the hero.
function story_grudge_damage(_id, _hp) {
    var _e = story_grudge_get(_id);
    if (_e != undefined) _e.damage_dealt += max(0, _hp);
}

/// @function story_grudge_clear()
/// @description Replays and tests.
function story_grudge_clear() { global.__grudge.list = []; global.__grudge.ver += 1; }

// =====================================================================================
// Resolving an entry
// =====================================================================================

/// @function story_grudge_resolve(id, by)
/// @description by: "hero" (full reward) | "minion" (half the XP; title, item and flag) | "other" (half XP only and a
///              chronicle line). An entry that is not alive is never rewarded again.
/// @returns {Bool} True when this call resolved it
function story_grudge_resolve(_id, _by) {
    var _e = story_grudge_get(_id);
    if (_e == undefined || _e.status != "alive") return false;
    _e.status = "dead";
    _e.killed_by = _by;
    var _R = _e.reward;
    var _xp = (_by == "hero") ? _R.xp : floor(_R.xp * global.__grudge.half);
    var _h = actor_player_hero();
    if (_h != undefined && _xp > 0) stats_add_xp(_h, _xp, "grudge");
    if (_by != "other") {
        if (_R.title_id != "") story_title_grant(_R.title_id);
        if (_R.item_id != "" && item_def(_R.item_id) != undefined) {
            var _st = item_create(_R.item_id, 1);
            if (_st != undefined) inv_give(_st);
        }
        if (_R.flag != "") story_flag_set(_R.flag, true);
        ui_toast(T("grudge.msg.settled", [T(_e.name), _xp]), "good");
        if (_e.quest_id != "") quest_complete(_e.quest_id);
    } else {
        chron_add("death", "", "", "chron.grudge.other", [T(_e.name)], 4);
        ui_toast(T("grudge.msg.other", [T(_e.name), _xp]), "warn");
        if (_e.quest_id != "") quest_fail(_e.quest_id, "branch");
    }
    story_grudge__touch(_e);
    return true;
}

/// @function story_grudge_on_death(record, killer_id, hero_kill)
/// @description From scr_npc_fallout: a townsperson on the list died.
function story_grudge_on_death(_n, _killer, _mine) {
    if (_n.def_id == "") return;
    var _by = !_mine ? "other" : ((_killer == actor_player_aid()) ? "hero" : "minion");
    story_grudge__resolve_def(_n.def_id, _by);
}

function story_grudge__resolve_def(_def, _by) {
    var _l = global.__grudge.list;
    for (var _i = 0; _i < array_length(_l); _i++) if (_l[_i].npc == _def) story_grudge_resolve(_l[_i][$ "id"], _by);
}

/// Targets without a townsperson record (story actors): the blow that killed them names who did it.
function story_grudge__on_actor_died(_p) {
    var _l = global.__grudge.list;
    if (array_length(_l) == 0 || npc_get(_p.aid) != undefined) return;
    var _a = actor_get(_p.aid);
    if (_a == undefined) return;
    var _last = (_a.cb == undefined) ? -1 : _a.cb.last_aid;
    var _by = (_last == actor_player_aid()) ? "hero" : (legion_is_minion(_last) ? "minion" : "other");
    story_grudge__resolve_def(_a.def_id, _by);
}

// =====================================================================================
// Leads and the revenge quest
// =====================================================================================

/// @function story_grudge_lead(id, town_id, confidence, source)
/// @description News of where a target is. The first lead starts the revenge quest.
function story_grudge_lead(_id, _town, _conf, _source) {
    var _e = story_grudge_get(_id);
    if (_e == undefined || _e.status == "dead") return;
    var _L = _e.last_known;
    var _day = clock_day_index();
    if (_L.day == _day && _L.confidence >= _conf && _L.town == _town) return;
    var _T = town_get(_town);
    _L.town = (_e.status == "exiled") ? "" : _town;             // the exiled are only known by region
    _L.region = (_T != undefined && world_maps_active()) ? world_region(world_region_at(_T.plan.centre[0], _T.plan.centre[1])).id : _L.region;
    _L.confidence = clamp(_conf, 0, 1);
    _L.day = _day;
    _L.source = _source;
    story_grudge__quest(_e);
    story_grudge__touch(_e);
}

function story_grudge__quest(_e) {
    if (_e.quest_id != "" || _e.status != "alive" || _e.npc == "" || actor_def(_e.npc) == undefined) return;
    var _qid = quest_instantiate(GRUDGE_QUEST, { def: _e.npc, who: T(_e.name) });
    if (_qid == "") return;
    quest_get(_qid).params.qid = _qid;
    quest_start(_qid);
    _e.quest_id = _qid;
}

/// The person a list entry points at, or undefined (story actors, or not made yet).
function story_grudge__record(_e) { return (_e.npc == "") ? undefined : npc_by_def(_e.npc); }

/// @function story_grudge_on_rumour(speaker_record)
/// @description Step 49: hearing the news from somebody gives a lead on every target who lives in the speaker's town.
function story_grudge_on_rumour(_speaker) {
    if (_speaker == undefined) return;
    var _l = global.__grudge.list;
    for (var _i = 0; _i < array_length(_l); _i++) {
        var _n = story_grudge__record(_l[_i]);
        if (_n != undefined && !_n.dead && _n.town != "" && _n.town == _speaker.town)
            story_grudge_lead(_l[_i][$ "id"], _n.town, global.__grudge.rumour_conf, "rumour");
    }
}

/// @function story_grudge_day(now)
/// @description Daily: old leads grow cold.
function story_grudge_day(_now) {
    var _G = global.__grudge;
    for (var _i = 0; _i < array_length(_G.list); _i++) {
        var _L = _G.list[_i].last_known;
        if (_L.confidence > 0) _L.confidence = max(0, _L.confidence - _G.decay);
    }
    _G.ver += 1;
}

/// @function story_grudge_update(tick)
/// @description obj_game Step, 1 Hz: a target in sight is a certain lead and moves the revenge quest on.
function story_grudge_update(_tick) {
    var _G = global.__grudge;
    if (!_tick) return;
    _G.t += 1;
    if (_G.t < 60) return;
    _G.t = 0;
    var _h = actor_player_hero();
    if (_h == undefined || array_length(_G.list) == 0) return;
    var _near = data_bal("grudge.sight_tiles", 12) * TILE;
    var _here = (_h.map_id == WMAPS_OVERWORLD) ? town_at(floor(_h.pos_x / TILE), floor(_h.pos_y / TILE)) : undefined;
    for (var _i = 0; _i < array_length(_G.list); _i++) {
        var _e = _G.list[_i];
        if (_e.status != "alive") continue;
        var _n = story_grudge__record(_e);
        if (_n == undefined || _n.dead) continue;
        if (_e.quest_id != "" && _here != undefined && _here.id == _n.town) quest_signal(_e.quest_id, "located");
        var _a = actor_get(_n.npc_id);
        if (_a == undefined || _a.map_id != _h.map_id) continue;
        var _d = point_distance(_a.pos_x, _a.pos_y, _h.pos_x, _h.pos_y);
        if (_d > _near) continue;
        story_grudge_lead(_e[$ "id"], _n.town, 1, "seen");
        if (_e.quest_id != "" && _d <= 5 * TILE) quest_signal(_e.quest_id, "confronted");
    }
}

// =====================================================================================
// Titles (data/titles.json rows with source grudge | infamy | kills)
// =====================================================================================

/// @function story_title_grant(id)
/// @returns {Bool} True when new
function story_title_grant(_id) {
    var _G = global.__grudge;
    if (!data_has("titles", _id) || array_contains(_G.titles, _id)) return false;
    array_push(_G.titles, _id);
    _G.ver += 1;
    ui_toast(T("grudge.msg.title", [T(data_row("titles", _id).name_key)]), "good");
    return true;
}

/// @function story_title_list()
/// @returns {Array<String>} Earned title ids, in order (read only)
function story_title_list() { return global.__grudge.titles; }

/// @function story_titles_check()
/// @description Grants every Infamy and murder-count title whose threshold `at` is reached.
function story_titles_check() {
    var _ids = data_ids("titles");
    var _inf = rep_infamy();
    var _kills = npc_fallout_stats().murders;
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _row = data_row("titles", _ids[_i]);
        var _src = _row[$ "source"] ?? "level";
        if ((_src == "infamy" && _inf >= _row.at) || (_src == "kills" && _kills >= _row.at)) story_title_grant(_row.id);
    }
}

function story_grudge__on_infamy(_p) { story_titles_check(); }

// =====================================================================================
// Save module `grudge` v2
// =====================================================================================

function story_grudge__save() {
    var _out = [];
    var _l = global.__grudge.list;
    for (var _i = 0; _i < array_length(_l); _i++) {
        var _e = _l[_i];
        var _r = { status: _e.status, damage_dealt: _e.damage_dealt, last_known: util_struct_copy(_e.last_known),
                   quest_id: _e.quest_id, killed_by: _e.killed_by };
        _r[$ "id"] = _e[$ "id"];
        array_push(_out, _r);
    }
    return { entries: _out, titles: util_deep_copy(global.__grudge.titles), fallout: npc_fallout_export(), avengers: npc_avenger_export() };
}

/// v1 (Step 40) -> v2: the new fields take their defaults on load.
function story_grudge__migrate(_d, _from, _bufs) { return _d; }

/// An unknown id (removed content) is dropped.
function story_grudge__load(_d, _bufs) {
    var _G = global.__grudge;
    _G.list = [];
    _G.titles = [];
    _G.ver += 1;
    var _l = is_struct(_d) ? data_get(_d, "entries", []) : [];
    for (var _i = 0; _i < array_length(_l); _i++) {
        var _id = data_get(_l[_i], "id", "");
        var _def = _G.defs[$ _id];
        if (_def == undefined) continue;
        var _e = story_grudge__entry(_id, _def, data_get(_l[_i], "status", "alive"));
        _e.damage_dealt = data_get(_l[_i], "damage_dealt", 0);
        var _lk = data_get(_l[_i], "last_known", undefined);
        if (is_struct(_lk)) _e.last_known = util_struct_copy(_lk);
        _e.quest_id = data_get(_l[_i], "quest_id", "");
        _e.killed_by = data_get(_l[_i], "killed_by", "");
        array_push(_G.list, _e);
    }
    if (is_struct(_d)) _G.titles = util_deep_copy(data_get(_d, "titles", []));
    npc_fallout_import(is_struct(_d) ? data_get(_d, "fallout", undefined) : undefined);
    npc_avenger_import(is_struct(_d) ? data_get(_d, "avengers", undefined) : undefined);
}
