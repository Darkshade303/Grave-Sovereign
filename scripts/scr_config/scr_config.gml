// scr_config (IDE folder Core) — global macros, enums and tiny core helpers.
// Owner: Step 01. Later steps may ADD macros and APPEND enum values; never rename or reorder.

// ---------- Display ----------
#macro TILE         16          // px per world tile (locked, Master Brief §3)
#macro VIEW_W       480         // world view width in world px (locked)
#macro VIEW_H       270         // world view height in world px (locked)
#macro GUI_REF_W    960         // GUI reference/design width in GUI px; real logical size: render_gui_w() (Step 03)
#macro GUI_REF_H    540         // GUI reference/design height in GUI px

// ---------- World ----------
#macro CHUNK_TILES  32          // tiles per chunk side (locked)
#macro WORLD_TILES  2048        // overworld tiles per side = 64 chunks (locked)

// ---------- Timing ----------
#macro DT           (1/60)      // seconds per simulation Step; sim code never uses variable delta (locked)
#macro TIME_SCALE   1           // game minutes per real second (1 => 24 real min = 1 game day). Step 12 owns the live value.

// ---------- Save ----------
#macro SAVE_VERSION 2           // save CONTENT version (header save_version); container layout = SAVE_FORMAT (scr_save). Step 06 owns migrations

// ---------- Build ----------
#macro DEBUG        ((GM_build_type == "run") || debug_mode)   // true when run from the IDE, false in an exported exe
#macro GAME_TITLE   "Grave Sovereign"                          // player-facing title (project asset: GraveSovereign)
#macro DEV_SKIP_MENU false      // Step 06 / 17: true = DEBUG boot skips the menu (new game from balance rng.master_seed). Holding Shift
                                // at boot inverts it (DEBUG builds only): obj_game LOADING uses DEBUG && (DEV_SKIP_MENU != Shift)

/// Top-level game states. Later steps only APPEND values (e.g. ART_TEST in Step 05).
enum GameState {
    BOOT,
    MENU,
    LOADING,
    PLAYING,
    PAUSED,
    RENDER_TEST,    // Step 03 test scene (DEBUG only, entered after LOADING; console `rtest on|off`)
    ART_TEST,       // Step 05 art test scene (console `art test [on|off]`)
    MAP_DEMO,       // Step 08 map + chunk renderer demo (console `map demo [on|off]`)
    WORLD_DEMO,     // Step 11 overworld streaming demo: free camera over the generated world (console `world demo`)
    ANIM_TEST,      // Step 14 layered rig viewer (console `animtest [clip] [dir]`, `animtest off`)
    UI_DEMO         // Step 17 UI kit demo: every widget, drag-and-drop, focus (console `uidemo`)
}

/// @function util_state_name(state)
/// @param {Real} state A GameState value
/// @returns {String} Readable name, or "STATE_<n>" for values this function does not know yet
function util_state_name(_state) {
    switch (_state) {
        case GameState.BOOT:    return "BOOT";
        case GameState.MENU:    return "MENU";
        case GameState.LOADING: return "LOADING";
        case GameState.PLAYING: return "PLAYING";
        case GameState.PAUSED:  return "PAUSED";
        case GameState.RENDER_TEST: return "RENDER_TEST";
        case GameState.ART_TEST: return "ART_TEST";
        case GameState.MAP_DEMO: return "MAP_DEMO";
        case GameState.WORLD_DEMO: return "WORLD_DEMO";
        case GameState.ANIM_TEST: return "ANIM_TEST";
        case GameState.UI_DEMO: return "UI_DEMO";
    }
    return "STATE_" + string(_state);
}

/// TEMPORARY (freeze hunt, 2026-12-09): true skips sim_update in obj_game Step. Set back to false when done.
#macro SIM_DEBUG_OFF false
