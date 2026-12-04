// scr_save_selftests (IDE folder Save) — Step 06 selftests. Run: `selftest save`.
// Files go to game_save_id + "saves/selftest/" (emptied before and after each test); player slots are never touched.
// Fixtures (fake v0, golden v1 layout) are built inline by an independent raw writer (selftest__save_raw), so no
// fixture files are needed in tools/fixtures/ or Included Files.

#macro SAVE_ST_DIR "saves/selftest/"

/// @function selftest_register_save()
/// @description Registers the Step 06 selftests (called from obj_game's DEBUG block).
function selftest_register_save() {
    selftest_register("save.round_trip", selftest_save_round_trip);
    selftest_register("save.corruption", selftest_save_corruption);
    selftest_register("save.backup_fallback", selftest_save_backup_fallback);
    selftest_register("save.interrupt_stages", selftest_save_interrupt_stages);
    selftest_register("save.corrupt_primary_interrupted", selftest_save_corrupt_primary_interrupted);
    selftest_register("save.migrate_v0", selftest_save_migrate_v0);
    selftest_register("save.newer_refused", selftest_save_newer_refused);
    selftest_register("save.unknown_passthrough", selftest_save_unknown_passthrough);
    selftest_register("save.order_deps", selftest_save_order_deps);
    selftest_register("save.rng_continuity", selftest_save_rng_continuity);
    selftest_register("save.phase_failures", selftest_save_phase_failures);
    selftest_register("save.format_golden", selftest_save_format_golden);
    selftest_register("save.header_read", selftest_save_header_read);
    selftest_register("save.world_seed", selftest_save_world_seed);
    selftest_register("save.header_build", selftest_save_header_build);
    selftest_register("save.leaks", selftest_save_leaks);
}

// ------------------------------------------------------------------------------------- fixtures

function selftest__save_dir() {
    return game_save_id + SAVE_ST_DIR;
}

/// Deletes every file in the selftest folder (creates it if missing).
function selftest__save_clean() {
    var _dir = selftest__save_dir();
    if (!directory_exists(_dir)) { directory_create(_dir); return; }
    var _list = [];
    var _f = file_find_first(_dir + "*", 0);
    while (_f != "") { array_push(_list, _f); _f = file_find_next(); }
    file_find_close();
    for (var _i = 0; _i < array_length(_list); _i++) file_delete(_dir + _list[_i]);
}

/// Resets the dummy module state and the folder.
function selftest__save_begin() {
    // keep the stash of an earlier begin that had no end (stashing twice would lose the live structures)
    var _bld = (variable_global_exists("__save_st") && is_struct(global.__save_st) && global.__save_st[$ "bld"] != undefined)
        ? global.__save_st.bld : selftest__bld_stash();
    global.__save_st = {
        alpha: { n: 0, s: "", arr: [] },
        beta: { v: 0, sum: -1, size: -1 },
        throw_load: false,
        throw_migrate: false,
        bld: _bld                       // Step 09: a world_delta load replaces the live structures
    };
    selftest__save_clean();
}

function selftest__save_end() {
    if (variable_global_exists("__save_st") && is_struct(global.__save_st) && global.__save_st[$ "bld"] != undefined) {
        selftest__bld_unstash(global.__save_st.bld);
        global.__save_st.bld = undefined;
    }
    selftest__save_clean();
    log_set_expected(false);
}

/// Dummy registry: alpha v1 (JSON, order 10), beta v2 (JSON + 256-byte binary "blob", order 20, after alpha).
function selftest__save_reg(_with_beta) {
    var _reg = save__reg_create();
    save__reg_add(_reg, "alpha", 1, selftest__st_alpha_save, selftest__st_alpha_load, selftest__st_alpha_migrate, 10, []);
    if (_with_beta) save__reg_add(_reg, "beta", 2, selftest__st_beta_save, selftest__st_beta_load, selftest__st_beta_migrate, 20, ["alpha"]);
    return _reg;
}

function selftest__st_alpha_save() {
    var _A = global.__save_st.alpha;
    return { n: _A.n, s: _A.s, arr: util_deep_copy(_A.arr) };
}

function selftest__st_alpha_load(_d, _bufs) {
    if (global.__save_st.throw_load) throw ("alpha: simulated load error");
    var _A = global.__save_st.alpha;
    if (_d == undefined) { _A.n = 0; _A.s = ""; _A.arr = []; return; }
    _A.n = _d.n;
    _A.s = _d.s;
    _A.arr = _d.arr;
}

function selftest__st_alpha_migrate(_d, _from, _bufs) {
    if (global.__save_st.throw_migrate) throw ("alpha: simulated migration error");
    if (_from == 0) {
        _d.n = _d[$ "count"] ?? 0;
        if (variable_struct_exists(_d, "count")) variable_struct_remove(_d, "count");
    }
    return _d;
}

