// scr_guild_halls (IDE folder Quests) — Step 56 part B: the guild halls in the world. Interactables on each hall's
// furniture (board, counter = desk, vault chest, training dummies, roster wall, the HQ rug = the Great Hall door), the
// staff's Talk prompt and dialogue sets, the HQ Great Hall interior (map guild_hq) with its staff bodies, training sessions,
// the information broker, the guild supply table's reputation term, the dialogue conditions and the screen dispatcher
// behind Step 38's open_guild effect. Screens: scr_guild_ui. Docs: docs/systems/guild.md.

#macro GUILD_HALL_OWNER  "guild_hall"
#macro GUILD_STAFF_OWNER "guild_staff"
#macro GUILD_HQ_MAP      "guild_hq"

/// @function guild_halls_init()
/// @description Called by guild_init (after actor_interact_init, story_expr_init, dlg_init).
function guild_halls_init() {
    var _G = global.__guild;
    _G.HQ = data_get(_G.D, "hq_map", {});
    _G.sets = data_get(_G.D, "staff_sets", {});
    _G.pres = { dirty: true, staff: [], hq: [], train: undefined, pending: undefined, iids: 0 };
    if (variable_global_exists("__interact") && global.__interact != undefined) {
        actor_interact_handler_register("guild_board", guild__i_board);
        actor_interact_handler_register("guild_desk", guild__i_desk, guild__q_open);
        actor_interact_handler_register("guild_vault", guild__i_vault, guild__q_member);
        actor_interact_handler_register("guild_train", guild__i_train, guild__q_member);
        actor_interact_handler_register("guild_roster", guild__i_roster);
        actor_interact_handler_register("guild_broker", guild__i_broker, guild__q_member);
        actor_interact_handler_register("guild_hq", guild__i_hq, guild__q_open);
    }
    evt_on("actor_spawned", GUILD_OWNER, guild__on_actor_spawned);
    evt_on("dialogue_ended", GUILD_OWNER, guild__on_dialogue_ended);
    evt_on("map_entered", GUILD_OWNER, guild__on_map_entered);
    evt_on("map_leaving", GUILD_OWNER, guild__on_map_leaving);
    guild__expr_register();
    guild_board_ui_set(guild_ui_board_open);
}

/// @function guild_halls_shutdown()
function guild_halls_shutdown() {
    if (!guild_ready() || !variable_struct_exists(global.__guild, "pres")) return;
    guild_training_end(false);
    guild__hq_despawn();
    if (variable_global_exists("__interact") && global.__interact != undefined) {
        actor_interact_unregister_owner(GUILD_HALL_OWNER);
        actor_interact_unregister_owner(GUILD_STAFF_OWNER);
    }
}

/// @function guild_halls_update()
/// @description 1 Hz from guild_update: hall interactables after a hall change, staff prompts of bodies that left, the
///              Great Hall staff (open hours), the training timer. No per-frame cost.
function guild_halls_update() {
    var _G = global.__guild, _R = _G.pres;
    if (_G.halls_dirty) guild_halls_rebuild();
    if (_R.dirty && world_loaded()) guild__presence_refresh();
    for (var _i = array_length(_R.staff) - 1; _i >= 0; _i--) {
        var _a = actor_get(_R.staff[_i].aid);
        if (_a != undefined && _a.alive) continue;
        guild__staff_forget(_i);
    }
    var _want = world_maps_active() && world_maps_current_id() == GUILD_HQ_MAP && guild_open_now();
    if (_want && array_length(_R.hq) == 0) guild__hq_spawn();
    else if (!_want && array_length(_R.hq) > 0) guild__hq_despawn();
    if (_R.train != undefined) {
        _R.train.left -= 1;
        var _h = actor_player_hero();
        if (_R.train.left <= 0 || _h == undefined || _h.map_id != _R.train.map) guild_training_end(true);
    }
}

// =====================================================================================
// Hall furniture -> interactables
// =====================================================================================

