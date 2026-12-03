/// obj_game — Draw (world space)
/// A 1-px frame on the four view edges, so scale and pixel crispness are visible. Draw only; no state changes.

var _cam = view_camera[0];
var _vx = camera_get_view_x(_cam);
var _vy = camera_get_view_y(_cam);
var _vw = camera_get_view_width(_cam);
var _vh = camera_get_view_height(_cam);
if (_vw <= 0 || _vh <= 0) exit;

var _col = draw_get_colour();
var _alpha = draw_get_alpha();
draw_set_colour(c_lime);
draw_set_alpha(1);

var _x2 = _vx + _vw - 1;
var _y2 = _vy + _vh - 1;
draw_rectangle(_vx, _vy, _x2, _vy, false);   // top
draw_rectangle(_vx, _y2, _x2, _y2, false);   // bottom
draw_rectangle(_vx, _vy, _vx, _y2, false);   // left
draw_rectangle(_x2, _vy, _x2, _y2, false);   // right

draw_set_colour(_col);
draw_set_alpha(_alpha);
