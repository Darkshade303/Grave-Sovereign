/// obj_game — Clean Up
/// Frees everything obj_game created. Later steps destroy their systems here (or through their own shutdown functions).
if (!is_duplicate) {
    if (sprite_exists(px_sprite)) {
        sprite_delete(px_sprite);
        px_sprite = -1;
    }
    show_debug_message("obj_game: cleanup");
}