/// @function guild_hall_structure(hall)
/// @returns {Struct|Undefined} {sid, row, x0, y0} of the hall's building as it stands now (undefined without a plot)
function guild_hall_structure(_H) {
    if (_H.plot < 0) return undefined;
    var _T = town_get(_H.town);
    if (_T == undefined || _H.plot >= array_length(_T.plots)) return undefined;
    var _P = _T.plots[_H.plot];
    var _def = _P.def;
    var _n = array_length(_def.chain);
    if (_n == 0) return undefined;
    var _c = _def.chain[clamp(_P.level, 0, _n - 1)];
    var _sid = data_get(_c, "structure", "");
    var _row = (_sid == "") ? undefined : data_row("structures", _sid);
    if (_row == undefined) return undefined;
    return { sid: _sid, row: _row, x0: _def.pos[0] + _c.dx, y0: _def.pos[1] + _c.dy };
}

/// @function guild_hall_furniture(hall)
/// @description The furniture of the hall's building in overworld tiles (a piece's cell = the bottom-left of its footprint).
/// @returns {Array<Struct>} [{piece, tx, ty}]
function guild_hall_furniture(_H) {
    var _out = [];
    var _S = guild_hall_structure(_H);
    if (_S == undefined) return _out;
    var _fp = data_get(_S.row, "footprint", []);
    var _lg = data_get(_S.row, "legend", {});
    for (var _y = 0; _y < array_length(_fp); _y++) {
        var _line = _fp[_y];
        for (var _x = 0; _x < string_length(_line); _x++) {
            var _e = _lg[$ string_char_at(_line, _x + 1)];
            if (!is_struct(_e)) continue;
            var _f = _e[$ "furniture"];
            if (is_array(_f)) _f = (array_length(_f) > 0) ? _f[0] : undefined;
            if (is_string(_f) && _f != "") array_push(_out, { piece: _f, tx: _S.x0 + _x, ty: _S.y0 + _y });
        }
    }
    return _out;
}

/// Pure: which interactable a furniture piece becomes in a hall of this type ("" = none). Shared with the selftests.
/// @function guild_furniture_kind(piece, hall_type, is_hq_building)
/// @returns {String}
function guild_furniture_kind(_piece, _type, _hq_building) {
    switch (_piece) {
        case "notice_board": case "notice_board_few": case "notice_board_empty": return "board";
        case "counter": return "desk";
        case "vault_chest": return (_type == "outpost") ? "" : "vault";
        case "training_dummy": return (_type == "outpost") ? "" : "train";
        case "roster_wall": return (_type == "outpost") ? "" : "roster";
        case "rug": return _hq_building ? "hq" : "";
    }
    return "";
}

function guild__reg(_hid, _map, _kind, _tx, _ty, _w) {
    var _ik = InteractKind.GENERIC;
    if (_kind == "board" || _kind == "roster") _ik = InteractKind.SIGN;
    else if (_kind == "vault") _ik = InteractKind.CHEST;
    var _v = actor_interact_verb(_kind, "guild.verb." + _kind, "guild_" + _kind);
    actor_interact_register(_ik, _map, (_tx + _w * 0.5) * TILE, (_ty + 0.5) * TILE, [_v],
        { owner: GUILD_HALL_OWNER, data: { hall: _hid, kind: _kind, tx: _tx, ty: _ty, map: _map }, range_px: 28, foot: [_tx, _ty, _tx + _w - 1, _ty] });
    global.__guild.pres.iids += 1;
}

/// Re-registers every hall's interactables (built halls only) and the Great Hall's.
function guild__presence_refresh() {
    var _G = global.__guild, _R = _G.pres;
    _R.dirty = false;
    if (!variable_global_exists("__interact") || global.__interact == undefined) return;
    actor_interact_unregister_owner(GUILD_HALL_OWNER);
    _R.iids = 0;
    var _L = guild_halls();
    for (var _i = 0; _i < array_length(_L); _i++) {
        var _H = _L[_i];
        if (!_H.built) continue;
        var _F = guild_hall_furniture(_H);
        if (array_length(_F) == 0) {                  // no building yet: board and desk stand by the door
            guild__reg(_H.id, WMAPS_OVERWORLD, "board", _H.tx - 1, _H.ty, 1);
            guild__reg(_H.id, WMAPS_OVERWORLD, "desk", _H.tx + 1, _H.ty, 1);
            continue;
        }
        var _S = guild_hall_structure(_H);
        var _hqb = _H.hq && string_pos("guild_hq", _S.sid) > 0;
        var _board = false;
        for (var _f = 0; _f < array_length(_F); _f++) {
            var _k = guild_furniture_kind(_F[_f].piece, _H.type, _hqb);
            if (_k == "" || (_k == "board" && _board)) continue;
            if (_k == "board") _board = true;
            guild__reg(_H.id, WMAPS_OVERWORLD, _k, _F[_f].tx, _F[_f].ty, (_k == "desk" || _k == "hq") ? 2 : 1);
        }
    }
    // the Great Hall (map guild_hq): fixed spots from guild.json hq_map
    var _hq = guild_hall(_G.hq);
    if (_hq == undefined) return;
    var _sp = data_get(_G.HQ, "spots", {});
    var _one = ["board", "vault", "roster", "broker"];
    for (var _o = 0; _o < array_length(_one); _o++) {
        var _p = _sp[$ _one[_o]];
        if (is_array(_p) && array_length(_p) == 2) guild__reg(_hq.id, GUILD_HQ_MAP, _one[_o], _p[0], _p[1], (_one[_o] == "broker") ? 2 : 1);
    }
    var _many = ["desk", "train"];
    for (var _m = 0; _m < array_length(_many); _m++) {
        var _list = _sp[$ _many[_m]];
        if (!is_array(_list)) continue;
        for (var _j = 0; _j < array_length(_list); _j++) guild__reg(_hq.id, GUILD_HQ_MAP, _many[_m], _list[_j][0], _list[_j][1], (_many[_m] == "desk") ? 2 : 1);
    }
}

