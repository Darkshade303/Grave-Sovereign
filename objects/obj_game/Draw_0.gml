/// obj_game — Draw (world space)
/// A 1-px frame on the four view edges, so scale and pixel crispness are visible. Draw only; no state changes.
/// Uses the 1x1 px_sprite stretched to exact sizes (a filled draw_rectangle with zero height draws nothing).

if (!sprite_exists(px_sprite)) exit;

var _cam = view_camera[0];
var _vx = camera_get_view_x(_cam);
var _vy = camera_get_view_y(_cam);
var _vw = camera_get_view_width(_cam);
var _vh = camera_get_view_height(_cam);
if (_vw <= 0 || _vh <= 0) exit;

draw_sprite_ext(px_sprite, 0, _vx,           _vy,           _vw, 1,   0, c_lime, 1);   // top
draw_sprite_ext(px_sprite, 0, _vx,           _vy + _vh - 1, _vw, 1,   0, c_lime, 1);   // bottom
draw_sprite_ext(px_sprite, 0, _vx,           _vy,           1,   _vh, 0, c_lime, 1);   // left
draw_sprite_ext(px_sprite, 0, _vx + _vw - 1, _vy,           1,   _vh, 0, c_lime, 1);   // right
