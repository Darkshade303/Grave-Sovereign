// scr_core_events (IDE folder Core) — event bus: evt_on / evt_off / evt_emit (immediate) / evt_post (deferred).
// Owner: Step 02. Dependency rule: may call util_, log_, assert_ only. Registry of event names: docs/systems/events.md.
//
// Rules (details in docs/systems/events.md):
// - Handlers run highest priority first; equal priority in subscription order.
// - Subscribing during an emit: takes effect after the OUTERMOST emit finishes (the new handler does not see
//   the event being dispatched). Unsubscribing during an emit: the handler is marked dead at once (never called
//   again), and the list is compacted after the outermost emit. So no handler is skipped or called twice.
// - Nested emit depth <= EVT_MAX_DEPTH, else assert (release: the emit is dropped).
// - A throwing handler is caught and logged with event + owner; the remaining handlers still run.
// - Payload lifetime: a payload is valid only while its dispatch runs. Listeners copy what they need.
// - evt_post stores a shallow snapshot of the payload; obj_game calls evt_flush() once at the end of Step;
//   posts made during a flush are delivered at the next flush (next frame).
// - Owner ids are strings (anything else is converted with string()).

#macro EVT_MAX_DEPTH 8

/// @function evt_init()
function evt_init() {
    global.__evt = {
        map: {},               // event name -> array of subscriber structs, sorted by priority (desc)
        emit_depth: 0,
        needs_maint: false,    // dead subscribers or pending adds to apply after the outermost emit
        dirty: {},             // event names whose arrays contain dead subscribers
        pending_add: [],       // subscribers added during an emit
        seq: 0,
        q_names: [],           // posts for the next flush
        q_payloads: [],
        q_names_back: [],      // posts being delivered by the current flush
        q_payloads_back: [],
        flushing: false,
        scratch: array_create(EVT_MAX_DEPTH + 1, undefined)
    };
    for (var _i = 0; _i <= EVT_MAX_DEPTH; _i++) global.__evt.scratch[_i] = {};
}

/// @function evt_on(event, owner_id, fn, [priority])
/// @description Subscribes fn(payload) to event. Higher priority runs first.
/// @param {String} _event Event name (snake_case, system prefix, e.g. "actor_spawned")
/// @param {String} _owner Owner id used by evt_off / evt_off_owner
/// @param {Function} _fn Handler, called as fn(payload)
/// @param {Real} _priority Default 0
function evt_on(_event, _owner, _fn, _priority = 0) {
    var _e = global.__evt;
    if (!is_callable(_fn)) {
        assert_fail("evt_on: handler for '" + string(_event) + "' is not callable");
        return;
    }
    _e.seq += 1;
    var _sub = { event: _event, owner: string(_owner), fn: _fn, prio: _priority, alive: true, seq: _e.seq };
    if (_e.emit_depth > 0) {
        array_push(_e.pending_add, _sub);
        _e.needs_maint = true;
        return;
    }
    evt__insert(_sub);
}

/// Inserts a subscriber after every existing subscriber with priority >= its priority.
function evt__insert(_sub) {
    var _e = global.__evt;
    var _list = _e.map[$ _sub.event];
    if (_list == undefined) {
        _list = [];
        _e.map[$ _sub.event] = _list;
    }
    var _n = array_length(_list);
    var _pos = _n;
    for (var _i = 0; _i < _n; _i++) {
        if (_list[_i].prio < _sub.prio) { _pos = _i; break; }
    }
    array_insert(_list, _pos, _sub);
}

/// @function evt_off(event, owner_id)
/// @description Unsubscribes every handler of owner_id from event. Safe during an emit.
/// @returns {Real} Number of handlers removed
function evt_off(_event, _owner) {
    var _e = global.__evt;
    var _own = string(_owner);
    var _count = 0;
    var _list = _e.map[$ _event];
    if (_list != undefined) {
        var _n = array_length(_list);
        for (var _i = 0; _i < _n; _i++) {
            var _s = _list[_i];
            if (_s.alive && _s.owner == _own) { _s.alive = false; _count += 1; }
        }
        if (_count > 0) {
            _e.dirty[$ _event] = true;
            _e.needs_maint = true;
        }
    }
    // Subscriptions made during the current emit and not yet applied.
    for (var _j = array_length(_e.pending_add) - 1; _j >= 0; _j--) {
        var _p = _e.pending_add[_j];
        if (_p.event == _event && _p.owner == _own) {
            array_delete(_e.pending_add, _j, 1);
            _count += 1;
        }
    }
    if (_e.emit_depth == 0 && _e.needs_maint) evt__maintain();
    return _count;
}

