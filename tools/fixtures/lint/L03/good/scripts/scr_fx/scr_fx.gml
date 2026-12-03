/// @function util_exists()
/// @description Fixture.
function util_exists() {
}
/// @function fx_a()
/// @description Fixture.
function fx_a() {
    util_exists();
    var _f = font_add("x", 8, false, false, 32, 127);
    var _s = { log_thing: function() { } };
    _s.log_thing();
    var _t = "util_in_a_string()";
}