// ---- handlers: do_fn(I, verb, actor) -> message; query fn(I, verb, out) must not allocate --------------------------------

function guild__q_open(_I, _V, _out) {
    if (!guild_open_now()) _out.reason_key = "guild.why.closed";
}

function guild__q_member(_I, _V, _out) {
    if (!guild_registered()) _out.reason_key = "guild.why.not_registered";
    else if (!guild_open_now()) _out.reason_key = "guild.why.closed";
}

function guild__i_board(_I, _V, _a) { guild_open_screen("board", _I.data.hall); return ""; }
function guild__i_desk(_I, _V, _a) { guild_open_screen("desk", _I.data.hall); return ""; }
function guild__i_vault(_I, _V, _a) { guild_open_screen("vault", _I.data.hall); return ""; }
function guild__i_train(_I, _V, _a) { guild_open_screen("training", _I.data.hall); return ""; }
function guild__i_roster(_I, _V, _a) { guild_open_screen("roster", _I.data.hall); return ""; }
function guild__i_broker(_I, _V, _a) { guild_open_screen("broker", _I.data.hall); return ""; }

function guild__i_hq(_I, _V, _a) {
    if (!guild_open_now()) return T("guild.ui.hq_closed");
    var _why = map_enter(GUILD_HQ_MAP, data_get(global.__guild.HQ, "entrance", ""));
    if (_why != "") log_warn("guild", "Great Hall: " + _why);
    return "";
}

// =====================================================================================
// Staff: Talk prompt, dialogue set, barks
// =====================================================================================

/// @function guild_staff_set(job)
/// @returns {String} The dialogue set of a staff job ("" = not staff)
function guild_staff_set(_job) { return global.__guild.sets[$ _job] ?? ""; }

function guild__on_actor_spawned(_p) {
    if (_p.map_id != WMAPS_OVERWORLD || _p.def_id != NPC_DEF) return;
    var _n = npc_get(_p.aid);                                   // presence bodies use aid = npc_id
    if (_n == undefined || _n.dead || !guild_is_staff(_n)) return;
    guild__staff_talk(_p.aid, _n);
}

/// Gives a staff body its Talk prompt (Step 38 handler "talk") and its set for barks and the name plate.
function guild__staff_talk(_aid, _n) {
    var _R = global.__guild.pres;
    var _set = guild_staff_set(_n.job);
    var _a = actor_get(_aid);
    if (_set == "" || _a == undefined) return;
    for (var _i = array_length(_R.staff) - 1; _i >= 0; _i--) if (_R.staff[_i].aid == _aid) guild__staff_forget(_i);
    var _v = actor_interact_verb("talk", "dlg.verb.talk", "talk");
    var _iid = actor_interact_register(InteractKind.NPC, _a.map_id, _a.pos_x, _a.pos_y, [_v],
        { owner: GUILD_STAFF_OWNER, data: { set: _set, aid: _aid }, follow_aid: _aid, range_px: DLG_TALK_PX });
    dlg_override_set(_aid, _set, _n.name);
    array_push(_R.staff, { aid: _aid, iid: _iid, npc: _n.npc_id });
}