function selftest__st_beta_save() {
    var _b = save__buf_create(256, buffer_fixed);
    for (var _i = 0; _i < 256; _i++) buffer_poke(_b, _i, buffer_u8, _i);
    save_attach_buffer("blob", _b);
    save__buf_free(_b);
    return { v: global.__save_st.beta.v };
}

function selftest__st_beta_load(_d, _bufs) {
    var _B = global.__save_st.beta;
    if (_d == undefined) { _B.v = 0; _B.sum = -1; _B.size = -1; return; }
    _B.v = _d.v;
    var _b = _bufs[$ "blob"];
    _B.size = (_b == undefined) ? -1 : buffer_get_size(_b);
    _B.sum = 0;
    for (var _i = 0; _i < _B.size; _i++) _B.sum += buffer_peek(_b, _i, buffer_u8);
}

function selftest__st_beta_migrate(_d, _from, _bufs) {
    return _d;
}

/// A fixed header (timestamps constant so encodes are reproducible).
function selftest__save_header() {
    return { save_version: SAVE_VERSION, game_version: "selftest", slot: "t", timestamp: 1, timestamp_s: 1,
        timestamp_iso: "2026-01-01T00:00:00", playtime_s: 12, level: 1, location: "test", difficulty: "normal",
        mode: "normal", world_seed: 777, terrain_id: "none", module_versions: {} };
}

/// Encodes reg (+ unknown) and writes it atomically to <selftest dir>/<name>.*
/// @returns {Struct} write result {ok, stage, reason, note}
function selftest__save_write(_reg, _name, _unknown = [], _crash = 0) {
    var _enc = save__encode(_reg, selftest__save_header(), _unknown);
    var _w = save__write_atomic(selftest__save_dir() + _name, _enc.buf, _enc.size, _crash);
    save__buf_free(_enc.buf);
    return _w;
}

/// pick -> decode -> apply (no session). Keeps p.unknown alive only if _keep_unknown (caller frees).
/// @returns {Struct} {ok, code, which, err, p}
function selftest__save_load(_reg, _name, _keep_unknown = false) {
    var _pk = save__pick(selftest__save_dir() + _name, _reg, true);
    if (!_pk.ok) return { ok: false, code: _pk.code, which: _pk.which, err: _pk.reason, p: undefined };
    var _p = save__decode(_pk.res, _reg);
    _pk.res.buf = save__buf_free(_pk.res.buf);
    if (!_p.ok) return { ok: false, code: "decode", which: _pk.which, err: _p.err, p: _p };
    var _err = "";
    try { save__apply(_p, _reg, false); } catch (_ex) { _err = log_exception_text(_ex); }
    var _unk = _p.unknown;
    if (_keep_unknown) _p.unknown = [];
    save__decode_free(_p);
    _p.unknown = _keep_unknown ? _unk : [];
    return { ok: _err == "", code: (_err == "") ? "ok" : "apply", which: _pk.which, err: _err, p: _p };
}

/// Independent raw writer (does not call save__encode): sections [{name, module, kind, text}] (kind json/bin,
/// text = the raw bytes as a string). Pins the documented byte layout.
/// @returns {Struct} {buf, size} (caller frees buf)
function selftest__save_raw(_header, _fmt, _secs) {
    var _cb = [];
    var _toc = [];
    var _off = 0;
    for (var _i = 0; _i < array_length(_secs); _i++) {
        var _s = _secs[_i];
        var _len = string_byte_length(_s.text);
        var _raw = save__buf_create(_len, buffer_fixed);
        buffer_write(_raw, buffer_text, _s.text);
        var _c = save__buf_track(buffer_compress(_raw, 0, _len));
        save__buf_free(_raw);
        var _cl = buffer_get_size(_c);
        array_push(_cb, _c);
        array_push(_toc, { name: _s.name, module: _s.module, kind: _s.kind, offset: _off, length: _cl,
            raw_length: _len, crc: buffer_crc32(_c, 0, _cl) & 4294967295 });
        _off += _cl;
    }
    var _tj = json_stringify(_toc);
    var _tl = string_byte_length(_tj);
    var _hj = json_stringify(_header);
    var _hl = string_byte_length(_hj);
    var _size = 4 + 2 + 4 + _hl + 4 + (4 + _tl + _off) + 4;
    var _b = save__buf_create(_size, buffer_fixed);
    buffer_poke(_b, 0, buffer_u8, ord("N"));
    buffer_poke(_b, 1, buffer_u8, ord("M"));
    buffer_poke(_b, 2, buffer_u8, ord("S"));
    buffer_poke(_b, 3, buffer_u8, ord("V"));
    buffer_poke(_b, 4, buffer_u16, _fmt);
    buffer_poke(_b, 6, buffer_u32, _hl);
    buffer_seek(_b, buffer_seek_start, 10);
    buffer_write(_b, buffer_text, _hj);
    buffer_poke(_b, 10 + _hl, buffer_u32, 4 + _tl + _off);
    buffer_poke(_b, 14 + _hl, buffer_u32, _tl);
    buffer_seek(_b, buffer_seek_start, 18 + _hl);
    buffer_write(_b, buffer_text, _tj);
    var _pos = 18 + _hl + _tl;
    for (var _j = 0; _j < array_length(_cb); _j++) {
        var _n = buffer_get_size(_cb[_j]);
        buffer_copy(_cb[_j], 0, _n, _b, _pos);
        _pos += _n;
        save__buf_free(_cb[_j]);
    }
    buffer_poke(_b, _size - 4, buffer_u32, buffer_crc32(_b, 0, _size - 4) & 4294967295);
    return { buf: _b, size: _size };
}

