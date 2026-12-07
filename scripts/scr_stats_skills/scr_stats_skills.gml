/// scr_stats_skills (IDE folder Actors) — Step 34 life skills (prefix stats_skill_): levels 1..100 and XP for any actor,
/// curve per skill (balance `skills`), save module `skills`. The hero is stored under "hero" (survives a respawn),
/// other actors under their aid. Docs: docs/systems/crafting.md.

/// @function stats_skill_init()
/// @description Boot, after stats_init and save_init.
function stats_skill_init() {
    global.__skill = { book: {} };      // key -> { skill id -> {lv, xp} }
    save_register("skills", 1, stats_skill__save, stats_skill__load, undefined, 158, ["stats"]);
}

/// @function stats_skill_ids()
/// @returns {Array<String>} Skill ids from balance skills.ids (shared: do not modify)
function stats_skill_ids() {
    static _none = [];
    return data_bal("skills.ids", _none);
}

/// Book key of an actor (undefined = the hero).
function stats_skill__key(_a) {
    return (_a == undefined || _a == equip_hero()) ? "hero" : string(_a.aid);
}

/// The {lv, xp} record, created on demand when make is true.
function stats_skill__rec(_id, _a, _make) {
    var _k = stats_skill__key(_a);
    var _b = global.__skill.book[$ _k];
    if (_b == undefined) {
        if (!_make) return undefined;
        _b = {};
        global.__skill.book[$ _k] = _b;
    }
    var _r = _b[$ _id];
    if (_r == undefined && _make) {
        _r = { lv: 1, xp: 0 };
        _b[$ _id] = _r;
    }
    return _r;
}

/// @function stats_skill_level(id, [actor])
/// @param {String} _id Skill id
/// @param {Struct} [_a] Actor (undefined = hero)
/// @returns {Real} 1..100
function stats_skill_level(_id, _a = undefined) {
    var _r = stats_skill__rec(_id, _a, false);
    return (_r == undefined) ? 1 : _r.lv;
}

/// @function stats_skill_xp(id, [actor])
/// @returns {Real} XP into the current level
function stats_skill_xp(_id, _a = undefined) {
    var _r = stats_skill__rec(_id, _a, false);
    return (_r == undefined) ? 0 : _r.xp;
}

/// @function stats_skill_xp_next(id, level)
/// @description round(base x L^exp); balance skills.overrides.<id> replaces the default curve of one skill.
/// @returns {Real}
function stats_skill_xp_next(_id, _lv) {
    var _base = data_bal("skills.overrides." + _id + ".base", data_bal("skills.curve.base", 12));
    var _exp = data_bal("skills.overrides." + _id + ".exp", data_bal("skills.curve.exp", 1.4));
    return max(1, floor(_base * power(max(1, _lv), _exp) + 0.5));
}

/// @function stats_skill_xp_mult(skill_level, recipe_level)
/// @description x1 within +/- flat levels; falls to `min` at trivial_at above the recipe; rises to `max` for harder ones.
/// @returns {Real}
function stats_skill_xp_mult(_skill, _recipe) {
    var _d = _skill - _recipe;
    var _flat = data_bal("skills.xp_diff.flat", 5);
    var _lo = data_bal("skills.xp_diff.min", 0.1);
    if (_d > _flat) {
        var _span = max(1, data_bal("skills.xp_diff.trivial_at", 10) - _flat);
        return max(_lo, 1 - (1 - _lo) * (_d - _flat) / _span);
    }
    if (_d < -_flat) return min(data_bal("skills.xp_diff.max", 1.5), 1 + data_bal("skills.xp_diff.per_harder", 0.1) * (-_d - _flat));
    return 1;
}

/// @function stats_skill_set(id, level, [actor])
/// @description Sets a level (XP 0). Emits skill_level_up when it rises.
function stats_skill_set(_id, _lv, _a = undefined) {
    var _r = stats_skill__rec(_id, _a, true);
    var _new = clamp(floor(_lv), 1, data_bal("skills.max_level", 100));
    var _up = _new > _r.lv;
    _r.lv = _new;
    _r.xp = 0;
    if (_up) stats_skill__emit(_id, _new, _a);
}

/// @function stats_skill_add_xp(id, amount, [actor])
/// @returns {Real} Levels gained
function stats_skill_add_xp(_id, _amount, _a = undefined) {
    if (!(_amount > 0)) return 0;
    var _r = stats_skill__rec(_id, _a, true);
    var _max = data_bal("skills.max_level", 100);
    var _gained = 0;
    _r.xp += _amount;
    while (_r.lv < _max && _r.xp >= stats_skill_xp_next(_id, _r.lv)) {
        _r.xp -= stats_skill_xp_next(_id, _r.lv);
        _r.lv += 1;
        _gained += 1;
        stats_skill__emit(_id, _r.lv, _a);
    }
    if (_r.lv >= _max) _r.xp = 0;
    return _gained;
}

function stats_skill__emit(_id, _lv, _a) {
    var _hero = (stats_skill__key(_a) == "hero");
    evt_emit("skill_level_up", { skill: _id, level: _lv, hero: _hero, actor_id: (_a == undefined) ? 0 : _a.aid });
}

function stats_skill__save() { return { book: util_deep_copy(global.__skill.book) }; }

function stats_skill__load(_d, _bufs) {
    global.__skill.book = (is_struct(_d) && is_struct(_d[$ "book"])) ? util_deep_copy(_d.book) : {};
}