function guild__staff_forget(_i) {
    var _R = global.__guild.pres;
    var _e = _R.staff[_i];
    actor_interact_unregister(_e.iid);
    dlg_override_set(_e.aid, "");
    array_delete(_R.staff, _i, 1);
}

/// @function guild_staff_present()
/// @returns {Real} Staff bodies with a Talk prompt right now
function guild_staff_present() { return array_length(global.__guild.pres.staff); }

// =====================================================================================
// The Great Hall (HQ interior map)
// =====================================================================================

function guild__on_map_entered(_p) {
    if (_p.map_id == GUILD_HQ_MAP && guild_open_now()) guild__hq_spawn();
}

function guild__on_map_leaving(_p) {
    if (_p.from == GUILD_HQ_MAP) guild__hq_despawn();
    if (global.__guild.pres.train != undefined) guild_training_end(true);
}

/// The HQ town's living staff stand at their spots (transient bodies; the town's records stay the truth).
function guild__hq_spawn() {
    var _G = global.__guild, _R = _G.pres;
    guild__hq_despawn();
    if (!world_maps_active() || world_maps_current_id() != GUILD_HQ_MAP) return;
    var _spots = data_get(_G.HQ, "staff", {});
    var _used = {};
    var _L = guild_staff_of(_G.hq);
    for (var _i = 0; _i < array_length(_L); _i++) {
        var _n = _L[_i];
        var _list = _spots[$ _n.job];
        if (!is_array(_list)) continue;
        var _k = _used[$ _n.job] ?? 0;
        if (_k >= array_length(_list)) continue;
        _used[$ _n.job] = _k + 1;
        var _a = actor_create(NPC_DEF, GUILD_HQ_MAP, (_list[_k][0] + 0.5) * TILE, (_list[_k][1] + 0.5) * TILE, { transient: true, look: npc_look(_n) });
        if (_a == undefined) continue;
        _a.blocker = true;
        if (_a.ai != undefined) _a.ai.brain = undefined;          // they stay at their posts
        stats_set_npc(_a, _n.level, npc_attributes(_n));
        actor_turn(_a, (_n.job == "guildmaster") ? ActorFacing.LEFT : ActorFacing.DOWN);
        array_push(_R.hq, _a.aid);
        guild__staff_talk(_a.aid, _n);
    }
}

function guild__hq_despawn() {
    var _R = global.__guild.pres;
    for (var _i = 0; _i < array_length(_R.hq); _i++) {
        for (var _j = array_length(_R.staff) - 1; _j >= 0; _j--) if (_R.staff[_j].aid == _R.hq[_i]) guild__staff_forget(_j);
        if (actor_get(_R.hq[_i]) != undefined) actor_destroy(_R.hq[_i]);
    }
    _R.hq = [];
}

// =====================================================================================
// Screens (Step 38's open_guild effect, interactables, console)
// =====================================================================================

/// @function guild_open_screen(screen, [hall_id])
/// @description screen: board | desk | register | turnin | card | vault | roster | broker | training | trial | talk | shop |
///              repair. During a conversation the screen waits until the talk has ended. hall "" = the hall the hero
///              stands in, else the nearest built one.
/// @returns {Bool}
function guild_open_screen(_screen, _hid = "") {
    if (!guild_ready()) return false;
    var _G = global.__guild;
    if (dlg_active() != undefined) { _G.pres.pending = { screen: _screen, hall: _hid }; return true; }
    if (_hid == "") {
        var _H = guild_hall_of_hero();
        if (_H == undefined) { var _h = actor_player_hero(); if (_h != undefined && _h.map_id == WMAPS_OVERWORLD) _H = guild_hall_nearest(_h.pos_x / TILE, _h.pos_y / TILE); }
        _hid = (_H == undefined) ? "" : _H.id;
    }
    var _why = "", _n = 0;
    switch (_screen) {
        case "board": return guild_board_open(_hid);
        case "desk": guild_ui_desk_open(_hid); return true;
        case "register": guild_ui_register_open(_hid); return true;
        case "turnin": guild_ui_turnin_open(_hid); return true;
        case "card": guild_ui_card_open(); return true;
        case "roster": guild_ui_roster_open(_hid); return true;
        case "broker": _why = guild_broker_check(_hid); if (_why == "") guild_ui_broker_open(_hid); break;
        case "vault": _why = guild_vault_check(_hid); if (_why == "") ui_inv_open(guild_vault()); break;
        case "training": _why = guild_training_check(_hid); if (_why == "") guild_ui_training_open(_hid); break;
        case "trial":
            _n = guild_trial_check().n;
            _why = guild_trial_start(_hid);
            if (_why == "") ui_toast(T("guild.ui.trial_started", { rank: global.__guild.st.trial.rank }), "good", 6);
            break;
        case "talk": guild_talk_open(); return true;
        case "shop": ui_shop_open(data_get(_G.D, "shop", "shop_guild")); return true;
        case "repair": ui_shop_repair_open(data_get(_G.D, "shop", "shop_guild")); return true;
        default: log_warn("guild", "open_guild: unknown screen '" + string(_screen) + "'"); return false;
    }
    if (_why != "") { ui_toast(guild_why_text(_why, _n), "bad", 5); return false; }
    return true;
}