/// Writes bytes to <selftest dir>/<file> and frees the buffer.
function selftest__save_put(_raw, _file) {
    buffer_save_ext(_raw.buf, selftest__save_dir() + _file, 0, _raw.size);
    save__buf_free(_raw.buf);
}

/// Copy of a file with one byte XOR-ed (optionally re-signed with a fresh file checksum) or truncated to _len.
function selftest__save_variant(_src_path, _dst_file, _off, _xor, _fix_crc, _len = -1) {
    var _b = save__buf_track(buffer_load(_src_path));
    var _size = buffer_get_size(_b);
    if (_off >= 0) buffer_poke(_b, _off, buffer_u8, buffer_peek(_b, _off, buffer_u8) ^ _xor);
    if (_fix_crc) buffer_poke(_b, _size - 4, buffer_u32, save__crc(_b, 0, _size - 4));
    buffer_save_ext(_b, selftest__save_dir() + _dst_file, 0, (_len < 0) ? _size : _len);
    save__buf_free(_b);
}

/// Integer CRC of a whole file (to prove a file was not modified).
function selftest__save_file_crc(_path) {
    var _b = save__buf_track(buffer_load(_path));
    var _c = save__crc(_b, 0, buffer_get_size(_b));
    save__buf_free(_b);
    return _c;
}

// ------------------------------------------------------------------------------------- tests

function selftest_save_round_trip() {
    selftest__save_begin();
    try {
        var _reg = selftest__save_reg(true);
        var _A = global.__save_st.alpha;
        _A.n = 42; _A.s = "héllo \"grave\""; _A.arr = [1, 2, [3, "x"]];
        global.__save_st.beta.v = 7;
        var _w = selftest__save_write(_reg, "rt");
        assert_true(_w.ok, "write ok: " + _w.reason);
        assert_eq(_w.stage, 5, "all 5 stages ran");
        assert_true(file_exists(selftest__save_dir() + "rt.sav") && !file_exists(selftest__save_dir() + "rt.tmp"), "rt.sav written, no .tmp left");
        _A.n = 0; _A.s = ""; _A.arr = []; global.__save_st.beta.v = 0;
        var _l = selftest__save_load(_reg, "rt");
        assert_true(_l.ok, "load ok: " + _l.err);
        assert_eq(_l.which, ".sav", "loaded the primary");
        assert_eq(_A.n, 42, "alpha.n");
        assert_eq(_A.s, "héllo \"grave\"", "alpha.s (UTF-8 + quotes)");
        assert_eq(_A.arr[2][1], "x", "nested array");
        assert_eq(global.__save_st.beta.v, 7, "beta.v");
        assert_eq(global.__save_st.beta.size, 256, "binary section size");
        assert_eq(global.__save_st.beta.sum, 32640, "binary section bytes");
    } catch (_ex) { selftest__save_end(); throw _ex; }
    selftest__save_end();
    return true;
}

