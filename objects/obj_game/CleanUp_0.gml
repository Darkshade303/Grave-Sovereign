/// obj_game — Clean Up
/// Frees everything obj_game created. Systems are shut down in reverse init order.
if (!is_duplicate) {
    if (state == GameState.RENDER_TEST) dev_rtest_stop();
    if (state == GameState.ART_TEST) dev_arttest_stop();
    if (state == GameState.MAP_DEMO) dev_mapdemo_stop();
    if (state == GameState.ANIM_TEST) dev_animtest_stop();
    if (state == GameState.UI_DEMO) ui_demo_stop();
    guild_shutdown();           // Step 56: initialised last, so shut down first (HQ staff bodies, interactables, Sim hook)
    town_ui_markers_shutdown(); // Step 56 follow-up: "buildings" marker provider + listeners
    quest_ui_shutdown();        // Step 39: markers, passes, listeners
    quest_shutdown();           // Step 39: quest listeners
    dlg_shutdown();             // Step 38: dialogue + barks
    cut_shutdown();             // Step 37: cutscene passes + listeners
    shop_shutdown();            // Step 35
    actor_death_shutdown();     // Step 29: death flow passes + listeners (before hud / ui / world)
    ui_worldmap_shutdown();     // Step 36: map picture sprite
    hud_minimap_shutdown();     // Step 36: minimap surfaces + buffer
    world_disc_shutdown();      // Step 36: block masks
    world_travel_shutdown();    // Step 36
    world_shrine_shutdown();    // Step 29
    world_remains_shutdown();   // Step 29
    stats_taint_shutdown();     // Step 29
    data_rules_shutdown();      // Step 29
    ui_title_shutdown();    // main menu title screen: painting sprites
    ui_menu_shutdown();     // Step 17 part B: flow listeners
    hud_shutdown();         // Step 17 part B: HUD passes + listeners
    ui_settings_shutdown(); // Step 17 part B: settings state
    ui_shutdown();          // Step 17: screens, passes, listeners, text cache (before font / asset / render / input)
    font_shutdown();        // Step 17: UTF-8 decode buffer
    actor_player_dev_shutdown();   // Step 16: test objects (restores the test wall), debug pass
    actor_player_shutdown();       // Step 16: GUI pass, device listener
    econ_inspect_shutdown();       // Step 50 B: inspector pass
    econ_sim_shutdown();           // Step 50: listeners, Sim hooks, wagon interactables (before interact / sim)
    fire_shutdown();               // Step 54: listeners, lights, draw pass
    raid_shutdown();               // Step 53: listeners
    crime_shutdown();              // Step 52: listeners, relation hook
    town_pros_shutdown();          // Step 51: listeners (the Sim hooks go with the Sim)
    actor_interact_shutdown();     // Step 16: interactable registry + cell ds_maps
    spawn_dev_shutdown();   // Step 21 B
    spawn_shutdown();       // Step 21 B
    ai_dev_shutdown();      // Step 21
    ai_shutdown();          // Step 21: listeners, path requests (before combat / nav)
    legion_shutdown();      // Step 24
    tree_shutdown();        // Step 26
    corpse_shutdown();
    spell_shutdown();       // Step 22
    combat_shutdown();      // Step 19: combat hook, passes, listeners (before stats / actors)
    stats_shutdown();       // Step 18: listeners, stats hook back to the default (before actor_shutdown)
    actor_dev_shutdown();   // Step 15: churn / inspect highlight pass
    sim_dev_shutdown();     // Step 45: overlay pass
    sim_inspect_shutdown();
    sim_shutdown();         // Step 45: listeners, agent map (before actor_shutdown)
    actor_shutdown();       // Step 15: every actor, registries (ds_maps), shadow sprite (before nav / world / map / anim / asset)
    nav_shutdown();         // Step 13: contexts, clearance, fields, cache, graph, overlay (before world / map)
    time_dev_shutdown();    // Step 12: dev listeners + warp readout
    light_shutdown();       // Step 12: light surface, mask sprites, sort list
    weather_shutdown();     // Step 12: particle system + types, passes (before map: the season resolver)
    world_shutdown();       // Step 11: world file, overworld map + stashes, fog, passes (before bld / map)
    save_shutdown();        // Step 06: pass-through buffers of unknown save modules
    con_shutdown();         // Step 04: history file, console font
    evt_off_owner(NPC_PRES_OWNER);   // Step 45
    npc_death_shutdown();   // Step 48: event subscriptions
    npc_fallout_shutdown(); // Step 55
    npc_fallen_shutdown();  // Step 55
    story_grudge_shutdown(); // Step 55
    mem_shutdown();         // Step 49: event subscriptions, notice boards
    npc_goal_shutdown();    // Step 47: event subscriptions
    npc_plan_shutdown();    // Step 47: cache maps
    npc_shutdown();         // Step 44: event subscriptions
    town_shutdown();        // Step 43: event subscription
    bld_shutdown();         // Step 09: structure registry (before map_shutdown)
    map_shutdown();         // Step 08: active map detached (chunk surfaces), journal, registry subscriptions
    anim_shutdown();        // Step 14: compiled rigs + the asset_reloaded listener (before asset_shutdown)
    asset_shutdown();       // Step 05: every page sprite + the placeholder (before render: uses nothing from it)
    render_shutdown();      // frees the 1x1 pixel sprite (moved here from obj_game in Step 03)
    input_shutdown();
    log_info("game", "obj_game: cleanup");
    log_shutdown();         // final flush of logs/nm.log
}