/// @function guild_why_text(why, n)
/// @returns {String} The player text of a why key (guild.why.<key>, or guild.ui.<key> for the part B keys)
function guild_why_text(_why, _n) {
    var _k = "guild.why." + _why;
    if (!data_text_has(_k)) _k = "guild.ui." + _why;
    return T(_k, { n: _n, rank: _n });
}

function guild__on_dialogue_ended(_p) {
    var _R = global.__guild.pres;
    if (_R.pending == undefined) return;
    var _q = _R.pending;
    _R.pending = undefined;
    guild_open_screen(_q.screen, _q.hall);
}

/// @function guild_vault_check(hall_id)
/// @returns {String} "" or a why key: the vault is shared by every branch and the HQ (none at outposts)
function guild_vault_check(_hid) {
    if (!guild_registered()) return "not_registered";
    var _H = guild_hall(_hid);
    if (_H == undefined || !_H.built) return "no_hall";
    if (_H.type == "outpost") return "vault_outpost";
    if (!guild_open_now()) return "closed";
    return "";
}

// =====================================================================================
// Training (benefit 9): a paid dummy session, spell use-points at x0.5, max 3 a day
// =====================================================================================

/// @function guild_training_check(hall_id)
/// @returns {String} "" or a why key
function guild_training_check(_hid) {
    var _G = global.__guild, _S = _G.st;
    var _C = data_get(_G.BN, "training", {});
    if (!_S.reg) return "not_registered";
    var _H = guild_hall(_hid);
    if (_H == undefined || !_H.built || _H.type == "outpost") return "train_hall";
    if (!guild_open_now()) return "closed";
    if (_S.train_day == guild_today() && _S.train_n >= data_get(_C, "per_day", 3)) return "train_limit";
    if (_G.pres.train != undefined) return "train_limit";
    if (!econ_can_afford(data_get(_C, "price", 40))) return "train_fee";
    return "";
}

/// @function guild_training_left()
/// @returns {Real} Sessions left today
function guild_training_left() {
    var _S = global.__guild.st;
    var _per = data_get(data_get(global.__guild.BN, "training", {}), "per_day", 3);
    return (_S.train_day == guild_today()) ? max(0, _per - _S.train_n) : _per;
}

/// Where the session's dummy stands: next to the hall's first dummy (overworld) or the Great Hall's first spot.
function guild__train_spot(_H, _map) {
    if (_map == GUILD_HQ_MAP) {
        var _l = data_get(data_get(global.__guild.HQ, "spots", {}), "train", []);
        if (array_length(_l) > 0) return [_l[0][0] + 1, _l[0][1] + 1];
        return undefined;
    }
    var _F = guild_hall_furniture(_H);
    for (var _i = 0; _i < array_length(_F); _i++) if (_F[_i].piece == "training_dummy") return [_F[_i].tx + 1, _F[_i].ty + 1];
    return undefined;
}