function selftest_save_corruption() {
    selftest__save_begin();
    try {
        var _reg = selftest__save_reg(true);
        global.__save_st.alpha.n = 5;
        assert_true(selftest__save_write(_reg, "c").ok, "write good file");
        var _dir = selftest__save_dir();
        var _src = _dir + "c.sav";
        var _good = save__check_file(_src, _reg, false);
        assert_true(_good.ok, "good file verifies");
        var _size = _good.size;
        selftest__save_variant(_src, "hdr.sav", 12, 0x20, false);                // header byte
        selftest__save_variant(_src, "pay.sav", _size - 10, 0x01, false);       // payload byte
        selftest__save_variant(_src, "sum.sav", _size - 1, 0x80, false);        // checksum byte
        selftest__save_variant(_src, "trunc.sav", -1, 0, false, _size - 7);     // truncated
        selftest__save_variant(_src, "tiny.sav", -1, 0, false, 3);              // 3 bytes
        selftest__save_variant(_src, "magic.sav", 0, 0x01, true);               // bad magic, valid checksum
        // a damaged section with a re-signed file checksum: only the section CRC can catch it
        var _rb = save__buf_track(buffer_load(_src));
        var _vr = save__verify_buf(_rb);
        save__buf_free(_rb);
        selftest__save_variant(_src, "sect.sav", _vr.sec_base + _vr.toc[0].offset, 0x55, true);
        var _cases = [["hdr.sav", "checksum"], ["pay.sav", "checksum"], ["sum.sav", "checksum"],
            ["trunc.sav", "length mismatch"], ["tiny.sav", "too short"], ["magic.sav", "bad magic"], ["sect.sav", "section"]];
        for (var _i = 0; _i < array_length(_cases); _i++) {
            var _r = save__check_file(_dir + _cases[_i][0], _reg, false);
            assert_eq(_r.code, "corrupt", _cases[_i][0] + " is corrupt");
            assert_true(string_pos(_cases[_i][1], _r.reason) > 0, _cases[_i][0] + " reason '" + _r.reason + "' mentions " + _cases[_i][1]);
        }
        assert_true(string_pos(_vr.toc[0].name, save__check_file(_dir + "sect.sav", _reg, false).reason) > 0, "damaged section is named");
    } catch (_ex) { selftest__save_end(); throw _ex; }
    selftest__save_end();
    return true;
}

function selftest_save_backup_fallback() {
    selftest__save_begin();
    try {
        var _reg = selftest__save_reg(false);
        var _dir = selftest__save_dir();
        global.__save_st.alpha.n = 1;
        assert_true(selftest__save_write(_reg, "bk").ok, "first save");
        global.__save_st.alpha.n = 2;
        assert_true(selftest__save_write(_reg, "bk").ok, "second save");
        assert_true(file_exists(_dir + "bk.bak"), ".bak exists after two saves");
        selftest__save_variant(_dir + "bk.sav", "bk.sav", 20, 0xFF, false);       // corrupt the primary in place
        var _l = selftest__save_load(_reg, "bk");
        assert_true(_l.ok, "loads from backup: " + _l.err);
        assert_eq(_l.which, ".bak", "used .bak");
        assert_eq(global.__save_st.alpha.n, 1, "backup content");
        selftest__save_variant(_dir + "bk.bak", "bk.bak", 20, 0xFF, false);
        global.__save_st.alpha.n = 99;
        var _l2 = selftest__save_load(_reg, "bk");
        assert_eq(_l2.code, "corrupt", "both bad -> corrupted");
        assert_eq(global.__save_st.alpha.n, 99, "game state untouched");
        assert_true(file_exists(_dir + "bk.sav") && file_exists(_dir + "bk.bak"), "nothing deleted");
    } catch (_ex) { selftest__save_end(); throw _ex; }
    selftest__save_end();
    return true;
}

function selftest_save_interrupt_stages() {
    selftest__save_begin();
    try {
        var _reg = selftest__save_reg(false);
        var _dir = selftest__save_dir();
        for (var _st = 1; _st <= 4; _st++) {
            selftest__save_clean();
            global.__save_st.alpha.n = 1;
            selftest__save_write(_reg, "is");
            global.__save_st.alpha.n = 2;
            selftest__save_write(_reg, "is");
            global.__save_st.alpha.n = 3;
            var _w = selftest__save_write(_reg, "is", [], _st);
            assert_true(!_w.ok && _w.stage == _st, "stage " + string(_st) + ": stopped (" + _w.reason + ")");
            assert_true(string_pos("simulated crash", _w.reason) == 1, "stage " + string(_st) + ": simulated crash message");
            global.__save_st.alpha.n = 0;
            var _l = selftest__save_load(_reg, "is");
            assert_true(_l.ok, "stage " + string(_st) + ": still loads: " + _l.err);
            if (_st < 4) {
                assert_eq(global.__save_st.alpha.n, 2, "stage " + string(_st) + ": previous good save");
                assert_eq(_l.which, ".sav", "stage " + string(_st) + ": from .sav");
            } else {
                assert_eq(global.__save_st.alpha.n, 3, "stage 4: the verified interrupted save");
                assert_eq(_l.which, ".tmp", "stage 4: from .tmp");
            }
            global.__save_st.alpha.n = 4;
            var _w2 = selftest__save_write(_reg, "is");
            assert_true(_w2.ok, "stage " + string(_st) + ": the next save succeeds: " + _w2.reason);
            global.__save_st.alpha.n = 0;
            selftest__save_load(_reg, "is");
            assert_eq(global.__save_st.alpha.n, 4, "stage " + string(_st) + ": newest save loads");
            assert_true(save__check_file(_dir + "is.bak", undefined, false).ok, "stage " + string(_st) + ": .bak verifies");
            assert_true(!file_exists(_dir + "is.tmp"), "stage " + string(_st) + ": no .tmp left");
        }
    } catch (_ex) { selftest__save_end(); throw _ex; }
    selftest__save_end();
    return true;
}

