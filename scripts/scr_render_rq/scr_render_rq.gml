// scr_render_rq (IDE folder Render) — allocation-free y-sort queue for the ENTITIES pass.
// Owner: Step 03. Docs: docs/systems/camera_render.md (§ y-sort queue).
// Dependency rule: may call util_, log_, assert_ only.
//
// Preallocated parallel arrays + one ds_list of packed sort keys; per frame: rq_begin -> rq_submit... -> rq_sort
// -> rq_dispatch. Entries outside the visible feet-y range +/- margin are culled at submit.
// Sort key = (y - y0) * 65536 + submission index, sorted by the native ds_list_sort: equal feet y keeps
// submission order (stable). Submitters iterate their entities in id-ascending order, so the final order is a
// pure function of (feet y, id) — no flicker.
// Why not a GML counting sort: in the VM every loop pass costs ~0.4 us and a counting sort walks all ~590 y rows
// twice per frame (0.50 ms measured with only 59 entries, 2026-12-03). The native sort does that work in C++.
// Drawers are registered once (rq_drawer_register) and referenced by index: no closures per frame.
// The ds_list is owned by the queue: free it with rq_destroy (render_shutdown does it for the game queue).

#macro RQ_INDEX_BITS 65536      // size of the submission-index field of the sort key; capacity is clamped below it

/// @function rq_create(capacity, margin)
/// @param {Real} _capacity Max entries per frame (4,096 default, balance render.rq_capacity; max 65,535)
/// @param {Real} _margin Px kept above and below the view (160 default, balance render.rq_margin)
/// @returns {Struct} Queue (call rq_destroy when done)
function rq_create(_capacity, _margin) {
    _capacity = clamp(floor(_capacity), 1, RQ_INDEX_BITS - 1);
    _margin = max(0, floor(_margin));
    var _keys = ds_list_create();
    dev_count_create(DevRes.DS);
    for (var _i = 0; _i < _capacity; _i++) ds_list_add(_keys, 0);   // grow the storage once, up front
    ds_list_clear(_keys);
    return {
        cap: _capacity, margin: _margin, n: 0,
        ys: array_create(_capacity, 0), ids: array_create(_capacity, 0),
        drawers: array_create(_capacity, 0), datas: array_create(_capacity, 0),
        keys: _keys,
        y0: 0, y1: -1, culled: 0, dropped: 0, sorted: false, warned: false
    };
}

/// @function rq_destroy(q)
/// @description Frees the queue's ds_list. Safe to call twice.
function rq_destroy(_q) {
    if (_q.keys >= 0 && ds_exists(_q.keys, ds_type_list)) {
        ds_list_destroy(_q.keys);
        dev_count_destroy(DevRes.DS);
    }
    _q.keys = -1;
    _q.n = 0;
}

/// @function rq_begin(q, view_y0, view_y1)
/// @description Starts a frame: empties the queue and sets the accepted feet-y range [y0 - margin, y1 + margin].
function rq_begin(_q, _view_y0, _view_y1) {
    _q.n = 0;
    _q.culled = 0;
    _q.dropped = 0;
    _q.sorted = false;
    _q.y0 = floor(_view_y0) - _q.margin;
    _q.y1 = floor(_view_y1) + _q.margin;
    ds_list_clear(_q.keys);
}

/// @function rq_submit(q, feet_y, sort_id, drawer, data)
/// @param {Real} _feet_y World y of the entity's feet (floored to an integer for sorting)
/// @param {Real} _sort_id Stable entity id (informational; submit in id-ascending order)
/// @param {Real} _drawer Index from rq_drawer_register
/// @param {Any} _data Passed to the drawer (usually an index into the submitter's arrays)
/// @returns {Bool} False if culled (outside range) or dropped (queue full)
function rq_submit(_q, _feet_y, _sort_id, _drawer, _data) {
    var _y = floor(_feet_y);
    if (_y < _q.y0 || _y > _q.y1) { _q.culled += 1; return false; }
    var _i = _q.n;
    if (_i >= _q.cap) {
        _q.dropped += 1;
        if (!_q.warned) {
            _q.warned = true;     // once per queue
            log_warn("render", "rq: capacity " + string(_q.cap) + " reached, entries dropped");
        }
        return false;
    }
    _q.ys[_i] = _y;
    _q.ids[_i] = _sort_id;
    _q.drawers[_i] = _drawer;
    _q.datas[_i] = _data;
    ds_list_add(_q.keys, (_y - _q.y0) * RQ_INDEX_BITS + _i);
    _q.n = _i + 1;
    return true;
}

/// @function rq_sort(q)
/// @description Sorts the packed keys ascending (native). Stable by construction: the index is part of the key.
function rq_sort(_q) {
    if (_q.n > 1) ds_list_sort(_q.keys, true);
    _q.sorted = true;
}

/// @function rq_dispatch(q)
/// @description Calls each entry's drawer(data) in sorted order (sorts first if needed).
function rq_dispatch(_q) {
    if (!_q.sorted) rq_sort(_q);
    var _drawers = global.__rq_drawers;
    var _nd = array_length(_drawers);
    var _n = _q.n;
    var _keys = _q.keys;
    var _dr = _q.drawers;
    var _da = _q.datas;
    for (var _k = 0; _k < _n; _k++) {
        var _i = _keys[| _k] mod RQ_INDEX_BITS;
        var _d = _dr[_i];
        if (_d >= 0 && _d < _nd) {
            var _f = _drawers[_d];
            _f(_da[_i]);
        }
    }
}

/// @function rq_drawer_register(name, fn)
/// @description Registers a drawer fn(data) once at init; returns its index (same name -> same index, fn replaced).
/// @returns {Real}
function rq_drawer_register(_name, _fn) {
    if (!variable_global_exists("__rq_drawers")) {
        global.__rq_drawers = [];
        global.__rq_drawer_names = [];
    }
    var _idx = array_get_index(global.__rq_drawer_names, _name);
    if (_idx >= 0) {
        global.__rq_drawers[_idx] = _fn;
        return _idx;
    }
    array_push(global.__rq_drawers, _fn);
    array_push(global.__rq_drawer_names, _name);
    return array_length(global.__rq_drawers) - 1;
}

/// @function rq_count(q)
/// @returns {Real} Entries accepted this frame
function rq_count(_q) { return _q.n; }

/// @function rq_sorted_entry(q, k)
/// @returns {Real} Submission index of the k-th entry in sorted order (after rq_sort), or -1
function rq_sorted_entry(_q, _k) {
    if (!_q.sorted || _k < 0 || _k >= _q.n) return -1;
    return _q.keys[| _k] mod RQ_INDEX_BITS;
}

/// @function rq_entry_y(q, i)
/// @returns {Real} Integer feet y of submission index i
function rq_entry_y(_q, _i) { return (_i >= 0 && _i < _q.n) ? _q.ys[_i] : 0; }

/// @function rq_entry_id(q, i)
/// @returns {Real} sort_id of submission index i
function rq_entry_id(_q, _i) { return (_i >= 0 && _i < _q.n) ? _q.ids[_i] : -1; }
