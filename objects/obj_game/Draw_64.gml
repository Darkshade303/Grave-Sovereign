/// obj_game — Draw GUI
/// GUI pass (logical GUI size = window / gui_scale). The boot splash is a GUI callback registered in Create.
dev_prof_begin("draw gui");
render_draw_gui();          // splash, render test readouts, F3 overlay, console (in that order)
dev_prof_end("draw gui");
dev_frame_end();            // CPU time of this frame (Step start -> here)