/// Failure-matrix row: corrupt primary + valid backup, then a save interrupted after the temp file verified
/// (stage 2) or after the corrupt primary was moved aside (stage 3): must recover from .tmp, .bak kept.
function selftest_save_corrupt_primary_interrupted() {
    selftest__save_begin();
    log_set_expected(true);   // "was corrupt" WARN lines
    try {
        var _reg = selftest__save_reg(false);
        var _dir = selftest__save_dir();
        for (var _st = 2; _st <= 3; _st++) {
            selftest__save_clean();
            global.__save_st.alpha.n = 1;
            selftest__save_write(_reg, "cp");
            global.__save_st.alpha.n = 2;
            selftest__save_write(_reg, "cp");
            selftest__save_variant(_dir + "cp.sav", "cp.sav", 20, 0xFF, false);
            global.__save_st.alpha.n = 3;
            var _w = selftest__save_write(_reg, "cp", [], _st);
            assert_true(!_w.ok, "stage " + string(_st) + ": interrupted");
            assert_true(save__check_file(_dir + "cp.bak", undefined, false).ok, "stage " + string(_st) + ": .bak untouched and valid");
            global.__save_st.alpha.n = 0;
            var _l = selftest__save_load(_reg, "cp");
            assert_true(_l.ok && _l.which == ".tmp", "stage " + string(_st) + ": recovers from .tmp (" + _l.which + ")");
            assert_eq(global.__save_st.alpha.n, 3, "stage " + string(_st) + ": newest data");
            global.__save_st.alpha.n = 4;
            assert_true(selftest__save_write(_reg, "cp").ok, "stage " + string(_st) + ": next save ok");
            global.__save_st.alpha.n = 0;
            selftest__save_load(_reg, "cp");
            assert_eq(global.__save_st.alpha.n, 4, "stage " + string(_st) + ": loads the new save");
            assert_true(save__check_file(_dir + "cp.bak", undefined, false).ok, "stage " + string(_st) + ": a valid .bak exists");
        }
        assert_true(file_exists(_dir + "cp.corrupt"), "corrupt primary kept as .corrupt");
    } catch (_ex) { selftest__save_end(); throw _ex; }
    selftest__save_end();
    return true;
}

function selftest_save_migrate_v0() {
    selftest__save_begin();
    try {
        var _reg = selftest__save_reg(false);
        var _h0 = { save_version: 0, slot: "t", world_seed: 5, playtime_s: 3, module_versions: { alpha: 0 } };
        selftest__save_put(selftest__save_raw(_h0, SAVE_FORMAT, [
            { name: "alpha", module: "alpha", kind: "json", text: "{\"count\":5,\"s\":\"old\",\"arr\":[]}" }]), "v0.sav");
        var _pk = save__pick(selftest__save_dir() + "v0", _reg, true);
        assert_true(_pk.ok, "v0 file verifies: " + _pk.reason);
        var _p = save__decode(_pk.res, _reg);
        _pk.res.buf = save__buf_free(_pk.res.buf);
        assert_true(_p.ok, "decode ok: " + _p.err);
        assert_eq(_p.header.save_version, SAVE_VERSION, "header migrated to SAVE_VERSION");
        assert_eq(_p.header.terrain_id, "none", "global v0->v1 added terrain_id");
        assert_eq(_p.header.mode, "normal", "global v0->v1 added mode");
        assert_eq(_p.by_name.alpha.version, 1, "module migrated to v1");
        assert_eq(_p.by_name.alpha.data.n, 5, "count -> n");
        assert_true(!variable_struct_exists(_p.by_name.alpha.data, "count"), "old field removed");
        save__apply(_p, _reg, false);
        save__decode_free(_p);
        assert_eq(global.__save_st.alpha.n, 5, "applied");
        assert_eq(global.__save_st.alpha.s, "old", "other fields kept");
    } catch (_ex) { selftest__save_end(); throw _ex; }
    selftest__save_end();
    return true;
}

