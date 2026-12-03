/// obj_game — Post Draw
/// Black letterbox bars + the application surface at integer scale (automatic drawing is off since Step 03).
dev_prof_begin("present");
render_present();
dev_prof_end("present");
