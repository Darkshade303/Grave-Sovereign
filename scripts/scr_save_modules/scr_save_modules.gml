// scr_save_modules (IDE folder Save) — save modules for state that existed before Step 06, plus the stubs later
// steps fill in. Owner: Step 06. Template for new modules: docs/systems/save.md ("Module template").
//
// Load order (save_register `order`): core_sched 0, core_rng 1, core_ids 2, clock 10, flags 20, world_delta 30,
// game systems 100+, dev test_state 900. core_sched loads first so modules that keep timers can re-arm them in
// their own load_fn.

/// @function save_register_core()
/// @description Registers core_sched, core_rng, core_ids and the stubs clock, flags, world_delta. Called by save_init.
function save_register_core() {
    save_register("core_sched", 1, save__core_sched_save, save__core_sched_load, undefined, 0);
    save_register("core_rng", 1, save__core_rng_save, save__core_rng_load, undefined, 1);
    save_register("core_ids", 1, save__core_ids_save, save__core_ids_load, undefined, 2);
    save_register("clock", 1, save__clock_save, save__clock_load, undefined, 10);
    save_register("flags", 1, save__flags_save, save__flags_load, undefined, 20);
    save_register("world_delta", 1, save__world_delta_save, save__world_delta_load, undefined, 30);
}

// ------------------------------------------------------------------------------------- core_sched
// Timers + jobs of global.sched (transient owners such as the art loader are excluded and kept, see scr_core_sched).
// Absent / new game: game timers and jobs cleared, game clock 0; real clock unchanged.

function save__core_sched_save() {
    return sched_export();
}

function save__core_sched_load(_d, _bufs) {
    if (_d == undefined) {
        sched_import({ real_now: sched_now(SchedClock.REAL), game_now: 0, next_tid: 1, next_jid: 1, timers: [], jobs: [] });
        return;
    }
    var _dropped = sched_import(_d);
    if (_dropped < 0) throw ("core_sched: malformed data");
    if (_dropped > 0) log_warn("save", "core_sched: " + string(_dropped) + " timers/jobs dropped (callable not registered)");
}

// ------------------------------------------------------------------------------------- core_rng
// All named streams + master seed. Absent / new game: every stream re-seeded from the session's world_seed.
// A stream missing from the file (added by a later build) is re-seeded with a WARN, not an error.

function save__core_rng_save() {
    return rng_export_all();
}

function save__core_rng_load(_d, _bufs) {
    if (_d == undefined) {
        rng_seed_all(save_session().world_seed);
        return;
    }
    if (!is_struct(_d) || !is_numeric(_d[$ "master_seed"]) || !is_struct(_d[$ "streams"])) throw ("core_rng: malformed data");
    rng_import_all(_d);
}

// ------------------------------------------------------------------------------------- core_ids
// global.idgen. Never moves backwards (util_idgen_import), so ids are never reused after a load. Absent: unchanged.

function save__core_ids_save() {
    return util_idgen_export(global.idgen);
}

function save__core_ids_load(_d, _bufs) {
    if (_d == undefined) return;
    if (!util_idgen_import(global.idgen, _d)) throw ("core_ids: malformed data");
}

// ------------------------------------------------------------------------------------- stubs (version 1, empty)

/// Step 12: game clock {total, frac, scale_override} (scr_clock; docs/systems/time_weather.md). The old empty stub
/// shape ({}) loads as the start date with a WARN. undefined (new game / absent) = the start date.
function save__clock_save() { return clock_export(); }
function save__clock_load(_d, _bufs) { clock_import(_d); }

/// TODO(step-38): story/dialogue flags.
function save__flags_save() { return {}; }
function save__flags_load(_d, _bufs) { }

/// Step 08: `world_delta.tiles` = the map delta journal (map_delta_write: u32 count + 7-byte records u8 layer,
/// u16 x, u16 y, u16 value), with the terrain / object name tables in the JSON so ids can be remapped by name.
/// `buildings` (Step 09) = structure placements (bld_save_buildings: def, uid, position, mirror, state + the "under"
/// tile ids, remapped by the same name tables); `nodes` stays a u32 0 stub: TODO(step-66) resource nodes.
/// Absent / new game: journal cleared, no structures. Load fills the journal and hands the structures to bld; the world
/// (scr_world_maps fix-up of the `maps` module, Step 11) then re-attaches the overworld, whose chunks re-apply their
/// deltas as they stream in. While a small map is active the overworld's journal / structures are stashed: the save
/// writes the stash (map_journal_save_source, bld_set_save_source), never the small map's edits.
function save__world_delta_save() {
    var _names = map_delta_names();
    var _t = map_delta_write(map_journal_save_source());
    var _b = save__buf_create(4, buffer_fixed);
    var _bl = bld_save_buildings();
    var _count = 0;
    var _nb = 0;
    try {
        _count = buffer_peek(_t, 0, buffer_u32);
        _nb = buffer_peek(_bl, 4, buffer_u32);
        save_attach_buffer("tiles", _t);
        save_attach_buffer("buildings", _bl, buffer_tell(_bl));
        buffer_poke(_b, 0, buffer_u32, 0);
        save_attach_buffer("nodes", _b);
    } finally {
        map_delta_free(_t);
        save__buf_free(_bl);
        save__buf_free(_b);
    }
    return { sections: ["tiles", "buildings", "nodes"], format: 1, tiles: _count, buildings: _nb,
             terrain_names: _names.terrain, object_names: _names.objects };
}

function save__world_delta_load(_d, _bufs) {
    if (_d == undefined) { map_journal_clear(); bld_load_buildings(undefined, undefined, undefined); return; }
    var _names = ["tiles", "buildings", "nodes"];
    for (var _i = 0; _i < 3; _i++) {
        var _b = _bufs[$ _names[_i]];
        if (_b == undefined || buffer_get_size(_b) < 4) log_warn("save", "world_delta: section '" + _names[_i] + "' missing or short");
    }
    var _tb = _bufs[$ "tiles"];
    var _tn = data_get(_d, "terrain_names", undefined);
    var _on = data_get(_d, "object_names", undefined);
    var _nb = bld_load_buildings(_bufs[$ "buildings"], _tn, _on);
    if (_nb < 0) log_warn("save", "world_delta: buildings section unreadable - no structures restored");
    if (_tb == undefined) { map_journal_clear(); return; }
    var _r = map_delta_read(_tb, _tn, _on);
    if (_r.dropped > 0) log_warn("save", "world_delta: " + string(_r.dropped) + " tile deltas dropped (unknown terrain / object names)");
}