function selftest_save_newer_refused() {
    selftest__save_begin();
    try {
        var _reg = selftest__save_reg(false);
        var _dir = selftest__save_dir();
        var _sec = [{ name: "alpha", module: "alpha", kind: "json", text: "{\"n\":1,\"s\":\"\",\"arr\":[]}" }];
        // global version
        selftest__save_put(selftest__save_raw({ save_version: SAVE_VERSION + 6, module_versions: { alpha: 1 } }, SAVE_FORMAT, _sec), "nv.sav");
        var _c0 = selftest__save_file_crc(_dir + "nv.sav");
        var _l = selftest__save_load(_reg, "nv");
        assert_eq(_l.code, "newer", "newer save version refused");
        assert_eq(_l.err, "Saved with a newer version (save v" + string(SAVE_VERSION + 6) + ", this build knows v" + string(SAVE_VERSION) + ")", "exact message");
        assert_eq(selftest__save_file_crc(_dir + "nv.sav"), _c0, "file unchanged");
        // module version
        selftest__save_put(selftest__save_raw({ save_version: SAVE_VERSION, module_versions: { alpha: 9 } }, SAVE_FORMAT, _sec), "nm.sav");
        var _l2 = selftest__save_load(_reg, "nm");
        assert_eq(_l2.code, "newer", "newer module version refused");
        assert_true(string_pos("module alpha v9, this build knows v1", _l2.err) > 0, "module message: " + _l2.err);
        // container format
        selftest__save_put(selftest__save_raw({ save_version: SAVE_VERSION, module_versions: { alpha: 1 } }, SAVE_FORMAT + 1, _sec), "nf.sav");
        var _l3 = selftest__save_load(_reg, "nf");
        assert_eq(_l3.code, "newer", "newer container format refused");
        assert_true(string_pos("file format v" + string(SAVE_FORMAT + 1), _l3.err) > 0, "format message: " + _l3.err);
        // a newer .sav never falls back to an older .bak
        global.__save_st.alpha.n = 1;
        selftest__save_write(_reg, "nb");
        selftest__save_write(_reg, "nb");
        selftest__save_put(selftest__save_raw({ save_version: SAVE_VERSION + 6, module_versions: { alpha: 1 } }, SAVE_FORMAT, _sec), "nb.sav");
        assert_eq(selftest__save_load(_reg, "nb").code, "newer", "no silent fallback to .bak");
    } catch (_ex) { selftest__save_end(); throw _ex; }
    selftest__save_end();
    return true;
}

function selftest_save_unknown_passthrough() {
    selftest__save_begin();
    log_set_expected(true);   // "unknown to this build" WARN
    try {
        var _full = selftest__save_reg(true);
        var _alpha_only = selftest__save_reg(false);
        global.__save_st.alpha.n = 3;
        global.__save_st.beta.v = 9;
        assert_true(selftest__save_write(_full, "u1").ok, "write with beta");
        var _l = selftest__save_load(_alpha_only, "u1", true);
        assert_true(_l.ok, "loads without beta: " + _l.err);
        var _unk = _l.p.unknown;
        assert_eq(array_length(_unk), 2, "beta json + beta.blob kept");
        assert_eq(_unk[0].version, 2, "unknown module version kept");
        var _w = selftest__save_write(_alpha_only, "u2", _unk);
        save__unknown_free(_unk);
        assert_true(_w.ok, "write back with pass-through");
        global.__save_st.beta.v = 0;
        var _l2 = selftest__save_load(_full, "u2");
        assert_true(_l2.ok, "loads with beta again: " + _l2.err);
        assert_eq(global.__save_st.beta.v, 9, "beta data survived");
        assert_eq(global.__save_st.beta.sum, 32640, "beta binary survived");
    } catch (_ex) { selftest__save_end(); throw _ex; }
    selftest__save_end();
    return true;
}

function selftest_save_order_deps() {
    var _nop_s = function() { return {}; };
    var _nop_l = function(_d, _b) { };
    var _reg = save__reg_create();
    save__reg_add(_reg, "m_e", 1, _nop_s, _nop_l, undefined, 5, []);
    save__reg_add(_reg, "m_c", 1, _nop_s, _nop_l, undefined, 0, ["m_d"]);
    save__reg_add(_reg, "m_d", 1, _nop_s, _nop_l, undefined, 5, []);
    var _o = save__reg_order(_reg);
    assert_true(_o != undefined, "valid order");
    var _names = [];
    for (var _i = 0; _i < array_length(_o); _i++) array_push(_names, _o[_i].name);
    assert_eq(util_str_join(_names, ","), "m_d,m_c,m_e", "order then after, ties by name");
    log_set_expected(true);
    var _cyc = save__reg_create();
    save__reg_add(_cyc, "x", 1, _nop_s, _nop_l, undefined, 0, ["y"]);
    save__reg_add(_cyc, "y", 1, _nop_s, _nop_l, undefined, 0, ["x"]);
    assert_true(save__reg_order(_cyc) == undefined, "cycle rejected");
    assert_true(string_pos("cycle", _cyc.order_err) > 0, "cycle reported: " + _cyc.order_err);
    var _mis = save__reg_create();
    save__reg_add(_mis, "z", 1, _nop_s, _nop_l, undefined, 0, ["nope"]);
    assert_true(save__reg_order(_mis) == undefined, "missing dependency rejected");
    assert_true(string_pos("'nope', which is not registered", _mis.order_err) > 0, "missing reported: " + _mis.order_err);
    var _thrown = false;
    try { save__encode(_mis, selftest__save_header(), []); } catch (_ex) { _thrown = true; }
    assert_true(_thrown, "encode refuses an invalid order");
    log_set_expected(false);
    return true;
}