/// @function guild_training_start(hall_id)
/// @description Pays, spawns a Step 19 training dummy at the hero's level for `seconds`, and halves the hero's spell XP
///              (stat spell_xp_mult x use_mult, source guild_training) while it runs: field rate x0.5 on the dummy.
/// @returns {String} "" or a why key
function guild_training_start(_hid) {
    var _G = global.__guild, _S = _G.st;
    var _C = data_get(_G.BN, "training", {});
    var _why = guild_training_check(_hid);
    if (_why != "") return _why;
    var _h = actor_player_hero();
    if (_h == undefined) return "no_hall";
    var _spot = guild__train_spot(guild_hall(_hid), _h.map_id);
    if (_spot == undefined) return "train_hall";
    if (!econ_spend(data_get(_C, "price", 40), "guild_training")) return "train_fee";
    if (_S.train_day != guild_today()) { _S.train_day = guild_today(); _S.train_n = 0; }
    _S.train_n += 1;
    var _secs = data_get(_C, "seconds", 120);
    var _d = actor_create("training_dummy", _h.map_id, (_spot[0] + 0.5) * TILE, (_spot[1] + 0.5) * TILE, { transient: true });
    if (_d != undefined) stats_set_level_flat(_d, stats_level(_h));
    stats_mod_add(_h, "spell_xp_mult", "mul", data_get(_C, "use_mult", 0.5), "guild_training", _secs);
    _G.pres.train = { aid: (_d == undefined) ? -1 : _d.aid, left: _secs, map: _h.map_id, hall: _hid };
    ui_toast(T("guild.ui.train_started"), "good", 6);
    guild__emit("guild_training", { hall: _hid, seconds: _secs });
    return "";
}

/// @function guild_training_end(toast)
function guild_training_end(_toast) {
    var _R = global.__guild.pres;
    if (_R.train == undefined) return;
    if (_R.train.aid >= 0 && actor_get(_R.train.aid) != undefined) actor_destroy(_R.train.aid);
    var _h = actor_player_hero();
    if (_h != undefined) stats_mod_remove(_h, "guild_training");
    _R.train = undefined;
    if (_toast) ui_toast(T("guild.ui.train_over"), "text", 4);
}

// =====================================================================================
// Information broker (benefit 9): market report, region danger, rumour digest (text)
// =====================================================================================

/// @function guild_broker_check(hall_id)
/// @returns {String} "" or a why key (branches and the HQ, members, open hours)
function guild_broker_check(_hid) {
    if (!guild_registered()) return "not_registered";
    var _H = guild_hall(_hid);
    if (_H == undefined || !_H.built) return "no_hall";
    if (_H.type == "outpost") return "train_hall";
    if (!guild_open_now()) return "closed";
    return "";
}

/// @function guild_broker_report(hall_id)
/// @description Today's report: 5 goods (rotating daily) priced in the 3 towns nearest the hall, the hall region's monster
///              band and known lairs (TODO(step-59): monster pressure), and the town's notice-board news (Step 49).
/// @returns {Struct} {market: [String], danger: [String], rumours: [String]}
function guild_broker_report(_hid) {
    var _G = global.__guild;
    var _B = data_get(_G.BN, "broker", {});
    var _out = { market: [], danger: [], rumours: [] };
    var _H = guild_hall(_hid);
    if (_H == undefined) return _out;
    // the 3 nearest towns (the hall's own first)
    var _ids = town_ids();
    var _near = [];
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _T = town_get(_ids[_i]);
        if (_T == undefined) continue;
        array_push(_near, { id: _T.id, d: point_distance(_H.tx, _H.ty, _T.plan.centre[0], _T.plan.centre[1]) });
    }
    array_sort(_near, function(_a, _b) { return (_a.d != _b.d) ? sign(_a.d - _b.d) : ((_a.id < _b.id) ? -1 : 1); });
    var _nt = min(array_length(_near), data_get(_B, "towns", 3));
    var _ng = (variable_global_exists("__ecs") && global.__ecs != undefined) ? econ_good_count() : 0;
    var _goods = min(_ng, data_get(_B, "goods", 5));
    var _off = (_ng > 0) ? (rng_hash(sim_seed(), guild_today(), 56) mod _ng) : 0;
    for (var _g = 0; _g < _goods; _g++) {
        var _gd = econ_good((_off + _g) mod _ng);
        var _line = T("guild.good." + _gd.id) + ":";
        for (var _t = 0; _t < _nt; _t++) {
            var _T2 = town_get(_near[_t].id);
            _line += "  " + string(round(econ_price(_near[_t].id, _gd.id))) + " cr " + T(_T2.name_key);
        }
        array_push(_out.market, _line);
    }
    if (array_length(_out.market) == 0) array_push(_out.market, T("guild.ui.broker_no_market"));
    // region danger
    if (world_loaded()) {
        var _rix = world_region_at(_H.tx, _H.ty);
        var _rg = world_region(_rix);
        var _Z = spawn_zones();
        var _zones = 0, _fams = [];
        if (_Z != undefined) for (var _z = 0; _z < array_length(_Z); _z++) {
            if (world_region_at(_Z[_z].x / TILE, _Z[_z].y / TILE) != _rix) continue;
            _zones += 1;
            var _c = _Z[_z].cand;
            for (var _k = 0; _k < array_length(_c); _k++) {
                var _m = data_row("monsters", _c[_k].id);
                var _fam = (_m == undefined) ? "" : data_get(_m, "family", "");
                if (_fam != "" && !array_contains(_fams, _fam)) array_push(_fams, _fam);
            }
        }
        array_sort(_fams, true);
        var _fs = "";
        for (var _f = 0; _f < array_length(_fams); _f++) _fs += ((_f > 0) ? ", " : "") + _fams[_f];
        array_push(_out.danger, T("guild.ui.broker_region", { region: T(_rg.name_key), lo: _rg.lmin, hi: _rg.lmax, zones: _zones, fams: (_fs == "") ? "-" : _fs }));
    }
    // rumour digest
    var _news = chron_news(_H.town, 5);
    for (var _r = 0; _r < array_length(_news); _r++) array_push(_out.rumours, chron_text(_news[_r]));
    if (array_length(_out.rumours) == 0) array_push(_out.rumours, T("guild.ui.broker_no_rumours"));
    return _out;
}

