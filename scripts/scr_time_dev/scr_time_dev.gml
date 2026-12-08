// scr_time_dev (IDE folder Debug) — console commands for time, weather, seasons and lights, the time-warp progress
// readout and the console echo of day / season / year / dawn / dusk events. Owner: Step 12.
// Docs: docs/systems/time_weather.md (Console).

#macro TIME_DEV_OWNER   "time_dev"

/// @function time_dev_init()
/// @description Registers the commands (every build: the registry exists everywhere), the warp readout (GUI) and the
///              event echo. Called by obj_game after light_init.
function time_dev_init() {
    global.__time_dev = { warp_was: false, echo: true, last_warp_line: "" };
    con_register("time", "date and time, moon, scale, pause reasons", time_dev__cmd_time);
    con_register("time set", "jump forward to the next HH:MM (events fire in order): time set 23:59", time_dev__cmd_set,
        [{ name: "hm", type: "string" }]);
    con_register("time add", "jump forward N game minutes at once (events fire in order)", time_dev__cmd_add,
        [{ name: "min", type: "int" }]);
    con_register("time warp", "time warp N game minutes in slices with a progress readout (0 = stop)", time_dev__cmd_warp,
        [{ name: "min", type: "int" }]);
    con_register("timescale", "game minutes per real second (0 = freeze, -1 = balance default); no value = show", time_dev__cmd_scale,
        [{ name: "x", type: "float", optional: true, def: -2 }]);
    con_register("season", "no name: current season per region kind; name: warp to day 1 of that season", time_dev__cmd_season,
        [{ name: "name", type: "string", optional: true, def: "" }]);
    con_register("weather", "weather of the current region: state, intensity, wind, temperature, visibility", time_dev__cmd_weather);
    con_register("weather set", "force a state (clear cloudy rain storm fog snow ash) [region id]", time_dev__cmd_weather_set,
        [{ name: "state", type: "string" }, { name: "region", type: "string", optional: true, def: "" }]);
    con_register("weather clear", "remove every forced state (back to the climate)", time_dev__cmd_weather_clear);
    con_register("weather regions", "state, season and temperature of every climate region now", time_dev__cmd_weather_regions);
    con_register("light add", "add a light at the view centre: light add <radius> <r> <g> <b>", time_dev__cmd_light_add,
        [{ name: "radius", type: "int" }, { name: "r", type: "int" }, { name: "g", type: "int" }, { name: "b", type: "int" }]);
    con_register("light clear", "remove the lights added with light add", time_dev__cmd_light_clear);
    con_register("light debug", "draw light radii (green drawn, red culled) and the budget (light debug on|off)", time_dev__cmd_light_debug,
        [{ name: "on", type: "bool", optional: true }]);
    con_register("light info", "lighting stats: ambient, lights drawn / culled, cost", time_dev__cmd_light_info);
    render_register(RenderPass.GUI, TIME_DEV_OWNER, time_dev__draw_warp, 850);
    var _ev = ["clock_day_changed", "clock_season_changed", "clock_year_changed", "clock_dawn", "clock_dusk"];
    for (var _i = 0; _i < array_length(_ev); _i++) evt_on(_ev[_i], TIME_DEV_OWNER, time_dev__on_clock);
    evt_on("weather_changed", TIME_DEV_OWNER, time_dev__on_weather);
}

/// @function time_dev_shutdown()
function time_dev_shutdown() {
    evt_off_owner(TIME_DEV_OWNER);
    render_unregister_owner(TIME_DEV_OWNER);
}

/// @function time_dev_update()
/// @description obj_game Step: prints the summary when an auto warp ends. ~0 cost otherwise.
function time_dev_update() {
    var _D = global.__time_dev;
    var _act = clock_warp_active();
    if (_D.warp_was && !_act) {
        var _W = clock_warp_stats();
        var _line = "time warp " + (_W.cancelled ? "stopped" : "done") + ": " + string(clock_total() - _W.start) + " of "
            + string(_W.target - _W.start) + " min in " + string(_W.frames) + " frames (" + string(_W.slices) + " slices), slowest frame "
            + string_format(_W.max_us / 1000, 1, 2) + " ms -> " + clock_string() + ", weather " + weather_state();
        con_ok(_line);
        log_info("clock", _line);
    }
    _D.warp_was = _act;
}

/// Console echo of the calendar events (not during warps: the warp prints one summary).
function time_dev__on_clock(_p) {
    if (clock_warp_active() || !global.__time_dev.echo) return;
    con_print("[clock] " + clock_string() + " (" + string(_p.total_minutes) + " min)");
}

function time_dev__on_weather(_p) {
    if (clock_warp_active()) return;
    con_print("[weather] " + _p.region + ": " + _p.prev + " -> " + _p.state);
}

