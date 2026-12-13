// scr_guild_registry (IDE folder Quests) — Step 56 rule 14: adventurer-mode NPCs (Knight / Ranger / Mage / Cleric / Rogue)
// register at the nearest hall on generation or arrival and carry the `guild_member` flag of Step 48's npc_died. Rank from
// level (F 1+, E 6+, D 12+, C 22+, B 34+, A 50+, S 70+) with +2 level hysteresis, no trials. They take no quests yet
// (Step 57). Saved in module `guild` as st.npc {npc_id: [hall, rank index, dead 0/1]}.

/// @function guild_registry_init()
function guild_registry_init() {
    evt_on("npc_created", GUILD_OWNER, guild__on_npc_arrived);
    evt_on("npc_replaced", GUILD_OWNER, guild__on_npc_arrived);
    evt_on("npc_level_up", GUILD_OWNER, guild__on_npc_level);
}

/// @function guild_npc_rank_for(level, current_rank_ix)
/// @description Pure: the highest rank whose level the NPC has (rising at the threshold), keeping the current rank until the
///              level falls 2 below its threshold (hysteresis). current -1 = none yet.
/// @returns {Real} Rank index
function guild_npc_rank_for(_lv, _cur) {
    var _NP = global.__guild.NP;
    var _R = data_get(_NP, "ranks", []);
    var _hy = data_get(_NP, "hysteresis", 2);
    var _up = 0;
    for (var _i = 0; _i < array_length(_R); _i++) if (_lv >= _R[_i].level) _up = _i;
    if (_cur < 0 || _up >= _cur) return _up;
    var _keep = clamp(_cur, 0, array_length(_R) - 1);
    return (_lv >= _R[_keep].level - _hy) ? _keep : _up;
}

/// @function guild_npc_is_member(npc_id)
/// @returns {Bool} A living, registered adventurer (false before the guild exists)
function guild_npc_is_member(_id) {
    if (!variable_global_exists("__guild") || global.__guild == undefined) return false;
    var _e = global.__guild.st.npc[$ string(_id)];
    return _e != undefined && _e[2] == 0;
}

/// @function guild_npc_entry(npc_id)
/// @returns {Array|Undefined} [hall id, rank index, dead 0/1]
function guild_npc_entry(_id) { return global.__guild.st.npc[$ string(_id)]; }

/// Is this record an adventurer the guild registers?
function guild__npc_eligible(_n) {
    if (_n == undefined || _n.dead) return false;
    if (!array_contains(data_get(global.__guild.NP, "classes", []), _n.cls)) return false;
    if (crime_is_guard(_n) || guild_is_staff(_n)) return false;          // town guards and the guild's own staff do not register
    var _c = global.__npc.class_by[$ _n.cls];
    return _c != undefined && data_get(_c, "mode", "") == "adventurer";
}

/// The hall of the person's town, else the nearest one (built or planned).
function guild__npc_hall(_n) {
    var _H = guild_hall(_n.town);
    if (_H != undefined) return _H.id;
    var _T = town_get(_n.town);
    if (_T == undefined) return "";
    var _N = guild_hall_nearest(_T.plan.centre[0], _T.plan.centre[1], false);
    return (_N == undefined) ? "" : _N.id;
}

/// @function guild_registry_add(npc_record)
/// @returns {Bool} Newly registered
function guild_registry_add(_n) {
    var _S = global.__guild.st;
    if (!guild__npc_eligible(_n)) return false;
    var _k = string(_n.npc_id);
    if (_S.npc[$ _k] != undefined) return false;
    var _h = guild__npc_hall(_n);
    if (_h == "") return false;
    _S.npc[$ _k] = [_h, guild_npc_rank_for(_n.level, -1), 0];
    return true;
}

/// @function guild_registry_build()
/// @description Registers every eligible living NPC once the NPCs exist (new game, or an old save without the module).
/// @returns {Real} Registered now
function guild_registry_build() {
    var _G = global.__guild;
    if (!variable_global_exists("__npc") || global.__npc == undefined || !global.__npc.generated) return 0;
    var _ids = variable_struct_get_names(global.__npc.by_id);
    var _n = 0;
    for (var _i = 0; _i < array_length(_ids); _i++) if (guild_registry_add(global.__npc.by_id[$ _ids[_i]])) _n += 1;
    _G.st.npc_built = true;
    if (_n > 0) log_info("guild", "registry: " + string(_n) + " adventurers registered");
    return _n;
}

function guild__on_npc_arrived(_p) {
    if (!global.__guild.st.npc_built) return;               // the first build takes everybody
    guild_registry_add(npc_get(_p.npc_id));
}

function guild__on_npc_level(_p) {
    var _e = guild_npc_entry(_p.npc_id);
    if (_e != undefined && _e[2] == 0) _e[@ 1] = guild_npc_rank_for(_p.level, _e[1]);
}

/// npc_died: status dead + a notification for the hero (members of rank C or higher, while the hero is registered).
/// @function guild_registry_on_died(p)
function guild_registry_on_died(_p) {
    var _e = guild_npc_entry(_p.npc_id);
    if (_e == undefined || _e[2] != 0) return;
    _e[@ 2] = 1;
    if (!guild_registered() || _e[1] < guild_rank_index("C")) return;
    var _n = npc_get(_p.npc_id);
    if (_n != undefined) hud_feed(T("guild.msg.member_died", { name: _n.name, rank: guild_rank_id(_e[1]) }), "text");
}

/// Exposure: every living registered adventurer remembers the lie (-30, Step 49 memory `guild_betrayal`).
/// @function guild_registry_betrayal()
/// @returns {Real}
function guild_registry_betrayal() {
    var _G = global.__guild;
    if (!variable_global_exists("__mem") || global.__mem == undefined) return 0;
    var _t = mem_type_index_of("guild_betrayal");
    if (_t < 0) return 0;
    var _v = data_get(_G.PN, "betrayal_memory", -30);
    var _day = clock_day_index();
    var _keys = variable_struct_get_names(_G.st.npc);
    var _n = 0;
    for (var _i = 0; _i < array_length(_keys); _i++) {
        var _e = _G.st.npc[$ _keys[_i]];
        if (_e[2] != 0) continue;
        var _rec = npc_get(real(_keys[_i]));
        if (_rec == undefined || _rec.dead) continue;
        mem_add(_rec.npc_id, _t, MEM_HERO, _v, 60, 100, false, -1, 1, _day, mem_town_index(_rec.town));
        _n += 1;
    }
    return _n;
}

/// @function guild_roster(hall_id)
/// @returns {Array<Struct>} [{npc_id, name, cls, level, rank, dead}] of a hall, rank then name (the Part B roster tab reads it)
function guild_roster(_hid) {
    var _out = [];
    var _S = global.__guild.st;
    var _keys = variable_struct_get_names(_S.npc);
    for (var _i = 0; _i < array_length(_keys); _i++) {
        var _e = _S.npc[$ _keys[_i]];
        if (_hid != "" && _e[0] != _hid) continue;
        var _n = npc_get(real(_keys[_i]));
        if (_n == undefined) continue;
        array_push(_out, { npc_id: _n.npc_id, name: _n.name, cls: _n.cls, level: _n.level, rank: _e[1], dead: _e[2] != 0, hall: _e[0] });
    }
    array_sort(_out, function(_a, _b) {
        if (_a.dead != _b.dead) return _a.dead ? 1 : -1;
        if (_a.rank != _b.rank) return _b.rank - _a.rank;
        return _a.npc_id - _b.npc_id;
    });
    return _out;
}