// =====================================================================================
// Supply table (Step 35 shop "shop_guild"): the discount as a reputation term
// =====================================================================================

/// @function guild_shop_rep(base_rep)
/// @description The guild discount min(20 %, 2 % x rank + 0.1 % x standing) expressed in Step 35 reputation points
///              (price factor 1 - per_point x rep): base + discount / per_point, clamped -100..100.
/// @returns {Real}
function guild_shop_rep(_base) {
    var _pp = max(0.000001, data_bal("economy.reputation.per_point", 0.002));
    return clamp(_base + guild_discount() / _pp, -100, 100);
}

/// @function guild_identify_free()
/// @returns {Bool} Identify is free for members from rank D (hook: Step 58 builds the identify service)
function guild_identify_free() {
    return guild_registered() && guild_rank() >= guild_rank_index(data_get(global.__guild.BN, "free_identify_from", "D"));
}

// =====================================================================================
// Trial observer (6d)
// =====================================================================================

/// @function guild_observer_for(town_id)
/// @returns {Real} npc_id of the first living instructor of the town's hall (-1 = none)
function guild_observer_for(_town) {
    var _L = guild_staff_of(_town);
    for (var _i = 0; _i < array_length(_L); _i++) if (_L[_i].job == "guild_instructor") return _L[_i].npc_id;
    return -1;
}

// =====================================================================================
// Dialogue conditions (Step 37 expression functions)
// =====================================================================================

function guild__expr_register() {
    story_expr_register("guild_registered", 0, 0, function(_a) { return guild_registered(); });
    story_expr_register("guild_open", 0, 0, function(_a) { return guild_open_now(); });
    story_expr_register("guild_rank", 0, 0, function(_a) { return guild_registered() ? guild_rank_id(guild_rank()) : ""; });
    story_expr_register("guild_trial_ready", 0, 0, function(_a) { return guild_ready() && guild_trial_check().why == ""; });
    story_expr_register("guild_talk_due", 0, 0, function(_a) { return guild_ready() && global.__guild.st.talk_due; });
    story_expr_register("guild_expelled", 0, 0, function(_a) { return guild_ready() && global.__guild.st.expelled; });
    story_expr_register("guild_can_register", 0, 0, function(_a) {
        if (!guild_ready()) return false;
        var _H = guild_hall_of_hero();
        var _w = guild_register_check(data_get(global.__guild.RG, "default_alias", "mage"), (_H == undefined) ? "" : _H.id).why;
        return _w == "" || _w == "fee" || _w == "reinstate";             // the form names the fee
    });
    story_expr_register("guild_ready_n", 0, 0, function(_a) { return guild_ready() ? array_length(guild_ready_postings()) : 0; });
    story_expr_register("guild_hall_type", 0, 0, function(_a) { var _H = guild_ready() ? guild_hall_of_hero() : undefined; return (_H == undefined) ? "" : _H.type; });
}