/// GUI: warp progress box (centre top) while a warp runs.
function time_dev__draw_warp() {
    if (!variable_global_exists("__clock") || !clock_warp_active() || world_shrine_busy() || sim_catch_up_active()) return;      // catch-up has its own box
    var _W = clock_warp_stats();
    var _p = clock_warp_progress();
    var _gw = render_gui_w();
    var _x = (_gw - 320) div 2;
    var _y = 40;
    render_rect(_x, _y, 320, 44, c_black, 0.75);
    render_rect(_x + 10, _y + 26, 300, 8, make_colour_rgb(60, 60, 70), 1);
    render_rect(_x + 10, _y + 26, round(300 * _p), 8, make_colour_rgb(200, 180, 90), 1);
    var _col = draw_get_colour();
    var _ha = draw_get_halign();
    draw_set_colour(c_white);
    draw_set_halign(fa_center);
    draw_text(_x + 160, _y + 6, "Time warp " + string(floor(_p * 100)) + "%  " + string(clock_total() - _W.start) + " / "
        + string(_W.target - _W.start) + " min  (" + string_format(_W.last_us / 1000, 1, 1) + " ms)");
    draw_set_halign(_ha);
    draw_set_colour(_col);
}

function time_dev__cmd_time(_a) {
    con_print(clock_string() + " | total " + string(clock_total()) + " min + " + string_format(clock_frac(), 1, 2)
        + " | weekday " + string(clock_weekday()) + " | moon " + string(clock_moon_phase()) + "/" + string(clock_moon_phases())
        + " (light " + string_format(clock_moon_light(), 1, 2) + ")");
    con_print("sunrise " + string(clock_dawn_min() div 60) + ":" + string_replace_all(string_format(clock_dawn_min() mod 60, 2, 0), " ", "0")
        + ", sunset " + string(clock_dusk_min() div 60) + ":" + string_replace_all(string_format(clock_dusk_min() mod 60, 2, 0), " ", "0")
        + " | sun " + string_format(clock_sun_progress(), 1, 2) + " | night " + (clock_is_night() ? "yes" : "no")
        + " | scale x" + string(clock_scale()) + (clock_paused() ? " | PAUSED: " + clock_pause_reasons() : ""));
}

function time_dev__cmd_set(_a) {
    var _m = clock_parse_hm(_a.hm, -1);
    if (_m < 0) { con_error("time set: expected HH:MM (00:00 .. 23:59), got '" + _a.hm + "'"); return; }
    var _d = clock_minutes_until_hm(_m div 60, _m mod 60);
    if (_d == 0) { con_print("already " + clock_string()); return; }
    if (!sim_catch_up(_d, "dev")) { con_error("time is already passing"); return; }
    con_ok("passing " + string(_d) + " min -> " + clock_format(clock_total() + _d));
}

function time_dev__cmd_add(_a) {
    if (_a.min < 1) { con_error("time add: minutes must be >= 1"); return; }
    if (_a.min > 20160) { con_error("time add: more than 14 days at once - use time warp"); return; }
    if (!sim_catch_up(_a.min, "dev")) { con_error("time is already passing"); return; }
    con_ok("passing " + string(_a.min) + " min -> " + clock_format(clock_total() + _a.min));
}

function time_dev__cmd_warp(_a) {
    if (_a.min <= 0) {
        if (sim_catch_up_active()) { sim_catch_up_cancel(); con_ok("time warp stopped at " + clock_string()); } else con_print("no warp running");
        return;
    }
    if (!sim_catch_up(_a.min, "dev")) { con_error("time warp: a warp is already running (time warp 0 stops it)"); return; }
    con_ok("time warp " + string(_a.min) + " min started");
}

function time_dev__cmd_scale(_a) {
    if (_a.x <= -2) { con_print("timescale x" + string(clock_scale()) + " game min / real s" + ((global.__clock.scale_ovr >= 0) ? " (override, saved)" : " (balance default)")); return; }
    clock_set_scale(_a.x);
    con_ok("timescale x" + string(clock_scale()) + ((_a.x < 0) ? " (balance default)" : ""));
}

/// @function time_dev_jump_season(name)
/// @description Warps forward to day 1 of season `name` (same time of day). Also used by MAP_DEMO (`map season`).
/// @returns {String} Message
function time_dev_jump_season(_name) {
    var _s = clock_season_index(_name);
    if (_s < 0) return "unknown season '" + string(_name) + "' (spring summer autumn winter)";
    var _d = clock_minutes_until_season(_s);
    if (_d == 0) return "already " + _name + " (" + clock_string() + ")";
    if (clock_warp_active()) return "a time warp is running";
    if (!sim_catch_up(_d, "dev")) return "time is already passing";
    return "warping " + string(_d div CLOCK_DAY) + " days to " + _name + " day 1 - tiles re-bake progressively";
}

/// @function time_dev_next_season()
/// @returns {String} Message (warp to the next season's day 1)
function time_dev_next_season() {
    return time_dev_jump_season(clock_season_name((clock_season() + 1) mod CLOCK_SEASONS));
}

