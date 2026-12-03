/// obj_game — Draw (world space, into the 480x270 application surface through view 0)
/// Render passes GROUND .. WORLD_UI (scr_render). Draw only; no state changes.
dev_prof_begin("draw world");
render_draw_world();
dev_prof_end("draw world");