function selftest_save_rng_continuity() {
    selftest__save_begin();
    var _snap = rng_export_all();
    try {
        var _reg = save__reg_create();
        save__reg_add(_reg, "core_rng", 1, save__core_rng_save, save__core_rng_load, undefined, 1, []);
        assert_true(selftest__save_write(_reg, "rng").ok, "write rng");
        var _a = [];
        var _b = [];
        for (var _i = 0; _i < 5; _i++) array_push(_a, rng_next(global.rng.world));
        rng_next(global.rng.loot);
        rng_gauss(global.rng.combat, 0, 1);    // leaves a cached gaussian in the saved-after state
        var _l = selftest__save_load(_reg, "rng");
        assert_true(_l.ok, "load rng: " + _l.err);
        for (var _j = 0; _j < 5; _j++) array_push(_b, rng_next(global.rng.world));
        for (var _k = 0; _k < 5; _k++) assert_eq(_b[_k], _a[_k], "draw " + string(_k) + " identical after load");
    } catch (_ex) { rng_import_all(_snap); selftest__save_end(); throw _ex; }
    rng_import_all(_snap);
    selftest__save_end();
    return true;
}

function selftest_save_phase_failures() {
    selftest__save_begin();
    try {
        var _reg = selftest__save_reg(false);
        selftest__save_put(selftest__save_raw({ save_version: SAVE_VERSION, module_versions: { alpha: 0 } }, SAVE_FORMAT,
            [{ name: "alpha", module: "alpha", kind: "json", text: "{\"count\":8,\"s\":\"\",\"arr\":[]}" }]), "pf.sav");
        global.__save_st.alpha.n = 1;
        global.__save_st.throw_migrate = true;
        var _alive = dev_count_alive(DevRes.BUFFER);
        var _l = selftest__save_load(_reg, "pf");
        assert_eq(_l.code, "decode", "phase 1 (migration) failure reported");
        assert_true(string_pos("migration v0 -> v1 failed", _l.err) > 0, "message: " + _l.err);
        assert_eq(global.__save_st.alpha.n, 1, "phase 1 failure leaves the game untouched");
        assert_eq(dev_count_alive(DevRes.BUFFER), _alive, "phase 1 failure frees its buffers");
        global.__save_st.throw_migrate = false;
        global.__save_st.throw_load = true;
        var _l2 = selftest__save_load(_reg, "pf");
        assert_eq(_l2.code, "apply", "phase 2 throw reported");
        assert_true(string_pos("module 'alpha' load failed", _l2.err) > 0, "names the module: " + _l2.err);
        global.__save_st.throw_load = false;
        var _l3 = selftest__save_load(_reg, "pf");
        assert_true(_l3.ok, "loads once the error is gone");
        assert_eq(global.__save_st.alpha.n, 8, "migrated value applied");
    } catch (_ex) { selftest__save_end(); throw _ex; }
    selftest__save_end();
    return true;
}