function time_dev__cmd_season(_a) {
    if (_a.name == "") {
        con_print("season " + clock_season_name() + " (day " + string(clock_day()) + "); art: calendar " + asset_get_variant("season")
            + ", current region " + weather_region() + " -> " + map_season_names()[weather_season_of(weather_region())]);
        return;
    }
    con_print(time_dev_jump_season(_a.name));
}

function time_dev__cmd_weather(_a) {
    var _W = weather_displayed();
    var _b = weather_block();
    var _next = (_b + 1) * weather_block_minutes() - clock_total();
    con_print("region " + weather_region() + ": " + weather_state() + " (intensity " + string_format(_W.i_cur, 1, 2)
        + (_W.i_prev > 0 ? ", fading " + weather_state_name(_W.prev) + " " + string_format(_W.i_prev, 1, 2) : "")
        + ((_W.cur_c >= 0 && _W.force[_W.cur_c] >= 0) ? ", FORCED" : "") + ")");
    con_print("wind " + string_format(weather_wind(), 1, 2) + " | " + string_format(weather_temperature(), 1, 1) + " C | visibility "
        + string_format(weather_visibility(), 1, 2) + " | wetness " + string_format(weather_wetness(), 1, 2)
        + " | block " + string(_b) + ", next in " + string(_next) + " min | particles " + string(weather_particle_count()));
}

function time_dev__cmd_weather_set(_a) {
    var _st = weather_state_from_name(_a.state);
    if (_st < 0) { con_error("weather set: unknown state '" + _a.state + "' (clear cloudy rain storm fog snow ash)"); return; }
    if (_a.region != "" && array_get_index(weather_regions(), _a.region) < 0) { con_error("weather set: unknown region '" + _a.region + "'"); return; }
    weather_set_force(_st, _a.region);
    con_ok("weather " + ((_a.region == "") ? weather_region() : _a.region) + " forced to " + _a.state + " (ramps in; weather clear undoes)");
}

function time_dev__cmd_weather_clear(_a) {
    weather_clear_force();
    con_ok("weather follows the climate again");
}

function time_dev__cmd_weather_regions(_a) {
    var _ids = weather_regions();
    var _names = map_season_names();
    for (var _i = 0; _i < array_length(_ids); _i++) {
        con_print(_ids[_i] + string_repeat(" ", max(1, 21 - string_length(_ids[_i]))) + util_str_pad_left(weather_state(_ids[_i]), 6, " ") + "  art "
            + _names[weather_season_of(_ids[_i])] + "  " + string_format(weather_temperature(_ids[_i]), 1, 1) + " C  wind "
            + string_format(weather_wind(_ids[_i]), 1, 2));
    }
}

function time_dev__cmd_light_add(_a) {
    var _cos = global.rng.cosmetic;
    var _x = cam_center_x() + rng_range(_cos, -120, 120);
    var _y = cam_center_y() + rng_range(_cos, -70, 70);
    var _id = light_add("dev", _x, _y, clamp(_a.radius, 4, 256), make_colour_rgb(clamp(_a.r, 0, 255), clamp(_a.g, 0, 255), clamp(_a.b, 0, 255)),
        1, 0.15, LightCond.ALWAYS, 0);
    if (_id < 0) { con_error("light add: registry full"); return; }
    var _S = light_stats();
    con_ok("light " + string(_id) + " at " + string(floor(_x)) + "," + string(floor(_y)) + " (registry " + string(light_count())
        + ", last frame drawn " + string(_S.d_n) + "/" + string(_S.budget) + ", culled " + string(_S.culled)
        + (_S.skip ? "; daylight: try time set 22:00" : "") + ")");
}

function time_dev__cmd_light_clear(_a) {
    con_ok("removed " + string(light_remove_owner("dev")) + " dev lights");
}

function time_dev__cmd_light_debug(_a) {
    var _on = (_a[$ "on"] == undefined) ? !light_debug() : _a.on;
    light_set_debug(_on);
    con_ok("light debug " + (_on ? "on" : "off"));
}

function time_dev__cmd_light_info(_a) {
    var _S = light_stats();
    con_print("ambient " + string(round(_S.amb_r)) + "," + string(round(_S.amb_g)) + "," + string(round(_S.amb_b)) + " | night "
        + string_format(_S.night_f, 1, 2) + " | indoor " + string_format(_S.indoor_f, 1, 2) + (_S.indoor_uid != -1 ? " (structure " + string(_S.indoor_uid) + ")" : "")
        + " | " + (_S.skip ? "pass skipped (daylight)" : "pass on"));
    con_print("lights: registry " + string(light_count()) + ", candidates " + string(_S.c_n) + ", drawn " + string(_S.d_n) + "/" + string(_S.budget)
        + ", culled " + string(_S.culled) + " | update " + string_format(_S.update_us / 1000, 1, 3) + " ms, draw " + string_format(_S.draw_us / 1000, 1, 3)
        + " ms (max " + string_format(_S.max_draw_us / 1000, 1, 3) + ") | surface rebuilds " + string(_S.surf_made));
}