/// @function evt_off_owner(owner_id)
/// @description Unsubscribes owner_id from every event. Safe during an emit.
/// @returns {Real} Number of handlers removed
function evt_off_owner(_owner) {
    var _e = global.__evt;
    var _names = variable_struct_get_names(_e.map);
    var _count = 0;
    var _n = array_length(_names);
    for (var _i = 0; _i < _n; _i++) _count += evt_off(_names[_i], _owner);
    // pending adds for events that have no list yet
    var _own = string(_owner);
    for (var _j = array_length(_e.pending_add) - 1; _j >= 0; _j--) {
        if (_e.pending_add[_j].owner == _own) {
            array_delete(_e.pending_add, _j, 1);
            _count += 1;
        }
    }
    return _count;
}

/// Compacts dead subscribers and applies pending adds. Only runs when no emit is active.
function evt__maintain() {
    var _e = global.__evt;
    if (_e.emit_depth > 0) return;
    var _names = variable_struct_get_names(_e.dirty);
    var _n = array_length(_names);
    for (var _i = 0; _i < _n; _i++) {
        var _list = _e.map[$ _names[_i]];
        if (_list == undefined) continue;
        for (var _j = array_length(_list) - 1; _j >= 0; _j--) {
            if (!_list[_j].alive) array_delete(_list, _j, 1);
        }
    }
    if (_n > 0) _e.dirty = {};
    var _adds = _e.pending_add;
    var _k = array_length(_adds);
    if (_k > 0) {
        _e.pending_add = [];
        for (var _a = 0; _a < _k; _a++) evt__insert(_adds[_a]);
    }
    _e.needs_maint = false;
}

/// @function evt_emit(event, payload)
/// @description Immediate dispatch. No subscribers = one struct lookup. No allocation per emit.
/// @param {String} _event
/// @param {Struct} _payload Valid only during this dispatch (see payload lifetime rule)
function evt_emit(_event, _payload = undefined) {
    var _e = global.__evt;
    var _list = _e.map[$ _event];
    if (_list == undefined) return;
    var _n = array_length(_list);
    if (_n == 0) return;
    if (_e.emit_depth >= EVT_MAX_DEPTH) {
        assert_fail("evt_emit: nesting deeper than " + string(EVT_MAX_DEPTH) + " at event '" + _event + "'");
        return;
    }
    _e.emit_depth += 1;
    for (var _i = 0; _i < _n; _i++) {
        var _s = _list[_i];
        if (!_s.alive) continue;
        try {
            _s.fn(_payload);
        } catch (_ex) {
            log_error("evt", "handler threw: event=" + _event + " owner=" + _s.owner + " :: " + log_exception_text(_ex));
        }
    }
    _e.emit_depth -= 1;
    if (_e.emit_depth == 0 && _e.needs_maint) evt__maintain();
}

/// @function evt_post(event, payload)
/// @description Deferred dispatch at the next evt_flush(). Stores a shallow snapshot of the payload, so the caller
///              may reuse its struct immediately. Payload fields should be primitives or ids (not live references).
function evt_post(_event, _payload = undefined) {
    var _e = global.__evt;
    array_push(_e.q_names, _event);
    array_push(_e.q_payloads, util_struct_copy(_payload));
}

/// @function evt_flush()
/// @description Delivers every queued post (obj_game calls this once at the end of Step).
///              Posts made by handlers during this flush wait for the next flush.
function evt_flush() {
    var _e = global.__evt;
    if (_e.flushing) {
        assert_fail("evt_flush: re-entrant call");
        return;
    }
    var _n = array_length(_e.q_names);
    if (_n == 0) return;
    var _names = _e.q_names;
    var _pls = _e.q_payloads;
    _e.q_names = _e.q_names_back;       // empty: new posts go here
    _e.q_payloads = _e.q_payloads_back;
    _e.q_names_back = _names;
    _e.q_payloads_back = _pls;
    _e.flushing = true;
    for (var _i = 0; _i < _n; _i++) {
        evt_emit(_names[_i], _pls[_i]);
    }
    _e.flushing = false;
    array_resize(_names, 0);
    array_resize(_pls, 0);
}

/// @function evt_scratch()
/// @description Reusable payload struct for the CURRENT emit depth (pool of EVT_MAX_DEPTH+1). The emitter must set
///              every documented field before each emit (old fields are not cleared). Never use it with evt_post
///              across frames — evt_post snapshots anyway.
/// @returns {Struct}
function evt_scratch() {
    var _e = global.__evt;
    return _e.scratch[min(_e.emit_depth, EVT_MAX_DEPTH)];
}

/// @function evt_subscriber_count(event)
/// @returns {Real} Live subscribers of event (debug/tests)
function evt_subscriber_count(_event) {
    var _list = global.__evt.map[$ _event];
    if (_list == undefined) return 0;
    var _c = 0;
    var _n = array_length(_list);
    for (var _i = 0; _i < _n; _i++) if (_list[_i].alive) _c += 1;
    return _c;
}

/// @function evt_queue_length()
/// @returns {Real} Posts waiting for the next flush
function evt_queue_length() {
    return array_length(global.__evt.q_names);
}
