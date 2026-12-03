/// obj_game — Draw GUI
/// Boot splash. The strings are built in Step (splash_build); this event only draws them.

var _font   = draw_get_font();
var _col    = draw_get_colour();
var _alpha  = draw_get_alpha();
var _halign = draw_get_halign();
var _valign = draw_get_valign();

draw_set_font(-1);
draw_set_colour(c_white);
draw_set_alpha(1);
draw_set_halign(fa_left);
draw_set_valign(fa_top);

var _n = array_length(splash_lines);
for (var _i = 0; _i < _n; _i++) {
    draw_text(8, 8 + _i * 16, splash_lines[_i]);
}

draw_set_font(_font);
draw_set_colour(_col);
draw_set_alpha(_alpha);
draw_set_halign(_halign);
draw_set_valign(_valign);
