/// obj_boot — Create
/// Makes the single persistent controller, then leaves the boot room.
/// This is the ONLY room_goto in the project (Master Brief §7.10); game states are a state machine in obj_game.
if (!instance_exists(obj_game)) {
    instance_create_depth(0, 0, 0, obj_game);
}
room_goto(rm_game);
