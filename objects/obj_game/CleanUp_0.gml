/// obj_game — Clean Up
/// Frees everything obj_game created. Later steps destroy their systems here (or through their own shutdown functions).
if (!is_duplicate) {
    if (sprite_exists(px_sprite)) {
        sprite_delete(px_sprite);
        px_sprite = -1;
    }
    log_info("game", "obj_game: cleanup");
    log_shutdown();   // final flush of logs/nm.log
}
