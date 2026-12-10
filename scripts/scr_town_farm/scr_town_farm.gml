// scr_town_farm (Society): Step 51d. The crop calendar of the fields.
//
// A field is a painted plot (8 x 6) with rows of crops on its odd columns and walking lanes on the even ones. Every field has its
// own year of 112 days, shifted by 0..14 days from the calendar (so the fields of a town are never in step): days 0-6 the soil is
// ploughed and sown, 7-55 the grain grows (taller as the days pass), 56-70 it stands ripe, 71-90 it is harvested (the rows fall one
// after another), 91-111 the stubble is turned. The farmers of the field do exactly that work (npc_life_work_walk), carry the
// sheaves to the granary, and the miller fetches sacks from the granary to the mill. The grain the town really gets is the economy's
// `farm` row, whose season multipliers follow the same calendar (little in spring, most in autumn). Nothing here is random and
// nothing is saved: the calendar is a function of the day and the plot id.

/// @function town_farm_init()
function town_farm_init() {
    global.__farm = {
        sow: data_bal("farming.sow_end", 7), grow: data_bal("farming.grow_end", 56), ripe: data_bal("farming.ripe_end", 71),
        harv: data_bal("farming.harvest_end", 91), off_max: max(0, data_bal("farming.offset_max", 14)), regraph: max(1, data_bal("farming.regraph_days", 7)),
        sig: {}
    };
    sim_hook_register("town_farm", "day", 407, town_farm__day_hook);
}

/// @function town_farm_phase(day, plot_id)
/// @description Day of the field's own year (0..111). Pure.
/// @returns {Real}
function town_farm_phase(_day, _plot) {
    var _G = global.__farm;
    var _off = (_G.off_max > 0) ? rng_hash(rng_string_hash(_plot), 71, 5) mod (_G.off_max + 1) : 0;
    return (_day + _off) mod CLOCK_YEAR_DAYS;
}

/// @function town_farm_stage(phase)
/// @description 0 sowing, 1 growing, 2 ripe, 3 harvest, 4 stubble. Pure.
/// @returns {Real}
function town_farm_stage(_phase) {
    var _G = global.__farm;
    if (_phase < _G.sow) return 0;
    if (_phase < _G.grow) return 1;
    if (_phase < _G.ripe) return 2;
    if (_phase < _G.harv) return 3;
    return 4;
}

/// @function town_farm_harvested(phase)
/// @returns {Real} 0..1: how much of the field is cut (0 before the harvest, 1 after). Pure.
function town_farm_harvested(_phase) {
    var _G = global.__farm;
    return clamp((_phase - _G.ripe) / max(1, _G.harv - _G.ripe), 0, 1);
}

/// @function town_farm_picture(phase)
/// @description What the field looks like, in 4 steps per stage so it is redrawn only a few times: {stage, step}. Pure.
/// @returns {Struct}
function town_farm_picture(_phase) {
    var _G = global.__farm;
    var _st = town_farm_stage(_phase);
    var _f = 0;
    switch (_st) {
        case 1: _f = (_phase - _G.sow) / max(1, _G.grow - _G.sow); break;
        case 3: _f = town_farm_harvested(_phase); break;
        case 4: _f = (_phase - _G.harv) / max(1, CLOCK_YEAR_DAYS - _G.harv); break;
    }
    return { stage: _st, step: clamp(floor(_f * 4), 0, 3) };
}

/// @function town_farm_field_props(town_id, plot_id, w, h)
/// @description The props of a field's cells (row by row, "" for none): crops stand on the odd columns. Growing: short grass, then tall;
///              ripe: golden flowers (the grain); harvest: the rows fall from the left; stubble and sowing: bare.
/// @returns {Array<String>}
function town_farm_field_props(_town, _plot, _w, _h) {
    var _out = array_create(_w * _h, "");
    if (!variable_global_exists("__farm")) return _out;
    var _pic = town_farm_picture(town_farm_phase(clock_day_index(), _town + ":" + _plot));
    var _cols = _w div 2;                                       // odd columns 1, 3, 5, ...
    for (var _c = 0; _c < _cols; _c++) {
        var _name = "";
        switch (_pic.stage) {
            case 1: _name = (_pic.step >= 2) ? "tall_grass_2" : "tall_grass_1"; if (_pic.step == 0) _name = ""; break;
            case 2: _name = "flowers_yellow"; break;
            case 3: _name = (_c < floor(_cols * (_pic.step / 4))) ? "" : "flowers_yellow"; break;
        }
        if (_name == "") continue;
        for (var _y = 0; _y < _h; _y++) _out[_y * _w + 1 + _c * 2] = _name;
    }
    return _out;
}

/// @function town_farm_signature(town_id)
/// @returns {String} The pictures of all the fields of the town as text: changes only when a field looks different
function town_farm_signature(_town) {
    var _T = town_get(_town);
    if (_T == undefined) return "";
    var _s = "";
    var _day = clock_day_index();
    for (var _i = 0; _i < array_length(_T.plots); _i++) {
        if (_T.plots[_i].def.type != "field") continue;
        var _p = town_farm_picture(town_farm_phase(_day, _town + ":" + string(_T.plots[_i].def.id)));
        _s += string(_p.stage) + string(_p.step);
    }
    return _s;
}

function town_farm__day_hook(_now, _state) {
    if (!global.__npc.generated) return true;
    var _G = global.__farm;
    var _day = _now div CLOCK_DAY;
    var _ids = town_ids();
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _e = _G.sig[$ _ids[_i]];
        if (_e != undefined && _day - _e.day < _G.regraph) continue;
        var _sig = town_farm_signature(_ids[_i]);
        if (_e == undefined) { _G.sig[$ _ids[_i]] = { day: _day, s: _sig }; if (_sig != "") town_recompile(_ids[_i]); continue; }
        _e.day = _day;
        if (_e.s != _sig) { _e.s = _sig; town_recompile(_ids[_i]); }
    }
    return true;
}