/// The writer's bytes equal an independent raw build of the documented layout (golden v1).
function selftest_save_format_golden() {
    var _reg = save__reg_create();
    save__reg_add(_reg, "alpha", 1, selftest__st_alpha_save, selftest__st_alpha_load, undefined, 10, []);
    selftest__save_begin();
    try {
        global.__save_st.alpha.n = 11;
        global.__save_st.alpha.s = "gold";
        var _h = selftest__save_header();
        var _enc = save__encode(_reg, _h, []);         // fills _h.module_versions = {alpha: 1}
        var _raw = selftest__save_raw(_h, SAVE_FORMAT, [{ name: "alpha", module: "alpha", kind: "json",
            text: json_stringify(selftest__st_alpha_save()) }]);
        var _same = (_enc.size == _raw.size);
        for (var _i = 0; _same && _i < _enc.size; _i++) {
            if (buffer_peek(_enc.buf, _i, buffer_u8) != buffer_peek(_raw.buf, _i, buffer_u8)) _same = false;
        }
        assert_eq(save__read_text(_enc.buf, 0, 4), "NMSV", "magic at 0");
        assert_eq(buffer_peek(_enc.buf, 4, buffer_u16), SAVE_FORMAT, "u16 format at 4");
        var _hl = buffer_peek(_enc.buf, 6, buffer_u32);
        assert_eq(_hl, string_byte_length(json_stringify(_h)), "u32 header length at 6");
        assert_eq(buffer_peek(_enc.buf, 10 + _hl, buffer_u32), _enc.size - 18 - _hl, "u32 payload length after the header");
        assert_eq(buffer_peek(_enc.buf, _enc.size - 4, buffer_u32), save__crc(_enc.buf, 0, _enc.size - 4), "u32 crc32 at the end");
        save__buf_free(_enc.buf);
        save__buf_free(_raw.buf);
        assert_true(_same, "writer output == independent raw layout, byte for byte");
    } catch (_ex) { selftest__save_end(); throw _ex; }
    selftest__save_end();
    return true;
}

function selftest_save_header_read() {
    selftest__save_begin();
    try {
        var _reg = selftest__save_reg(true);
        assert_true(selftest__save_write(_reg, "hd").ok, "write");
        var _alive = dev_count_alive(DevRes.BUFFER);
        var _r = save_read_header(selftest__save_dir() + "hd.sav");
        assert_true(_r.ok, "header read: " + _r.reason);
        assert_eq(_r.header.world_seed, 777, "world_seed");
        assert_eq(_r.header.playtime_s, 12, "playtime_s");
        assert_eq(_r.header.module_versions.beta, 2, "module_versions");
        assert_eq(dev_count_alive(DevRes.BUFFER), _alive, "no buffer leaked");
        assert_true(!save_read_header(selftest__save_dir() + "none.sav").ok, "missing file -> not ok");
    } catch (_ex) { selftest__save_end(); throw _ex; }
    selftest__save_end();
    return true;
}

function selftest_save_world_seed() {
    var _a = world_seed_new();
    var _b = world_seed_new();
    var _c = world_seed_new();
    var _all = [_a, _b, _c];
    for (var _i = 0; _i < 3; _i++) {
        assert_true(_all[_i] >= 1 && _all[_i] <= SAVE_SEED_MAX && floor(_all[_i]) == _all[_i], "seed in 1..2^31-1: " + string(_all[_i]));
    }
    assert_true(_a != _b && _b != _c && _a != _c, "consecutive seeds differ");
    return true;
}

function selftest_save_leaks() {
    selftest__save_begin();
    try {
        var _reg = selftest__save_reg(true);
        global.__save_st.beta.v = 1;
        selftest__save_write(_reg, "lk");
        var _alive = dev_count_alive(DevRes.BUFFER);
        for (var _i = 0; _i < 20; _i++) {
            global.__save_st.alpha.n = _i;
            assert_true(selftest__save_write(_reg, "lk").ok, "cycle " + string(_i) + " write");
            assert_true(selftest__save_load(_reg, "lk").ok, "cycle " + string(_i) + " load");
        }
        assert_eq(global.__save_st.alpha.n, 19, "last cycle loaded");
        assert_eq(dev_count_alive(DevRes.BUFFER), _alive, "buffer count stable over 20 save/load cycles");
    } catch (_ex) { selftest__save_end(); throw _ex; }
    selftest__save_end();
    return true;
}

/// The real header builder (used by every save): timestamps, ISO text, providers, session fields.
function selftest_save_header_build() {
    var _h = save__header_build("1");
    assert_eq(_h.save_version, SAVE_VERSION, "save_version");
    assert_true(_h.timestamp_s > 1700000000 && _h.timestamp_s < 4000000000, "timestamp_s is plausible unix seconds: " + string(_h.timestamp_s));
    assert_eq(string_length(_h.timestamp_iso), 19, "ISO text YYYY-MM-DDTHH:MM:SS: " + _h.timestamp_iso);
    assert_eq(string_char_at(_h.timestamp_iso, 11), "T", "ISO separator");
    assert_eq(save__unix_seconds(25569), 0, "epoch maps to 0");
    assert_eq(save__unix_seconds(25570.5), 129600, "1.5 days = 129600 s");
    assert_true(is_numeric(_h.level) && is_string(_h.location) && is_string(_h.terrain_id), "provider fields");
    var _j = json_parse(json_stringify(_h));
    assert_eq(_j.timestamp_s, _h.timestamp_s, "timestamp_s survives JSON exactly");
    return true;
}
