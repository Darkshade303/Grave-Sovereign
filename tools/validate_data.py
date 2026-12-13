"""validate_data.py — validate every JSON file under datafiles/data/ (Step 04). Standard library only.

Usage (PowerShell, any folder):
    python tools\\validate_data.py                      every file in datafiles/data/ (selftest/ fixtures skipped)
    python tools\\validate_data.py --file <path>        one file; schema picked by name (balance.json, input.json,
                                                       text/<lang>.json, structures.json,
                                                       appearance.json, ...) or forced with --schema
Output: one line per problem in the GML loader's format `file :: id :: field :: message` (prefixed ERROR/WARN),
then `validate_data: N files, E errors, W warnings`. Exit code 1 on any error.

Extending (later steps): add a schema function + an entry in SCHEMAS for each new content file, and a line in
CROSS_REFS for every field that names ids of another file (docs/systems/dev_tools.md).
"""
from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path
from typing import Any, Callable

ROOT = Path(__file__).resolve().parent.parent
DATA = ROOT / "datafiles" / "data"
SKIP_DIRS = {"selftest"}                     # deliberately broken fixtures of the GML selftests

ID_RE = re.compile(r"^[a-z][a-z0-9_]*$")
TEXT_KEY_RE = re.compile(r"^[a-z0-9_]+$")


class Report:
    def __init__(self) -> None:
        self.errors = 0
        self.warns = 0
        self.lines: list[str] = []

    def error(self, file: str, rid: str, fld: str, msg: str) -> None:
        self.errors += 1
        self.lines.append(f"ERROR {file} :: {rid} :: {fld} :: {msg}")

    def warn(self, file: str, rid: str, fld: str, msg: str) -> None:
        self.warns += 1
        self.lines.append(f"WARN  {file} :: {rid} :: {fld} :: {msg}")


sys.path.insert(0, str(Path(__file__).resolve().parent / "items"))
import budget as gear_budget  # noqa: E402  (Step 33)

def type_name(v: Any) -> str:
    if isinstance(v, bool):
        return "bool"
    if isinstance(v, (int, float)):
        return "number"
    if isinstance(v, str):
        return "string"
    if isinstance(v, list):
        return "array"
    if isinstance(v, dict):
        return "object"
    return "null"


# ------------------------------------------------------------------------------------------- balance.json

# path -> (type, min, max). Later steps add their keys here (and in docs/schemas/balance.md).
BALANCE_KEYS: dict[str, tuple[str, float | None, float | None]] = {
    "schema": ("number", 1, None),
    # Step 54: fire
    "fire.cap.total": ("number", 0, None),
    "fire.cap.structures": ("number", 0, None),
    "fire.cap.tiles": ("number", 0, None),
    "fire.tick_hz": ("number", 0, None),
    "fire.budget_ms": ("number", 0, None),
    "fire.near_tiles": ("number", 0, None),
    "fire.spread.base": ("number", 0, None),
    "fire.spread.base_tile": ("number", 0, None),
    "fire.stage.flames": ("number", 0, None),
    "fire.stage.collapse": ("number", 0, None),
    "fire.ignite_intensity": ("number", 0, None),
    "fire.intensity_regain": ("number", 0, None),
    "fire.rain_extinguish": ("number", 0, None),
    "fire.bucket": ("number", 0, None),
    "fire.bucket_cooldown_s": ("number", 0, None),
    "fire.torch_hold_s": ("number", 0, None),
    "fire.throw_tiles": ("number", 0, None),
    "fire.hit_ignite_chance": ("number", 0, None),
    "fire.lightning_chance": ("number", 0, None),
    "fire.ref_hp": ("number", 0, None),
    "fire.max_age_min": ("number", 0, None),
    "fire.shell_hours": ("number", 0, None),
    "fire.casualty_chance": ("number", 0, None),
    "fire.haul_units": ("number", 0, None),
    "fire.haul_labour": ("number", 0, None),
    "fire.fighter_share": ("number", 0, None),
    "fire.response_min": ("number", 0, None),
    "fire.trip_min": ("number", 0, None),
    "fire.homeless_days": ("number", 0, None),
    "fire.ruin_clear_days": ("number", 0, None),
    "fire.scorch_regrow_days": ("array", None, None),
    "fire.lights": ("number", 0, None),
    "fire.prosperity.home": ("number", 0, None),
    "fire.prosperity.work": ("number", 0, None),
    "fire.prosperity.civic": ("number", 0, None),
    "fire.prosperity.days": ("number", 0, None),
    "fire.timber_factor": ("number", 0, None),
    "fire.timber_days": ("number", 0, None),
    "fire.season.spring": ("number", 0, None),
    "fire.season.summer": ("number", 0, None),
    "fire.season.autumn": ("number", 0, None),
    "fire.season.winter": ("number", 0, None),
    "fire.weather.clear": ("number", 0, None),
    "fire.weather.cloudy": ("number", 0, None),
    "fire.weather.fog": ("number", 0, None),
    "fire.weather.rain": ("number", 0, None),
    "fire.weather.storm": ("number", 0, None),
    "fire.weather.snow": ("number", 0, None),
    "fire.weather.ash": ("number", 0, None),
    "fire.materials.thatch.flammability": ("number", 0, None),
    "fire.materials.thatch.minutes": ("array", None, None),
    "fire.materials.canvas.flammability": ("number", 0, None),
    "fire.materials.canvas.minutes": ("array", None, None),
    "fire.materials.wood.flammability": ("number", 0, None),
    "fire.materials.wood.minutes": ("array", None, None),
    "fire.materials.timber_stone.flammability": ("number", 0, None),
    "fire.materials.timber_stone.minutes": ("array", None, None),
    "fire.materials.stone.flammability": ("number", 0, None),
    "fire.materials.stone.minutes": ("array", None, None),
    "fire.tiles.crops": ("number", 0, None),
    "fire.tiles.grass_dry": ("number", 0, None),
    "fire.tiles.moor_heather": ("number", 0, None),
    "fire.tiles.forest_floor": ("number", 0, None),
    "fire.tiles.meadow": ("number", 0, None),
    "goals.reeval_min": ("number", 0, None),
    "goals.reeval_near_min": ("number", 0, None),
    "goals.min_dwell_min": ("number", 0, None),
    "goals.max_switches_per_day": ("number", 0, None),
    "goals.fallback_min": ("number", 0, None),
    "goals.unreachable_min": ("number", 0, None),
    "goals.gold_floor": ("number", 0, None),
    "goals.trade_capital": ("number", 0, None),
    "goals.trade_margin": ("number", 0, None),
    "goals.sell_margin": ("number", 0, None),
    "goals.need_floor.hunger": ("number", 0, None),
    "goals.need_floor.energy": ("number", 0, None),
    "goals.need_floor.social": ("number", 0, None),
    "goals.need_floor.comfort": ("number", 0, None),
    "planner.max_depth": ("number", 0, None),
    "planner.max_nodes": ("number", 0, None),
    "planner.budget_ms.active_near": ("number", 0, None),
    "planner.budget_ms.far": ("number", 0, None),
    "planner.neg_cache_min": ("number", 0, None),
    "planner.cache_cap": ("number", 0, None),
    "goals.gear_price": ("array", None, None),
    "npc.max_present": ("number", 0, None),
    "npc.max_per_town": ("number", 0, None),
    "npc.traits_per_npc": ("number", 0, None),
    "npc.class_cap": ("number", 0, None),
    "npc.notables_per_tier": ("array", None, None),
    "npc.guard_min_by_tier": ("array", None, None),
    "npc.guard_mix_by_tier": ("array", None, None),
    "npc.level_ranges.trade": ("array", None, None),
    "npc.level_ranges.guard": ("array", None, None),
    "npc.level_ranges.adventurer": ("array", None, None),
    "npc.level_ranges.elite": ("array", None, None),
    "npc.spec_class_mult.farming.farmer": ("number", 0, None),
    "npc.spec_class_mult.mining.blacksmith": ("number", 0, None),
    "npc.spec_class_mult.trade.merchant": ("number", 0, None),
    "npc.spec_class_mult.fishing.farmer": ("number", 0, None),
    "npc.culture_class_mult.imperial.cleric": ("number", 0, None),
    "npc.culture_class_mult.imperial.knight": ("number", 0, None),
    "npc.culture_class_mult.frontier.ranger": ("number", 0, None),
    "npc.culture_class_mult.frontier.bard": ("number", 0, None),
    "npc.culture_class_mult.outlaw.rogue": ("number", 0, None),
    "npc.culture_class_mult.outlaw.cleric": ("number", 0, None),
    "npc.culture_class_mult.outlaw.knight": ("number", 0, None),
    "npc.culture_class_mult.peasant.farmer": ("number", 0, None),
    "prologue.start_season": ("number", None, None),
    "prologue.start_day": ("number", None, None),
    "prologue.start_hm": ("string", None, None),
    "prologue.march_speed": ("number", None, None),
    "prologue.injured_hp": ("number", None, None),
    "prologue.pelt_damage": ("number", None, None),
    "prologue.pelt_veg_damage": ("number", 0, 1), "prologue.pelt_rock_damage": ("number", 0, 1),
    "prologue.pelt_hit_gap_s": ("number", 0, None),
    "prologue.pelt_floor": ("number", None, None),
    "prologue.pelt_cap": ("number", None, None),
    "prologue.pelt_range_tiles": ("number", None, None),
    "prologue.pelt_travel_px": ("number", None, None),
    "prologue.pelt_cooldown_s": ("number", None, None),
    "prologue.jeer_gap_s": ("number", None, None),
    "prologue.bg_scholar_xp": ("number", None, None),
    "prologue.bg_survivor_hp": ("number", None, None),
    "prologue.bg_liar_haggle": ("number", None, None),
    "prologue.trait_unbroken_cc": ("number", None, None),
    "prologue.trait_cold_regen": ("number", None, None),
    "prologue.trait_cold_taint": ("number", None, None),
    "prologue.trait_survivor_dodge": ("number", None, None),
    "quests.track_max": ("number", 1, 8),
    "quests.toast_queue": ("number", 1, 8),
    "quests.reach_hz": ("number", 1, 60),
    "quests.advance_delay_s": ("number", 0, 5),
    "quests.repeat_cooldown_h": ("number", 0, None),
    "dialogue.pause_world": ("bool", None, None),
    "dialogue.camera_lean": ("number", None, None),
    "dialogue.speed": ("string", None, None),
    "dialogue.cps.slow": ("number", None, None),
    "dialogue.cps.normal": ("number", None, None),
    "dialogue.cps.fast": ("number", None, None),
    "dialogue.auto_s_per_char": ("number", None, None),
    "dialogue.auto_base_s": ("number", None, None),
    "dialogue.bands.hostile": ("number", None, None),
    "dialogue.bands.wary": ("number", None, None),
    "dialogue.bands.friendly": ("number", None, None),
    "dialogue.bands.trusted": ("number", None, None),
    "dialogue.bark_npc_cooldown_s": ("number", None, None),
    "dialogue.bark_gap_s": ("number", None, None),
    "dialogue.bark_max_visible": ("number", None, None),
    "dialogue.bark_range_tiles": ("number", None, None),
    "dialogue.bark_base_s": ("number", None, None),
    "dialogue.bark_s_per_char": ("number", None, None),
    "dialogue.bark_scan_hz": ("number", None, None),
    "dialogue.bark_idle_min_s": ("number", None, None),
    "dialogue.bark_idle_span_s": ("number", None, None),
    "dialogue.bark_low_hp": ("number", None, None),
    "core.log.ring_size": ("number", 16, 10000),
    "core.sched.budget_ms": ("number", 0.05, None),
    "core.sched.catchup_cap": ("number", 1, None),
    "rng.master_seed": ("number", 0, None),
    "camera.follow_k": ("number", 0.0001, None),
    "camera.shake_decay": ("number", 0.0001, None),
    "camera.shake_max_px": ("number", 0, None),
    "camera.player_follow_s": ("number", 0.01, 2),
    "camera.lookahead_px": ("number", 0, 96),
    "camera.lookahead_mouse_px": ("number", 1, 1000),
    "render.rq_capacity": ("number", 1, 65535),
    "render.rq_margin": ("number", 0, None),
    "art.preload_budget_mib": ("number", 1, 2048),
    "art.max_resident_mib": ("number", 1, 8192),
    "art.load_ms": ("number", 0.1, 100),
    "art.unload_after_min": ("number", 0, None),
    "save.autosave_interval_s": ("number", 0, None),
    "save.budget_ms": ("number", 1, None),
    "chunk.bakes_per_frame": ("number", 1, 16),
    "chunk.bake_ms": ("number", 0.1, 50),
    "chunk.cache_surfaces": ("number", 4, 1024),
    "structures.roof_fade_s": ("number", 0.01, 5),
    "structures.roof_alpha_inside": ("number", 0, 1),
    "structures.roof_hysteresis_px": ("number", 0, 8),
    "structures.door_reach_px": ("number", 4, 64),
    "structures.door_anim_s": ("number", 0.01, 2),
    "nav.nodes_per_frame": ("number", 16, 5000),
    "nav.ms_per_frame": ("number", 0.05, 16),
    "nav.ms_cap": ("number", 0.1, 32),
    "nav.window": ("number", 32, 192),
    "nav.window_margin": ("number", 0, 64),
    "nav.max_nodes": ("number", 64, 36864),
    "nav.epsilon": ("number", 1, 5),
    "nav.cache_size": ("number", 0, 512),
    "nav.field_pool": ("number", 1, 16),
    "nav.field_window": ("number", 16, 192),
    "nav.field_expire_s": ("number", 0.5, 600),
    "nav.leg_tiles": ("number", 16, 160),
    "nav.stuck_progress_tiles": ("number", 0.05, 8),
    "nav.stuck_window_s": ("number", 0.1, 10),
    "nav.stuck_fails": ("number", 1, 20),
    "nav.stale_s": ("number", 1, 3600),
    "world.stream_radius": ("number", 2, 6),
    "world.loads_per_frame": ("number", 1, 16),
    "world.load_ms": ("number", 0.1, 16),
    "world.region_hysteresis": ("number", 0, 16),
    "world.track_hz": ("number", 1, 60),
    "world.fade_s": ("number", 0.01, 5),
    "world.load_budget_s": ("number", 0.1, 60),
    "world.discover_radius": ("number", 0, 4),
    "world.warm_radius": ("number", 0, 4),
    # Step 12: clock (time.*) and weather (weather.*); string / array keys get extra checks in _balance_time_weather
    "time.scale": ("number", 0, 600),
    "time.start.year": ("number", 1, None),
    "time.start.season": ("string", None, None),
    "time.start.day": ("number", 1, 28),
    "time.start.hour": ("number", 0, 23),
    "time.start.minute": ("number", 0, 59),
    "time.dawn.spring": ("string", None, None),
    "time.dawn.summer": ("string", None, None),
    "time.dawn.autumn": ("string", None, None),
    "time.dawn.winter": ("string", None, None),
    "time.dusk.spring": ("string", None, None),
    "time.dusk.summer": ("string", None, None),
    "time.dusk.autumn": ("string", None, None),
    "time.dusk.winter": ("string", None, None),
    "time.pause_states": ("array", None, None),
    "time.moon_cycle_days": ("number", 1, 112),
    "time.moon_phases": ("number", 1, 32),
    "time.warp_slice_min": ("number", 1, 60),
    "time.warp_ms": ("number", 0.5, 50),
    "weather.block_hours": ("number", 0.5, 24),
    "weather.checkpoint_blocks": ("number", 1, 64),
    "weather.ramp_s": ("number", 0.1, 600),
    "weather.region_ramp_s": ("number", 0.1, 600),
    "weather.particles_max": ("number", 0, 1500),
    "weather.lightning_min_s": ("number", 0.5, 600),
    "weather.lightning_max_s": ("number", 0.5, 600),
    "weather.lightning_alpha": ("number", 0, 1),
    "weather.lightning_fade_s": ("number", 0.01, 5),
    "weather.default_region": ("string", None, None),
    "actors.budget_ms": ("number", 0.1, 16),
    "actors.hash_cell": ("number", 16, 512),
    "sim.radius.active": ("number", 64, 4096),
    "sim.radius.near": ("number", 64, 16384),
    "sim.hyst": ("number", 1, 2),
    "sim.dwell_frames": ("number", 0, 600),
    "sim.cap_active": ("number", 1, 1000),
    "sim.view_margin": ("number", 0, 512),
    "sim.tier_every": ("number", 1, 60),
    "sim.budget_ms.total": ("number", 0.5, 16),
    "sim.budget_ms.manager": ("number", 0.05, 8),
    "sim.budget_ms.active": ("number", 0.1, 16),
    "sim.budget_ms.near": ("number", 0.1, 16),
    "sim.budget_ms.far": ("number", 0.1, 16),
    "sim.budget_ms.far_floor": ("number", 0.05, 16),
    "sim.far.min": ("number", 1, 60),
    "sim.far.max": ("number", 1, 126),
    "sim.materialise_per_frame": ("number", 1, 64),
    "sim.dematerialise_per_frame": ("number", 1, 64),
    "sim.catchup.step_min": ("number", 10, 10),
    "sim.catchup.ms_per_frame": ("number", 1, 100),
    "sim.fight.exponent": ("number", 1, 6),
    "sim.fight.rounds": ("number", 1, 10),
    "sim.road_speed": ("number", 0.1, 4),
    "sim.short_hop_tiles": ("number", 1, 64),
    "sim.route_cache": ("number", 8, 4096),
    "sim.wander_px": ("number", 0, 1000),
    "chronicle.cap": ("number", 10, 100000),
    "gossip.carrier_jobs": ("array", None, None),
    "gossip.carrier_classes": ("array", None, None),
    "memory.capacity": ("number", 0, 100000),
    "memory.hop_confidence": ("number", 0, 1),
    "memory.min_effective": ("number", 0, 1),
    "memory.react_threshold": ("number", 0, 1),
    "memory.react_cooldown_days": ("number", 0, 100000),
    "memory.witness.public_fraction": ("number", 0, 1),
    "memory.witness.public_tiles": ("number", 0, 100000),
    "memory.witness.max_per_event": ("number", 0, 100000),
    "gossip.share_prob": ("number", 0, 1),
    "gossip.distort.base": ("number", 0, 1),
    "gossip.distort.per_hop": ("number", 0, 1),
    "gossip.gossip_trait_bonus": ("number", 0, 1),
    "gossip.max_hops": ("number", 0, 100000),
    "gossip.bard_mult": ("number", 0, 100),
    "gossip.bard_sig_mult": ("number", 0, 100),
    "gossip.bard_audience": ("number", 0, 100000),
    "gossip.carrier_top_n": ("number", 0, 100000),
    "gossip.max_share_per_hour": ("number", 0, 100000),
    "gossip.exaggerate": ("number", 0, 100),
    "gossip.drop_conf": ("number", 0, 1),
    "gossip.misattribute_share": ("number", 0, 1),
    "gossip.k": ("number", 0, 100),
    "gossip.density_pop": ("number", 0, 100000),
    "gossip.diffuse_min_sig": ("number", 0, 1),
    "gossip.diffuse_min_conf": ("number", 0, 1),
    "gossip.diffuse_top": ("number", 0, 100000),
    "gossip.carrier_tiles_per_hour": ("number", 0, 100000),
    "gossip.carrier_neighbours": ("number", 0, 100000),
    "gossip.carrier_per_day": ("number", 0, 100000),
    "gossip.carrier_start_hour": ("number", 0, 100000),
    "gossip.carrier_window_hours": ("number", 0, 100000),
    "gossip.crier_posts": ("number", 0, 100000),
    "gossip.recipients": ("number", 0, 100000),
    "rep.weights.notable": ("number", 0, 100),
    "rep.weights.guard": ("number", 0, 100),
    "rep.weights.other": ("number", 0, 100),
    "chronicle.protect_significance": ("number", 0, 1),
    "chronicle.protect_days": ("number", 0, 100000),
    "chronicle.evict_fraction": ("number", 0, 1),
    "chronicle.page": ("number", 0, 100000),
    "chronicle.board": ("number", 0, 100000),
    "relations.max_edges": ("number", 0, 100000),
    "relations.budget": ("number", 0, 100000),
    "relations.decay_days": ("number", 0, 100000),
    "relations.family": ("number", 0, 100000),
    "relations.colleague": ("number", 0, 100000),
    "relations.household_max": ("number", 0, 100000),
    "relations.talk": ("number", -100, 100),
    "relations.help": ("number", -100, 100),
    "relations.fight": ("number", -100, 100),
    "relations.theft": ("number", -100, 100),
    "relations.friend_mourn": ("number", 0, 100000),
    "actors.near_hz": ("number", 1, 60),
    "actors.starve_frames": ("number", 2, 600),
    "actors.check_every": ("number", 1, 256),
    "actors.push_speed": ("number", 0, 400),
    "actors.knockback_decay": ("number", 0, 100),
    "actors.view_margin": ("number", 0, 256),
    "actors.facing_bias": ("number", 1, 4),
    "actors.spawn_nudge_tiles": ("number", 0, 16),
    "actors.death_timeout_s": ("number", 0.1, 60),
    "actors.shadow_alpha": ("number", 0, 1),
    "player.walk_speed": ("number", 1, 400),
    "player.accel_frames": ("number", 1, 60),
    "player.stop_frames": ("number", 1, 60),
    "player.aim_mouse_s": ("number", 0, 60),
    "player.aim_hysteresis_deg": ("number", 0, 40),
    "player.aim_origin_dy": ("number", -32, 0),
    "player.dodge_px": ("number", 0, 160),
    "player.dodge_cost": ("number", 0, 1000),
    "player.dodge_cooldown_s": ("number", 0, 5),
    "player.iframe_start_s": ("number", 0, 2),
    "player.iframe_end_s": ("number", 0, 2),
    "player.stamina_max": ("number", 1, 10000),
    "player.stamina_regen": ("number", 0, 10000),
    "player.stamina_delay_s": ("number", 0, 10),
    "player.sprint_enabled": ("bool", None, None),
    "player.sprint_mult": ("number", 1, 4),
    "player.sprint_cost": ("number", 0, 1000),
    "player.start_search_tiles": ("number", 1, 128),
    "player.unstick_tiles": ("number", 1, 32),
    "interact.range_px": ("number", 4, 256),
    "interact.refresh_hz": ("number", 1, 60),
    "interact.cone_deg": ("number", 1, 180),
    "interact.near_px": ("number", 0, 64),
    "interact.keep_margin": ("number", 0, 1),
    "interact.query_px": ("number", 16, 512),
    "interact.door_scan_px": ("number", 16, 256),
    "interact.cell": ("number", 16, 512),
    "interact.message_s": ("number", 0.5, 30),
    # Step 18: stats / progression scalars (stats.defs.* and stats.per_point.* are checked by _balance_stats)
    "spells.mana_regen_pause_s": ("number", 0, None),
    "spells.gcd_s": ("number", 0, None),
    "spells.cooldown_floor_s": ("number", 0, None),
    "spells.move_mult_cast": ("number", 0, None),
    "spells.move_mult_channel": ("number", 0, None),
    "spells.interrupt_min_cast_s": ("number", 0, None),
    "spells.interrupt_hit_frac": ("number", 0, None),
    "spells.interrupt_cd_cap_s": ("number", 0, None),
    "spells.cancel_refund": ("number", 0, None),
    "spells.channel_range_slack": ("number", 0, None),
    "spells.xp_rate": ("number", 0, None),
    "spells.xp_base": ("number", 0, None),
    "spells.xp_growth": ("number", 0, None),
    "spells.level_cap": ("number", 0, None),
    "spells.pick_radius_px": ("number", 0, None),
    "spells.pool_casts": ("number", 0, None),
    "spells.pool_zones": ("number", 0, None),
    "spells.evo_price_mult": ("number", 0, None),
    "spells.evo_price_div": ("number", 1, None),
    "spells.evo_free_until": ("number", 0, None),
    "spells.affinity_levels_per_pct": ("number", 1, None),
    "spells.affinity_pct": ("number", 0, 1),
    "spells.recent_max": ("number", 1, 32),
    "corpses.life_days.tiny": ("number", 0, None),
    "corpses.life_days.small": ("number", 0, None),
    "corpses.life_days.medium": ("number", 0, None),
    "corpses.life_days.large": ("number", 0, None),
    "corpses.life_days.huge": ("number", 0, None),
    "corpses.fresh_below": ("number", 0, None),
    "corpses.rotting_below": ("number", 0, None),
    "corpses.fade_from": ("number", 0, None),
    "corpses.per_chunk": ("number", 0, None),
    "corpses.draw_max": ("number", 0, None),
    "corpses.interact_px": ("number", 0, None),
    "corpses.rate.summer": ("number", 0, None),
    "corpses.rate.winter": ("number", 0, None),
    "corpses.rate.rain": ("number", 0, None),
    "corpses.rate.snow": ("number", 0, None),
    "souls.cap": ("number", 0, None),
    "souls.per_level": ("number", 0, None),
    "souls.harvest_blocks_raise": ("bool", None, None),
    "souls.rarity.normal": ("number", 0, None),
    "souls.rarity.elite": ("number", 0, None),
    "souls.rarity.champion": ("number", 0, None),
    "souls.rarity.boss": ("number", 0, None),
    "souls.stage.fresh": ("number", 0, None),
    "souls.stage.rotting": ("number", 0, None),
    "souls.stage.bones": ("number", 0, None),
    "raise.fail_base": ("number", 0, None),
    "raise.fail_per_level": ("number", 0, None),
    "raise.fail_decay": ("number", 0, None),
    "raise.level_pct": ("number", 0, None),
    "raise.level_pct_per_spell_level": ("number", 0, None),
    "raise.quality_floor": ("number", 0, None),
    "raise.spawn_protect_s": ("number", 0, None),
    "raise.souls_from_tier": ("number", 0, None),
    "legion.tier_cost": ("array", None, None),
    "legion.soul_cost": ("array", None, None),
    "legion.limit_steps": ("array", None, None),
    "legion.limit_max": ("number", 0, None),
    "legion.hall_cap": ("number", 0, None),
    "legion.summon_s": ("number", 0, None),
    "legion.summon_px": ("number", 0, None),
    "legion.stored_heal_pct": ("number", 0, None),
    "legion.active_regen_pct": ("number", 0, None),
    "legion.regen_delay_s": ("number", 0, None),
    "legion.portal_px": ("number", 0, None),
    "legion.aggressive_px": ("number", 0, None),
    "legion.aggressive_leash_px": ("number", 0, None),
    "legion.defensive_px": ("number", 0, None),
    "legion.defensive_leash_px": ("number", 0, None),
    "legion.support_px": ("number", 0, None),
    "legion.passive_avoid_px": ("number", 0, None),
    "legion.protect_hero_hp": ("number", 0, None),
    "legion.threat_s": ("number", 0, None),
    "legion.recall_px": ("number", 0, None),
    "legion.recall_cooldown_s": ("number", 0, None),
    "legion.repath_move_px": ("number", 0, None),
    "legion.stuck_s": ("number", 0, None),
    "legion.stuck_px": ("number", 0, None),
    "legion.nopath_s": ("number", 0, None),
    "legion.teleport_px": ("number", 0, None),
    "legion.teleport_lock_s": ("number", 0, None),
    "legion.follow_px": ("array", None, None),
    "legion.xp_hero_min": ("number", 0, 1),
    "legion.xp_next_mult": ("number", 0, None),
    "legion.bond_max": ("number", 0, None),
    "legion.bond_per_s": ("number", 0, None),
    "legion.bond_range_px": ("number", 0, None),
    "legion.bond_per_kill": ("number", 0, None),
    "legion.bond_stat": ("number", 0, None),
    "legion.trait_first_base": ("number", 0, None),
    "legion.trait_first_q": ("number", 0, None),
    "legion.trait_second_q": ("number", 0, None),
    "legion.trait_negative_below": ("number", 0, None),
    "legion.trait_max": ("number", 0, None),
    "legion.name_max": ("number", 0, None),
    "legion.dismantle_pct": ("number", 0, None),
    "legion.dismantle_min_tier": ("number", 0, None),
    "legion.evolve_s": ("number", 0, None),
    "legion.hud_compact_above": ("number", 0, None),
    "spells.taint.raise_dead": ("number", 0, None),
    "spells.taint.soul_harvest": ("number", 0, None),
    "spells.taint.life_drain": ("number", 0, None),
    "spells.taint.corpse_explosion": ("number", 0, None),
    "spells.taint.curse_of_weakness": ("number", 0, None),
    "spells.taint.bone_spike": ("number", 0, None),
    "spells.taint.grave_chill": ("number", 0, None),
    "spells.taint.bone_shard": ("number", 0, None),
    "spells.taint.spectral_ward": ("number", 0, None),
    "stats.attr_cap": ("number", 1, 1000),
    "stats.start_points": ("number", 0, 1000),
    "stats.max_mods": ("number", 8, 128),
    "stats.milestone_every": ("number", 1, 100),
    "stats.milestone_mult": ("number", 0, 100),
    "progression.level_cap": ("number", 2, 1000),
    "progression.xp_base": ("number", 1, None),
    "progression.xp_exp": ("number", 0.1, 5),
    "progression.kills_per_level": ("array", None, None),
    "progression.diff_up_step": ("number", 0, 1),
    "progression.diff_up_cap": ("number", 1, 10),
    "progression.diff_flat_below": ("number", 0, 100),
    "progression.diff_down_step": ("number", 0, 1),
    "progression.diff_down_floor": ("number", 0, 1),
    "progression.attr_points": ("number", 0, 100),
    "progression.skill_points": ("number", 0, 100),
    "progression.skill_from_level": ("number", 1, 1000),
    "progression.tenth_every": ("number", 1, 1000),
    "progression.tenth_attr_points": ("number", 0, 100),
    "progression.tenth_skill_points": ("number", 0, 100),
    "progression.spell_tier_every": ("number", 1, 1000),
    "progression.spell_tier_max": ("number", 1, 100),
    "progression.respec_free_until": ("number", 0, 1000),
    "progression.respec_souls_div": ("number", 1, None),
    "tree.respec_free_until": ("number", 0, None),
    "tree.respec_souls_div": ("number", 1, None),
    "tree.max_rank": ("number", 1, 5),
    "tree.overlap_cells": ("number", 0, 2),
    "tree.known_systems": ("array", None, None),
    "progression.kill_xp_kinds": ("array", None, None),
    # Step 19: combat core (docs/schemas/balance.md, docs/systems/combat.md)
    "ai.think_frames": ("number", 0, 10000),
    "ai.cone_half_deg": ("number", 0, 10000),
    "ai.near_aware_px": ("number", 0, 10000),
    "ai.los_per_frame": ("number", 0, 10000),
    "ai.leash_px": ("number", 0, 10000),
    "ai.leash_max_px": ("number", 0, 10000),
    "ai.return_ignore_s": ("number", 0, 10000),
    "ai.home_regen_s": ("number", 0, 10000),
    "ai.home_px": ("number", 0, 10000),
    "ai.investigate_look_s": ("number", 0, 10000),
    "ai.lost_sight_s": ("number", 0, 10000),
    "ai.travel_ray_s": ("number", 0.05, 2),
    "ai.repath_s": ("number", 0, 10000),
    "ai.repath_move_px": ("number", 0, 10000),
    "ai.alert_hop_s": ("number", 0, 10000),
    "ai.howl_radius_px": ("number", 0, 10000),
    "ai.howl_s": ("number", 0, 10000),
    "ai.morale_ally_death": ("number", 0, 10000),
    "ai.morale_penalty": ("number", 0, 10000),
    "ai.morale_flee": ("number", 0, 10000),
    "ai.morale_radius_px": ("number", 0, 10000),
    "ai.outnumber_radius_px": ("number", 0, 10000),
    "ai.flee_min_s": ("number", 0, 10000),
    "ai.flee_max_s": ("number", 0, 10000),
    "ai.no_initiate_level_gap": ("number", 0, 10000),
    "ai.ranged_px": ("number", 0, 10000),
    "ai.ranged_min_px": ("number", 0, 10000),
    "ai.charge_min_px": ("number", 0, 10000),
    "ai.charge_pause_s": ("number", 0, 10000),
    "ai.charge_speed_mult": ("number", 0, 10000),
    "ai.charge_damage_mult": ("number", 0, 10000),
    "ai.charge_cooldown_s": ("number", 0, 10000),
    "spawn.cap_max": ("number", 0, 10000),
    "spawn.activate_px": ("number", 0, 10000),
    "spawn.interval_s": ("number", 0, 10000),
    "spawn.tries": ("number", 0, 10000),
    "spawn.retry_s": ("number", 0, 10000),
    "spawn.min_player_px": ("number", 0, 10000),
    "spawn.cam_margin_px": ("number", 0, 10000),
    "spawn.respawn_s": ("number", 0, 10000),
    "spawn.respawn_jitter": ("number", 0, 10000),
    "spawn.respawn_gap_s": ("number", 0, 10000),
    "spawn.elite_chance": ("number", 0, 10000),
    "spawn.art_wait_s": ("number", 0, 10000),
    "spawn.pack_min": ("number", 0, 10000),
    "spawn.pack_max": ("number", 0, 10000),
    "spawn.gold_per_level": ("number", 0, 10000),
    "combat.variance": ("number", 0, 0.5),
    "combat.mitigation_k": ("number", 1, None),
    "combat.mitigation_min_x": ("number", -99, 0),
    "combat.hero_iframes_s": ("number", 0, 5),
    "combat.status_resist_cap": ("number", 0, 1),
    "combat.stun_dr_window_s": ("number", 0, 60),
    "combat.stun_dr_factor": ("number", 0, 1),
    "combat.corpse_cap": ("number", 1, 10000),
    "combat.training_restore_s": ("number", 0, 600),
    "combat.contributors": ("number", 1, 4),
    "combat.projectiles_cap": ("number", 1, 4096),
    "combat.effects_cap": ("number", 1, 4096),
    "combat.particles_cap": ("number", 1, 20000),
    "death.fade_s": ("number", 0.1, 10),
    "death.respawn_fade_s": ("number", 0.05, 5),
    "death.protect_s": ("number", 0, 30),
    "death.sample_s": ("number", 0.1, 10),
    "death.penalty.light.pct": ("number", 0, 1),
    "death.penalty.light.days": ("number", 0.1, 365),
    "death.penalty.normal.pct": ("number", 0, 1),
    "death.penalty.normal.days": ("number", 0.1, 365),
    "death.penalty.harsh.pct": ("number", 0, 1),
    "death.penalty.harsh.days": ("number", 0.1, 365),
    "death.remains_hold_s": ("number", 0, 10),
    "death.remains_range_px": ("number", 4, 128),
    "death.beam_alpha": ("number", 0, 1),
    "death.arrow_margin": ("number", 0, 128),
    "death.shrine_hold_s": ("number", 0, 10),
    "death.shrine_range_px": ("number", 4, 128),
    "death.rest_hostile_px": ("number", 0, 2000),
    "death.rest_hours_a": ("number", 1, 24),
    "death.rest_hours_b": ("number", 1, 24),
    "death.rest_hours_c": ("number", 1, 24),
    "taint.decay_per_hour": ("number", 0, 100),
    "taint.legion_cost_mult": ("number", 0, 100),
    "taint.disguise_max": ("number", 1, 64),
    "items.level_req_offset": ("number", 0, 100),
    "items.max_ilvl": ("number", 1, 100),
    "items.default_stream": ("string", None, None),
    "items.quality.poor.stat": ("number", 0, 1000),
    "items.quality.poor.value": ("number", 0, 1000),
    "items.quality.poor.weight": ("number", 0, 1000),
    "items.quality.normal.stat": ("number", 0, 1000),
    "items.quality.normal.value": ("number", 0, 1000),
    "items.quality.normal.weight": ("number", 0, 1000),
    "items.quality.fine.stat": ("number", 0, 1000),
    "items.quality.fine.value": ("number", 0, 1000),
    "items.quality.fine.weight": ("number", 0, 1000),
    "items.quality.superior.stat": ("number", 0, 1000),
    "items.quality.superior.value": ("number", 0, 1000),
    "items.quality.superior.weight": ("number", 0, 1000),
    "items.quality.masterwork.stat": ("number", 0, 1000),
    "items.quality.masterwork.value": ("number", 0, 1000),
    "items.quality.masterwork.weight": ("number", 0, 1000),
    "combat.budget_ms": ("number", 0.01, None),
    "combat.debug_shape_s": ("number", 0, 10),
    "combat.hitstop.normal": ("number", 0, 30),
    "combat.hitstop.heavy": ("number", 0, 30),
    "combat.hitstop.slam": ("number", 0, 30),
    "combat.poise.hero": ("number", 1, 10000),
    "combat.poise.default": ("number", 1, 10000),
    "combat.poise.stagger_s": ("number", 0, 10),
    "combat.poise.regen": ("number", 0, 10000),
    "combat.poise.regen_delay_s": ("number", 0, 60),
    "combat.poise.windup_mult": ("number", 1, 10),
    "combat.xp_share.player": ("number", 0, 10),
    "combat.xp_share.minion": ("number", 0, 10),
    "combat.numbers.cap": ("number", 1, 256),
    "combat.numbers.rise_px": ("number", 0, 200),
    "combat.numbers.life_s": ("number", 0.05, 10),
    "combat.numbers.fade_s": ("number", 0, 10),
    "combat.numbers.merge_s": ("number", 0, 10),
    "combat.shake.scale": ("number", 0, 10),
    "combat.shake.max": ("number", 0, 1),
    "combat.noise.hit": ("number", 0, 10000),
    "combat.noise.impact": ("number", 0, 10000),
    "combat.noise.death": ("number", 0, 10000),
    "combat.aim_assist.strength": ("number", 0, 1),
    "combat.aim_assist.cone_deg": ("number", 0, 90),
    "combat.aim_assist.bias_deg": ("number", 0, 90),
    "combat.aim_assist.reach_mult": ("number", 0, 10),
    "combat.hero.weapon_base": ("number", 0, None),
    "combat.hero.per_level": ("number", 0, 10),
    "combat.hero.combo": ("array", None, None),
    "combat.hero.buffer_s": ("number", 0, 2),
    "combat.hero.chain_reset_s": ("number", 0, 10),
    "combat.hero.move_mult": ("number", 0, 1),
}

SEASONS = ["spring", "summer", "autumn", "winter"]
WEATHER_STATES = ["clear", "cloudy", "rain", "storm", "fog", "snow", "ash"]
GAME_STATES = {"BOOT", "MENU", "LOADING", "PLAYING", "PAUSED", "RENDER_TEST", "ART_TEST", "MAP_DEMO", "WORLD_DEMO",
               "ANIM_TEST"}
HM_RE = re.compile(r"^([01][0-9]|2[0-3]):[0-5][0-9]$")


def parse_hm(v: Any) -> int | None:
    if not isinstance(v, str) or not HM_RE.match(v):
        return None
    return int(v[:2]) * 60 + int(v[3:])


def _balance_time_weather(rel: str, flat: dict[str, Any], rep: Report) -> None:
    """Step 12: rules the key table cannot express (HH:MM strings, dusk after dawn, names)."""
    if flat.get("time.start.season") not in SEASONS and "time.start.season" in flat:
        rep.error(rel, "-", "time.start.season", f"must be one of {', '.join(SEASONS)}")
    for s in SEASONS:
        d, k = parse_hm(flat.get(f"time.dawn.{s}")), parse_hm(flat.get(f"time.dusk.{s}"))
        if f"time.dawn.{s}" in flat and d is None:
            rep.error(rel, "-", f"time.dawn.{s}", "must be HH:MM (00:00 .. 23:59)")
        if f"time.dusk.{s}" in flat and k is None:
            rep.error(rel, "-", f"time.dusk.{s}", "must be HH:MM (00:00 .. 23:59)")
        if d is not None and k is not None and k <= d:
            rep.error(rel, "-", f"time.dusk.{s}", "dusk must be after dawn")
    ps = flat.get("time.pause_states")
    if isinstance(ps, list):
        for v in ps:
            if v not in GAME_STATES:
                rep.error(rel, "-", "time.pause_states", f"unknown game state {json.dumps(v)}")
    lo, hi = flat.get("weather.lightning_min_s"), flat.get("weather.lightning_max_s")
    if type_name(lo) == "number" and type_name(hi) == "number" and lo > hi:
        rep.error(rel, "-", "weather.lightning_min_s", "must be <= weather.lightning_max_s")
    dr = flat.get("weather.default_region")
    climate = ROOT / "datafiles" / "data" / "climate.json"
    if isinstance(dr, str) and climate.exists():
        try:
            cids = {r.get("id") for r in json.loads(climate.read_text(encoding="utf-8-sig")).get("rows", []) if isinstance(r, dict)}
        except (json.JSONDecodeError, OSError, AttributeError):
            cids = set()
        if cids and dr not in cids:
            rep.error(rel, "-", "weather.default_region", f"'{dr}' is not an id in data/climate.json")


def flatten(node: Any, prefix: str = "") -> dict[str, Any]:
    out: dict[str, Any] = {}
    if isinstance(node, dict):
        for k, v in node.items():
            p = f"{prefix}.{k}" if prefix else k
            if isinstance(v, dict):
                out.update(flatten(v, p))
            else:
                out[p] = v
    return out


def schema_balance(rel: str, doc: Any, rep: Report, ids: dict[str, set[str]]) -> None:
    if not isinstance(doc, dict):
        rep.error(rel, "-", "-", "root must be an object")
        return
    flat = flatten(doc)
    for path, (typ, lo, hi) in BALANCE_KEYS.items():
        if path not in flat:
            rep.error(rel, "-", path, "missing (the game falls back to its default)")
            continue
        v = flat[path]
        if type_name(v) != typ:
            rep.error(rel, "-", path, f"expected {typ}, got {type_name(v)} ({json.dumps(v)})")
            continue
        if lo is not None and v < lo:
            rep.error(rel, "-", path, f"{v} is below the minimum {lo}")
        if hi is not None and v > hi:
            rep.error(rel, "-", path, f"{v} is above the maximum {hi}")
    for path in sorted(set(flat) - set(BALANCE_KEYS)):
        if path.startswith(BALANCE_DYNAMIC):
            continue                                   # checked by their own helpers (_balance_stats)
        rep.warn(rel, "-", path, "not in the validator's key table (add it to BALANCE_KEYS in tools/validate_data.py)")
    _balance_time_weather(rel, flat, rep)
    _balance_stats(rel, doc, rep)
    _balance_combat(rel, doc, rep)
    _balance_economy(rel, flat, rep)
    _balance_raids(rel, flat, rep)
    _balance_worldmap(rel, flat, rep)


def _balance_worldmap(rel: str, flat: dict, rep: Report) -> None:
    """Step 36: minimap, discovery and fast-travel numbers."""
    def num(path: str, lo: float, hi: float) -> None:
        v = flat.get(path)
        if not (isinstance(v, (int, float)) and not isinstance(v, bool) and lo <= v <= hi):
            rep.error(rel, "-", path, f"must be a number {lo}..{hi}")
    for k, lo, hi in (("default_zoom", 0, 2), ("enemy_radius_tiles", 1, 64), ("query_s", 0.05, 5), ("cache_chunks", 9, 256)):
        num(f"minimap.{k}", lo, hi)
    for k, lo, hi in (("reveal_radius", 6, 96), ("shrine_reveal_radius", 6, 256), ("reveal_s", 0.05, 5), ("pins_max", 0, 64),
                      ("walk_tiles_per_s", 0.1, 100)):
        num(f"worldmap.{k}", lo, hi)
    for k, lo, hi in (("shrine_range_tiles", 1, 64), ("free_under_tiles", 0, 4096), ("gold_per_tile", 0, 100),
                      ("gold_min", 0, 100000), ("tiles_per_soul", 1, 100000), ("soul_min", 0, 100000),
                      ("minutes_per_tile", 0, 10), ("combat_s", 0, 600)):
        num(f"fast_travel.{k}", lo, hi)
    z = flat.get("minimap.zoom_levels")
    if not (isinstance(z, list) and 1 <= len(z) <= 6 and all(isinstance(x, (int, float)) and 0.25 <= x <= 8 for x in z) and z == sorted(z)):
        rep.error(rel, "-", "minimap.zoom_levels", "must be 1..6 ascending numbers 0.25..8")
    t = flat.get("worldmap.threat_diffs")
    if not (isinstance(t, list) and len(t) == 6 and all(isinstance(x, int) for x in t) and t == sorted(t)):
        rep.error(rel, "-", "worldmap.threat_diffs", "must be six ascending integers (green, white, yellow, orange, red, skull)")
    if not isinstance(flat.get("fast_travel.from_anywhere"), bool):
        rep.error(rel, "-", "fast_travel.from_anywhere", "must be true or false")


def _balance_raids(rel: str, flat: dict, rep: Report) -> None:
    """Step 53: the outcome table must be ordered and inside 0..1, the ratio range sane, the caps positive."""
    def num(v: Any) -> bool:
        return isinstance(v, (int, float)) and not isinstance(v, bool)
    table = flat.get("raids.outcome_table")
    if not (isinstance(table, list) and len(table) == 4):
        rep.error(rel, "-", "raids.outcome_table", "must hold four rows (repelled, narrow, contested, sacked)")
        return
    last = 0.0
    for i, row in enumerate(table):
        if not isinstance(row, dict) or row.get("id") not in ("repelled", "narrow", "contested", "sacked"):
            rep.error(rel, "-", f"raids.outcome_table[{i}].id", "repelled, narrow, contested or sacked")
            continue
        if not num(row.get("max_r")) or row["max_r"] <= last:
            rep.error(rel, "-", f"raids.outcome_table[{i}].max_r", "must rise from row to row")
        else:
            last = row["max_r"]
        for fld in ("raiders_lost", "defenders_lost", "civilians", "loot", "severity"):
            v = row.get(fld)
            if not (isinstance(v, list) and len(v) == 2 and all(num(x) and 0 <= x <= 1 for x in v) and v[0] <= v[1]):
                rep.error(rel, "-", f"raids.outcome_table[{i}].{fld}", "must be [lo, hi] inside 0..1")
        for fld in ("plots", "burnt"):
            v = row.get(fld)
            if not (isinstance(v, list) and len(v) == 2 and all(isinstance(x, int) and x >= 0 for x in v) and v[0] <= v[1]):
                rep.error(rel, "-", f"raids.outcome_table[{i}].{fld}", "must be [lo, hi] whole numbers")
    ratio = flat.get("raids.ratio")
    if not (isinstance(ratio, list) and len(ratio) == 2 and all(num(x) for x in ratio) and 0 < ratio[0] <= ratio[1] <= 5):
        rep.error(rel, "-", "raids.ratio", "must be [lo, hi] with 0 < lo <= hi <= 5")
    sc = flat.get("raids.scout_hours")
    if not (isinstance(sc, list) and len(sc) == 2 and all(num(x) for x in sc) and 0 < sc[0] <= sc[1]):
        rep.error(rel, "-", "raids.scout_hours", "must be [lo, hi] hours")
    for key, lo, hi in (("source_day_p", 0, 1), ("ratio_power", 0.5, 4), ("sight_tiles", 1, 200), ("march_tiles_per_hour", 1, 500), ("siege_min", 1, 600),
                        ("caps.active", 1, 20), ("caps.per_region", 1, 20), ("caps.town_days", 1, 365), ("caps.town_max", 1, 20),
                        ("caps.town_max_hostile", 1, 20), ("caps.first_day", 0, 100), ("caps.near_tiles", 0, 200),
                        ("defence.min", 1, 1000), ("defence.gate", 1, 3), ("defence.tower", 0, 1), ("defence.tower_cap", 0, 2), ("defence.adventurer", 0, 1),
                        ("target.wealth_k", 1, 1000000), ("source.share", 0.1, 3), ("source.cap_mult", 1, 10), ("detailed_cap", 1, 250), ("morale", 0, 1)):
        v = flat.get(f"raids.{key}")
        if not (num(v) and lo <= v <= hi):
            rep.error(rel, "-", f"raids.{key}", f"must be a number {lo}..{hi}")
    for key, lo, hi in (("tension_rise", 0, 100), ("threshold", 1, 100), ("tension_cap", 1, 1000), ("major_gap_days", 0, 30), ("region_gap_days", 0, 100)):
        v = flat.get(f"director.{key}")
        if not (num(v) and lo <= v <= hi):
            rep.error(rel, "-", f"director.{key}", f"must be a number {lo}..{hi}")
    for key, lo, hi in (("detail.near_tiles", 10, 300), ("detail.far_tiles", 10, 300), ("detail.fight_s", 5, 600), ("detail.max_s", 30, 3600), ("evac.return_min", 0, 120), ("evac.shelter_share", 0, 1)):
        v = flat.get(f"raids.{key}")
        if not (num(v) and lo <= v <= hi):
            rep.error(rel, "-", f"raids.{key}", f"must be a number {lo}..{hi}")
    for w in ("none", "palisade", "stone"):
        v = flat.get(f"raids.defence.wall.{w}")
        if not (num(v) and 1 <= v <= 3):
            rep.error(rel, "-", f"raids.defence.wall.{w}", "wall factor 1..3")


def _balance_economy(rel: str, flat: dict, rep: Report) -> None:
    """Step 35: price-formula numbers; the buy share must stay below the sell price (no arbitrage)."""
    for key, lo, hi in (("ilvl_exponent", 0, 3), ("sell_ratio", 0.01, 1), ("max_buy_share", 0.01, 0.99),
                        ("repair_ratio", 0, 2), ("min_price", 2, 10), ("haggle_min", 0.5, 1), ("haggle_max", 1, 1.5),
                        ("reputation.per_point", 0, 0.01), ("reputation.min", 0.5, 1), ("reputation.max", 1, 1.5),
                        ("reputation.refuse_below", -100, 0), ("budget.base", 0, 1000000),
                        ("budget.per_tier", 0, 1000000), ("budget.regen", 0, 1), ("buyback_slots", 1, 42),
                        ("log_ring", 1, 5000), ("log_days", 1, 400)):
        v = flat.get(f"economy.{key}")
        if not (isinstance(v, (int, float)) and not isinstance(v, bool) and lo <= v <= hi):
            rep.error(rel, "-", f"economy.{key}", f"must be a number {lo}..{hi}")
    p = flat.get("economy.prosperity")
    if not (isinstance(p, list) and len(p) == 5 and all(isinstance(x, (int, float)) and 0.5 <= x <= 1.5 for x in p)):
        rep.error(rel, "-", "economy.prosperity", "must be five multipliers (town tier 1..5)")
    for path, v in flat.items():
        if path.startswith("economy.region_index.") and not (isinstance(v, (int, float)) and 0.25 <= v <= 4):
            rep.error(rel, "-", path, "must be a number 0.25..4")


def _balance_combat(rel: str, doc: dict, rep: Report) -> None:
    """Step 19: number colours for every damage type + heal + immune; combo ids exist in attacks.json."""
    cb = doc.get("combat") if isinstance(doc.get("combat"), dict) else {}
    cols = cb.get("colours") if isinstance(cb.get("colours"), dict) else {}
    for k in COMBAT_TYPES + ("heal", "immune"):
        v = cols.get(k)
        if not (isinstance(v, str) and re.match(r"^#[0-9a-fA-F]{6}$", v)):
            rep.error(rel, "-", f"combat.colours.{k}", "#rrggbb required")
    for k in cols:
        if k not in COMBAT_TYPES + ("heal", "immune"):
            rep.warn(rel, "-", f"combat.colours.{k}", "unknown colour key")
    combo = (cb.get("hero") or {}).get("combo")
    ap = DATA / "attacks.json"
    if isinstance(combo, list) and ap.exists():
        try:
            ids = {r.get("id") for r in json.loads(ap.read_text(encoding="utf-8-sig")).get("rows", []) if isinstance(r, dict)}
        except (OSError, ValueError):
            ids = set()
        for c in combo:
            if c not in ids:
                rep.error(rel, "-", "combat.hero.combo", f"'{c}' is not an attack id (data/attacks.json)")


# Step 18: subtrees with data-defined keys (one entry per stat / attribute), validated by _balance_stats.
BALANCE_DYNAMIC = ("minimap.", "worldmap.", "fast_travel.", "stats.defs.", "stats.per_point.", "combat.colours.", "monsters.", "gear.", "skills.", "craft.", "economy.", "raids.", "director.")
COMBAT_TYPES = ("physical", "fire", "frost", "shock", "poison", "necrotic", "holy")
STATS_ATTRS = ("might", "vigor", "agility", "intellect", "willpower", "command")
STATS_GROUPS = ("resources", "offence", "defence", "magic", "legion", "gear")
STATS_FMTS = ("int", "per_s", "mult_pct", "pct", "times", "dec1")
STATS_REQUIRED = ("hp_max", "mana_max", "stamina_max", "hp_regen", "mana_regen", "stamina_regen", "move_speed")


def _balance_stats(rel: str, doc: dict, rep: Report) -> None:
    """stats.defs (every stat: base/min/max/group/order/fmt), stats.per_point (attr -> stat -> number or
    {per, every, cap}), progression.kills_per_level ([[level, K], ...] ascending) and kill_xp_kinds."""
    st = doc.get("stats") if isinstance(doc.get("stats"), dict) else {}
    defs = st.get("defs") if isinstance(st.get("defs"), dict) else {}
    if not defs:
        rep.error(rel, "-", "stats.defs", "missing or empty (every stat falls back to a built-in base)")
    for sid, d in defs.items():
        p = f"stats.defs.{sid}"
        if not ID_RE.match(sid):
            rep.error(rel, "-", p, "stat id must match ^[a-z][a-z0-9_]*$")
        if sid in STATS_ATTRS:
            rep.error(rel, "-", p, "attributes are not derived stats (they come from attributes.json)")
        if not isinstance(d, dict):
            rep.error(rel, "-", p, "must be an object {base, min, max, group, order, fmt}")
            continue
        for k in ("base", "min", "max", "order"):
            if type_name(d.get(k)) != "number":
                rep.error(rel, "-", f"{p}.{k}", "missing or not a number")
        if all(type_name(d.get(k)) == "number" for k in ("base", "min", "max")):
            if d["min"] > d["max"]:
                rep.error(rel, "-", p, "min above max")
            elif not d["min"] <= d["base"] <= d["max"]:
                rep.error(rel, "-", f"{p}.base", f"{d['base']} outside {d['min']}..{d['max']}")
        if d.get("group") not in STATS_GROUPS:
            rep.error(rel, "-", f"{p}.group", f"must be one of {', '.join(STATS_GROUPS)}")
        if d.get("fmt") not in STATS_FMTS:
            rep.error(rel, "-", f"{p}.fmt", f"must be one of {', '.join(STATS_FMTS)}")
        for k in d:
            if k not in ("base", "min", "max", "group", "order", "fmt"):
                rep.warn(rel, "-", f"{p}.{k}", "unknown field (typo?)")
    for sid in STATS_REQUIRED:
        if defs and sid not in defs:
            rep.error(rel, "-", f"stats.defs.{sid}", "required stat missing")
    pp = st.get("per_point") if isinstance(st.get("per_point"), dict) else {}
    for aid, eff in pp.items():
        if aid not in STATS_ATTRS:
            rep.error(rel, "-", f"stats.per_point.{aid}", "unknown attribute")
            continue
        if not isinstance(eff, dict):
            rep.error(rel, "-", f"stats.per_point.{aid}", "must be an object stat -> number | {per, every, cap}")
            continue
        for sid, v in eff.items():
            p = f"stats.per_point.{aid}.{sid}"
            if defs and sid not in defs:
                rep.error(rel, "-", p, "not a stat in stats.defs")
            if type_name(v) == "number":
                continue
            if not isinstance(v, dict) or type_name(v.get("per")) != "number":
                rep.error(rel, "-", p, "number or {per, every, cap} required")
                continue
            if "every" in v and (type_name(v["every"]) != "number" or v["every"] < 1):
                rep.error(rel, "-", f"{p}.every", "number >= 1 required")
            if "cap" in v and (type_name(v["cap"]) != "number" or v["cap"] < 0):
                rep.error(rel, "-", f"{p}.cap", "number >= 0 required")
    pr = doc.get("progression") if isinstance(doc.get("progression"), dict) else {}
    kp = pr.get("kills_per_level")
    last = -1.0
    if not isinstance(kp, list) or not kp:
        rep.error(rel, "-", "progression.kills_per_level", "non-empty array [[level, kills], ...] required")
    else:
        for i, a in enumerate(kp):
            if not (isinstance(a, list) and len(a) == 2 and all(type_name(x) == "number" for x in a)) or a[1] <= 0:
                rep.error(rel, "-", f"progression.kills_per_level[{i}]", "must be [level, kills > 0]")
            elif a[0] < last:
                rep.error(rel, "-", f"progression.kills_per_level[{i}]", "levels must ascend")
            else:
                last = a[0]
    kk = pr.get("kill_xp_kinds")
    if not isinstance(kk, list) or any(k not in ACTOR_KINDS for k in kk):
        rep.error(rel, "-", "progression.kill_xp_kinds", f"array of actor kinds ({', '.join(ACTOR_KINDS)}) required")


# ------------------------------------------------------------------------------------------- rows helper

FieldRule = tuple[str, bool]                 # (type name or "id"/"any", required)


def check_rows(rel: str, doc: Any, rep: Report, fields: dict[str, FieldRule],
               row_check: Callable[[str, str, dict, Report], None] | None = None) -> set[str]:
    """Generic {"schema": n, "rows": [...]} checks: id pattern, unique ids, required fields, types, unknown fields."""
    found: set[str] = set()
    if not isinstance(doc, dict) or not isinstance(doc.get("rows"), list):
        rep.error(rel, "-", "rows", 'root must be {"schema": n, "rows": [...]}')
        return found
    if type_name(doc.get("schema")) != "number":
        rep.error(rel, "-", "schema", "missing or not a number")
    for i, row in enumerate(doc["rows"]):
        label = f"#{i}"
        if not isinstance(row, dict):
            rep.error(rel, label, "-", "row is not an object")
            continue
        rid = row.get("id")
        if rid is None:
            rep.error(rel, label, "id", "missing id")
            continue
        if not isinstance(rid, str) or not ID_RE.match(rid):
            rep.error(rel, str(rid), "id", "id must match ^[a-z][a-z0-9_]*$")
            continue
        if rid in found:
            rep.error(rel, rid, "id", f"duplicate id (row {label})")
            continue
        found.add(rid)
        for fld, (typ, req) in fields.items():
            if fld == "id":
                continue
            if fld not in row:
                if req:
                    rep.error(rel, rid, fld, "required field missing")
                continue
            if typ != "any" and type_name(row[fld]) != typ:
                rep.error(rel, rid, fld, f"expected {typ}, got {type_name(row[fld])}")
        for fld in row:
            if fld not in fields:
                rep.warn(rel, rid, fld, "unknown field (typo?)")
        if row_check:
            row_check(rel, rid, row, rep)
    return found


# ------------------------------------------------------------------------------------------- input.json

INPUT_TYPES = {"button", "axis1", "axis2"}
INPUT_CONTEXTS = {"gameplay", "ui", "dialogue", "console", "cutscene", "system"}
BIND_RE = re.compile(r"^(key|mouse|pad):[a-z0-9]+(\+(key|mouse|pad):[a-z0-9]+)?$")
INPUT_SETTINGS = {
    "stick_deadzone": (0, 0.9), "trigger_threshold": (0.05, 0.95), "repeat_delay_ms": (50, 2000),
    "repeat_interval_ms": (16, 1000), "mouse_move_px": (1, 100),
}


def _check_binding_list(rel: str, rid: str, fld: str, lst: Any, device: str, rep: Report) -> None:
    if not isinstance(lst, list):
        rep.error(rel, rid, fld, f"expected array of binding strings, got {type_name(lst)}")
        return
    for b in lst:
        if not isinstance(b, str) or not BIND_RE.match(b):
            rep.error(rel, rid, fld, f"bad binding '{b}' (device:name or mod+main)")
            continue
        devs = {part.split(":")[0] for part in b.split("+")}
        if len(devs) != 1:
            rep.error(rel, rid, fld, f"chord '{b}' mixes devices")
            continue
        dev = devs.pop()
        if device == "kbm" and dev == "pad" or device == "pad" and dev != "pad":
            rep.error(rel, rid, fld, f"'{b}' does not belong in the {device} list")


def _input_row(rel: str, rid: str, row: dict, rep: Report) -> None:
    typ = row.get("type")
    if typ not in INPUT_TYPES:
        rep.error(rel, rid, "type", f"must be one of {sorted(INPUT_TYPES)}")
        return
    ctx = row.get("contexts")
    if isinstance(ctx, list):
        if not ctx:
            rep.error(rel, rid, "contexts", "must not be empty")
        for c in ctx:
            if c not in INPUT_CONTEXTS:
                rep.error(rel, rid, "contexts", f"unknown context '{c}'")
    bms = row.get("buffer_ms")
    if isinstance(bms, (int, float)) and not isinstance(bms, bool) and not 0 <= bms <= 2000:
        rep.error(rel, rid, "buffer_ms", "must be 0..2000")
    slots = {"button": None, "axis1": ("neg", "pos"), "axis2": ("left", "right", "up", "down")}[typ]
    for dev in ("kbm", "pad"):
        if dev not in row:
            continue
        val = row[dev]
        if slots is None:
            _check_binding_list(rel, rid, dev, val, dev, rep)
            continue
        if not isinstance(val, dict):
            rep.error(rel, rid, dev, f"{typ} bindings must be an object with {', '.join(slots)}")
            continue
        for k, v in val.items():
            if k in slots:
                _check_binding_list(rel, rid, f"{dev}.{k}", v, dev, rep)
            elif dev == "pad" and typ == "axis2" and k == "stick":
                if v not in ("left", "right"):
                    rep.error(rel, rid, "pad.stick", "must be left or right")
            elif dev == "pad" and typ == "axis1" and k == "axis":
                if v not in ("lx", "ly", "rx", "ry"):
                    rep.error(rel, rid, "pad.axis", "must be lx, ly, rx or ry")
            else:
                rep.error(rel, rid, f"{dev}.{k}", "unknown binding slot")


def schema_input(rel: str, doc: Any, rep: Report, ids: dict[str, set[str]]) -> None:
    fields = {
        "id": ("id", True), "type": ("string", True), "contexts": ("array", True), "buffer_ms": ("number", False),
        "repeat": ("bool", False), "pointer": ("bool", False), "kbm": ("any", False), "pad": ("any", False),
    }
    ids[rel] = check_rows(rel, doc, rep, fields, _input_row)
    st = doc.get("settings") if isinstance(doc, dict) else None
    if st is None:
        rep.warn(rel, "settings", "-", "missing (defaults used)")
        return
    if not isinstance(st, dict):
        rep.error(rel, "settings", "-", "must be an object")
        return
    for k, v in st.items():
        if k not in INPUT_SETTINGS:
            rep.warn(rel, "settings", k, "unknown setting")
            continue
        lo, hi = INPUT_SETTINGS[k]
        if type_name(v) != "number":
            rep.error(rel, "settings", k, f"expected number, got {type_name(v)}")
        elif not lo <= v <= hi:
            rep.error(rel, "settings", k, f"{v} outside {lo}..{hi}")


# ------------------------------------------------------------------------------------------- text/<lang>.json

PLACEHOLDER_RE = re.compile(r"\{([^{}]*)\}")


def schema_text(rel: str, doc: Any, rep: Report, ids: dict[str, set[str]]) -> None:
    if not isinstance(doc, dict):
        rep.error(rel, "-", "-", "root must be an object")
        return
    keys: set[str] = set()

    def walk(node: Any, prefix: str) -> None:
        for k, v in node.items():
            if prefix == "" and k == "schema":
                continue
            full = f"{prefix}.{k}" if prefix else k
            if not TEXT_KEY_RE.match(k):
                rep.error(rel, full, "-", "key segments are lowercase a-z, 0-9, _")
            if isinstance(v, dict):
                walk(v, full)
            elif isinstance(v, str):
                keys.add(full)
                for ph in PLACEHOLDER_RE.findall(v):
                    if not (ph.isdigit() or ID_RE.match(ph) or re.match(r"^(item|var|flag):[a-z0-9_.]+$", ph) or ph == "bogus"):
                        rep.warn(rel, full, "-", f"odd placeholder '{{{ph}}}'")
            else:
                rep.error(rel, full, "-", f"leaves must be strings, got {type_name(v)}")

    walk(doc, "")
    ids[rel] = keys


# ------------------------------------------------------------------------------------------- structures.json

STRUCT_FIELDS: dict[str, FieldRule] = {
    "id": ("id", True), "culture": ("string", True), "tier": ("number", True), "roof_id": ("string", True),
    "mirror": ("bool", False), "material": ("string", True), "flammability": ("number", True), "hp": ("number", True),
    "ruin_id": ("string", True), "burnt_id": ("string", True), "footprint": ("array", True), "legend": ("object", True),
    "doors": ("array", False), "anchors": ("array", False), "lights": ("array", False), "chimney": ("array", False), "signs": ("array", False),
    "note": ("string", False),
}


def schema_structures(rel: str, doc: Any, rep: Report, ids: dict[str, set[str]]) -> None:
    """Step 09: rows + ruin_styles; geometry / reference rules live in tools/structure_defs.py (shared with the art
    build). Art cross-references (pieces, floors, roofs) are checked when the structure manifests exist."""
    sys.path.insert(0, str(ROOT / "tools"))
    import structure_defs as SD
    styles: dict[str, dict] = {}
    if isinstance(doc, dict):
        rs = doc.get("ruin_styles")
        if not isinstance(rs, list):
            rep.error(rel, "-", "ruin_styles", "must be an array of {id, op, keep, rubble, rubble_props, furniture_keep}")
            rs = []
        for i, st in enumerate(rs):
            sid = st.get("id") if isinstance(st, dict) else None
            label = sid if isinstance(sid, str) else f"ruin_styles#{i}"
            if not isinstance(st, dict) or not isinstance(sid, str) or not ID_RE.match(sid):
                rep.error(rel, label, "id", "ruin style needs an id matching ^[a-z][a-z0-9_]*$")
                continue
            if sid in styles:
                rep.error(rel, sid, "id", "duplicate ruin style id")
            styles[sid] = st
            if st.get("op") not in SD.STATE_OPS:
                rep.error(rel, sid, "op", f"must be one of {', '.join(SD.STATE_OPS)}")
            for f in ("keep", "rubble", "furniture_keep"):
                v = st.get(f)
                if type_name(v) != "number" or not 0 <= v <= 1:
                    rep.error(rel, sid, f, "must be a number 0..1")
            if type_name(st.get("keep")) == "number" and type_name(st.get("rubble")) == "number"                     and st["keep"] + st["rubble"] > 1:
                rep.error(rel, sid, "rubble", "keep + rubble must be <= 1")
            if not isinstance(st.get("rubble_props"), list):
                rep.error(rel, sid, "rubble_props", "must be an array of prop names")
    cf = doc.get("clear_families", []) if isinstance(doc, dict) else []
    if not isinstance(cf, list) or not all(isinstance(f, str) for f in cf):
        rep.error(rel, "-", "clear_families", "must be an array of prop family names")
        cf = []
    fams = SD.prop_families()
    for f in cf:
        if fams and f not in fams:
            rep.error(rel, "-", "clear_families", f"'{f}' is not a prop family in the art manifests")
    cp = doc.get("clear_props", []) if isinstance(doc, dict) else []
    if not isinstance(cp, list) or not all(isinstance(n, str) for n in cp):
        rep.error(rel, "-", "clear_props", "must be an array of prop names")
        cp = []
    names = SD.prop_names()
    for n in cp:
        if names and n not in names:
            rep.error(rel, "-", "clear_props", f"'{n}' is not a prop in the art manifests")
    art = SD.art_index()
    if not art["sets"]:
        rep.warn(rel, "-", "-", "no structure art manifests found: piece/roof/floor references not checked "
                                "(python tools/art/build.py --set structures)")
        art = None
    else:
        for sid, st in styles.items():
            for rp in st.get("rubble_props") or []:
                if rp not in art["props"]:
                    rep.error(rel, sid, "rubble_props", f"'{rp}' is not a prop in the structure art manifests")

    def row_check(rel2: str, rid: str, row: dict, rep2: Report) -> None:
        for fld, msg in SD.validate_row(row, styles, art):
            rep2.error(rel2, rid, fld, msg)

    ids[rel] = check_rows(rel, doc, rep, STRUCT_FIELDS, row_check)


# ------------------------------------------------------------------------------------------- maps.json (Step 11)

MAP_KINDS = ("overworld", "interior", "dungeon", "special")
MAPS_FIELDS: dict[str, FieldRule] = {
    "id": ("id", True), "kind": ("string", True), "source": ("string", True), "size": ("array", True),
    "indoor": ("bool", True), "season": ("string", False), "persistent": ("bool", False),
    "entrances": ("array", False), "placements": ("array", False), "note": ("string", False),
}


def schema_maps(rel: str, doc: Any, rep: Report, ids: dict[str, set[str]]) -> None:
    """Map registry: kinds, sizes, sources; small-map files are checked by validate_small_maps."""
    def row_check(rel2: str, rid: str, row: dict, rep2: Report) -> None:
        if row.get("kind") not in MAP_KINDS:
            rep2.error(rel2, rid, "kind", f"must be one of {', '.join(MAP_KINDS)}")
        sz = row.get("size")
        if not (isinstance(sz, list) and len(sz) == 2 and all(type_name(n) == "number" and 1 <= n <= 2048 for n in sz)):
            rep2.error(rel2, rid, "size", "must be [w, h] with 1..2048 tiles")
        src = row.get("source")
        if isinstance(src, str) and not (ROOT / "datafiles" / src).is_file():
            rep2.error(rel2, rid, "source", f"datafiles/{src} not found")
        if row.get("kind") == "overworld" and rid != "overworld":
            rep2.error(rel2, rid, "kind", "only the row 'overworld' may have kind overworld")
    found = check_rows(rel, doc, rep, MAPS_FIELDS, row_check)
    if found and "overworld" not in found:
        rep.error(rel, "-", "rows", "a row with id 'overworld' is required")
    ids[rel] = found


def validate_small_maps(rep: Report) -> int:
    """Step 11: every non-overworld maps.json row's file (docs/schemas/map_file.md); same rules as
    world_maps__check_file in GML. Terrain names come from world_meta terrain_ids, prop names from the art manifests."""
    mp = DATA / "maps.json"
    if not mp.is_file():
        return 0
    doc = load_json(mp, "data/maps.json", rep)
    if not isinstance(doc, dict):
        return 0
    meta_p = ROOT / "datafiles" / "world" / "world_meta.json"
    terrains: set[str] = set()
    if meta_p.is_file():
        meta = load_json(meta_p, "world/world_meta.json", rep)
        if isinstance(meta, dict):
            terrains = {t for t in meta.get("terrain_ids", []) if isinstance(t, str)}
    sys.path.insert(0, str(ROOT / "tools"))
    import structure_defs as SD
    props = SD.prop_names()
    struct_ids: set[str] = set()
    sdoc = load_json(DATA / "structures.json", "data/structures.json", rep) if (DATA / "structures.json").is_file() else None
    if isinstance(sdoc, dict):
        struct_ids = {r.get("id") for r in sdoc.get("rows", []) if isinstance(r, dict)}
    map_ids = {r.get("id") for r in doc.get("rows", []) if isinstance(r, dict)}
    n = 0
    for row in doc.get("rows", []):
        if not isinstance(row, dict) or row.get("kind") == "overworld" or not isinstance(row.get("source"), str):
            continue
        rel = row["source"]
        path = ROOT / "datafiles" / rel
        if not path.is_file():
            continue                                   # reported by schema_maps
        n += 1
        F = load_json(path, rel, rep)
        if not isinstance(F, dict):
            continue
        rid = str(row.get("id"))
        def err(field: str, msg: str) -> None:
            rep.error(rel, rid, field, msg)
        sz = F.get("size")
        if not (isinstance(sz, list) and len(sz) == 2 and all(isinstance(k, int) for k in sz)):
            err("size", "must be [w, h]")
            continue
        if sz != row.get("size"):
            err("size", f"{sz} differs from maps.json {row.get('size')}")
        if F.get("id") not in (None, rid):
            err("id", f"'{F.get('id')}' differs from the maps.json id '{rid}'")
        rows = F.get("rows")
        if not (isinstance(rows, list) and len(rows) == sz[1]):
            err("rows", f"must be {sz[1]} strings")
            continue
        leg = F.get("legend")
        if not isinstance(leg, dict):
            err("legend", "must be an object")
            continue
        base = F.get("base", "void_abyss")
        if terrains and base not in terrains:
            err("base", f"unknown terrain '{base}'")
        for k, e in leg.items():
            if len(k) != 1 or not isinstance(e, dict):
                err(f"legend.{k}", "keys are single characters with an object value")
                continue
            if isinstance(e.get("terrain"), str) and terrains and e["terrain"] not in terrains:
                err(f"legend.{k}.terrain", f"unknown terrain '{e['terrain']}'")
            if isinstance(e.get("prop"), str) and props and e["prop"] not in props:
                err(f"legend.{k}.prop", f"unknown prop '{e['prop']}'")
            if isinstance(e.get("wall"), str) and props and f"{e['wall']}_wall_m0" not in props:
                err(f"legend.{k}.wall", f"no wall pieces for culture '{e['wall']}'")
        for y, r in enumerate(rows):
            if not isinstance(r, str) or len(r) != sz[0]:
                err(f"rows[{y}]", f"must be {sz[0]} characters")
                continue
            bad = sorted({c for c in r if c != " " and c not in leg})
            if bad:
                err(f"rows[{y}]", f"characters not in the legend: {''.join(bad)}")

        def inside(at: Any) -> bool:
            return isinstance(at, list) and len(at) == 2 and 0 <= at[0] < sz[0] and 0 <= at[1] < sz[1]
        for i, q in enumerate(F.get("props", [])):
            if props and q.get("prop") not in props:
                err(f"props[{i}].prop", f"unknown prop '{q.get('prop')}'")
            if not inside(q.get("at")):
                err(f"props[{i}].at", "outside the map")
        for i, q in enumerate(F.get("structures", [])):
            if struct_ids and q.get("id") not in struct_ids:
                err(f"structures[{i}].id", f"'{q.get('id')}' is not a structures.json id")
            if not inside(q.get("at")):
                err(f"structures[{i}].at", "outside the map")
        ens = F.get("entrances")
        if not isinstance(ens, list) or not ens:
            err("entrances", "at least one entrance")
            ens = []
        eids = set()
        for i, q in enumerate(ens):
            if not isinstance(q.get("id"), str):
                err(f"entrances[{i}].id", "missing")
            elif q["id"] in eids:
                err(f"entrances[{i}].id", f"duplicate '{q['id']}'")
            eids.add(q.get("id"))
            if not inside(q.get("at")):
                err(f"entrances[{i}].at", "outside the map")
            if q.get("facing", "down") not in ("down", "up", "left", "right"):
                err(f"entrances[{i}].facing", "down, up, left or right")
        for i, q in enumerate(F.get("portals", [])):
            if q.get("target_map") not in map_ids:
                err(f"portals[{i}].target_map", f"unknown map '{q.get('target_map')}'")
            rc = q.get("rect")
            if not (isinstance(rc, list) and len(rc) == 4 and rc[2] >= 1 and rc[3] >= 1
                    and 0 <= rc[0] and 0 <= rc[1] and rc[0] + rc[2] <= sz[0] and rc[1] + rc[3] <= sz[1]):
                err(f"portals[{i}].rect", "must be [x, y, w, h] inside the map")
    return n


# ------------------------------------------------------------------------------------------- climate.json (Step 12)

CLIMATE_FIELDS: dict[str, FieldRule] = {
    "id": ("id", True), "archetype": ("string", True), "stickiness": ("number", True), "seasons": ("object", True),
    "season_override": ("string", False), "note": ("string", False),
}


def _climate_row(rel: str, rid: str, row: dict, rep: Report) -> None:
    """Mirrors weather__validate_row (scr_weather.gml)."""
    st = row.get("stickiness")
    if type_name(st) == "number" and not 0 <= st <= 0.95:
        rep.error(rel, rid, "stickiness", "must be 0..0.95")
    so = row.get("season_override")
    if so is not None and so not in SEASONS:
        rep.error(rel, rid, "season_override", f"unknown season {json.dumps(so)}")
    seasons = row.get("seasons")
    if not isinstance(seasons, dict):
        return
    for k in seasons:
        if k not in SEASONS:
            rep.warn(rel, rid, f"seasons.{k}", "unknown season (ignored)")
    for s in SEASONS:
        f = f"seasons.{s}"
        S = seasons.get(s)
        if not isinstance(S, dict):
            rep.error(rel, rid, f, "missing season")
            continue
        w = S.get("weights")
        if not isinstance(w, dict):
            rep.error(rel, rid, f + ".weights", "missing object")
        else:
            total = 0.0
            for k, v in w.items():
                if k not in WEATHER_STATES:
                    rep.error(rel, rid, f"{f}.weights.{k}", "unknown weather state")
                elif type_name(v) != "number" or v < 0:
                    rep.error(rel, rid, f"{f}.weights.{k}", "must be a number >= 0")
                else:
                    total += v
            if total <= 0:
                rep.error(rel, rid, f + ".weights", "sum must be > 0")
            if type_name(w.get("snow", 0)) == "number" and w.get("snow", 0) > 0 and S.get("snow") is not True:
                rep.error(rel, rid, f + ".weights.snow", 'snow weight needs "snow": true')
        t = S.get("temp")
        if (not isinstance(t, list) or len(t) != 2 or any(type_name(x) != "number" for x in t) or t[0] > t[1]):
            rep.error(rel, rid, f + ".temp", "must be [low, high] with low <= high")
        if not isinstance(S.get("snow"), bool):
            rep.error(rel, rid, f + ".snow", "must be a bool")
        for k in S:
            if k not in ("weights", "temp", "snow"):
                rep.warn(rel, rid, f"{f}.{k}", "unknown field (typo?)")


def schema_climate(rel: str, doc: Any, rep: Report, ids: dict[str, set[str]]) -> None:
    found = check_rows(rel, doc, rep, CLIMATE_FIELDS, _climate_row)
    ids["data/climate.json"] = found
    if isinstance(doc, dict) and doc.get("states") is not None and doc.get("states") != WEATHER_STATES:
        rep.error(rel, "-", "states", f"must be exactly {WEATHER_STATES} (the WeatherState enum order)")
    meta = ROOT / "datafiles" / "world" / "world_meta.json"
    if meta.exists() and found:
        try:
            regions = [r.get("id") for r in json.loads(meta.read_text(encoding="utf-8-sig")).get("regions", []) if isinstance(r, dict)]
        except (json.JSONDecodeError, OSError, AttributeError):
            regions = []
        for r in regions:
            if r not in found:
                rep.warn(rel, "-", "rows", f"world region '{r}' has no climate row (it uses weather.default_region)")


# ------------------------------------------------------------------------------------------- lighting.json (Step 12)

LIGHT_CONDS = {"always", "night", "indoor"}


def _colour(rel: str, fld: str, v: Any, rep: Report) -> None:
    if not isinstance(v, list) or len(v) != 3 or any(type_name(c) != "number" or not 0 <= c <= 255 for c in v):
        rep.error(rel, "-", fld, "must be [r, g, b] with 0..255 numbers")


def _num(rel: str, doc: dict, fld: str, lo: float, hi: float, rep: Report) -> None:
    v = doc.get(fld)
    if type_name(v) != "number":
        rep.error(rel, "-", fld, "missing or not a number")
    elif not lo <= v <= hi:
        rep.error(rel, "-", fld, f"{v} is outside {lo} .. {hi}")


def schema_game_rules(rel: str, doc: Any, rep: Report, ids: dict[str, set[str]]) -> None:
    """Step 29: data/game_rules.json (docs/schemas/game_rules.md): presets reference slider options, Taint bands."""
    if not isinstance(doc, dict):
        rep.error(rel, "-", "-", "root must be an object")
        return
    known = {"schema", "version", "notes", "difficulties", "presets", "sliders", "taint_hysteresis", "taint_bands"}
    for k in doc:
        if k not in known:
            rep.warn(rel, "-", k, "unknown field (typo?)")
    if doc.get("schema") != "game_rules":
        rep.error(rel, "-", "schema", 'must be "game_rules"')
    diffs = doc.get("difficulties")
    if not (isinstance(diffs, list) and diffs and all(isinstance(d, str) for d in diffs)):
        rep.error(rel, "-", "difficulties", "must be a non-empty array of ids")
        diffs = []
    sl = doc.get("sliders") if isinstance(doc.get("sliders"), dict) else {}
    for need in ("learning_intensity", "world_aggression", "death_penalty"):
        if need not in sl:
            rep.error(rel, "-", f"sliders.{need}", "required slider missing")
    opts: dict[str, list[str]] = {}
    for sid, s in sl.items():
        if not isinstance(s, dict) or not isinstance(s.get("options"), list) or not s["options"]:
            rep.error(rel, "-", f"sliders.{sid}", "must be {default, options: [{id, mult?}, ...]}")
            continue
        got = []
        for i, o in enumerate(s["options"]):
            if not isinstance(o, dict) or not isinstance(o.get("id"), str):
                rep.error(rel, "-", f"sliders.{sid}.options[{i}]", "must be an object with a string id")
                continue
            got.append(o["id"])
            if sid != "death_penalty" and type_name(o.get("mult")) != "number":
                rep.error(rel, "-", f"sliders.{sid}.options[{i}].mult", "missing or not a number")
        if len(set(got)) != len(got):
            rep.error(rel, "-", f"sliders.{sid}.options", "duplicate option ids")
        opts[sid] = got
        if s.get("default") not in got:
            rep.error(rel, "-", f"sliders.{sid}.default", "must be one of the option ids")
    pr = doc.get("presets") if isinstance(doc.get("presets"), dict) else {}
    for d in diffs:
        p = pr.get(d)
        if not isinstance(p, dict):
            rep.error(rel, "-", f"presets.{d}", "missing preset for a listed difficulty")
            continue
        for sid, got in opts.items():
            if p.get(sid) not in got:
                rep.error(rel, "-", f"presets.{d}.{sid}", f"must be one of {', '.join(got)}")
        fm = p.get("fractures_max")
        if type_name(fm) != "number" or fm < 0 or int(fm) != fm:
            rep.error(rel, "-", f"presets.{d}.fractures_max", "must be a whole number >= 0")
    for d in pr:
        if d not in diffs:
            rep.error(rel, "-", f"presets.{d}", "not listed in difficulties")
    # the penalty options must exist in balance.json death.penalty
    try:
        bal = json.loads((DATA / "balance.json").read_text(encoding="utf-8-sig"))
        pen = (bal.get("death") or {}).get("penalty") or {}
        for o in opts.get("death_penalty", []):
            if o not in pen:
                rep.error(rel, "-", f"sliders.death_penalty.{o}", "no row in balance.json death.penalty")
    except (OSError, ValueError):
        pass
    _num(rel, doc, "taint_hysteresis", 0, 25, rep)
    bands = doc.get("taint_bands")
    if not isinstance(bands, list) or len(bands) < 2:
        rep.error(rel, "-", "taint_bands", "must be an array of at least 2 bands {id, min}")
        return
    last = -1.0
    seen = set()
    for i, b in enumerate(bands):
        f = f"taint_bands[{i}]"
        if not isinstance(b, dict) or not isinstance(b.get("id"), str) or type_name(b.get("min")) != "number":
            rep.error(rel, "-", f, "must be {id: string, min: number}")
            continue
        if b["id"] in seen:
            rep.error(rel, "-", f + ".id", "duplicate band id")
        seen.add(b["id"])
        if i == 0 and b["min"] != 0:
            rep.error(rel, "-", f + ".min", "the first band must start at 0")
        if b["min"] <= last:
            rep.error(rel, "-", f + ".min", "bands must be strictly ascending")
        if b["min"] > 100:
            rep.error(rel, "-", f + ".min", "above 100")
        last = b["min"]


def schema_lighting(rel: str, doc: Any, rep: Report, ids: dict[str, set[str]]) -> None:
    if not isinstance(doc, dict):
        rep.error(rel, "-", "-", "root must be an object")
        return
    known = {"schema", "ambient", "indoor_colour", "indoor_fade_s", "weather_mult", "moon", "surface_div", "budget",
             "masks", "bands", "day_skip", "types", "fog"}
    for k in doc:
        if k not in known:
            rep.warn(rel, "-", k, "unknown field (typo?)")
    if type_name(doc.get("schema")) != "number":
        rep.error(rel, "-", "schema", "missing or not a number")
    amb = doc.get("ambient")
    if not isinstance(amb, list) or len(amb) < 2:
        rep.error(rel, "-", "ambient", "must be an array of at least 2 keys {at, offset, colour}")
        amb = []
    for i, key in enumerate(amb):
        f = f"ambient[{i}]"
        if not isinstance(key, dict):
            rep.error(rel, "-", f, "must be an object")
            continue
        if key.get("at") not in ("sunrise", "sunset"):
            rep.error(rel, "-", f + ".at", 'must be "sunrise" or "sunset"')
        if type_name(key.get("offset")) != "number" or not -720 <= key.get("offset") <= 720:
            rep.error(rel, "-", f + ".offset", "must be a number of minutes in -720 .. 720")
        _colour(rel, f + ".colour", key.get("colour"), rep)
    _colour(rel, "indoor_colour", doc.get("indoor_colour"), rep)
    _num(rel, doc, "indoor_fade_s", 0.01, 10, rep)
    wm = doc.get("weather_mult")
    if not isinstance(wm, dict):
        rep.error(rel, "-", "weather_mult", "must be an object {state: multiplier}")
    else:
        for s in WEATHER_STATES:
            v = wm.get(s)
            if type_name(v) != "number" or not 0 <= v <= 2:
                rep.error(rel, "-", f"weather_mult.{s}", "missing or not a number in 0 .. 2")
        for k in wm:
            if k not in WEATHER_STATES:
                rep.error(rel, "-", f"weather_mult.{k}", "unknown weather state")
    moon = doc.get("moon")
    if not isinstance(moon, dict):
        rep.error(rel, "-", "moon", "must be {bonus, colour}")
    else:
        _num(rel, moon, "bonus", 0, 1, rep)
        _colour(rel, "moon.colour", moon.get("colour"), rep)
    _num(rel, doc, "surface_div", 1, 4, rep)
    _num(rel, doc, "budget", 1, 128, rep)
    _num(rel, doc, "bands", 2, 32, rep)
    _num(rel, doc, "day_skip", 0, 255, rep)
    masks = doc.get("masks")
    if (not isinstance(masks, list) or len(masks) != 3 or any(type_name(m) != "number" or not 8 <= m <= 512 for m in masks)
            or masks != sorted(masks)):
        rep.error(rel, "-", "masks", "must be 3 ascending sizes in 8 .. 512 px")
    types = doc.get("types")
    if not isinstance(types, dict) or not types:
        rep.error(rel, "-", "types", "must be an object {light type: {cond, intensity, priority}}")
        types = {}
    for t, T in types.items():
        f = f"types.{t}"
        if not ID_RE.match(t) or not isinstance(T, dict):
            rep.error(rel, "-", f, "type id must match ^[a-z][a-z0-9_]*$ and be an object")
            continue
        if T.get("cond") not in LIGHT_CONDS:
            rep.error(rel, "-", f + ".cond", f"must be one of {', '.join(sorted(LIGHT_CONDS))}")
        if type_name(T.get("intensity")) != "number" or not 0 <= T.get("intensity") <= 2:
            rep.error(rel, "-", f + ".intensity", "must be a number in 0 .. 2")
        if type_name(T.get("priority")) != "number" or not 0 <= T.get("priority") <= 15 or T.get("priority") != int(T.get("priority")):
            rep.error(rel, "-", f + ".priority", "must be an integer 0 .. 15")
    fog = doc.get("fog")
    if not isinstance(fog, dict):
        rep.error(rel, "-", "fog", "must be {colour, alpha}")
    else:
        _colour(rel, "fog.colour", fog.get("colour"), rep)
        _num(rel, fog, "alpha", 0, 1, rep)


# ------------------------------------------------------------------------------------------- registry

# ------------------------------------------------------------------------------------------- appearance.json (Step 14)

APPEARANCE_LISTS = {          # list -> (needs ramp/tone/hex, extra field)
    "skins": (True, None), "hair_colours": (True, None), "hair_styles": (False, "layer"), "dyes": (True, None),
    "robe_presets": (False, None), "sexes": (False, None), "builds": (False, None), "faces": (False, None),
    "eye_colours": (True, None), "mouths": (False, None), "marks": (False, None), "beards": (False, "layer"),
    "outfits": (False, None), "makeups": (False, None), "beautys": (False, None),
}
HEX_RE = re.compile(r"^#[0-9a-f]{6}$")


def _text_keys(lang: str = "en") -> set[str]:
    keys: set[str] = set()
    for f in sorted((DATA / "text").glob(f"{lang}*.json")):
        try:
            doc = json.loads(f.read_text(encoding="utf-8-sig"))
        except (json.JSONDecodeError, OSError):
            continue

        def walk(node: Any, prefix: str) -> None:
            for k, v in node.items():
                full = f"{prefix}.{k}" if prefix else k
                if isinstance(v, dict):
                    walk(v, full)
                elif isinstance(v, str):
                    keys.add(full)
        if isinstance(doc, dict):
            walk({k: v for k, v in doc.items() if k != "schema"}, "")
    return keys


def schema_appearance(rel: str, doc: Any, rep: Report, ids: dict[str, set[str]]) -> None:
    """Hero appearance choices: ids, colours derived from ART_BIBLE ramps (hex == palette ramp[tone]), hair-style
    layers that exist in the rig file with slot `hair`, default look ids and layers, name keys present in en.json."""
    if not isinstance(doc, dict):
        rep.error(rel, "-", "-", "root must be an object")
        return
    if doc.get("schema") != 1:
        rep.error(rel, "-", "schema", "must be 1")
    pal_path = ROOT / "tools" / "art" / "palette.json"
    try:
        pal = json.loads(pal_path.read_text(encoding="utf-8-sig"))
        hexes = [c["hex"].lower() for c in pal["colors"]]
        ramps = pal["ramps"]
    except (OSError, json.JSONDecodeError, KeyError, TypeError) as ex:
        rep.error(rel, "-", "-", f"cannot read tools/art/palette.json ({ex})")
        return
    rig_rel = f"art/rig_{doc.get('rig')}.json"
    rig_path = ROOT / "datafiles" / rig_rel
    layers: dict = {}
    if rig_path.exists():
        try:
            layers = json.loads(rig_path.read_text(encoding="utf-8-sig")).get("layers", {})
        except (OSError, json.JSONDecodeError) as ex:
            rep.error(rel, "-", "rig", f"cannot read {rig_rel} ({ex})")
    else:
        rep.error(rel, "-", "rig", f"rig file datafiles/{rig_rel} not found (python tools/art/gen_hero.py)")
    text = _text_keys()
    found: dict[str, set[str]] = {}
    for lst, (coloured, extra) in APPEARANCE_LISTS.items():
        rows = doc.get(lst)
        if not isinstance(rows, list) or not rows:
            rep.error(rel, "-", lst, "must be a non-empty array")
            continue
        seen: set[str] = set()
        for r in rows:
            rid = r.get("id") if isinstance(r, dict) else None
            if not isinstance(rid, str) or not ID_RE.match(rid):
                rep.error(rel, str(rid), "id", "missing or not snake_case")
                continue
            if rid in seen:
                rep.error(rel, rid, "id", f"duplicate in {lst}")
            seen.add(rid)
            nk = r.get("name_key")
            if not isinstance(nk, str) or nk not in text:
                rep.error(rel, rid, "name_key", f"{json.dumps(nk)} is not a key in text/en.json")
            if coloured:
                ramp, tone, hx = r.get("ramp"), r.get("tone"), r.get("hex")
                if ramp not in ramps:
                    rep.error(rel, rid, "ramp", f"unknown ramp {json.dumps(ramp)}")
                elif not isinstance(tone, int) or not 0 <= tone < len(ramps[ramp]):
                    rep.error(rel, rid, "tone", "must be an index into the ramp (0 dark .. 3 highlight)")
                elif not isinstance(hx, str) or not HEX_RE.match(hx):
                    rep.error(rel, rid, "hex", "must be #rrggbb (lowercase)")
                elif hexes[ramps[ramp][tone]] != hx:
                    rep.error(rel, rid, "hex", f"{hx} is not {ramp}[{tone}] = {hexes[ramps[ramp][tone]]}")
            if extra == "layer" and layers and not (lst == "beards" and r.get("layer") == ""):
                lid = r.get("layer")
                if lid not in layers:
                    rep.error(rel, rid, "layer", f"{json.dumps(lid)} is not a layer of {rig_rel}")
                elif layers[lid].get("slot") != "hair":
                    rep.error(rel, rid, "layer", f"layer '{lid}' is not in the hair slot")
        found[lst] = seen
    dyes = found.get("dyes", set())
    for r in doc.get("robe_presets") or []:
        if isinstance(r, dict):
            for f in ("dye_a", "dye_b"):
                if r.get(f) not in dyes:
                    rep.error(rel, str(r.get("id")), f, f"{json.dumps(r.get(f))} is not a dye id")
    for r in doc.get("outfits") or []:
        if not isinstance(r, dict):
            continue
        if r.get("sex") not in found.get("sexes", set()):
            rep.error(rel, str(r.get("id")), "sex", f"{json.dumps(r.get('sex'))} is not a sex id")
        for b in sorted(found.get("builds", set())):
            lid = f"outfit_start_{r.get('id')}_{b}"
            if layers and (lid not in layers or lid + "_trim" not in layers):
                rep.error(rel, str(r.get("id")), "id", f"no rig layers '{lid}' (+ _trim)")
    frames = _art_frame_keys()
    for lst, keys in (("faces", ("head_{}",)), ("hair_styles", ("hair_{}", "back_{}"))):
        for r in doc.get(lst) or []:
            if not isinstance(r, dict):
                continue
            if r.get("sex") not in found.get("sexes", set()):
                rep.error(rel, str(r.get("id")), "sex", "faces and hair styles belong to one sex")
            for k in keys:
                key = "ui/portrait/" + k.format(r.get("id"))
                if key not in frames:
                    rep.error(rel, str(r.get("id")), "id", f"no art frame '{key}' (tools/art/gen_portrait.py)")
    dflt = doc.get("default")
    if not isinstance(dflt, dict):
        rep.error(rel, "default", "-", "must be an object")
    else:
        for f, lst in (("skin", "skins"), ("hair_colour", "hair_colours"), ("hair_style_male", "hair_styles"),
                       ("hair_style_female", "hair_styles"), ("face_male", "faces"), ("face_female", "faces"),
                       ("makeup", "makeups"), ("beauty", "beautys"),
                       ("robe", "robe_presets"), ("sex", "sexes"), ("build", "builds"),
                       ("eye_colour", "eye_colours"), ("mouth", "mouths"), ("mark", "marks"), ("beard", "beards"),
                       ("outfit_male", "outfits"), ("outfit_female", "outfits"), ("dye_a", "dyes"), ("dye_b", "dyes")):
            if dflt.get(f) not in found.get(lst, set()):
                rep.error(rel, "default", f, f"{json.dumps(dflt.get(f))} is not an id of {lst}")
        dl = dflt.get("layers")
        if not isinstance(dl, list) or not dl:
            rep.error(rel, "default", "layers", "must be a non-empty array of layer ids")
        elif layers:
            for lid in dl:
                if lid not in layers:
                    rep.error(rel, "default", "layers", f"{json.dumps(lid)} is not a layer of {rig_rel}")
                elif layers[lid].get("slot") == "hair":
                    rep.error(rel, "default", "layers", f"'{lid}' is a hair layer: choose it with hair_style")
    ids["data/appearance.json"] = set().union(*found.values()) if found else set()


# ------------------------------------------------------------------------------------------- actor_defs / factions (Step 15)

ACTOR_KINDS = ("player", "npc", "monster", "animal", "minion")
ACTOR_STATES = ("idle", "walk", "hurt", "cast", "death", "dodge", "attack")
ACTOR_BRAINS = ("none", "dummy_wander", "combat_striker", "combat_shooter", "monster", "npc_idle")   # brains registered in GML (actor_brain_register)
ACTOR_FIELDS: dict[str, FieldRule] = {
    "id": ("id", True), "name_key": ("string", True), "kind": ("string", True), "art": ("object", True),
    "art_group": ("string", False), "level": ("number", False), "base_stats": ("object", True), "faction": ("string", True),
    "radius": ("number", True), "hit_radius": ("number", True), "shadow": ("number", False), "pushable": ("bool", False),
    "anim_map": ("object", True), "brain": ("string", True), "transient": ("bool", False), "note": ("string", False),
    "combat": ("object", False),                  # Step 19 (docs/schemas/actor_defs.md)
    "equipment": ("array", False),                # Step 33: item ids a humanoid wears
    "shop": ("string", False),                    # Step 35: shopkeeper (shops.json id)
    "dialogue": ("object", False),                # Step 38: {set}
    "traits": ("array", False),
    "job": ("string", False),
    "ai": ("object", False), "attacks": ("array", False),      # Step 41: a humanoid with the monster brain
}
COMBAT_DEF_FIELDS = {"armor": "number", "resists": "object", "immune": "array", "tags": "array", "poise": "number",
                     "super_armor": "bool", "training": "bool", "ichor": "string", "attack": "string", "aggro_px": "number"}
FACTION_FIELDS: dict[str, FieldRule] = {"id": ("id", True), "relations": ("object", True), "note": ("string", False)}


def _art_index() -> tuple[dict, set[str], set[str]]:
    """(rigs by id {layers, clips}, animation keys, art group names) from the generated art (datafiles/art)."""
    art = ROOT / "datafiles" / "art"
    rigs: dict[str, dict] = {}
    anims: set[str] = set()
    groups: set[str] = {"core"}
    try:
        idx = json.loads((art / "index.json").read_text(encoding="utf-8-sig"))
    except (OSError, json.JSONDecodeError):
        return rigs, anims, groups
    for rel in idx.get("rigs", []):
        try:
            r = json.loads((ROOT / "datafiles" / rel).read_text(encoding="utf-8-sig"))
            rigs[r.get("rig", "")] = {"layers": set(r.get("layers", {})), "clips": set(r.get("clips", {}))}
        except (OSError, json.JSONDecodeError):
            pass
    for st in idx.get("sets", []):
        if isinstance(st, dict) and isinstance(st.get("group"), str):
            groups.add(st["group"])
    for m in sorted(art.glob("*_manifest.json")):
        try:
            for a in json.loads(m.read_text(encoding="utf-8-sig")).get("animations", []):
                if isinstance(a, dict) and isinstance(a.get("key"), str):
                    anims.add(a["key"])
        except (OSError, json.JSONDecodeError):
            pass
    return rigs, anims, groups


def schema_actor_defs(rel: str, doc: Any, rep: Report, ids: dict[str, set[str]]) -> None:
    """Actor definitions: kind, art (rig layers / clips or sheet animation keys), art group, stats, radii, brain."""
    rigs, anims, groups = _art_index()
    text = _text_keys()

    def row_check(rel2: str, rid: str, row: dict, rep2: Report) -> None:
        if row.get("kind") not in ACTOR_KINDS:
            rep2.error(rel2, rid, "kind", f"must be one of {', '.join(ACTOR_KINDS)}")
        nk = row.get("name_key")
        if isinstance(nk, str) and text and nk not in text:
            rep2.error(rel2, rid, "name_key", f"'{nk}' is not a key in data/text/en.json")
        art = row.get("art") if isinstance(row.get("art"), dict) else {}
        typ = art.get("type")
        am = row.get("anim_map") if isinstance(row.get("anim_map"), dict) else {}
        for k in am:
            if k not in ACTOR_STATES:
                rep2.error(rel2, rid, f"anim_map.{k}", f"unknown state (states: {', '.join(ACTOR_STATES)})")
        if not isinstance(am.get("idle"), str):
            rep2.error(rel2, rid, "anim_map.idle", "idle is required (fallback of every state)")
        if typ == "layered":
            rig = rigs.get(art.get("rig"))
            if rig is None:
                rep2.error(rel2, rid, "art.rig", f"rig '{art.get('rig')}' not listed in art/index.json rigs")
            layers = art.get("layers")
            if not isinstance(layers, list) or not layers:
                rep2.error(rel2, rid, "art.layers", "non-empty list of rig layer ids required")
            elif rig is not None:
                for ly in layers:
                    if ly not in rig["layers"]:
                        rep2.error(rel2, rid, "art.layers", f"layer '{ly}' not in rig '{art.get('rig')}'")
            if rig is not None:
                for k, clip in am.items():
                    if isinstance(clip, str) and clip not in rig["clips"]:
                        lvl = rep2.error if k == "idle" else rep2.warn
                        lvl(rel2, rid, f"anim_map.{k}", f"clip '{clip}' not in rig '{art.get('rig')}' (falls back to idle)")
            for slot, hx in (art.get("tints") or {}).items():
                if not (isinstance(hx, str) and re.match(r"^#[0-9a-fA-F]{6}$", hx)):
                    rep2.error(rel2, rid, f"art.tints.{slot}", "must be #rrggbb")
        elif typ == "sheet":
            for k, key in am.items():
                if isinstance(key, str):
                    keys = [key.replace("{dir}", d) for d in ("down", "up", "right")] if "{dir}" in key else [key]
                    for kk in keys:
                        if anims and kk not in anims:
                            rep2.error(rel2, rid, f"anim_map.{k}", f"animation '{kk}' not in any art manifest")
        else:
            rep2.error(rel2, rid, "art.type", "must be layered or sheet")
        grp = row.get("art_group", "core")
        if grp not in groups:
            rep2.error(rel2, rid, "art_group", f"'{grp}' is not an art group (art/index.json) or 'core'")
        lv = row.get("level", 1)
        if type_name(lv) != "number" or not 1 <= lv <= 100:
            rep2.error(rel2, rid, "level", "must be 1..100")
        bs = row.get("base_stats") if isinstance(row.get("base_stats"), dict) else {}
        for fld, lo, hi in (("hp", 1, 1e9), ("mana", 0, 1e9), ("move_speed", 0, 400)):
            v = bs.get(fld)
            if type_name(v) != "number" or not lo <= v <= hi:
                rep2.error(rel2, rid, f"base_stats.{fld}", f"number {lo}..{hi:g} required")
        r = row.get("radius")
        if type_name(r) == "number" and not 4 <= r <= 24:
            rep2.error(rel2, rid, "radius", "must be 4..24 px (nav_move body)")
        hr = row.get("hit_radius")
        if type_name(hr) == "number" and not 0 < hr <= 96:
            rep2.error(rel2, rid, "hit_radius", "must be 1..96 px")
        sh = row.get("shadow", 0)
        if type_name(sh) != "number" or not 0 <= sh <= 96:
            rep2.error(rel2, rid, "shadow", "must be 0..96 px")
        if "shop" in row and row["shop"] not in _ids_of("shops.json"):
            rep2.error(rel2, rid, "shop", f"no shop '{row['shop']}'")
        if "dialogue" in row and not (DATA / "dialogue" / f"{(row['dialogue'] or {}).get('set')}.json").exists():
            rep2.error(rel2, rid, "dialogue.set", "no such file in data/dialogue/")
        if "traits" in row and not (isinstance(row["traits"], list) and all(isinstance(t, str) for t in row["traits"])):
            rep2.error(rel2, rid, "traits", "must be an array of strings")
        if row.get("brain") not in ACTOR_BRAINS:
            rep2.error(rel2, rid, "brain", f"must be one of {', '.join(ACTOR_BRAINS)}")
        cb = row.get("combat")
        if isinstance(cb, dict):
            for k, v in cb.items():
                if k not in COMBAT_DEF_FIELDS:
                    rep2.warn(rel2, rid, f"combat.{k}", "unknown field (typo?)")
                elif type_name(v) != COMBAT_DEF_FIELDS[k]:
                    rep2.error(rel2, rid, f"combat.{k}", f"expected {COMBAT_DEF_FIELDS[k]}, got {type_name(v)}")
            for t in cb.get("immune", []) if isinstance(cb.get("immune"), list) else []:
                if t not in COMBAT_TYPES:
                    rep2.error(rel2, rid, "combat.immune", f"'{t}' is not a damage type")
            for t in (cb.get("resists") or {}) if isinstance(cb.get("resists"), dict) else {}:
                if t not in COMBAT_TYPES:
                    rep2.error(rel2, rid, f"combat.resists.{t}", "not a damage type")
            if "ichor" in cb and cb["ichor"] not in ("ooze", "bone", "ichor"):
                rep2.error(rel2, rid, "combat.ichor", "ooze | bone | ichor")
    ids[rel] = check_rows(rel, doc, rep, ACTOR_FIELDS, row_check)


def schema_factions(rel: str, doc: Any, rep: Report, ids: dict[str, set[str]]) -> None:
    """Faction relation matrix: values hostile|neutral|friendly; every target must be a faction id."""
    rows = doc.get("rows", []) if isinstance(doc, dict) else []
    all_ids = {r.get("id") for r in rows if isinstance(r, dict)}

    def row_check(rel2: str, rid: str, row: dict, rep2: Report) -> None:
        rel_map = row.get("relations") if isinstance(row.get("relations"), dict) else {}
        for k, v in rel_map.items():
            if k not in all_ids:
                rep2.error(rel2, rid, f"relations.{k}", "unknown faction")
            if v not in ("hostile", "neutral", "friendly"):
                rep2.error(rel2, rid, f"relations.{k}", "must be hostile|neutral|friendly")
    ids[rel] = check_rows(rel, doc, rep, FACTION_FIELDS, row_check)



UI_THEME_COLOURS = ("text", "muted", "accent", "good", "bad", "warn", "mana", "ink", "shadow", "dim", "row_hover",
                    "row_select", "disabled", "title")
UI_THEME_NINES = ("panel_stone", "panel_parchment", "panel_glass", "button", "focus_ring", "input", "tab",
                  "bar_frame", "bar_frame_thin", "scroll_track", "scroll_thumb")
UI_THEME_FONTS = ("small", "body", "title")


def schema_ui_theme(rel: str, doc: Any, rep: Report, ids: dict[str, set[str]]) -> None:
    """Step 17: data/ui_theme.json (docs/schemas/ui_theme.md)."""
    if not isinstance(doc, dict):
        rep.error(rel, "-", "-", "root must be an object")
        return
    known = {"schema", "version", "colours", "spacing", "fonts", "styles", "anim", "drag", "hud"}
    for k in doc:
        if k not in known:
            rep.warn(rel, "-", k, "unknown field (typo?)")
    if doc.get("schema") != "ui_theme":
        rep.error(rel, "-", "schema", 'must be "ui_theme"')
    if "gui_scale" in doc:
        rep.error(rel, "-", "gui_scale", "moved to settings.json in Step 17 part B (docs/schemas/settings.md)")
    cols = doc.get("colours")
    if not isinstance(cols, dict):
        rep.error(rel, "-", "colours", "must be an object {token: \"#rrggbb\"}")
        cols = {}
    for k, v in cols.items():
        if not isinstance(v, str) or not re.fullmatch(r"#[0-9a-fA-F]{6}", v):
            rep.error(rel, "-", f"colours.{k}", 'must be "#rrggbb"')
    for k in UI_THEME_COLOURS:
        if k not in cols:
            rep.error(rel, "-", f"colours.{k}", "required colour token missing")
    sp = doc.get("spacing")
    if not isinstance(sp, dict):
        rep.error(rel, "-", "spacing", "must be an object {xs, s, m}")
    else:
        for k in ("xs", "s", "m"):
            _num(rel, sp, k, 0, 64, rep)
    fonts = doc.get("fonts", {})
    if not isinstance(fonts, dict):
        rep.error(rel, "-", "fonts", "must be an object")
        fonts = {}
    for k, v in fonts.items():
        if v not in UI_THEME_FONTS:
            rep.error(rel, "-", f"fonts.{k}", f"must be one of {', '.join(UI_THEME_FONTS)}")
    styles = doc.get("styles")
    if not isinstance(styles, dict):
        rep.error(rel, "-", "styles", "must be an object {style: {...}}")
        styles = {}
    for name, st in styles.items():
        f = f"styles.{name}"
        if not isinstance(st, dict):
            rep.error(rel, "-", f, "must be an object")
            continue
        if "nine" in st and st["nine"] not in UI_THEME_NINES:
            rep.error(rel, "-", f + ".nine", f"unknown 9-slice '{st['nine']}' (ui kit: {', '.join(UI_THEME_NINES)})")
        if "font" in st and st["font"] not in UI_THEME_FONTS:
            rep.error(rel, "-", f + ".font", f"must be one of {', '.join(UI_THEME_FONTS)}")
        if "text" in st and st["text"] not in cols:
            rep.error(rel, "-", f + ".text", f"unknown colour token '{st['text']}'")
        for k, lo, hi in (("max_w", 40, 960), ("delay_s", 0, 5), ("life_s", 0.5, 60), ("fade_s", 0, 5), ("max", 1, 16),
                          ("alpha", 0, 1), ("dim_alpha", 0, 1), ("row_h", 6, 64), ("min_w", 0, 400)):
            if k in st:
                _num(rel, st, k, lo, hi, rep)
    anim = doc.get("anim")
    if not isinstance(anim, dict):
        rep.error(rel, "-", "anim", "must be an object {open_s, slide_px, bar_rate}")
    else:
        _num(rel, anim, "open_s", 0, 2, rep)
        _num(rel, anim, "slide_px", 0, 64, rep)
        _num(rel, anim, "bar_rate", 0.1, 100, rep)
    drag = doc.get("drag")
    if not isinstance(drag, dict):
        rep.error(rel, "-", "drag", "must be an object {threshold_px}")
    else:
        _num(rel, drag, "threshold_px", 1, 32, rep)
    hud = doc.get("hud")
    if not isinstance(hud, dict):
        rep.error(rel, "-", "hud", "must be an object (Step 17 part B HUD tunables)")
    else:
        for k, lo, hi in (("margin", 0, 64), ("bar_w", 40, 400), ("minimap", 32, 256), ("minions_max", 0, 12)):
            _num(rel, hud, k, lo, hi, rep)
        for blk, keys in (("banner", (("fade_in_s", 0, 5), ("hold_s", 0, 30), ("fade_out_s", 0, 5))),
                          ("feed", (("max", 1, 10), ("life_s", 0.5, 60), ("fade_s", 0, 5), ("max_w", 60, 480))),
                          ("target", (("fade_after_s", 0.5, 60), ("fade_s", 0, 5))),
                          ("save_indicator", (("min_s", 0, 10), ("done_s", 0, 10)))):
            b = hud.get(blk)
            if not isinstance(b, dict):
                rep.error(rel, "-", f"hud.{blk}", "must be an object")
                continue
            for k, lo, hi in keys:
                _num(rel, b, k, lo, hi, rep)


# ------------------------------------------------------------------------------------------- attributes / titles (Step 18)

ATTR_FIELDS: dict[str, FieldRule] = {
    "id": ("id", True), "name_key": ("string", True), "desc_key": ("string", False), "primary": ("string", True),
    "effects": ("array", True), "milestone": ("object", True), "perks": ("array", True), "note": ("string", False),
}
TITLE_FIELDS: dict[str, FieldRule] = {
    "id": ("id", True), "name_key": ("string", True), "source": ("string", True), "level": ("number", False),
    "note": ("string", False),
}
TITLE_SOURCES = ("level", "infamy", "fishing", "story", "achievement", "grudge", "kills")


def _stat_ids() -> set[str]:
    try:
        b = json.loads((DATA / "balance.json").read_text(encoding="utf-8-sig"))
        return set(b.get("stats", {}).get("defs", {}))
    except (OSError, json.JSONDecodeError, AttributeError):
        return set()


def schema_attributes(rel: str, doc: Any, rep: Report, ids: dict[str, set[str]]) -> None:
    """The six attributes: effects (stat + mode add|pct, numbers in balance stats.per_point), milestone stats, perks
    (id, at 1..cap ascending, mods {stat, op add|mul|ovr, value}, optional flag + requires_system)."""
    stats = _stat_ids()
    text = _text_keys()
    try:
        pp = json.loads((DATA / "balance.json").read_text(encoding="utf-8-sig")).get("stats", {}).get("per_point", {})
    except (OSError, json.JSONDecodeError, AttributeError):
        pp = {}
    perk_ids: set[str] = set()

    def stat_ok(rid: str, fld: str, sid: Any, rep2: Report) -> None:
        if not isinstance(sid, str) or (stats and sid not in stats):
            rep2.error(rel, rid, fld, f"'{sid}' is not a stat in balance.json stats.defs")

    def key_ok(rid: str, fld: str, key: Any, rep2: Report) -> None:
        if isinstance(key, str) and text and key not in text:
            rep2.error(rel, rid, fld, f"'{key}' is not a key in data/text/en.json")

    def row_check(rel2: str, rid: str, row: dict, rep2: Report) -> None:
        if rid not in STATS_ATTRS:
            rep2.error(rel2, rid, "id", f"must be one of {', '.join(STATS_ATTRS)}")
        key_ok(rid, "name_key", row.get("name_key"), rep2)
        key_ok(rid, "desc_key", row.get("desc_key"), rep2)
        stat_ok(rid, "primary", row.get("primary"), rep2)
        for i, e in enumerate(row.get("effects") or []):
            if not isinstance(e, dict):
                rep2.error(rel2, rid, f"effects[{i}]", "must be {stat, mode}")
                continue
            stat_ok(rid, f"effects[{i}].stat", e.get("stat"), rep2)
            if e.get("mode", "add") not in ("add", "pct"):
                rep2.error(rel2, rid, f"effects[{i}].mode", "must be add or pct")
            if isinstance(pp, dict) and e.get("stat") not in (pp.get(rid) or {}):
                rep2.error(rel2, rid, f"effects[{i}]", f"no number in balance.json stats.per_point.{rid}.{e.get('stat')}")
        ms = row.get("milestone") if isinstance(row.get("milestone"), dict) else {}
        if not isinstance(ms.get("stats"), list):
            rep2.error(rel2, rid, "milestone.stats", "array of stat ids required")
        for sid in ms.get("stats") or []:
            stat_ok(rid, "milestone.stats", sid, rep2)
        if "base" in ms and type_name(ms["base"]) != "number":
            rep2.error(rel2, rid, "milestone.base", "must be a number")
        last = 0
        for i, pk in enumerate(row.get("perks") or []):
            f = f"perks[{i}]"
            if not isinstance(pk, dict):
                rep2.error(rel2, rid, f, "must be an object")
                continue
            pid = pk.get("id")
            if not isinstance(pid, str) or not ID_RE.match(pid):
                rep2.error(rel2, rid, f"{f}.id", "id must match ^[a-z][a-z0-9_]*$")
            elif pid in perk_ids:
                rep2.error(rel2, rid, f"{f}.id", f"duplicate perk id '{pid}'")
            else:
                perk_ids.add(pid)
            at = pk.get("at")
            if type_name(at) != "number" or not 1 <= at <= 100:
                rep2.error(rel2, rid, f"{f}.at", "number 1..100 required")
            elif at < last:
                rep2.error(rel2, rid, f"{f}.at", "perks must be in ascending order")
            else:
                last = at
            key_ok(rid, f"{f}.name_key", pk.get("name_key"), rep2)
            for j, m in enumerate(pk.get("mods") or []):
                mf = f"{f}.mods[{j}]"
                if not isinstance(m, dict):
                    rep2.error(rel2, rid, mf, "must be {stat, op, value}")
                    continue
                stat_ok(rid, f"{mf}.stat", m.get("stat"), rep2)
                if m.get("op", "add") not in ("add", "mul", "ovr"):
                    rep2.error(rel2, rid, f"{mf}.op", "must be add, mul or ovr")
                if type_name(m.get("value")) != "number":
                    rep2.error(rel2, rid, f"{mf}.value", "number required")
            if "flag" in pk and not isinstance(pk["flag"], str):
                rep2.error(rel2, rid, f"{f}.flag", "must be a string")
            for k in pk:
                if k not in ("id", "at", "name_key", "mods", "flag", "requires_system", "note"):
                    rep2.warn(rel2, rid, f"{f}.{k}", "unknown field (typo?)")
    ids[rel] = check_rows(rel, doc, rep, ATTR_FIELDS, row_check)
    missing = [a for a in STATS_ATTRS if a not in ids[rel]]
    if missing:
        rep.error(rel, "-", "rows", f"attributes missing: {', '.join(missing)}")


def schema_titles(rel: str, doc: Any, rep: Report, ids: dict[str, set[str]]) -> None:
    """Titles: name_key (text), source; source level needs level 1..100 (unique)."""
    text = _text_keys()
    levels: set[float] = set()

    def row_check(rel2: str, rid: str, row: dict, rep2: Report) -> None:
        nk = row.get("name_key")
        if isinstance(nk, str) and text and nk not in text:
            rep2.error(rel2, rid, "name_key", f"'{nk}' is not a key in data/text/en.json")
        src = row.get("source")
        if src not in TITLE_SOURCES:
            rep2.error(rel2, rid, "source", f"must be one of {', '.join(TITLE_SOURCES)}")
        if src == "level":
            lv = row.get("level")
            if type_name(lv) != "number" or not 1 <= lv <= 100:
                rep2.error(rel2, rid, "level", "number 1..100 required for source level")
            elif lv in levels:
                rep2.error(rel2, rid, "level", f"two titles at level {lv:g}")
            else:
                levels.add(lv)
    ids[rel] = check_rows(rel, doc, rep, TITLE_FIELDS, row_check)


# ------------------------------------------------------------------------------------------- Step 19: combat data

ATTACK_FIELDS: dict[str, FieldRule] = {
    "id": ("id", True), "type": ("string", True), "base": ("number", True), "base_from": ("string", False),
    "mult": ("number", False), "scale": ("string", False), "shape": ("object", True), "clip": ("string", False),
    "window_s": ("number", False), "telegraph_s": ("number", False), "cooldown_s": ("number", False),
    "max_targets": ("number", False), "knockback": ("number", False), "poise_damage": ("number", False),
    "hitstop": ("string", False), "crit": ("bool", False), "friendly_fire": ("string", False), "vfx": ("string", False),
    "impact_vfx": ("string", False), "shake": ("number", False), "status_on_hit": ("array", False),
    "projectile": ("string", False), "note": ("string", False),
}
STATUS_FIELDS: dict[str, FieldRule] = {
    "id": ("id", True), "name_key": ("string", True), "icon": ("string", True), "debuff": ("bool", False),
    "duration": ("number", True), "max_stacks": ("number", False), "stacking": ("string", False), "tick_s": ("number", False),
    "tick": ("object", False), "stat_mods": ("array", False), "control": ("array", False), "immunity_tags": ("array", False),
    "tint": ("string", False), "diminishing": ("bool", False), "dmg_taken": ("number", False), "dmg_dealt": ("number", False),
    "absorb": ("number", False), "decay_s": ("number", False), "note": ("string", False),
    "charm": ("bool", False), "break_hit": ("number", False),
}
PROJECTILE_FIELDS: dict[str, FieldRule] = {
    "id": ("id", True), "speed": ("number", True), "radius": ("number", True), "lifetime": ("number", True),
    "pierce": ("number", False), "homing": ("number", False), "sprite": ("string", True), "impact_vfx": ("string", False),
    "trail": ("string", False), "rotate": ("bool", False), "note": ("string", False),
}
VFX_FIELDS: dict[str, FieldRule] = {
    "id": ("id", True), "anim": ("string", True), "fps": ("number", False), "tint": ("string", False), "scale": ("number", False),
    "offset_x": ("number", False), "offset_y": ("number", False), "ahead": ("number", False), "note": ("string", False),
    "kind": ("string", False), "frames": ("number", False), "loop": ("bool", False), "blend": ("string", False), "layer": ("string", False),
    "anchor": ("string", False), "rotate_with_dir": ("bool", False), "scale_with": ("string", False), "priority": ("bool", False),
    "status": ("string", False), "end_vfx": ("string", False), "particles": ("object", False), "shake": ("object", False),
}


def _anim_keys_ok(key: str, anims: set[str]) -> list[str]:
    keys = [key.replace("{dir}", d) for d in ("down", "up", "right", "left")] if "{dir}" in key else [key]
    return [k for k in keys if anims and k not in anims]


def _ids_of(name: str) -> set[str]:
    p = DATA / name
    try:
        return {r.get("id") for r in json.loads(p.read_text(encoding="utf-8-sig")).get("rows", []) if isinstance(r, dict)}
    except (OSError, ValueError):
        return set()


def _art_anim_length(key: str) -> int:
    for m in sorted((ROOT / "datafiles" / "art").glob("*_manifest.json")):
        for a in json.loads(m.read_text(encoding="utf-8-sig")).get("animations", []):
            if a.get("key") == key:
                return len(a.get("frames", []))
    return 0


def schema_vfx(rel: str, doc: Any, rep: Report, ids: dict[str, set[str]]) -> None:
    _, anims, _ = _art_index()

    def row_check(rel2: str, rid: str, row: dict, rep2: Report) -> None:
        for k in _anim_keys_ok(str(row.get("anim", "")), anims):
            rep2.error(rel2, rid, "anim", f"animation '{k}' not in any art manifest")
        t = row.get("tint", "#ffffff")
        if not (isinstance(t, str) and re.match(r"^#[0-9a-fA-F]{6}$", t)):
            rep2.error(rel2, rid, "tint", "#rrggbb")
        if row.get("kind", "sprite") not in ("sprite", "beam", "trail", "particles", "decal"):
            rep2.error(rel2, rid, "kind", "sprite | beam | trail | particles | decal")
        if row.get("layer", "actors") not in ("below", "actors", "above"):
            rep2.error(rel2, rid, "layer", "below | actors | above")
        if row.get("blend", "normal") not in ("normal", "add"):
            rep2.error(rel2, rid, "blend", "normal | add")
        if "frames" in row and _art_anim_length(str(row.get("anim", ""))) != row["frames"]:
            rep2.error(rel2, rid, "frames", f"the animation has {_art_anim_length(str(row.get('anim', '')))} frames")
        if row.get("end_vfx", "") and row["end_vfx"] not in {r.get("id") for r in doc.get("rows", [])}:
            rep2.error(rel2, rid, "end_vfx", "not a vfx id")
    ids[rel] = check_rows(rel, doc, rep, VFX_FIELDS, row_check)


def schema_projectiles(rel: str, doc: Any, rep: Report, ids: dict[str, set[str]]) -> None:
    _, anims, _ = _art_index()
    vfx = _ids_of("vfx.json")

    def row_check(rel2: str, rid: str, row: dict, rep2: Report) -> None:
        for f, lo, hi in (("speed", 1, 2000), ("radius", 1, 32), ("lifetime", 0.05, 30)):
            v = row.get(f)
            if type_name(v) == "number" and not lo <= v <= hi:
                rep2.error(rel2, rid, f, f"must be {lo}..{hi}")
        for k in _anim_keys_ok(str(row.get("sprite", "")), anims):
            rep2.error(rel2, rid, "sprite", f"animation '{k}' not in any art manifest")
        iv = row.get("impact_vfx", "")
        if iv and iv not in vfx:
            rep2.error(rel2, rid, "impact_vfx", f"'{iv}' is not a vfx id (data/vfx.json)")
    ids[rel] = check_rows(rel, doc, rep, PROJECTILE_FIELDS, row_check)


def schema_statuses(rel: str, doc: Any, rep: Report, ids: dict[str, set[str]]) -> None:
    text = _text_keys()
    _, anims, _ = _art_index()
    stats = _stat_ids()
    frames = _art_frame_keys()

    def row_check(rel2: str, rid: str, row: dict, rep2: Report) -> None:
        nk = row.get("name_key")
        if isinstance(nk, str) and text and nk not in text:
            rep2.error(rel2, rid, "name_key", f"'{nk}' is not a key in data/text/en.json")
        ic = row.get("icon")
        if isinstance(ic, str) and frames and ic not in frames:
            rep2.error(rel2, rid, "icon", f"frame '{ic}' not in any art manifest")
        if row.get("stacking", "refresh") not in ("refresh", "extend", "stack", "independent"):
            rep2.error(rel2, rid, "stacking", "refresh | extend | stack | independent")
        if type_name(row.get("duration")) == "number" and row["duration"] <= 0:
            rep2.error(rel2, rid, "duration", "must be > 0")
        ms = row.get("max_stacks", 1)
        if type_name(ms) != "number" or not 1 <= ms <= 99:
            rep2.error(rel2, rid, "max_stacks", "1..99")
        tk = row.get("tick")
        if tk is not None:
            if not isinstance(tk, dict) or tk.get("kind") not in ("damage", "heal"):
                rep2.error(rel2, rid, "tick.kind", "damage | heal")
            elif tk["kind"] == "damage" and tk.get("type") not in COMBAT_TYPES:
                rep2.error(rel2, rid, "tick.type", f"one of {', '.join(COMBAT_TYPES)}")
            if type_name(row.get("tick_s")) != "number" or row["tick_s"] <= 0:
                rep2.error(rel2, rid, "tick_s", "a ticking status needs tick_s > 0")
        for i, m in enumerate(row.get("stat_mods", []) or []):
            if not isinstance(m, dict) or (stats and m.get("stat") not in stats):
                rep2.error(rel2, rid, f"stat_mods[{i}].stat", "unknown stat (balance stats.defs / attributes)")
            elif m.get("op", "add") not in ("add", "mul", "ovr"):
                rep2.error(rel2, rid, f"stat_mods[{i}].op", "add | mul | ovr")
        for c in row.get("control", []) or []:
            if c not in ("root", "stun", "fear"):
                rep2.error(rel2, rid, "control", f"'{c}': root | stun | fear")
        t = row.get("tint", "#ffffff")
        if not (isinstance(t, str) and re.match(r"^#[0-9a-fA-F]{6}$", t)):
            rep2.error(rel2, rid, "tint", "#rrggbb")
    ids[rel] = check_rows(rel, doc, rep, STATUS_FIELDS, row_check)


def schema_attacks(rel: str, doc: Any, rep: Report, ids: dict[str, set[str]]) -> None:
    rigs, _, _ = _art_index()
    statuses, projs, vfx = _ids_of("statuses.json"), _ids_of("projectiles.json"), _ids_of("vfx.json")
    clips = set()
    for r in rigs.values():
        clips |= set(r["clips"])

    def row_check(rel2: str, rid: str, row: dict, rep2: Report) -> None:
        if row.get("type") not in COMBAT_TYPES:
            rep2.error(rel2, rid, "type", f"one of {', '.join(COMBAT_TYPES)}")
        if type_name(row.get("base")) == "number" and row["base"] < 0:
            rep2.error(rel2, rid, "base", "must be >= 0")
        if row.get("scale", "none") not in ("physical", "spell", "none"):
            rep2.error(rel2, rid, "scale", "physical | spell | none")
        if row.get("base_from", "") not in ("", "hero_weapon"):
            rep2.error(rel2, rid, "base_from", "'' | hero_weapon")
        sh = row.get("shape") if isinstance(row.get("shape"), dict) else {}
        k = sh.get("kind")
        if k not in ("arc", "rect", "circle", "projectile"):
            rep2.error(rel2, rid, "shape.kind", "arc | rect | circle | projectile")
        if k == "arc" and not (type_name(sh.get("angle")) == "number" and 0 < sh["angle"] <= 360):
            rep2.error(rel2, rid, "shape.angle", "arc angle 1..360 deg")
        if k in ("arc", "rect") and not (type_name(sh.get("range")) == "number" and sh["range"] > 0):
            rep2.error(rel2, rid, "shape.range", "> 0 px")
        if k == "projectile" and row.get("projectile") not in projs:
            rep2.error(rel2, rid, "projectile", f"'{row.get('projectile')}' is not a projectile id (data/projectiles.json)")
        mt = row.get("max_targets", 1)
        if type_name(mt) != "number" or not 1 <= mt <= 16:
            rep2.error(rel2, rid, "max_targets", "1..16")
        if row.get("hitstop", "normal") not in ("none", "normal", "heavy", "slam"):
            rep2.error(rel2, rid, "hitstop", "none | normal | heavy | slam")
        if row.get("friendly_fire", "hostile") not in ("hostile", "all"):
            rep2.error(rel2, rid, "friendly_fire", "hostile | all")
        cl = row.get("clip", "")
        if cl and clips and cl not in clips:
            rep2.error(rel2, rid, "clip", f"clip '{cl}' not in any rig")
        for f in ("vfx", "impact_vfx"):
            v = row.get(f, "")
            if v and v not in vfx:
                rep2.error(rel2, rid, f, f"'{v}' is not a vfx id (data/vfx.json)")
        for i, e in enumerate(row.get("status_on_hit", []) or []):
            if not isinstance(e, dict) or e.get("id") not in statuses:
                rep2.error(rel2, rid, f"status_on_hit[{i}].id", "unknown status (data/statuses.json)")
            elif type_name(e.get("chance", 1)) != "number" or not 0 <= e.get("chance", 1) <= 1:
                rep2.error(rel2, rid, f"status_on_hit[{i}].chance", "0..1")
    ids[rel] = check_rows(rel, doc, rep, ATTACK_FIELDS, row_check)


CREATURE_FIELDS: dict[str, FieldRule] = {
    k: (t, True) for k, t in (
        ("id", "id"), ("name_key", "string"), ("text_key", "string"), ("family", "string"), ("tags", "array"),
        ("level_min", "number"), ("level_max", "number"), ("size", "string"), ("faction", "string"), ("biomes", "array"),
        ("art_group", "string"), ("art", "object"), ("base_stats", "object"), ("growth", "object"), ("radius", "number"),
        ("hit_radius", "number"), ("shadow", "number"), ("resists", "object"), ("immune", "array"), ("attacks", "array"),
        ("loot_table", "string"), ("ichor", "string"), ("ai", "object"), ("raise", "object"))}
# optional (Step 25 part B: evolved minion forms reuse another species' art)
CREATURE_FIELDS.update({"minion_only": ("bool", False), "art_from": ("string", False), "tint": ("string", False),
                        "scale": ("number", False), "spawn_hints": ("array", False), "spawn_weight": ("number", False)})


def schema_creatures(rel: str, doc: Any, rep: Report, ids: dict[str, set[str]]) -> None:
    """Step 20: monsters.json / animals.json (docs/schemas/monsters.md, animals.md)."""
    _, anims, groups = _art_index()
    text, frames = _text_keys(), _art_frame_keys()
    attacks, factions = _ids_of("attacks.json"), _ids_of("factions.json")
    species = _ids_of("monsters.json") | _ids_of("animals.json")
    bal = json.loads((DATA / "balance.json").read_text(encoding="utf-8-sig")).get("monsters", {})
    bud, fams = bal.get("budget", {}), bal.get("family", {})
    bp = ROOT / "design" / "world_blueprint.json"
    biomes = {r.get("id") for r in json.loads(bp.read_text(encoding="utf-8-sig")).get("regions", [])}

    def row_check(rel2: str, rid: str, row: dict, rep2: Report) -> None:
        for f in ("name_key", "text_key"):
            if row.get(f) not in text:
                rep2.error(rel2, rid, f, f"'{row.get(f)}' is not a key in data/text/en.json")
        l0, l1 = row.get("level_min", 0), row.get("level_max", 0)
        if not 1 <= l0 <= l1 <= 100:
            rep2.error(rel2, rid, "level_min", "need 1 <= level_min <= level_max <= 100")
        if row.get("faction") not in factions:
            rep2.error(rel2, rid, "faction", f"'{row.get('faction')}' is not a faction")
        for b in row.get("biomes", []):
            if b not in biomes:
                rep2.error(rel2, rid, "biomes", f"'{b}' is not a region of design/world_blueprint.json")
        if row.get("art_group") not in groups:
            rep2.error(rel2, rid, "art_group", f"'{row.get('art_group')}' is not an art group")
        for a in row.get("attacks", []):
            if a not in attacks:
                rep2.error(rel2, rid, "attacks", f"'{a}' is not an id in data/attacks.json")
        art = row.get("art", {})
        key = art.get("key")
        mo = bool(row.get("minion_only"))
        if mo:      # Step 25 part B: evolved minion forms reuse another species' art (tint + scale)
            key = row.get("art_from")
            if not key or key not in species or f"creature/undead_{key}/idle_down" not in anims:
                rep2.error(rel2, rid, "art_from", f"'{key}' must be a species with undead art")
            if row.get("raise", {}).get("allowed") or row.get("spawn_hints") or row.get("biomes"):
                rep2.error(rel2, rid, "minion_only", "evolved forms are not raisable, spawned or placed in biomes")
            t = row.get("tint", "#ffffff")
            if not (isinstance(t, str) and re.match(r"^#[0-9a-fA-F]{6}$", t)):
                rep2.error(rel2, rid, "tint", "#rrggbb")
            sc = row.get("scale", 1)
            if type_name(sc) != "number" or not 0.5 <= sc <= 3:
                rep2.error(rel2, rid, "scale", "0.5..3")
        variants = [v for v in ("", "elite_", "mutant_", "undead_") if f"creature/{v}{key}/idle_down" in anims]
        if mo:
            variants = ["undead_"] if "undead_" in variants else []
        elif "" not in variants:
            rep2.error(rel2, rid, "art.key", f"no animations creature/{key}/... in any art manifest")
        for v in variants:
            for clip in art.get("clips", []):
                for d in art.get("directions", []):
                    if f"creature/{v}{key}/{clip}_{d}" not in anims:
                        rep2.error(rel2, rid, "art.clips", f"def '{v}{rid}': missing clip '{clip}' direction '{d}'")
            for stage in ("fresh", "rotting", "bones"):
                if f"creature/{v}{key}/corpse_{stage}" not in frames:
                    rep2.error(rel2, rid, "art", f"def '{v}{rid}': missing corpse_{stage}")
        for clip in ("idle", "move", "attack", "hurt", "death"):
            if clip not in art.get("clips", []):
                rep2.error(rel2, rid, "art.clips", f"required clip '{clip}' not listed")
        rb = row.get("raise", {})
        if not 1 <= rb.get("tier", 0) <= 10:
            rep2.error(rel2, rid, "raise.tier", "1..10")
        ud = rb.get("undead_def")
        mm = rb.get("minion")      # animals do not attack while alive: their undead form gets damage and attacks here
        if mm is not None:
            if ud != f"undead_{rid}" or not isinstance(mm.get("damage"), (int, float)) or mm["damage"] <= 0                     or not mm.get("attacks") or any(x not in attacks for x in mm["attacks"]):
                rep2.error(rel2, rid, "raise.minion", "needs undead_def undead_<id>, damage > 0 and known attacks")
        if ud is not None and (not str(ud).startswith("undead_") or str(ud)[7:] not in species
                               or f"creature/{ud}/rise_down" not in anims):
            rep2.error(rel2, rid, "raise.undead_def", f"'{ud}' is not an undead def")
        if type_name(rb.get("soul_cost")) != "number" or rb["soul_cost"] < 0:
            rep2.error(rel2, rid, "raise.soul_cost", ">= 0")
        if (rb.get("allowed") or rb.get("requires")) and ud is None:
            rep2.error(rel2, rid, "raise.undead_def", "raisable or gated species need an undead variant")
        mult = fams.get(row.get("family"))
        if mult is None:
            rep2.error(rel2, rid, "family", f"'{row.get('family')}' has no balance monsters.family entry")
            return
        for stat in ("hp", "damage"):
            want = bud.get(f"{stat}_base", 1) * l0 ** bud.get(f"{stat}_exp", 1) * mult.get(stat, 0)
            have = row.get("base_stats", {}).get(stat, 0)
            if want > 0 and abs(have - want) / want > bud.get("warn_pct", 0.35):
                rep2.warn(rel2, rid, f"base_stats.{stat}", f"{have} is more than {bud.get('warn_pct', 0.35):.0%} from the budget {want:.1f}")

    ids[rel] = check_rows(rel, doc, rep, CREATURE_FIELDS, row_check)


def _art_frame_keys() -> set[str]:
    out: set[str] = set()
    for m in sorted((ROOT / "datafiles" / "art").glob("*_manifest.json")):
        try:
            for f in json.loads(m.read_text(encoding="utf-8-sig")).get("frames", []):
                out.add(f.get("key"))
        except (OSError, ValueError):
            continue
    return out


def schema_spells(rel: str, doc: Any, rep: Report, ids: dict[str, set[str]]) -> None:
    """Step 22: schools, defaults and spell rows (docs/schemas/spells.md)."""
    schools = {s.get("id") for s in doc.get("schools", []) if isinstance(s, dict)}
    projs, statuses = _ids_of("projectiles.json"), _ids_of("statuses.json")
    kinds = {"damage", "heal", "status", "projectile", "area", "chain", "drain", "aura", "teleport", "summon", "raise",
             "spikes", "cone", "corpse_blast", "placeholder", "raise_dead", "harvest", "possess"}
    types = {"physical", "fire", "frost", "shock", "poison", "necrotic", "holy"}
    seen: set[str] = set()
    frames, vfx = _art_frame_keys(), _ids_of("vfx.json")
    text_keys, stat_ids, evo_seen = _text_keys(), _stat_ids(), set()

    def effects(rid: str, lst: Any, where: str) -> None:
        if not isinstance(lst, list):
            rep.error(rel, rid, where, "must be an array of effects")
            return
        for e in lst:
            k = e.get("kind") if isinstance(e, dict) else None
            if k not in kinds:
                rep.error(rel, rid, where, f"unknown effect kind {k!r}")
                continue
            if k in ("damage", "drain") and (e.get("type") not in types or type_name(e.get("base")) != "number"):
                rep.error(rel, rid, where, f"{k} needs a damage type and a numeric base")
            if k in ("status", "possess") and e.get("status") not in statuses:
                rep.error(rel, rid, where, f"'{e.get('status')}' is not a status id")
            if k == "projectile" and e.get("projectile") not in projs:
                rep.error(rel, rid, where, f"'{e.get('projectile')}' is not a projectile id")
            if k in ("projectile", "area", "chain", "aura", "spikes", "cone", "corpse_blast"):
                effects(rid, e.get("effects"), where)

    for row in doc.get("rows", []):
        rid = str(row.get("id"))
        if not ID_RE.match(rid) or rid in seen:
            rep.error(rel, rid, "id", "missing, malformed or duplicate")
        seen.add(rid)
        if row.get("school") not in schools:
            rep.error(rel, rid, "school", "not in schools[]")
        if row.get("tier") not in range(1, 11):
            rep.error(rel, rid, "tier", "1..10")
        if row.get("status") not in ("live", "planned"):
            rep.error(rel, rid, "status", "live|planned")
        if row.get("target") not in ("self", "direction", "point", "actor", "area", "corpse"):
            rep.error(rel, rid, "target", "self|direction|point|actor|area|corpse")
        cast = row.get("cast") if isinstance(row.get("cast"), dict) else {}
        if cast.get("mode") not in ("instant", "cast", "channel"):
            rep.error(rel, rid, "cast.mode", "instant|cast|channel")
        cost = row.get("cost")
        if not isinstance(cost, dict) or any(k not in ("mana", "stamina", "hp", "souls") or type_name(v) != "number" or v < 0 for k, v in cost.items()):
            rep.error(rel, rid, "cost", "{mana, stamina, hp, souls} numbers >= 0")
        effects(rid, row.get("effects"), "effects")
        if row.get("icon") not in frames:
            rep.error(rel, rid, "icon", f"'{row.get('icon')}' is not a frame in any art manifest")
        for key, ref in (row.get("vfx") or {}).items():
            if key not in ("cast", "travel", "impact", "status", "end"):
                rep.error(rel, rid, f"vfx.{key}", "cast | travel | impact | status | end")
            if ref not in vfx:
                rep.error(rel, rid, f"vfx.{key}", f"'{ref}' is not a vfx id (data/vfx.json)")
        for ms, lst in (row.get("evolutions") or {}).items():
            if ms not in ("5", "10"):
                rep.error(rel, rid, "evolutions", "keys are 5 and 10")
            if not isinstance(lst, list):
                rep.error(rel, rid, f"evolutions.{ms}", "must be an array")
                continue
            for evo in lst:
                for k in ("add_effects", "replace_effects"):
                    if k in evo.get("patch", {}):
                        effects(rid, evo["patch"][k], f"evolutions.{ms}.{k}")
                # Step 27: unique ids, text keys, patch paths that resolve
                eid = str(evo.get("id"))
                where = f"evolutions.{ms}.{eid}"
                if not ID_RE.match(eid) or eid in evo_seen:
                    rep.error(rel, rid, where, "evolution id missing, malformed or duplicate")
                evo_seen.add(eid)
                for tk in ("name_key", "desc_key"):
                    if evo.get(tk) not in text_keys:
                        rep.error(rel, rid, f"{where}.{tk}", f"text key {evo.get(tk)!r} missing")
                patch = evo.get("patch")
                if not isinstance(patch, dict):
                    rep.error(rel, rid, where, "patch must be an object")
                    continue
                for mk, mv in (patch.get("mult") or {}).items():
                    if mk not in ("power", "cost", "cooldown", "range", "duration") or type_name(mv) != "number" or mv <= 0:
                        rep.error(rel, rid, f"{where}.mult.{mk}", "power|cost|cooldown|range|duration, number > 0")
                for sk in (patch.get("set") or {}):
                    parts = str(sk).split(".")
                    cur: Any = {"effects": row.get("effects", [])}
                    ok = True
                    for i, part in enumerate(parts[:-1]):
                        if isinstance(cur, list) and part.isdigit() and int(part) < len(cur):
                            cur = cur[int(part)]
                        elif isinstance(cur, dict) and part in cur:
                            cur = cur[part]
                        else:
                            ok = False
                            break
                        if not isinstance(cur, (dict, list)):
                            ok = False
                            break
                    if len(parts) > 1 and not ok:
                        rep.error(rel, rid, f"{where}.set.{sk}", "dotted path does not exist in the spell definition")
        for ps in row.get("passives") or []:
            pe = ps.get("effect") if isinstance(ps, dict) else None
            if not isinstance(pe, dict) or pe.get("stat") not in stat_ids or pe.get("op") not in ("add", "mul") or type_name(pe.get("value")) != "number":
                rep.error(rel, rid, "passives", "each passive needs effect {stat (a stat id), op add|mul, value number}")
            elif ps.get("at_level") not in range(1, 11) or ps.get("text_key") not in text_keys:
                rep.error(rel, rid, "passives", "at_level 1..10 and a text_key that exists")
        if not row.get("level_curve"):
            lv = row.get("levels")
            if not isinstance(lv, list) or len(lv) != 10:
                rep.error(rel, rid, "levels", "10 rows required (or level_curve)")
                continue
            for key, sign in (("power", 1), ("cost", -1), ("cooldown", -1), ("range", 1), ("duration", 1)):
                vals = [r.get(key) for r in lv]
                if any(type_name(v) != "number" for v in vals) or any((b - a) * sign < 0 for a, b in zip(vals, vals[1:])):
                    rep.error(rel, rid, f"levels.{key}", "numbers, monotonic")
    for sid in doc.get("defaults", {}).get("known", []) + doc.get("defaults", {}).get("debug_known", []):
        if sid not in seen:
            rep.error(rel, "-", "defaults", f"'{sid}' is not a spell id")
    ids[rel] = seen


def _monster_rows() -> dict[str, dict]:
    try:
        doc = json.loads((DATA / "monsters.json").read_text(encoding="utf-8-sig"))
    except (json.JSONDecodeError, OSError):
        return {}
    return {r["id"]: r for r in doc.get("rows", []) if isinstance(r, dict) and "id" in r}


def schema_legion(rel: str, doc: Any, rep: Report, ids: dict[str, set[str]]) -> None:
    """Step 25 part B: data/legion.json (docs/schemas/legion.md): traits, evolution lines, name pools."""
    if not isinstance(doc, dict) or doc.get("schema") != 1:
        rep.error(rel, "-", "schema", "must be 1")
        return
    text, stats, mons = _text_keys(), _stat_ids(), _monster_rows()
    nmax = 16
    seen: set[str] = set()
    traits = doc.get("traits")
    if not isinstance(traits, list) or len(traits) < 10:
        rep.error(rel, "-", "traits", "an array of at least 10 traits")
        traits = traits if isinstance(traits, list) else []
    for i, tr in enumerate(traits):
        rid = str(tr.get("id", f"#{i}")) if isinstance(tr, dict) else f"#{i}"
        if not isinstance(tr, dict) or not re.match(r"^[a-z][a-z0-9_]*$", rid):
            rep.error(rel, rid, "id", "snake_case id required")
            continue
        if rid in seen:
            rep.error(rel, rid, "id", "duplicate trait id")
        seen.add(rid)
        for f in ("name_key", "desc_key"):
            if text and tr.get(f) not in text:
                rep.error(rel, rid, f, f"'{tr.get(f)}' is not a key in data/text/en.json")
        if type_name(tr.get("good")) != "bool":
            rep.error(rel, rid, "good", "true | false")
        if type_name(tr.get("weight")) != "number" or tr["weight"] <= 0:
            rep.error(rel, rid, "weight", "> 0")
        for f in ("hp_mult", "dmg_mult", "bond_mult"):
            if type_name(tr.get(f)) != "number" or not 0.1 <= tr[f] <= 5:
                rep.error(rel, rid, f, "0.1..5")
        if type_name(tr.get("regen_pct")) != "number" or not 0 <= tr["regen_pct"] <= 0.5:
            rep.error(rel, rid, "regen_pct", "0..0.5 (fraction of max hp per second)")
        for j, m in enumerate(tr.get("mods", []) or []):
            if not isinstance(m, dict) or (stats and m.get("stat") not in stats):
                rep.error(rel, rid, f"mods[{j}].stat", "unknown stat (balance stats.defs)")
            elif m.get("op") not in ("add", "mul", "ovr") or type_name(m.get("value")) != "number":
                rep.error(rel, rid, f"mods[{j}]", "op add | mul | ovr and a numeric value")
    ids[rel] = seen
    lines = doc.get("lines")
    if not isinstance(lines, list):
        rep.error(rel, "-", "lines", "array required")
        lines = []
    used_defs: dict[str, str] = {}
    for i, ln in enumerate(lines):
        lid = str(ln.get("id", f"#{i}")) if isinstance(ln, dict) else f"#{i}"
        if not isinstance(ln, dict):
            rep.error(rel, lid, "-", "object required")
            continue
        if text and ln.get("name_key") not in text:
            rep.error(rel, lid, "name_key", f"'{ln.get('name_key')}' is not a key in data/text/en.json")
        chain = [str(ln.get("base", ""))]
        stages = ln.get("stages")
        if not isinstance(stages, list) or not stages:
            rep.error(rel, lid, "stages", "a non-empty array")
            continue
        lv, tier = 0, 0
        for k, st in enumerate(stages):
            if not isinstance(st, dict):
                rep.error(rel, lid, f"stages[{k}]", "object required")
                continue
            chain.append(str(st.get("def", "")))
            if type_name(st.get("level_req")) != "number" or st["level_req"] <= lv or st["level_req"] > 100:
                rep.error(rel, lid, f"stages[{k}].level_req", "must rise from stage to stage (1..100)")
            else:
                lv = st["level_req"]
            if type_name(st.get("soul_cost")) != "number" or st["soul_cost"] < 0:
                rep.error(rel, lid, f"stages[{k}].soul_cost", ">= 0")
            if type_name(st.get("tier")) != "number" or not 1 <= st["tier"] <= 10 or st["tier"] < tier:
                rep.error(rel, lid, f"stages[{k}].tier", "1..10 and not below the previous stage")
            else:
                tier = st["tier"]
            if not isinstance(st.get("item_cost"), list):
                rep.error(rel, lid, f"stages[{k}].item_cost", "array (TODO(step-62): items)")
        for d in chain:
            sp = d[7:] if d.startswith("undead_") else ""
            if sp not in mons:
                rep.error(rel, lid, "stages", f"'{d}' is not an undead def of a species in data/monsters.json")
            if d in chain[:chain.index(d)]:
                rep.error(rel, lid, "stages", f"cycle: '{d}' appears twice in the chain")
            if d in used_defs and used_defs[d] != lid:
                rep.error(rel, lid, "stages", f"'{d}' is already part of line '{used_defs[d]}'")
            used_defs[d] = lid
    names = doc.get("names")
    if not isinstance(names, dict) or not isinstance(names.get("any"), list) or not names["any"]:
        rep.error(rel, "-", "names.any", "a non-empty array of names")
        names = names if isinstance(names, dict) else {}
    for fam, pool in names.items():
        if not isinstance(pool, list) or not pool or any(not isinstance(n, str) or not 1 <= len(n) <= nmax for n in pool):
            rep.error(rel, "-", f"names.{fam}", f"array of 1..{nmax} character names")
    fams = {r.get("family") for r in mons.values()}
    for fam in sorted(f for f in fams if f and f not in names):
        rep.warn(rel, "-", f"names.{fam}", "no name pool for this family (the `any` pool is used)")


TREE_LEGION_KEYS = ("capacity", "active_limit", "level_cap", "minion_hp_pct", "minion_dmg_pct", "xp_share_pct", "bond_gain_pct")
TREE_ATTRS = ("might", "vigor", "agility", "intellect", "willpower", "command")
TREE_SPELL_FIELDS = ("power", "cost", "cooldown", "range", "duration", "cast_time")


def _tree_effect_ok(field: str) -> bool:
    return field in TREE_SPELL_FIELDS or (field.startswith("extra.") and len(field) > 6)


def schema_skill_tree(rel: str, doc: Any, rep: Report, ids: dict[str, set[str]]) -> None:
    """Step 26: data/skill_tree.json (docs/schemas/skill_tree.md). Mirrors the GML validator (tree_validate)."""
    if not isinstance(doc, dict) or doc.get("schema") != 1:
        rep.error(rel, "-", "schema", "must be 1")
        return
    try:
        spells = json.loads((DATA / "spells.json").read_text(encoding="utf-8-sig"))
        bal = json.loads((DATA / "balance.json").read_text(encoding="utf-8-sig"))
    except (OSError, ValueError):
        spells, bal = {}, {}
    schools = [s.get("id") for s in spells.get("schools", []) if isinstance(s, dict)]
    spell_ids = {r.get("id") for r in spells.get("rows", []) if isinstance(r, dict)}
    tcfg = bal.get("tree", {}) if isinstance(bal.get("tree"), dict) else {}
    known_sys = set(tcfg.get("known_systems", []))
    max_rank_cap = int(tcfg.get("max_rank", 5))
    overlap = float(tcfg.get("overlap_cells", 0.8))
    stats, text, frames = _stat_ids() | set(TREE_ATTRS), _text_keys(), _art_frame_keys()
    nodes = doc.get("nodes")
    if not isinstance(nodes, list) or not nodes:
        rep.error(rel, "-", "nodes", "a non-empty array")
        return
    by_id: dict[str, dict] = {}
    for i, n in enumerate(nodes):
        rid = str(n.get("id", f"#{i}")) if isinstance(n, dict) else f"#{i}"
        if not isinstance(n, dict) or not ID_RE.match(rid):
            rep.error(rel, rid, "id", "missing or malformed")
            continue
        if rid in by_id:
            rep.error(rel, rid, "id", "duplicate id")
            continue
        by_id[rid] = n
    maxr: dict[str, int] = {}
    for rid, n in by_id.items():
        mr = n.get("max_rank")
        if type_name(mr) != "number" or mr != int(mr) or not 1 <= mr <= max_rank_cap:
            rep.error(rel, rid, "max_rank", f"integer 1..{max_rank_cap}")
            mr = 1
        maxr[rid] = int(mr)
    graph: dict[str, list[tuple[str, int]]] = {}
    for rid, n in by_id.items():
        mr = maxr[rid]
        if n.get("branch") not in schools:
            rep.error(rel, rid, "branch", f"'{n.get('branch')}' is not a school in spells.json")
        for k in ("x", "y"):
            if type_name(n.get(k)) != "number":
                rep.error(rel, rid, k, "layout cell number")
        icon = n.get("icon", "")
        if icon and icon not in frames:
            rep.error(rel, rid, "icon", f"'{icon}' is not a frame in any art manifest")
        raw = n.get("name_raw", "")
        for k in ("name", "desc"):
            if not raw and n.get(k) not in text:
                rep.error(rel, rid, k, f"text key '{n.get(k)}' is missing")
        cost = n.get("cost")
        if isinstance(cost, list):
            if len(cost) != mr:
                rep.error(rel, rid, "cost", f"array has {len(cost)} entries for max_rank {mr}")
            if any(type_name(c) != "number" or c < 0 or c != int(c) for c in cost):
                rep.error(rel, rid, "cost", "whole numbers >= 0")
        elif type_name(cost) != "number" or cost < 0 or cost != int(cost):
            rep.error(rel, rid, "cost", "a whole number >= 0 or an array")
        if n.get("status") not in ("live", "planned"):
            rep.error(rel, rid, "status", "live|planned")
        rs = n.get("requires_system", "")
        if n.get("status") == "planned" and not rs:
            rep.error(rel, rid, "requires_system", "planned nodes name the system they wait for")
        if rs and rs not in known_sys:
            rep.warn(rel, rid, "requires_system", f"'{rs}' is not in balance tree.known_systems")
        if type_name(n.get("gate_points", 0)) != "number" or n.get("gate_points", 0) < 0:
            rep.error(rel, rid, "gate_points", "a number >= 0")
        for fld in ("requires_all", "requires_any"):
            for e in n.get(fld, []):
                tid, _, mn = str(e).partition(":")
                if tid not in by_id:
                    rep.error(rel, rid, fld, f"'{tid}' is not a node")
                    continue
                need = int(mn) if mn.isdigit() else 1
                graph.setdefault(rid, []).append((tid, need))
        for j, e in enumerate(n.get("effects", [])):
            kind = e.get("kind") if isinstance(e, dict) else None
            where = f"effects[{j}]"
            vals = e.get("values") if isinstance(e, dict) else None
            if kind not in ("unlock_spell", "stat_mod", "spell_mod", "legion_mod", "passive", "system_perk"):
                rep.error(rel, rid, where, f"unknown effect kind {kind!r}")
                continue
            if not isinstance(vals, list) or len(vals) != mr or any(type_name(v) != "number" for v in vals):
                rep.error(rel, rid, where, f"values must be {mr} numbers (one per rank)")
            if kind == "unlock_spell" and e.get("spell") not in spell_ids:
                rep.error(rel, rid, where, f"spell '{e.get('spell')}' does not exist")
            if kind == "stat_mod":
                if e.get("stat") not in stats:
                    rep.error(rel, rid, where, f"stat '{e.get('stat')}' does not exist")
                if e.get("mode") not in ("add", "mult", "override"):
                    rep.error(rel, rid, where, "mode add|mult|override")
            if kind == "spell_mod":
                if e.get("spell") not in spell_ids:
                    rep.error(rel, rid, where, f"spell '{e.get('spell')}' does not exist")
                if not _tree_effect_ok(str(e.get("field", ""))):
                    rep.error(rel, rid, where, f"field '{e.get('field')}' is not power|cost|cooldown|range|duration|cast_time|extra.<key>")
                if e.get("mode") not in ("add", "mult"):
                    rep.error(rel, rid, where, "mode add|mult")
            if kind == "legion_mod" and e.get("key") not in TREE_LEGION_KEYS:
                rep.error(rel, rid, where, f"legion key '{e.get('key')}' is not one of {list(TREE_LEGION_KEYS)}")
            if kind == "passive" and not e.get("flag"):
                rep.error(rel, rid, where, "passive needs a flag")
            if kind == "system_perk" and not e.get("perk"):
                rep.error(rel, rid, where, "system_perk needs a perk")
    # exclusion groups
    groups: dict[str, list[str]] = {}
    for rid, n in by_id.items():
        if n.get("excl_group"):
            groups.setdefault(n["excl_group"], []).append(rid)
    for g, members in sorted(groups.items()):
        if len(members) < 2:
            rep.error(rel, members[0], "excl_group", f"exclusion group '{g}' has a single node")
    # layout overlap (same branch)
    items = [(rid, n) for rid, n in by_id.items() if type_name(n.get("x")) == "number" and type_name(n.get("y")) == "number"]
    for a in range(len(items)):
        for b in range(a + 1, len(items)):
            na, nb = items[a][1], items[b][1]
            if na.get("branch") == nb.get("branch") and ((na["x"] - nb["x"]) ** 2 + (na["y"] - nb["y"]) ** 2) ** 0.5 < overlap:
                rep.error(rel, items[a][0], "x/y", f"overlaps {items[b][0]} (< {overlap} cell)")
    # branches without a root
    for br in schools:
        members = [rid for rid, n in by_id.items() if n.get("branch") == br]
        if members and not any(not graph.get(r) and not by_id[r].get("gate_points", 0) for r in members):
            rep.error(rel, br, "branch", "has no root node (no prerequisite and no gate)")
    # cycles
    colour: dict[str, int] = {}

    def dfs(u: str) -> bool:
        colour[u] = 1
        for v, _ in graph.get(u, []):
            if colour.get(v, 0) == 1 or (colour.get(v, 0) == 0 and dfs(v)):
                return True
        colour[u] = 2
        return False

    for rid in sorted(by_id):
        if colour.get(rid, 0) == 0 and dfs(rid):
            rep.error(rel, rid, "requires", "prerequisite cycle")
            break

    # unreachable: fixpoint of what could ever be learned (everything at max rank, exclusion ignored)
    def total(n: dict, mr: int) -> int:
        c = n.get("cost")
        return int(sum(c)) if isinstance(c, list) else int(c or 0) * mr

    reach: set[str] = set()
    changed = True
    while changed:
        changed = False
        pts: dict[str, int] = {}
        for r in reach:
            pts[by_id[r].get("branch")] = pts.get(by_id[r].get("branch"), 0) + total(by_id[r], maxr[r])
        for rid, n in by_id.items():
            if rid in reach:
                continue
            ok = True
            for fld, need_all in (("requires_all", True), ("requires_any", False)):
                ents = []
                for e in n.get(fld, []):
                    tid, _, mn = str(e).partition(":")
                    if tid in by_id:
                        ents.append((tid, int(mn) if mn.isdigit() else 1))
                if need_all and any(t not in reach or m > maxr[t] for t, m in ents):
                    ok = False
                if not need_all and ents and not any(t in reach and m <= maxr[t] for t, m in ents):
                    ok = False
            if ok and n.get("gate_points", 0) > pts.get(n.get("branch"), 0):
                ok = False
            if ok:
                reach.add(rid)
                changed = True
    for rid in sorted(set(by_id) - reach):
        rep.error(rel, rid, "requires/gate_points", "unreachable: prerequisites or gate can never be met")
    ids["skill_tree"] = set(by_id)



# ------------------------------------------------------------------------------------------- Step 30: items
ITEM_TYPES = ("weapon", "armor", "accessory", "tool", "consumable", "material", "ingredient", "food", "quest", "key",
              "trophy", "tome", "soul_vessel", "bag")
ITEM_SLOTS = ("main_hand", "off_hand", "head", "chest", "legs", "boots", "gloves", "cloak", "amulet", "ring",
              "soul_vessel", "bag")
ITEM_SINGLE = ("weapon", "armor", "accessory", "tool", "bag", "soul_vessel")      # stack_max must be 1
WEAPON_KINDS = ("staff", "dagger", "sword", "mace", "bow", "wand", "scythe", "focus")
ARMOR_CLASSES = ("cloth", "leather", "mail", "plate")
QUALITIES = ("poor", "normal", "fine", "superior", "masterwork")
RARITY_IDS = ("common", "uncommon", "rare", "epic", "legendary", "relic")
USE_EFFECTS = {"restore_hp": "amount", "restore_mana": "amount", "restore_stamina": "amount", "apply_status": "status",
               "add_souls": "amount", "learn_spell": "spell", "learn_recipe": "recipe", "toggle_light": None,
               "place_station": "station", "throw_fire": "kind"}


def _num_in(v: Any, lo: float, hi: float) -> bool:
    return type_name(v) == "number" and lo <= v <= hi


def _item_stat_ids() -> set[str]:
    return _stat_ids() | set(STATS_ATTRS)


def schema_rarities(rel: str, doc: Any, rep: Report, ids: dict[str, set[str]]) -> None:
    frames = _art_frame_keys()
    text = _text_keys()
    orders: list[Any] = []

    def row_check(rel: str, rid: str, row: dict, rep: Report) -> None:
        orders.append(row.get("order"))
        c = row.get("affix_count")
        if not (isinstance(c, dict) and _num_in(c.get("min"), 0, 10) and _num_in(c.get("max"), c.get("min"), 10)):
            rep.error(rel, rid, "affix_count", "must be {min, max} with 0 <= min <= max <= 10")
        if not _num_in(row.get("value_mult"), 0, 1000):
            rep.error(rel, rid, "value_mult", "must be a number >= 0")
        if row.get("frame") not in frames:
            rep.error(rel, rid, "frame", f"no art frame '{row.get('frame')}' (tools/art/gen_item_icons.py)")
        if not (isinstance(row.get("hex"), str) and HEX_RE.match(row["hex"])):
            rep.error(rel, rid, "hex", "must be #rrggbb (lower case)")
        if f"rarity.{rid}" not in text:
            rep.error(rel, rid, "id", f"missing text key rarity.{rid}")

    got = check_rows(rel, doc, rep, {"id": ("string", True), "order": ("number", True), "color": ("string", True),
                                     "hex": ("string", True), "frame": ("string", True),
                                     "affix_count": ("object", True), "value_mult": ("number", True)}, row_check)
    ids[rel] = got
    for rid in RARITY_IDS:
        if rid not in got:
            rep.error(rel, rid, "id", "required rarity missing")
    if sorted(o for o in orders if type_name(o) == "number") != list(range(len(orders))):
        rep.error(rel, "-", "order", "orders must be 0..n-1 without gaps")


def schema_affixes(rel: str, doc: Any, rep: Report, ids: dict[str, set[str]]) -> None:
    stats = _item_stat_ids()
    text = _text_keys()
    kinds = {"prefix": 0, "suffix": 0}

    def row_check(rel: str, rid: str, row: dict, rep: Report) -> None:
        if row.get("kind") not in kinds:
            rep.error(rel, rid, "kind", "must be prefix or suffix")
        else:
            kinds[row["kind"]] += 1
        if not (isinstance(row.get("group"), str) and ID_RE.match(row["group"])):
            rep.error(rel, rid, "group", "must be an id")
        slots, types = row.get("slots", []), row.get("types", [])
        if not slots and not types:
            rep.error(rel, rid, "slots", "needs slots[] or types[]")
        for v in slots if isinstance(slots, list) else []:
            if v not in ITEM_SLOTS:
                rep.error(rel, rid, "slots", f"unknown slot '{v}'")
        for v in types if isinstance(types, list) else []:
            if v not in ITEM_TYPES:
                rep.error(rel, rid, "types", f"unknown item type '{v}'")
        lo, hi = row.get("ilvl_min"), row.get("ilvl_max")
        if not (_num_in(lo, 1, 100) and _num_in(hi, 1, 100) and lo <= hi):
            rep.error(rel, rid, "ilvl_min", "ilvl_min / ilvl_max must be 1..100, min <= max")
        if not _num_in(row.get("weight"), 0, 100000):
            rep.error(rel, rid, "weight", "must be a number >= 0")
        if row.get("rarity_min") not in RARITY_IDS:
            rep.error(rel, rid, "rarity_min", f"unknown rarity '{row.get('rarity_min')}'")
        eff = row.get("effects")
        if not (isinstance(eff, list) and eff):
            rep.error(rel, rid, "effects", "needs at least one effect")
        for i, e in enumerate(eff if isinstance(eff, list) else []):
            f = f"effects[{i}]"
            if not isinstance(e, dict):
                rep.error(rel, rid, f, "must be an object")
                continue
            if e.get("stat") not in stats:
                rep.error(rel, rid, f + ".stat", f"unknown stat '{e.get('stat')}'")
            if e.get("op") not in ("add", "mul"):
                rep.error(rel, rid, f + ".op", "must be add or mul")
            if not _num_in(e.get("part"), 0.01, 1):
                rep.error(rel, rid, f + ".part", "must be a number 0.01..1 (share of the affix budget)")
            if e.get("sign", 1) not in (1, -1):
                rep.error(rel, rid, f + ".sign", "must be 1 or -1")
            g = gear_budget.cfg()
            if gear_budget.stat_cost(g, e.get("stat"), 50) <= 0:
                rep.error(rel, rid, f + ".stat", "has no price in balance.json gear.stat_cost / ratio_cost")
        if f"affix.{rid}" not in text:
            rep.error(rel, rid, "id", f"missing text key affix.{rid}")

    ids[rel] = check_rows(rel, doc, rep, {
        "id": ("string", True), "kind": ("string", True), "group": ("string", True), "slots": ("array", False),
        "types": ("array", False), "ilvl_min": ("number", True), "ilvl_max": ("number", True),
        "weight": ("number", True), "rarity_min": ("string", True), "tags": ("array", False),
        "effects": ("array", True)}, row_check)
    for k, n in kinds.items():
        if n < 20:
            rep.error(rel, "-", "kind", f"only {n} {k} affixes (need at least 20)")


def schema_items(rel: str, doc: Any, rep: Report, ids: dict[str, set[str]]) -> None:
    stats = _item_stat_ids()
    frames = _art_frame_keys()
    text = _text_keys()
    statuses, attacks, spells = _ids_of("statuses.json"), _ids_of("attacks.json"), _ids_of("spells.json")
    seen_alias: dict[str, str] = {}
    all_ids = {r.get("id") for r in doc.get("rows", []) if isinstance(r, dict)} if isinstance(doc, dict) else set()
    used_icons: set[str] = set()

    def row_check(rel: str, rid: str, row: dict, rep: Report) -> None:
        typ, slot = row.get("type"), row.get("slot", "")
        if typ not in ITEM_TYPES:
            rep.error(rel, rid, "type", f"unknown type '{typ}'")
        if slot != "" and slot not in ITEM_SLOTS:
            rep.error(rel, rid, "slot", f"unknown slot '{slot}'")
        if typ in ("weapon", "armor", "accessory", "soul_vessel", "bag") and slot == "":
            rep.error(rel, rid, "slot", f"a {typ} needs a slot")
        if not _num_in(row.get("ilvl"), 1, 100):
            rep.error(rel, rid, "ilvl", "must be 1..100")
        if row.get("rarity") not in RARITY_IDS:
            rep.error(rel, rid, "rarity", f"unknown rarity '{row.get('rarity')}'")
        key = f"icons/item/{row.get('icon')}"
        used_icons.add(key)
        if key not in frames:
            rep.error(rel, rid, "icon", f"no art frame '{key}' (tools/art/gen_item_icons.py)")
        if not _num_in(row.get("stack_max"), 1, 999):
            rep.error(rel, rid, "stack_max", "must be 1..999")
        elif (typ in ITEM_SINGLE or row.get("unique")) and row["stack_max"] != 1:
            rep.error(rel, rid, "stack_max", f"must be 1 for {'a unique' if row.get('unique') else typ}")
        for f in ("value", "dur_max"):
            if not _num_in(row.get(f), 0, 1000000000):
                rep.error(rel, rid, f, "must be a number >= 0")
        req = row.get("req", {})
        for k, v in (req.items() if isinstance(req, dict) else []):
            if k != "level" and k not in STATS_ATTRS:
                rep.error(rel, rid, f"req.{k}", "unknown requirement")
            elif not _num_in(v, 1, 100):
                rep.error(rel, rid, f"req.{k}", "must be 1..100")
        for i, st in enumerate(row.get("stats", [])):
            if not isinstance(st, dict) or st.get("stat") not in stats:
                rep.error(rel, rid, f"stats[{i}].stat", "unknown stat")
            elif st.get("op") not in ("add", "mul") or type_name(st.get("value")) != "number":
                rep.error(rel, rid, f"stats[{i}]", "needs op add|mul and a number value")
        for a in row.get("aliases", []):
            if not (isinstance(a, str) and ID_RE.match(a)) or a in all_ids or a in seen_alias:
                rep.error(rel, rid, "aliases", f"'{a}' is not a free old id")
            seen_alias[a] = rid
        w = row.get("weapon")
        if (typ == "weapon") != isinstance(w, dict):
            rep.error(rel, rid, "weapon", "weapons (and only weapons) need a weapon block")
        elif isinstance(w, dict):
            if w.get("kind") not in WEAPON_KINDS or w.get("kind") != row.get("subtype"):
                rep.error(rel, rid, "weapon.kind", "must be a weapon kind equal to subtype")
            if w.get("hands") not in (1, 2):
                rep.error(rel, rid, "weapon.hands", "must be 1 or 2")
            lo, hi = w.get("damage_min"), w.get("damage_max")
            if not (_num_in(lo, 0, 100000) and _num_in(hi, 0, 100000) and lo <= hi):
                rep.error(rel, rid, "weapon.damage_min", "damage_min <= damage_max, both >= 0")
            if w.get("damage_type") not in COMBAT_TYPES:
                rep.error(rel, rid, "weapon.damage_type", f"unknown damage type '{w.get('damage_type')}'")
            for f in ("speed", "reach"):
                if not _num_in(w.get(f), 0.01, 100000):
                    rep.error(rel, rid, f"weapon.{f}", "must be a number > 0")
            if w.get("attack_ref") not in attacks:
                rep.error(rel, rid, "weapon.attack_ref", f"no attack '{w.get('attack_ref')}' in attacks.json")
        ar = row.get("armor")
        if (typ == "armor") != isinstance(ar, dict):
            rep.error(rel, rid, "armor", "armour (and only armour) needs an armor block")
        elif isinstance(ar, dict):
            if ar.get("class") not in ARMOR_CLASSES:
                rep.error(rel, rid, "armor.class", f"unknown class '{ar.get('class')}'")
            if not _num_in(ar.get("armor"), 0, 100000):
                rep.error(rel, rid, "armor.armor", "must be a number >= 0")
            for k, v in ar.get("resists", {}).items():
                if k not in COMBAT_TYPES or type_name(v) != "number":
                    rep.error(rel, rid, f"armor.resists.{k}", "unknown damage type or not a number")
        if typ == "soul_vessel" and not _num_in(row.get("legion_capacity"), 1, 100):
            rep.error(rel, rid, "legion_capacity", "a soul vessel needs legion_capacity >= 1")
        if typ == "bag" and not _num_in(row.get("bag_slots"), 1, 60):
            rep.error(rel, rid, "bag_slots", "a bag needs bag_slots 1..60")
        teaches = row.get("teaches")
        if isinstance(teaches, dict) and "spell" in teaches and teaches["spell"] not in spells:
            rep.error(rel, rid, "teaches.spell", f"unknown spell '{teaches['spell']}'")
        u = row.get("use")
        if u is not None:
            if not (isinstance(u, dict) and isinstance(u.get("effects"), list) and u["effects"]):
                rep.error(rel, rid, "use.effects", "use needs a non-empty effects array")
            else:
                if type_name(u.get("consume")) != "bool":
                    rep.error(rel, rid, "use.consume", "must be true or false")
                if not _num_in(u.get("cooldown", 0), 0, 3600):
                    rep.error(rel, rid, "use.cooldown", "must be a number >= 0")
                for i, e in enumerate(u["effects"]):
                    f = f"use.effects[{i}]"
                    et = e.get("type") if isinstance(e, dict) else None
                    if et not in USE_EFFECTS:
                        rep.error(rel, rid, f + ".type", f"unknown effect '{et}'")
                        continue
                    need = USE_EFFECTS[et]
                    if need == "amount" and not _num_in(e.get("amount"), 0, 1000000):
                        rep.error(rel, rid, f + ".amount", "must be a number >= 0")
                    if need == "status" and e.get("status") not in statuses:
                        rep.error(rel, rid, f + ".status", f"unknown status '{e.get('status')}'")
                    if need == "spell" and e.get("spell") not in spells:
                        rep.error(rel, rid, f + ".spell", f"unknown spell '{e.get('spell')}'")
                    if need == "recipe" and e.get("recipe") not in _ids_of("recipes.json"):
                        rep.error(rel, rid, f + ".recipe", f"unknown recipe '{e.get('recipe')}'")
                    if need == "station" and e.get("station") not in _ids_of("stations.json"):
                        rep.error(rel, rid, f + ".station", f"unknown station '{e.get('station')}'")
        for k in (f"item.{rid}.name", f"item.{rid}.flavor"):
            if k not in text:
                rep.error(rel, rid, "id", f"missing text key {k}")

    fields = {f: (t, r) for f, t, r in (
        ("id", "string", True), ("type", "string", True), ("subtype", "string", True), ("slot", "string", False),
        ("ilvl", "number", True), ("rarity", "string", True), ("icon", "string", True), ("unique", "bool", False), ("visual", "object", False),
        ("aliases", "array", False), ("req", "object", False), ("stats", "array", False), ("tags", "array", False),
        ("stack_max", "number", True), ("value", "number", True), ("dur_max", "number", True), ("use", "object", False),
        ("weapon", "object", False), ("armor", "object", False), ("teaches", "object", False),
        ("legion_capacity", "number", False), ("bag_slots", "number", False), ("tier", "number", False),
        ("ref_ilvl", "number", False), ("effects", "array", False))}
    got = check_rows(rel, doc, rep, fields, row_check)
    ids[rel] = got
    if Path(rel).name == "items.json":
        every = got | set(seen_alias) | {r.get("id") for r in _rows("items_gear")}
        _check_loot(every, rep)
        _check_gear(rep)


def _rows(name: str) -> list:
    try:
        return json.loads((DATA / f"{name}.json").read_text(encoding="utf-8-sig")).get("rows", [])
    except (OSError, ValueError):
        return []


def _check_loot(items: set, rep: Report) -> None:
    """Step 32: loot_tables.json / chests.json references, nesting depth (<= 4) and cycles."""
    tables = {t.get("id"): t for t in _rows("loot_tables") + _rows("loot_tables_gear")}
    rel = "data/loot_tables.json"
    for tid, t in tables.items():
        for i, e in enumerate(t.get("entries", []) + t.get("guaranteed", [])):
            kinds = [k for k in ("item", "table", "gold", "nothing") if k in e]
            if len(kinds) != 1:
                rep.error(rel, tid, f"entries[{i}]", "exactly one of item / table / gold / nothing")
            if "item" in e and e["item"] not in items:
                rep.error(rel, tid, f"entries[{i}].item", f"no item '{e['item']}'")
            if "table" in e and e["table"] not in tables:
                rep.error(rel, tid, f"entries[{i}].table", f"no table '{e['table']}'")

    def walk(tid: str, seen: tuple) -> None:
        if tid in seen or len(seen) >= 4:
            rep.error(rel, seen[0], "entries", "cycle or nesting deeper than 4: " + " > ".join(seen + (tid,)))
            return
        for e in tables.get(tid, {}).get("entries", []):
            if "table" in e:
                walk(e["table"], seen + (tid,))

    for tid in tables:
        walk(tid, ())
    for name in ("monsters", "animals"):
        for r in _rows(name):
            if r.get("loot_table") not in tables:
                rep.error(f"data/{name}.json", str(r.get("id")), "loot_table", f"no table '{r.get('loot_table')}'")
    for c in _rows("chests"):
        if c.get("table") not in tables:
            rep.error("data/chests.json", str(c.get("id")), "table", f"no table '{c.get('table')}'")


PROC_TRIGGERS = ("on_hit", "on_kill", "on_cast", "on_hurt", "on_raise")
PROC_ACTIONS = {"apply_status": "status", "restore_mana": "pct", "heal": "pct", "grant_souls": "amount",
                "cast_spell": "spell", "damage_area": "radius"}


def _check_effects(rel: str, rid: str, effects: Any, rep: Report) -> None:
    """Step 33: the effect vocabulary of uniques and set bonuses."""
    stats = _item_stat_ids()
    for i, e in enumerate(effects if isinstance(effects, list) else []):
        f = f"effects[{i}]"
        kind = e.get("type") if isinstance(e, dict) else None
        if kind == "stat":
            if e.get("stat") not in stats or e.get("op") not in ("add", "mul") or type_name(e.get("value")) != "number":
                rep.error(rel, rid, f, "stat effect needs a known stat, op add|mul and a number value")
        elif kind == "proc":
            if e.get("trigger") not in PROC_TRIGGERS:
                rep.error(rel, rid, f + ".trigger", f"unknown trigger '{e.get('trigger')}'")
            action = e.get("action")
            if action not in PROC_ACTIONS:
                rep.error(rel, rid, f + ".action", f"unknown action '{action}'")
                continue
            if PROC_ACTIONS[action] not in e:
                rep.error(rel, rid, f, f"{action} needs '{PROC_ACTIONS[action]}'")
            if not _num_in(e.get("chance"), 0.001, 1) or not _num_in(e.get("icd_s"), 0, 600):
                rep.error(rel, rid, f, "chance 0.001..1 and icd_s 0..600 required")
            if action in ("damage_area", "cast_spell") and not _num_in(e.get("icd_s"), 1, 600):
                rep.error(rel, rid, f + ".icd_s", f"{action} needs a cooldown of at least 1 s")
            if action == "apply_status" and e.get("status") not in _ids_of("statuses.json"):
                rep.error(rel, rid, f + ".status", f"unknown status '{e.get('status')}'")
            if action == "cast_spell" and e.get("spell") not in _ids_of("spells.json"):
                rep.error(rel, rid, f + ".spell", f"unknown spell '{e.get('spell')}'")
        else:
            rep.error(rel, rid, f + ".type", f"unknown effect type '{kind}'")


GEAR_DRAWN_SLOTS = ("main_hand", "off_hand", "head", "chest", "legs", "boots", "gloves", "cloak")


def gear_visual_problems() -> list[tuple[str, str, str, str]]:
    """Step 33 B: (file, item id, field, message) for every drawn-slot item without an icon or a usable visual, and
    for NPC equipment naming unknown items. tools/art/gear_visual_report.py prints the coverage from the same list."""
    sys.path.insert(0, str(ROOT / "tools" / "art"))
    from palette import load_palette
    pal = load_palette()
    colours = {"#%02x%02x%02x" % tuple(int(v) for v in c) for c in pal.rgb}
    rigs, _, _ = _art_index()
    layers = (rigs.get("humanoid") or {}).get("layers", {})
    icons = set()
    man = ROOT / "datafiles" / "art" / "item_icons_manifest.json"
    if man.exists():
        icons = {f["key"] for f in json.loads(man.read_text(encoding="utf-8-sig"))["frames"]}
    out = []
    known = set()
    for rel, name in (("data/items.json", "items"), ("data/items_gear.json", "items_gear")):
        for r in _rows(name):
            rid, slot = r.get("id"), r.get("slot")
            known.add(rid)
            if not slot:
                continue
            if icons and f"icons/item/{r.get('icon')}" not in icons:
                out.append((rel, rid, "icon", f"no icon '{r.get('icon')}'"))
            if slot not in GEAR_DRAWN_SLOTS:
                continue
            v = r.get("visual")
            if not isinstance(v, dict):
                out.append((rel, rid, "visual", "worn items need a visual block"))
                continue
            lid = f"{v.get('layer')}_{v.get('style')}"
            if lid not in layers:
                out.append((rel, rid, "visual", f"no rig layer '{lid}'"))
            if slot == "chest" and lid + "_trim" not in layers:
                out.append((rel, rid, "visual", f"no rig layer '{lid}_trim'"))
            for k in ("tint_primary", "tint_secondary", "tint_accent"):
                if str(v.get(k)).lower() not in colours:
                    out.append((rel, rid, f"visual.{k}", f"{v.get(k)!r} is not a palette colour"))
    for a in _rows("actor_defs"):
        for i in a.get("equipment", []):
            if i not in known:
                out.append(("data/actor_defs.json", a.get("id"), "equipment", f"no item '{i}'"))
    return out


def _check_gear(rep: Report) -> None:
    """Step 33: budgets, tier / slot coverage, uniques, sets and affix pools."""
    for rel, rid, field, msg in gear_visual_problems():
        rep.error(rel, rid, field, msg)
    g = gear_budget.cfg()
    text = _text_keys()
    hand, made = _rows("items"), _rows("items_gear")
    rows = hand + made
    ids: set[str] = set()
    for r in rows:
        rid = r.get("id")
        rel = "data/items.json" if r in hand else "data/items_gear.json"
        if rid in ids:
            rep.error(rel, rid, "id", "defined twice (items.json and items_gear.json)")
        ids.add(rid)
        try:
            why = gear_budget.check_item(g, r)
        except (KeyError, TypeError, ZeroDivisionError) as ex:
            why = f"cannot price the item: {ex!r}"
        if why:
            rep.error(rel, rid, "budget", why)
        if "effects" in r:
            _check_effects(rel, rid, r["effects"], rep)
        if r.get("unique") and r.get("effects") is not None:
            if sorted(e.get("type") for e in r["effects"]) != ["proc", "stat"]:
                rep.error(rel, rid, "effects", "a unique needs one stat and one proc effect")
    slots = [s for s in ITEM_SLOTS]
    have = {(r.get("tier"), r.get("slot")) for r in made}
    for tier in range(1, 11):
        for slot in slots:
            if (tier, slot) not in have:
                rep.error("data/items_gear.json", f"t{tier}", "slot", f"tier has no '{slot}' item")
    uniques = [r for r in hand if r.get("unique") and r.get("effects")]
    if len(uniques) < 20:
        rep.error("data/items.json", "-", "unique", f"only {len(uniques)} uniques (need 20)")
    for slot in slots:
        if not any(u.get("slot") == slot for u in uniques):
            rep.error("data/items.json", "-", "unique", f"no unique for slot '{slot}'")
    sets = _rows("item_sets")
    rel = "data/item_sets.json"
    if len(sets) < 8:
        rep.error(rel, "-", "rows", "need at least 8 sets")
    owner: dict[str, str] = {}
    for s in sets:
        sid = s.get("id")
        if f"set.{sid}" not in text:
            rep.error(rel, sid, "id", f"missing text key set.{sid}")
        for p in s.get("pieces", []):
            if p not in ids:
                rep.error(rel, sid, "pieces", f"no item '{p}'")
            if p in owner:
                rep.error(rel, sid, "pieces", f"'{p}' is already in set {owner[p]}")
            owner[p] = sid
        for b in s.get("bonuses", []):
            if not _num_in(b.get("count"), 2, len(s.get("pieces", []))):
                rep.error(rel, sid, "bonuses", "count must be 2..number of pieces")
            _check_effects(rel, sid, b.get("effects"), rep)
    affixes = _rows("affixes")
    probe = {r.get("slot"): r.get("type") for r in made}
    probe_extra = [("off_hand", "armor")]
    for slot, typ in list(probe.items()) + probe_extra:
        for kind in ("prefix", "suffix"):
            for il in range(1, 101):
                if not any(a["kind"] == kind and a["ilvl_min"] <= il <= a["ilvl_max"] and a["rarity_min"] in ("common", "uncommon")
                           and (slot in a.get("slots", []) or typ in a.get("types", [])) for a in affixes):
                    rep.error("data/affixes.json", slot, kind, f"no {kind} for {typ} in {slot} at ilvl {il}")
                    break


# ------------------------------------------------------------------------------------------- Step 34: crafting
def _all_item_rows() -> list:
    return _rows("items") + _rows("items_gear")


def schema_stations(rel: str, doc: Any, rep: Report, ids: dict[str, set[str]]) -> None:
    text = _text_keys()

    def row_check(rel: str, rid: str, row: dict, rep: Report) -> None:
        t = row.get("tiers")
        if not (isinstance(t, list) and len(t) == 3 and all(_num_in(v, 0.1, 10) for v in t)):
            rep.error(rel, rid, "tiers", "must be three speed multipliers")
        for f, hi in (("queue", 20), ("tray", 60)):
            if not _num_in(row.get(f), 1, hi):
                rep.error(rel, rid, f, f"must be 1..{hi}")
        if row.get("sprite") not in _art_frame_keys():
            rep.error(rel, rid, "sprite", f"no art frame '{row.get('sprite')}'")
        if f"craft.station.{rid}" not in text:
            rep.error(rel, rid, "id", f"missing text key craft.station.{rid}")

    ids[rel] = check_rows(rel, doc, rep, {"id": ("string", True), "tiers": ("array", True), "queue": ("number", True),
                                          "tray": ("number", True), "repair": ("bool", True), "sprite": ("string", True),
                                          "furniture": ("array", True), "width": ("number", True),
                                          "salvage": ("bool", True)}, row_check)


def schema_station_places(rel: str, doc: Any, rep: Report, ids: dict[str, set[str]]) -> None:
    stations = _ids_of("stations.json")

    def row_check(rel2: str, rid: str, row: dict, rep2: Report) -> None:
        if row.get("type") not in stations:
            rep2.error(rel, rid, "type", f"no station '{row.get('type')}'")

    ids[rel] = check_rows(rel, doc, rep, {"id": ("string", True), "type": ("string", True), "tier": ("number", False),
                                          "map_id": ("string", True), "tile_x": ("number", True),
                                          "tile_y": ("number", True)}, row_check)


def schema_recipes(rel: str, doc: Any, rep: Report, ids: dict[str, set[str]]) -> None:
    items = {r.get("id") for r in _all_item_rows()}
    tags = {t for r in _all_item_rows() for t in r.get("tags", [])}
    stations = _ids_of("stations.json")
    skills = set(json.loads((DATA / "balance.json").read_text(encoding="utf-8-sig")).get("skills", {}).get("ids", []))

    def stacks(rid: str, row: dict, fld: str, rep: Report, need_one: bool) -> None:
        lst = row.get(fld)
        if not isinstance(lst, list) or (need_one and not lst):
            rep.error(rel, rid, fld, "must be a non-empty array" if need_one else "must be an array")
            return
        for i, e in enumerate(lst):
            f = f"{fld}[{i}]"
            if not isinstance(e, dict) or not _num_in(e.get("count"), 1, 999):
                rep.error(rel, rid, f, "needs a count 1..999")
                continue
            if fld == "inputs" and "tag" in e:
                if e["tag"] not in tags:
                    rep.error(rel, rid, f + ".tag", f"no item carries tag '{e['tag']}'")
            elif e.get("item") not in items:
                rep.error(rel, rid, f + ".item", f"no item '{e.get('item')}'")
            if fld == "byproducts" and not _num_in(e.get("chance"), 0, 1):
                rep.error(rel, rid, f + ".chance", "must be 0..1")

    def row_check(rel2: str, rid: str, row: dict, rep: Report) -> None:
        st = row.get("station")
        if not (isinstance(st, dict) and st.get("type") in stations and _num_in(st.get("min_tier"), 1, 3)):
            rep.error(rel, rid, "station", "needs a known type and min_tier 1..3")
        sk = row.get("skill")
        if sk is not None and not (isinstance(sk, dict) and sk.get("id") in skills and _num_in(sk.get("min_level"), 1, 100)):
            rep.error(rel, rid, "skill", "must be null or a known skill with min_level 1..100")
        stacks(rid, row, "inputs", rep, True)
        stacks(rid, row, "outputs", rep, True)
        stacks(rid, row, "byproducts", rep, False)
        if not _num_in(row.get("time_min"), 1, 10000):
            rep.error(rel, rid, "time_min", "must be 1..10000 game minutes")
        if not _num_in(row.get("xp"), 0, 100000):
            rep.error(rel, rid, "xp", "must be a number >= 0")
        u = row.get("unlock")
        ut = u.get("type") if isinstance(u, dict) else None
        if ut not in ("start", "tome", "flag", "skill", "quest"):
            rep.error(rel, rid, "unlock.type", "must be start, tome, flag, skill or quest")
        elif ut == "skill" and (u.get("skill") not in skills or not _num_in(u.get("level"), 1, 100)):
            rep.error(rel, rid, "unlock", "skill unlock needs a known skill and level")
        elif ut == "flag" and not isinstance(u.get("flag"), str):
            rep.error(rel, rid, "unlock.flag", "flag unlock needs a flag id")
        elif ut == "tome" and not any(e.get("type") == "learn_recipe" and e.get("recipe") == rid
                                      for r in _all_item_rows() for e in (r.get("use") or {}).get("effects", [])):
            rep.error(rel, rid, "unlock", "no item teaches this tome recipe")

    ids[rel] = check_rows(rel, doc, rep, {
        "id": ("string", True), "category": ("string", True), "station": ("object", True), "skill": ("object", False), "inputs": ("array", True),
        "outputs": ("array", True), "byproducts": ("array", True), "time_min": ("number", True),
        "xp": ("number", True), "tags": ("array", False), "unlock": ("object", True)}, row_check)


def schema_shops(rel: str, doc: Any, rep: Report, ids: dict[str, set[str]]) -> None:
    """Step 35: docs/schemas/shops.md."""
    item_rows = _all_item_rows()
    items = {r.get("id") for r in item_rows}
    types = {r.get("type") for r in item_rows}
    tags = {t for r in item_rows for t in r.get("tags", [])}
    tables = _ids_of("loot_tables.json") | _ids_of("loot_tables_gear.json")
    text = _text_keys()

    def num(v: Any, lo: float, hi: float) -> bool:
        return isinstance(v, (int, float)) and not isinstance(v, bool) and lo <= v <= hi

    def row_check(rel2: str, rid: str, row: dict, rep2: Report) -> None:
        if row.get("name") not in text:
            rep2.error(rel2, rid, "name", f"'{row.get('name')}' is not a text key")
        if row.get("type") not in ("general", "blacksmith", "alchemist", "frontier_trader", "guild"):
            rep2.error(rel2, rid, "type", "must be general, blacksmith, alchemist, frontier_trader or guild")
        if not num(row.get("town_tier"), 1, 5):
            rep2.error(rel2, rid, "town_tier", "must be 1..5")
        if not num(row.get("restock_days", 3), 1, 100):
            rep2.error(rel2, rid, "restock_days", "must be 1..100")
        if not num(row.get("restock_fraction", 0.5), 0.01, 1):
            rep2.error(rel2, rid, "restock_fraction", "must be 0.01..1")
        stock = row.get("stock") if isinstance(row.get("stock"), list) else []
        if len(stock) > 40:
            rep2.error(rel2, rid, "stock", "at most 40 entries (the screen shows 42 lines)")
        for i, e in enumerate(stock):
            f = f"stock[{i}]"
            if not isinstance(e, dict) or ("item" in e) == ("table" in e):
                rep2.error(rel2, rid, f, "needs exactly one of item / table")
                continue
            if "item" in e and e["item"] not in items:
                rep2.error(rel2, rid, f, f"unknown item '{e['item']}'")
            if "table" in e and e["table"] not in tables:
                rep2.error(rel2, rid, f, f"unknown loot table '{e['table']}'")
            if not (num(e.get("min", 1), 0, 999) and num(e.get("max", 1), e.get("min", 1), 999)):
                rep2.error(rel2, rid, f, "needs 0 <= min <= max <= 999")
        rares = row.get("rares")
        if isinstance(rares, dict):
            if not num(rares.get("slots"), 0, 2):
                rep2.error(rel2, rid, "rares.slots", "must be 0..2")
            if rares.get("pool") not in tables:
                rep2.error(rel2, rid, "rares.pool", f"unknown loot table '{rares.get('pool')}'")
            if not num(rares.get("reroll_days", 7), 1, 400):
                rep2.error(rel2, rid, "rares.reroll_days", "must be 1..400")
        buys = row.get("buys") if isinstance(row.get("buys"), dict) else {}
        for t in buys.get("types", []):
            if t not in types:
                rep2.error(rel2, rid, "buys.types", f"no item has type '{t}'")
        for t in buys.get("tags", []):
            if t not in tags:
                rep2.error(rel2, rid, "buys.tags", f"no item has tag '{t}'")
        for f in ("ratio", "others_ratio"):
            if not num(buys.get(f, 1), 0, 1.5):
                rep2.error(rel2, rid, f"buys.{f}", "must be 0..1.5")
        for s2 in row.get("services", []):
            if s2 not in ("repair", "storage", "identify", "black_market"):
                rep2.error(rel2, rid, "services", f"unknown service '{s2}'")

    ids[rel] = check_rows(rel, doc, rep, {
        "id": ("string", True), "name": ("string", True), "type": ("string", True), "town_tier": ("number", True),
        "town": ("string", False), "region": ("string", False), "level": ("number", False), "stock": ("array", True),
        "picks": ("number", False), "restock_days": ("number", False), "restock_fraction": ("number", False),
        "rares": ("object", False), "gold_budget": ("object", False), "buys": ("object", False),
        "services": ("array", False), "black_market": ("bool", False)}, row_check)


# ------------------------------------------------------------------------------------------- markers.json + cutscenes/

# op -> (required fields, optional fields); `op`, `id`, `wait`, `on_missing`, `note` are allowed on every command.
CUT_OPS: dict[str, tuple[set[str], set[str]]] = {
    "wait": ({"s"}, set()), "move_actor": ({"actor", "to"}, {"speed", "path"}), "face": ({"actor", "to"}, set()),
    "play_anim": ({"actor", "anim"}, {"s"}), "spawn": ({"slot", "def", "at"}, {"facing", "keep", "ai"}),
    "despawn": ({"actor"}, set()), "dialogue": ({"set"}, {"node", "npc"}), "say": ({"text"}, {"speaker", "emote"}), "choice": ({"options"}, {"default"}),
    "camera": ({"mode"}, {"to", "actor", "s", "zoom", "amount"}), "fade": ({"to"}, {"s"}), "letterbox": ({"on"}, set()),
    "weather": ({"state"}, set()), "time": (set(), {"hm", "add_minutes"}), "sfx": ({"name"}, set()),
    "music": ({"name"}, set()), "set_flag": ({"key"}, {"value"}), "set_var": ({"key"}, {"value", "expr"}),
    "give_item": ({"item"}, {"count"}), "take_item": ({"item"}, {"count"}), "start_quest": ({"quest"}, set()),
    "branch": ({"if"}, {"then", "else"}), "parallel": ({"tracks"}, {"join"}), "call": ({"script"}, {"args"}),
    "checkpoint": (set(), {"autosave"}), "end": (set(), set()),
    "wait_reach": ({"marker", "hint"}, {"actor", "radius", "skippable"}),
    "wait_defeat": ({"targets", "hint"}, {"skippable"}),
    "wait_until": ({"cond", "hint"}, {"timeout", "on_timeout", "skippable", "must_play"}),
    # Step 40 (scr_story_prologue_ops)
    "goto": ({"map", "at"}, set()), "card": ({"text"}, {"s"}), "set_prop": ({"at"}, {"prop"}),
    "pose": ({"actor"}, {"anim"}), "escort": ({"actors"}, {"on"}), "throwers": ({"actors"}, {"on", "gauntlet"}),
    "jeer": ({"actors"}, set()), "road_walk": ({"stop"}, {"speed"}), "warp": ({"day", "hm"}, set()),
    "grudge": ({"entry"}, set()), "trait": (set(), set()), "injure": (set(), set()),
    # Step 41 (scr_story_gauntlet)
    "named_hit": ({"actor", "entry"}, set()), "slowmo": ({"scale"}, {"s"}), "greywash": ({"on"}, {"s"}),
    "freeze_pose": ({"actor", "anim"}, {"s"}), "fire_arrow": ({"at"}, {"s"}), "hud_label": (set(), {"text"}),
    # Step 41 part B (scr_story_raid, scr_story_tutorial)
    "raid_volley": (set(), set()), "raid_carry": ({"actors"}, set()), "raid_fight": ({"a", "b"}, set()), "raid_strike": ({"actor", "target"}, set()),
    "key_drop": (set(), set()), "raid_end": (set(), set()), "spawn_ahead": ({"slot", "def"}, {"tiles"}), "hero_hidden": ({"on"}, set()),
    "side": ({"actors", "faction"}, set()), "free_spots": ({"on"}, set()), "free_hero": (set(), set()),
    "wound": ({"actor"}, {"hp", "frac", "level", "damage"}), "aggro": ({"actors"}, set()), "vitals": (set(), {"hp", "mana"}),
    "toast": ({"text"}, set()), "prologue_complete": (set(), set()),
    "tutorial": (set(), {"step"}), "chevron": (set(), {"at", "after"}),
}


def schema_markers(rel: str, doc: Any, rep: Report, ids: dict[str, set[str]]) -> None:
    maps = doc.get("maps") if isinstance(doc, dict) else None
    if not isinstance(maps, dict):
        rep.error(rel, "-", "maps", "must be an object keyed by map id")
        return
    for map_id, rows in maps.items():
        seen: set[str] = set()
        for i, row in enumerate(rows if isinstance(rows, list) else []):
            rid = f"{map_id}/{row.get('id', i) if isinstance(row, dict) else i}"
            if not isinstance(row, dict) or not isinstance(row.get("id"), str) or row["id"] in seen:
                rep.error(rel, rid, "id", "missing or duplicate")
                continue
            seen.add(row["id"])
            for k in ("x", "y"):
                if type_name(row.get(k)) != "number":
                    rep.error(rel, rid, k, "must be a number (tiles)")
            if row.get("facing", "down") not in ("down", "up", "left", "right"):
                rep.error(rel, rid, "facing", "must be down, up, left or right")


def _cut_refs() -> tuple[set[str], set[str], set[str]]:
    """(marker ids, actor def ids, item ids) that scripts may name."""
    def load(name: str) -> Any:
        f = DATA / name
        return json.loads(f.read_text(encoding="utf-8-sig")) if f.exists() else {}
    markers = {r.get("id") for rows in load("markers.json").get("maps", {}).values() for r in rows}
    actors = {r.get("id") for n in ("actor_defs.json", "monsters.json", "animals.json") for r in load(n).get("rows", [])}
    items = {r.get("id") for n in ("items.json", "items_gear.json") for r in load(n).get("rows", [])}
    return markers, actors, items


def schema_cutscene(rel: str, doc: Any, rep: Report, ids: dict[str, set[str]]) -> None:
    sid = Path(rel).stem
    if not isinstance(doc, dict) or doc.get("id") != sid:
        rep.error(rel, sid, "id", "must equal the file name")
        return
    markers, actors, items = _cut_refs()
    text = _text_keys()
    tracks = doc.get("tracks")
    if not isinstance(tracks, dict) or not isinstance(tracks.get("main"), list):
        rep.error(rel, sid, "tracks.main", "required")
        return

    def key(at: str, v: Any) -> None:
        if v not in text:
            rep.error(rel, sid, at, f"unknown text key '{v}'")

    def pos(at: str, v: Any) -> None:
        if isinstance(v, str) and v.startswith("marker:") and v[7:] not in markers:
            rep.error(rel, sid, at, f"unknown marker '{v[7:]}'")

    def walk(cmds: Any, path: str, top: bool) -> None:
        if not isinstance(cmds, list):
            rep.error(rel, sid, path, "must be an array of commands")
            return
        for i, c in enumerate(cmds):
            at = f"{path}/{i}"
            op = c.get("op") if isinstance(c, dict) else None
            if op not in CUT_OPS:
                rep.error(rel, sid, at, f"unknown op '{op}'")
                continue
            req, opt = CUT_OPS[op]
            for f in sorted(req - set(c)):
                rep.error(rel, sid, at, f"{op} needs '{f}'")
            for f in sorted(set(c) - req - opt - {"op", "id", "wait", "on_missing", "note"}):
                rep.error(rel, sid, at, f"unknown field '{f}' for {op}")
            for f in ("to", "at", "marker"):
                pos(f"{at}.{f}", c.get(f))
            if "hint" in c:
                key(f"{at}.hint", c["hint"])
            if op in ("say", "card", "toast"):
                key(f"{at}.text", c.get("text"))
            if op in ("grudge", "named_hit") and c.get("entry") not in {r.get("id") for r in _json_of("grudges.json").get("rows", [])}:
                rep.error(rel, sid, at, f"unknown grudge '{c.get('entry')}'")
            if op == "goto" and c.get("map") not in {r.get("id") for r in _json_of("maps.json").get("rows", [])}:
                rep.error(rel, sid, at, f"unknown map '{c.get('map')}'")
            if op == "dialogue" and not (DATA / "dialogue" / f"{c.get('set')}.json").exists():
                rep.error(rel, sid, at, f"unknown dialogue set '{c.get('set')}'")
            if op == "set_flag":
                _flag_use(rel, sid, at, c.get("key"), rep)
            for f in ("if", "cond"):
                if f in c:
                    _expr_check(rel, sid, f"{at}.{f}", c[f], rep)
            if op == "spawn" and c.get("def") not in actors:
                rep.error(rel, sid, at, f"unknown actor def '{c.get('def')}'")
            if op in ("give_item", "take_item") and c.get("item") not in items:
                rep.error(rel, sid, at, f"unknown item '{c.get('item')}'")
            if op == "call" and not (DATA / "cutscenes" / f"{c.get('script')}.json").exists():
                rep.error(rel, sid, at, f"unknown script '{c.get('script')}'")
            if op == "checkpoint" and (not top or not c.get("id")):
                rep.error(rel, sid, at, "checkpoint needs an id and must stand directly on the main track")
            if op == "branch":
                walk(c.get("then", []), at + ".then", False)
                walk(c.get("else", []), at + ".else", False)
            if op == "choice":
                for k, o in enumerate(c.get("options", [])):
                    key(f"{at}.option{k}.text", o.get("text"))
                    walk(o.get("then", []), f"{at}.option{k}", False)
            if op == "parallel":
                for k, tr in enumerate(c.get("tracks", [])):
                    if isinstance(tr, str):
                        if tr not in tracks:
                            rep.error(rel, sid, at, f"unknown track '{tr}'")
                    else:
                        walk(tr, f"{at}.track{k}", False)
            if op == "wait_until":
                walk(c.get("on_timeout", []), at + ".on_timeout", False)

    for slot, m in doc.get("cast", {}).items():
        if bool(m.get("def")) == bool(m.get("bind")):
            rep.error(rel, sid, f"cast.{slot}", "needs exactly one of def / bind")
        if m.get("def") and m["def"] not in actors:
            rep.error(rel, sid, f"cast.{slot}", f"unknown actor def '{m['def']}'")
        pos(f"cast.{slot}.at", m.get("at"))
    for name, cmds in tracks.items():
        walk(cmds, name, name == "main")


# ------------------------------------------------------------------------------------- Step 38: flags, dialogue, barks

EXPR_FUNCTIONS = {"flag", "var", "has_item", "level", "stat", "time_hour", "quest_state", "quest_stage", "quest_ready",
                  "quest_outcome", "rep", "disguised", "trait", "talking", "tut_done", "village_left", "village_far",
                  "spell_known", "spell_on_hotbar", "unspent_points", "legion_count",
                  # Step 56: the guild's dialogue conditions (scr_guild_halls guild__expr_register)
                  "guild_registered", "guild_open", "guild_rank", "guild_trial_ready", "guild_talk_due", "guild_expelled",
                  "guild_can_register", "guild_ready_n", "guild_hall_type"}
EXPR_PLANNED = {"rep"}                          # stub until Step 52
EFFECTS = {"flag": {"key"}, "var": {"key"}, "give_item": {"item"}, "take_item": {"item"}, "grant_xp": {"amount"},
           "learn_recipe": {"recipe"}, "open_shop": {"shop"}, "start_quest": {"quest"},
           "quest_event": {"quest", "name"}, "gold": {"amount"}, "rep": {"faction", "amount"}, "open_guild": set(),
           "tutorial": {"step"}}
EMOTES = {"neutral", "happy", "angry", "sad", "afraid", "smirk", "suspicious", "pained"}
BARK_TRIGGERS = {"idle", "see_player", "rain", "night", "combat_start", "low_hp", "pelting", "raid_alarm", "raid_taunt"}
_TOKEN = re.compile(r"\s*(\d+(?:\.\d+)?|\"[^\"]*\"|'[^']*'|\$\w+|\w+|&&|\|\||==|!=|<=|>=|[!<>+\-*/(),])")


def _json_of(name: str) -> Any:
    f = DATA / name
    return json.loads(f.read_text(encoding="utf-8-sig")) if f.exists() else {}


def _flag_use(rel: str, rid: str, at: str, key: Any, rep: Report) -> None:
    declared = {r.get("id") for r in _json_of("flags.json").get("rows", [])}
    if key not in declared:
        rep.error(rel, rid, at, f"flag '{key}' is not declared in data/flags.json")


def _expr_error(src: str) -> str:
    """Same grammar as scr_cut_expr; returns "" or the problem."""
    toks, i = [], 0
    while i < len(src.rstrip()):
        m = _TOKEN.match(src, i)
        if not m:
            return f"unknown character at {i + 1}"
        toks.append(m.group(1))
        i = m.end()
    pos = 0

    def peek() -> str:
        return toks[pos] if pos < len(toks) else ""

    def take() -> str:
        nonlocal pos
        pos += 1
        return toks[pos - 1]

    levels = [{"||"}, {"&&"}, {"==", "!="}, {"<", "<=", ">", ">="}, {"+", "-"}, {"*", "/"}]

    def binary(n: int) -> None:
        if n == len(levels):
            unary()
            return
        binary(n + 1)
        while peek() in levels[n]:
            take()
            binary(n + 1)

    def unary() -> None:
        t = peek()
        if t == "":
            raise ValueError("unexpected end")
        take()
        if t in ("!", "-"):
            unary()
        elif t == "(":
            binary(0)
            if peek() != ")":
                raise ValueError("missing ')'")
            take()
        elif t[0] in "\"'$" or t[0].isdigit() or t in ("true", "false"):
            return
        elif t in EXPR_FUNCTIONS:
            if peek() != "(":
                raise ValueError(f"'{t}' needs ()")
            take()
            while peek() != ")":
                binary(0)
                if peek() != ",":
                    break
                take()
            if peek() != ")":
                raise ValueError("missing ')'")
            take()
        else:
            raise ValueError(f"unknown function or word '{t}'")

    try:
        binary(0)
        return "" if pos == len(toks) else f"unexpected '{toks[pos]}'"
    except ValueError as ex:
        return str(ex)


def _expr_check(rel: str, rid: str, at: str, src: Any, rep: Report) -> None:
    if src in ("", None):
        return
    if isinstance(src, str) and len(src) > 256:           # the game's limit (scr_cut_expr): split into several rows
        rep.error(rel, rid, at, f"condition longer than 256 characters ({len(src)})")
        return
    err = _expr_error(src)
    if err:
        rep.error(rel, rid, at, f"condition '{src}': {err}")
        return
    for key in re.findall(r"\bflag\(\s*['\"]([^'\"]*)['\"]", src):
        _flag_use(rel, rid, at, key, rep)
    planned = sorted(f for f in EXPR_PLANNED if re.search(rf"\b{f}\(", src))
    if planned:
        rep.lines.append(f"PLANNED {rel} :: {rid} :: {at} :: depends on stub(s) {', '.join(planned)}")


def schema_flags(rel: str, doc: Any, rep: Report, ids: dict[str, set[str]]) -> None:
    seen: set[str] = set()
    for i, r in enumerate(doc.get("rows", []) if isinstance(doc, dict) else []):
        fid = r.get("id", str(i))
        if fid in seen or not re.match(r"^[a-z][a-z0-9_.]*$", fid):
            rep.error(rel, fid, "id", "duplicate or not ^[a-z][a-z0-9_.]*$")
        elif "." not in fid:
            rep.warn(rel, fid, "id", "no 'area.' prefix")
        seen.add(fid)
        if r.get("scope") not in ("global", "actor", "town"):
            rep.error(rel, fid, "scope", "must be global, actor or town")
        kind = {"bool": "bool", "int": "number", "string": "string"}.get(r.get("type"))
        if kind is None:
            rep.error(rel, fid, "type", "must be bool, int or string")
        elif "default" in r and type_name(r["default"]) not in (kind, "boolean" if kind == "bool" else kind):
            rep.error(rel, fid, "default", f"must be a {r.get('type')}")
        if not r.get("note"):
            rep.error(rel, fid, "note", "required")


def schema_dialogue(rel: str, doc: Any, rep: Report, ids: dict[str, set[str]]) -> None:
    sid = Path(rel).stem
    if not isinstance(doc, dict) or doc.get("id") != sid:
        rep.error(rel, sid, "id", "must equal the file name")
        return
    text = _text_keys()
    items = {r.get("id") for n in ("items.json", "items_gear.json") for r in _json_of(n).get("rows", [])}
    shops = {r.get("id") for r in _json_of("shops.json").get("rows", [])}
    recipes = {r.get("id") for r in _json_of("recipes.json").get("rows", [])}
    nodes: dict[str, dict] = {}
    for n in doc.get("nodes", []):
        if n.get("id") in nodes or not n.get("id"):
            rep.error(rel, str(n.get("id")), "id", "missing or duplicate")
        else:
            nodes[n["id"]] = n
    situations = doc.get("situations", {})

    def key(nid: str, at: str, v: Any) -> None:
        if v not in text:
            rep.error(rel, nid, at, f"unknown text key '{v}'")

    def target(nid: str, at: str, v: str) -> None:
        if v.startswith("@"):
            if v[1:] not in situations:
                rep.error(rel, nid, at, f"unknown situation '{v}'")
        elif v not in nodes:
            rep.error(rel, nid, at, f"unknown node '{v}'")

    def effects(nid: str, at: str, lst: list) -> bool:
        shop = False
        for e in lst:
            t = e.get("type")
            if t not in EFFECTS:
                rep.error(rel, nid, at, f"unknown effect type '{t}'")
                continue
            for f in sorted(EFFECTS[t] - set(e)):
                rep.error(rel, nid, at, f"{t} needs '{f}'")
            if t == "flag":
                _flag_use(rel, nid, at, e.get("key"), rep)
            if t == "var" and "expr" in e:
                _expr_check(rel, nid, at, e["expr"], rep)
            if t in ("give_item", "take_item") and e.get("item") not in items:
                rep.error(rel, nid, at, f"unknown item '{e.get('item')}'")
            if t == "learn_recipe" and e.get("recipe") not in recipes:
                rep.error(rel, nid, at, f"unknown recipe '{e.get('recipe')}'")
            if t == "open_shop":
                shop = True
                if e.get("shop") not in shops:
                    rep.error(rel, nid, at, f"unknown shop '{e.get('shop')}'")
                if e.get("after_shop"):
                    target(nid, at, e["after_shop"])
        return shop

    reach: list[str] = [doc.get("entry", "")]
    if doc.get("entry") not in nodes:
        rep.error(rel, sid, "entry", f"unknown node '{doc.get('entry')}'")
    for name, rows in situations.items():
        for r in rows:
            if r.get("node") not in nodes:
                rep.error(rel, name, "node", f"unknown node '{r.get('node')}'")
            reach.append(r.get("node"))
            _expr_check(rel, name, "if", r.get("if"), rep)
    speaker = doc.get("speaker", "$npc")
    if speaker not in ("", "$npc", "$hero"):
        key(sid, "speaker", speaker)

    def links(n: dict) -> list[str]:
        out = [n.get("next")] + [c.get("next") for c in n.get("choices", [])]
        for e in n.get("effects", []) + [e for c in n.get("choices", []) for e in c.get("effects", [])]:
            out.append(e.get("after_shop"))
        return [x for x in out if x]

    for nid, n in nodes.items():
        key(nid, "text", n.get("text"))
        if n.get("speaker") not in (None, "", "$npc", "$hero"):
            key(nid, "speaker", n["speaker"])
        if n.get("emote", "neutral") not in EMOTES:
            rep.error(rel, nid, "emote", f"unknown emote '{n.get('emote')}'")
        for v in n.get("variants", []):
            key(nid, "variants.text", v.get("text"))
            _expr_check(rel, nid, "variants.if", v.get("if"), rep)
        effects(nid, "effects", n.get("effects", []))
        kinds = bool(n.get("next")) + bool(n.get("choices")) + bool(n.get("end"))
        if kinds != 1:
            rep.error(rel, nid, "next", "dead end" if kinds == 0 else "use only one of next, choices, end")
        if n.get("next"):
            target(nid, "next", n["next"])
        choices = n.get("choices", [])
        if len(choices) > 6:
            rep.warn(rel, nid, "choices", "more than 6 choices (only 6 are shown)")
        for i, c in enumerate(choices):
            at = f"choices[{i}]"
            key(nid, at + ".text", c.get("text"))
            if c.get("reason"):
                key(nid, at + ".reason", c["reason"])
            _expr_check(rel, nid, at + ".if", c.get("if"), rep)
            shop = effects(nid, at + ".effects", c.get("effects", []))
            if c.get("next"):
                target(nid, at + ".next", c["next"])
            elif not shop:
                rep.error(rel, nid, at + ".next", "missing (use a node with end: true)")
    seen: set[str] = set()
    while reach:
        nid = reach.pop()
        if nid in seen or nid not in nodes:
            continue
        seen.add(nid)
        reach += links(nodes[nid])
    for nid, n in nodes.items():
        if nid not in seen and not n.get("dev"):
            rep.warn(rel, nid, "id", "unreachable node")
        path, cur = set(), nid
        while cur in nodes and nodes[cur].get("next"):
            if cur in path:
                rep.error(rel, nid, "next", "loop without a choice")
                break
            path.add(cur)
            cur = nodes[cur]["next"]


def schema_barks(rel: str, doc: Any, rep: Report, ids: dict[str, set[str]]) -> None:
    text = _text_keys()
    seen: set[str] = set()
    for i, r in enumerate(doc.get("rows", []) if isinstance(doc, dict) else []):
        bid = r.get("id", str(i))
        if bid in seen:
            rep.error(rel, bid, "id", "duplicate")
        seen.add(bid)
        trig = r.get("trigger", [])
        if not trig or any(t not in BARK_TRIGGERS and not t.startswith("job_") for t in trig):
            rep.error(rel, bid, "trigger", f"needs tags from {sorted(BARK_TRIGGERS)} or job_<id>")
        if not r.get("lines"):
            rep.error(rel, bid, "lines", "required")
        for line in r.get("lines", []):
            if line not in text:
                rep.error(rel, bid, "lines", f"unknown text key '{line}'")
        for name in r.get("sets", []):
            if not (DATA / "dialogue" / f"{name}.json").exists():
                rep.error(rel, bid, "sets", f"unknown dialogue set '{name}'")
        _expr_check(rel, bid, "if", r.get("if"), rep)


# ------------------------------------------------------------------------------------- Step 40: backgrounds, grudges

def schema_backgrounds(rel: str, doc: Any, rep: Report, ids: dict[str, set[str]]) -> None:
    text = _text_keys()
    stats = _stat_ids()
    bal = flatten(_json_of("balance.json"))
    flags = {r.get("id") for r in _json_of("flags.json").get("rows", [])}
    for group in ("rows", "traits"):
        seen: set[str] = set()
        for i, r in enumerate(doc.get(group, []) if isinstance(doc, dict) else []):
            rid = r.get("id", f"{group}[{i}]")
            if rid in seen:
                rep.error(rel, rid, "id", "duplicate")
            seen.add(rid)
            for f in ("name_key", "desc_key"):
                if f in r and r[f] not in text:
                    rep.error(rel, rid, f, f"unknown text key '{r[f]}'")
            for m in r.get("mods", []):
                if m.get("stat") not in stats:
                    rep.error(rel, rid, "mods.stat", f"unknown stat '{m.get('stat')}'")
                if m.get("op") not in ("add", "mul", "ovr"):
                    rep.error(rel, rid, "mods.op", "add, mul or ovr")
                if m.get("bal") not in bal:
                    rep.error(rel, rid, "mods.bal", f"unknown balance key '{m.get('bal')}'")
            if "flag" in r and r["flag"] not in flags:
                rep.error(rel, rid, "flag", f"undeclared flag '{r['flag']}'")
            if "haggle_bal" in r and r["haggle_bal"] not in bal:
                rep.error(rel, rid, "haggle_bal", "unknown balance key")


def schema_grudges(rel: str, doc: Any, rep: Report, ids: dict[str, set[str]]) -> None:
    text = _text_keys()
    seen: set[str] = set()
    for i, r in enumerate(doc.get("rows", []) if isinstance(doc, dict) else []):
        rid = r.get("id", str(i))
        if rid in seen:
            rep.error(rel, rid, "id", "duplicate")
        seen.add(rid)
        for f in ("name_key", "role_key", "reason_key", "location_hint_key", "reward_hint_key"):
            if r.get(f) not in text:
                rep.error(rel, rid, f, f"unknown text key '{r.get(f)}'")
        if r.get("status", "alive") not in ("alive", "dead", "exiled"):
            rep.error(rel, rid, "status", "alive, dead or exiled")


# ------------------------------------------------------------------------------------- Step 39: quests

QUEST_TYPES = {"main", "side", "guild", "dynamic", "contract"}
QUEST_KINDS = {"kill", "collect", "deliver", "talk", "reach", "survive", "raise", "craft", "level", "event", "escort"}
QUEST_KINDS_PLANNED = {"burn": "Step 54", "fish": "Step 67", "cook": "Step 69"}


def _quest_ids() -> dict[str, dict]:
    out: dict[str, dict] = {}
    for f in sorted((DATA / "quests").glob("*.json")):
        try:
            doc = json.loads(f.read_text(encoding="utf-8-sig"))
        except ValueError:
            continue
        for q in doc.get("quests", []):
            if isinstance(q, dict) and isinstance(q.get("id"), str):
                out.setdefault(q["id"], q)
    return out


def _quest_zones() -> set[str]:
    f = ROOT / "datafiles" / "world" / "world_meta.json"
    if not f.exists():
        return set()
    meta = json.loads(f.read_text(encoding="utf-8-sig"))
    found: set[str] = set()
    for key in ("zones", "settlements", "pois", "shrines", "spawn_zones", "resource_zones"):
        rows = meta.get(key, [])
        found |= {r.get("id") for r in (rows if isinstance(rows, list) else []) if isinstance(r, dict)}
    return found


def _quest_prereq_cycle(qid: str, quests: dict[str, dict]) -> bool:
    todo, seen = list(quests.get(qid, {}).get("prereq", {}).get("quests", [])), set()
    while todo:
        cur = todo.pop()
        if cur == qid:
            return True
        if cur not in seen:
            seen.add(cur)
            todo += quests.get(cur, {}).get("prereq", {}).get("quests", [])
    return False


def schema_quests(rel: str, doc: Any, rep: Report, ids: dict[str, set[str]]) -> None:
    rows = doc.get("quests") if isinstance(doc, dict) else None
    if not isinstance(rows, list):
        rep.error(rel, "-", "quests", "must be an array")
        return
    markers, actors, items = _cut_refs()
    text = _text_keys()
    quests = _quest_ids()
    recipes = _ids_of("recipes.json")
    zones = _quest_zones()
    seen: set[str] = set()

    def key(qid: str, at: str, v: Any) -> None:
        if v not in text:
            rep.error(rel, qid, at, f"unknown text key '{v}'")

    def effects(qid: str, at: str, rows_: Any) -> None:
        for i, e in enumerate(rows_ or []):
            kind = e.get("type") if isinstance(e, dict) else None
            if kind not in EFFECTS:
                rep.error(rel, qid, f"{at}[{i}]", f"unknown effect type '{kind}'")
                continue
            for f in sorted(EFFECTS[kind] - set(e)):
                rep.error(rel, qid, f"{at}[{i}]", f"{kind} needs '{f}'")
            if kind in ("give_item", "take_item") and e.get("item") not in items:
                rep.error(rel, qid, f"{at}[{i}]", f"unknown item '{e.get('item')}'")
            if kind == "learn_recipe" and e.get("recipe") not in recipes:
                rep.error(rel, qid, f"{at}[{i}]", f"unknown recipe '{e.get('recipe')}'")
            if kind in ("start_quest", "quest_event") and e.get("quest") not in quests:
                rep.error(rel, qid, f"{at}[{i}]", f"unknown quest '{e.get('quest')}'")
            if kind == "flag":
                _flag_use(rel, qid, f"{at}[{i}]", e.get("key"), rep)

    for n, q in enumerate(rows):
        qid = q.get("id") if isinstance(q, dict) else None
        if not isinstance(qid, str) or "#" in qid:
            rep.error(rel, str(n), "id", "missing or contains '#'")
            continue
        if qid in seen:
            rep.error(rel, qid, "id", "duplicate quest id")
        seen.add(qid)
        template = bool(q.get("template"))

        def param(v: Any) -> bool:
            return template and isinstance(v, str) and v.startswith("$") and v[1:] in q.get("params", [])

        if q.get("type", "side") not in QUEST_TYPES:
            rep.error(rel, qid, "type", f"unknown type '{q.get('type')}'")
        key(qid, "name", q.get("name"))
        key(qid, "summary", q.get("summary"))
        for who in ("giver", "turn_in"):
            v = q.get(who, "")
            if v not in ("", "auto") and not (who == "turn_in" and v == "guild_desk") and v not in actors:
                rep.error(rel, qid, who, f"unknown npc '{v}'")
        if q.get("type") == "guild" or "guild" in q:
            _guild_block(rel, qid, q, rep, items)
        prereq = q.get("prereq", {})
        for other in prereq.get("quests", []):
            if other not in quests:
                rep.error(rel, qid, "prereq.quests", f"unknown quest '{other}'")
        if _quest_prereq_cycle(qid, quests):
            rep.error(rel, qid, "prereq.quests", "prerequisite cycle")
        _expr_check(rel, qid, "prereq.expr", prereq.get("expr", ""), rep)
        failure = q.get("failure", {})
        _expr_check(rel, qid, "failure.expr", failure.get("expr", ""), rep)
        effects(qid, "failure.on_fail", failure.get("on_fail"))
        effects(qid, "rewards.effects", q.get("rewards", {}).get("effects"))
        for name, rows_ in q.get("rewards", {}).get("outcomes", {}).items():
            effects(qid, f"rewards.outcomes.{name}", rows_)

        stages = q.get("stages", [])
        if not stages:
            rep.error(rel, qid, "stages", "a quest needs at least one stage")
            continue
        order = [s.get("id") for s in stages]
        if len(set(order)) != len(order) or None in order:
            rep.error(rel, qid, "stages", "missing or duplicate stage id")
            continue
        links: dict[str, list[str]] = {}
        ends = False
        for i, s in enumerate(stages):
            sid = s["id"]
            for f in ("title", "text"):
                if s.get(f):
                    key(qid, f"{sid}.{f}", s[f])
            effects(qid, f"{sid}.on_enter", s.get("on_enter"))
            effects(qid, f"{sid}.on_complete", s.get("on_complete"))
            nxt = s.get("next")
            nxt = [] if nxt is None else (nxt if isinstance(nxt, list) else [nxt])
            links[sid], fall = [], True
            for x in nxt:
                x = {"stage": x} if isinstance(x, str) else x
                _expr_check(rel, qid, f"{sid}.next", x.get("if", ""), rep)
                if not x.get("if"):
                    fall = False
                if "end" in x:
                    ends = True
                    if x["end"] not in ("completed", "failed"):
                        rep.error(rel, qid, f"{sid}.next", "end must be completed or failed")
                elif x.get("stage") not in order:
                    rep.error(rel, qid, f"{sid}.next", f"unknown stage '{x.get('stage')}'")
                else:
                    links[sid].append(x["stage"])
            if fall:
                if i + 1 < len(order):
                    links[sid].append(order[i + 1])
                else:
                    ends = True
            oids: set[str] = set()
            for o in s.get("objectives", []):
                oid = o.get("id", "?")
                at = f"{sid}.{oid}"
                if oid in oids:
                    rep.error(rel, qid, at, "duplicate objective id")
                oids.add(oid)
                kind = o.get("kind")
                if kind in QUEST_KINDS_PLANNED:
                    rep.lines.append(f"PLANNED {rel} :: {qid} :: {at} :: kind {kind} ({QUEST_KINDS_PLANNED[kind]})")
                elif kind not in QUEST_KINDS:
                    rep.error(rel, qid, at, f"unknown kind '{kind}'")
                key(qid, at, o.get("text"))
                _expr_check(rel, qid, at, o.get("reveal_if", ""), rep)
                _expr_check(rel, qid, at, o.get("done_if", ""), rep)
                for field, known, what in (("def", actors, "actor def"), ("npc", actors, "npc"), ("species", actors, "species"),
                                           ("item", items, "item"), ("recipe", recipes, "recipe")):
                    v = o.get(field)
                    if v and not param(v) and v not in known:
                        rep.error(rel, qid, at, f"unknown {what} '{v}'")
                for field in ("zone", "poi"):
                    if o.get(field) and zones and not param(o[field]) and o[field] not in zones:
                        rep.error(rel, qid, at, f"unknown {field} '{o[field]}'")
                for field in ("marker", "at"):
                    m = o.get(field)
                    if isinstance(m, dict) and "marker" in m and m["marker"] not in markers:
                        rep.error(rel, qid, at, f"unknown marker '{m['marker']}'")
        reached, todo = {order[0]}, [order[0]]
        while todo:
            for t in links[todo.pop()]:
                if t not in reached:
                    reached.add(t)
                    todo.append(t)
        for sid in order:
            if sid not in reached:
                rep.error(rel, qid, sid, "stage is never reached")
        if not ends:
            rep.error(rel, qid, "stages", "no path ends the quest")


# ------------------------------------------------------------------------------------- Step 56: the Adventurers' Guild

GUILD_RANKS = ["F", "E", "D", "C", "B", "A", "S"]


def _guild_doc() -> dict:
    try:
        return json.loads((DATA / "guild.json").read_text(encoding="utf-8-sig"))
    except (OSError, ValueError):
        return {}


def _guild_block(rel: str, qid: str, q: dict, rep: Report, items: set[str]) -> None:
    """The `guild` block of a guild quest (docs/schemas/guild.md)."""
    g = q.get("guild")
    if not isinstance(g, dict):
        rep.error(rel, qid, "guild", "a guild quest needs a guild block")
        return
    if q.get("turn_in") != "guild_desk":
        rep.error(rel, qid, "turn_in", "guild quests turn in at guild_desk")
    if not q.get("template"):
        rep.error(rel, qid, "template", "guild quests are templates (the board instantiates them)")
    if g.get("rank") not in GUILD_RANKS:
        rep.error(rel, qid, "guild.rank", "F..S")
    kinds = set(_guild_doc().get("quest_types", []))
    if kinds and g.get("kind") not in kinds:
        rep.error(rel, qid, "guild.kind", f"unknown quest type '{g.get('kind')}'")
    risk = g.get("risk")
    if not isinstance(risk, (int, float)) or not 0.8 <= risk <= 1.5:
        rep.error(rel, qid, "guild.risk", "0.8..1.5")
    for fld, lo in (("deadline_days", 1), ("crowns", 0), ("level", 1), ("level_max", 1)):
        v = g.get(fld)
        if not isinstance(v, (int, float)) or isinstance(v, bool) or v < lo:
            rep.error(rel, qid, f"guild.{fld}", f"number >= {lo}")
    if g.get("turn_in_hall") not in ("origin", "any"):
        rep.error(rel, qid, "guild.turn_in_hall", "origin or any")
    for lst in ("items", "take"):
        for i, it in enumerate(g.get(lst, [])):
            if not isinstance(it, dict) or it.get("item") not in items or not isinstance(it.get("count"), int) or it["count"] < 1:
                rep.error(rel, qid, f"guild.{lst}[{i}]", "{item: known item, count >= 1}")
    t = g.get("target", {})
    fams = {r.get("family") for r in _rows("monsters")}
    if t.get("family") and t["family"] not in fams:
        rep.error(rel, qid, "guild.target.family", f"no monster has family '{t['family']}'")
    lv = t.get("levels")
    if not (isinstance(lv, list) and len(lv) == 2 and lv[0] <= lv[1]):
        rep.error(rel, qid, "guild.target.levels", "[lo, hi]")
    if not isinstance(g.get("trial"), bool) or not isinstance(g.get("observed"), bool):
        rep.error(rel, qid, "guild.trial", "trial and observed are booleans")


def schema_guild(rel: str, doc: Any, rep: Report, ids: dict[str, set[str]]) -> None:
    if not isinstance(doc, dict):
        rep.error(rel, "-", "-", "must be an object")
        return
    ranks = doc.get("ranks", [])
    if [r.get("id") for r in ranks] != GUILD_RANKS:
        rep.error(rel, "ranks", "id", "exactly F, E, D, C, B, A, S in order")
    for a, b in zip(ranks, ranks[1:]):
        if not (b.get("points", 0) > a.get("points", 0) and b.get("level", 0) > a.get("level", 0)):
            rep.error(rel, b.get("id", "?"), "points", "points and level must rise with the rank")
    base = doc.get("points", {}).get("base", {})
    for r in GUILD_RANKS:
        if not isinstance(base.get(r), (int, float)) or base[r] <= 0:
            rep.error(rel, "points.base", r, "positive number")
    quests = _quest_ids()
    for r, qid in doc.get("trials", {}).get("quests", {}).items():
        q = quests.get(qid)
        if q is None:
            rep.error(rel, "trials", r, f"unknown quest '{qid}'")
        elif not q.get("guild", {}).get("trial") or q["guild"].get("rank") != r:
            rep.error(rel, "trials", r, f"'{qid}' is not the rank-{r} trial")
    if sorted(doc.get("trials", {}).get("quests", {})) != sorted(GUILD_RANKS[1:]):
        rep.error(rel, "trials", "quests", "one trial for each of E..S")
    halls = doc.get("halls", {})
    for ht in ("outpost", "branch", "hq"):
        if not isinstance(halls.get("slots", {}).get(ht), int):
            rep.error(rel, "halls.slots", ht, "whole number")
        if not set(halls.get("ranks", {}).get(ht, [])) <= set(GUILD_RANKS):
            rep.error(rel, "halls.ranks", ht, "ranks F..S")
    hq = halls.get("hq_town", "")
    if hq and hq not in _ids_of("towns.json"):
        rep.error(rel, "halls", "hq_town", f"unknown town '{hq}'")
    reg = doc.get("registration", {})
    if reg.get("card_item") not in {r.get("id") for r in _all_item_rows()}:
        rep.error(rel, "registration", "card_item", f"unknown item '{reg.get('card_item')}'")
    if reg.get("default_alias") not in reg.get("aliases", []):
        rep.error(rel, "registration", "default_alias", "must be one of the aliases")
    classes = _ids_of("npc_classes.json")
    for a in reg.get("aliases", []) + doc.get("npc", {}).get("classes", []):
        if a not in classes:
            rep.error(rel, "registration", "aliases", f"unknown class '{a}'")
    jobs = _ids_of("jobs.json")
    for j in doc.get("staff_jobs", []):
        if j not in jobs and j != "guild_instructor":   # guild_instructor arrives with the hall staff (Step 56 part B)
            rep.error(rel, "staff_jobs", j, "unknown job")
    if "necromancy_seen" not in _ids_of("memory_events.json") or "guild_betrayal" not in _ids_of("memory_events.json"):
        rep.error(rel, "suspicion", "rumour", "memory types necromancy_seen and guild_betrayal needed (run tools/guild/build_guild_data.py)")
    ids[rel] = set(GUILD_RANKS)


def _npc_schema(rel: str, doc: Any, rep: Report, ids: dict[str, set[str]]) -> None:
    """Step 44: the NPC files are cross-checked together (once, from npc_classes)."""
    data = Path(__file__).resolve().parents[1] / "datafiles" / "data"

    def load(name: str) -> Any:
        return json.loads((data / name).read_text(encoding="utf-8-sig"))

    if not rel.endswith("npc_classes.json"):
        return
    classes = {r["id"]: r for r in doc["rows"]}
    jobs = {r["id"]: r for r in load("jobs.json")["rows"]}
    traits = {r["id"]: r for r in load("traits.json")["rows"]}
    abil = {r["id"] for r in load("npc_abilities.json")["rows"]}
    spell_keys = set(load("spells.json")["rows"][0])
    plots = {r["id"] for r in load("plot_types.json")["rows"]}
    items = {r["id"] for f in ("items.json", "items_gear.json") for r in load(f)["rows"]}
    towns = {r["id"] for r in load("towns.json")["rows"]}
    actors = {r["id"] for r in load("actor_defs.json")["rows"]}
    pools = load("name_pools.json")["cultures"]
    wardrobe = load("wardrobe.json")
    rig_layers = set(load("../art/rig_humanoid.json")["layers"])

    def layer(where: str, field: str, lid: str) -> None:
        if lid and lid not in rig_layers:
            rep.error("data/wardrobe.json", where, field, f"unknown rig layer '{lid}'")

    for cid in classes:
        rows = wardrobe["classes"].get(cid, [])
        if len(rows) != 5:
            rep.error("data/wardrobe.json", cid, "classes", "one row per tier (5) required")
        for r in rows:
            for g in r["garment"]:
                for body in wardrobe["bodies"]:
                    layer(cid, "garment", f"outfit_wear_{g}_{body}")
                    layer(cid, "garment", f"outfit_wear_{g}_{body}_trim")
            layer(cid, "head", r["head"])
            layer(cid, "hand", r["hand"])
    for key in ("jobs", "cultures"):
        for rid, r in wardrobe[key].items():
            layer(rid, key, r["layer"])
    for jid in wardrobe["jobs"]:
        if jid not in jobs:
            rep.error("data/wardrobe.json", jid, "jobs", "unknown job")
    for b in wardrobe["beards"]:
        layer("-", "beards", b)
    if len(classes) != 10:
        rep.error(rel, "-", "rows", f"10 classes required, found {len(classes)}")
    if len(traits) != 24:
        rep.error("data/traits.json", "-", "rows", f"24 traits required, found {len(traits)}")
    for cid, c in classes.items():
        for key, known in (("preferred_jobs", jobs), ("abilities", abil)):
            for v in c[key]:
                if v not in known:
                    rep.error(rel, cid, key, f"unknown id '{v}'")
        for v in c["trait_affinity"]:
            if v not in traits:
                rep.error(rel, cid, "trait_affinity", f"unknown trait '{v}'")
        for tier in c["equipment_by_tier"]:
            for v in tier:
                if v not in items:
                    rep.error(rel, cid, "equipment_by_tier", f"unknown item '{v}'")
    for jid, j in jobs.items():
        for v in j["classes"]:
            if v not in classes:
                rep.error("data/jobs.json", jid, "classes", f"unknown class '{v}'")
        for v in j["plots"]:
            if v not in plots:
                rep.error("data/jobs.json", jid, "plots", f"unknown plot type '{v}'")
    slots = {s for j in jobs.values() for s in j["slot_names"]}
    for p in load("plot_types.json")["rows"]:
        for chain in p["chain"].values():
            for step in chain:
                for w in step.get("work_slots", []):
                    if w["job"] not in slots:
                        rep.error("data/plot_types.json", p["id"], "work_slots", f"no job covers '{w['job']}'")
    for tid, t in traits.items():
        for v in t["conflicts"]:
            if v not in traits or tid not in traits[v]["conflicts"]:
                rep.error("data/traits.json", tid, "conflicts", f"'{v}' is not mutual")
    for r in load("npc_abilities.json")["rows"]:
        missing = spell_keys - set(r) - {"evolutions", "passives", "unlock"}
        if missing or r.get("npc_only") is not True:
            rep.error("data/npc_abilities.json", r["id"], "shape", f"spell fields missing {sorted(missing)} / npc_only")
    for cul, p in pools.items():
        if len(set(p["male"] + p["female"])) < 60 or len(set(p["family"])) < 60 or len(set(p["bynames"])) < 20:
            rep.error("data/name_pools.json", cul, "pools", "need 60 given, 60 family, 20 bynames")
    for cul in {r["culture"] for r in load("towns.json")["rows"]}:
        if cul not in pools:
            rep.error("data/name_pools.json", cul, "cultures", "town culture without names")
    for n in load("npcs_named.json")["rows"]:
        f = "data/npcs_named.json"
        if n["class"] not in classes or n["job"] not in jobs:
            rep.error(f, n["id"], "class/job", "unknown id")
        if len(n["traits"]) != 3 or any(t not in traits for t in n["traits"]) or any(
                b in traits.get(a, {}).get("conflicts", []) for a in n["traits"] for b in n["traits"]):
            rep.error(f, n["id"], "traits", "3 known, non-conflicting traits required")
        if n["town"] and n["town"] not in towns:
            rep.error(f, n["id"], "town", f"unknown town '{n['town']}'")
        if n["actor_def"] and n["actor_def"] not in actors:
            rep.error(f, n["id"], "actor_def", f"unknown actor def '{n['actor_def']}'")


def schema_npc_life(rel: str, data: Any, rep: Report, ids: dict[str, set[str]]) -> None:
    if Path(rel).name != "schedules.json":
        return
    root = Path(__file__).resolve().parent.parent / "datafiles" / "data"
    acts = {r["id"] for r in json.loads((root / "activities.json").read_text(encoding="utf-8-sig"))["rows"]}
    for row in data["rows"]:
        for variant, blocks in row.items():
            if variant == "id":
                continue
            at = "00:00"
            for b in blocks:
                if b["from"] != at:
                    rep.error(rel, row["id"], variant, f"gap or overlap at {b['from']}")
                if b["activity"] not in acts:
                    rep.error(rel, row["id"], variant, f"unknown activity '{b['activity']}'")
                at = b["to"]
            if at != "24:00":
                rep.error(rel, row["id"], variant, "does not cover 24 hours")


def schema_npc_ai(rel: str, data: Any, rep: Report, ids: dict[str, set[str]]) -> None:
    """Step 47: actions.json and goals.json are cross-checked together (once, from actions)."""
    if Path(rel).name != "actions.json":
        return
    root = Path(__file__).resolve().parent.parent / "datafiles" / "data"

    def load(name: str) -> dict:
        return json.loads((root / name).read_text(encoding="utf-8-sig"))

    facts = data.get("facts", [])
    if len(facts) > 62 or len(set(facts)) != len(facts):
        rep.error(rel, "-", "facts", "at most 62 unique fact names")
    acts = {r["id"] for r in data["rows"]}
    activities = {r["id"] for r in load("activities.json")["rows"]}
    classes = {r["id"] for r in load("npc_classes.json")["rows"]}
    places = {"work", "bed", "home", "social", "altar", "market", "post", "gate", "shelter"}
    resolvers = {"none", "work", "hunt", "fight", "gather", "forage", "sell_loot", "buy_gear", "buy_goods", "trade",
                 "sell_goods", "craft", "farm", "perform", "deliver", "heal", "escort"}
    for r in load("npc_classes.json")["rows"]:
        c = "data/npc_classes.json"
        if r.get("role") not in ("tank", "healer", "damage"):
            rep.error(c, r["id"], "role", "must be tank, healer or damage")
        if not 0 < r.get("risk", 0) <= 1:
            rep.error(c, r["id"], "risk", "must be above 0 and at most 1")
        weights = r.get("action_weights", {})
        if any(a not in acts or w <= 0 for a, w in weights.items()):
            rep.error(c, r["id"], "action_weights", "unknown action or weight not positive")
    for r in data["rows"]:
        for key in ("pre", "no", "add", "del"):
            for f in r.get(key, []):
                if f not in facts:
                    rep.error(rel, r["id"], key, f"unknown fact '{f}'")
        if r.get("requires") not in places:
            rep.error(rel, r["id"], "requires", "unknown place")
        if r.get("detailed") not in activities:
            rep.error(rel, r["id"], "detailed", "unknown activity")
        if r.get("abstract") not in resolvers:
            rep.error(rel, r["id"], "abstract", "unknown resolver")
        if r.get("duration", 0) < 1 or r.get("cost", 0) <= 0:
            rep.error(rel, r["id"], "duration/cost", "must be positive")
        if any(c not in classes for c in r.get("classes", [])):
            rep.error(rel, r["id"], "classes", "unknown class")
    goals = load("goals.json")
    g = "data/goals.json"
    jobs = {r["id"] for r in load("jobs.json")["rows"]}
    if len(goals["rows"]) > 8:
        rep.error(g, "-", "rows", "at most 8 goals (NPCGOAL_SLOTS)")
    if "maintain_life" not in {r["id"] for r in goals["rows"]}:
        rep.error(g, "-", "rows", "needs maintain_life")
    if any(j not in jobs for j in goals.get("autonomous_jobs", [])):
        rep.error(g, "-", "autonomous_jobs", "unknown job")
    if any(a not in activities for a in goals.get("free_activities", [])):
        rep.error(g, "-", "free_activities", "unknown activity")
    for r in goals["rows"]:
        if any(a not in acts for a in r.get("actions", [])):
            rep.error(g, r["id"], "actions", "unknown action")
        if any(f not in facts for f in r.get("want", [])):
            rep.error(g, r["id"], "want", "unknown fact")


# ------------------------------------------------------------------------------------- Step 53: threats and raid templates

THREAT_TYPES = {"bandits", "monster_pressure", "undead_plague", "rival_adventurers", "crusade"}


def _monster_ids() -> set[str]:
    f = DATA / "monsters.json"
    try:
        return {r["id"] for r in json.loads(f.read_text(encoding="utf-8-sig")).get("rows", []) if isinstance(r, dict) and "id" in r}
    except (OSError, ValueError):
        return set()


def schema_raid_templates(rel: str, doc: Any, rep: Report, ids: dict[str, set[str]]) -> None:
    monsters = _monster_ids()
    _mrows = json.loads((DATA / "monsters.json").read_text(encoding="utf-8-sig"))
    _mrows = _mrows if isinstance(_mrows, list) else next((v for v in _mrows.values() if isinstance(v, list)), [])
    minion_only = {r.get("id") for r in _mrows if isinstance(r, dict) and r.get("minion_only") is True}
    seen: set[str] = set()
    for i, r in enumerate(doc.get("rows", []) if isinstance(doc, dict) else []):
        rid = r.get("id", str(i))
        if rid in seen:
            rep.error(rel, rid, "id", "duplicate")
        seen.add(rid)
        roles = r.get("roles")
        if not isinstance(roles, list) or not roles:
            rep.error(rel, rid, "roles", "must be a non-empty list")
            continue
        total = 0
        role_ids: set[str] = set()
        for k, role in enumerate(roles):
            if not isinstance(role, dict):
                rep.error(rel, rid, f"roles[{k}]", "must be an object")
                continue
            if role.get("id") in role_ids:
                rep.error(rel, rid, f"roles[{k}].id", "duplicate role id")
            role_ids.add(role.get("id"))
            if role.get("species") not in monsters:
                rep.error(rel, rid, f"roles[{k}].species", f"'{role.get('species')}' is not a monsters.json id (never invent species)")
            elif role.get("species") in minion_only:
                rep.error(rel, rid, f"roles[{k}].species", f"'{role.get('species')}' is minion_only (no hostile def is compiled)")
            w = role.get("w")
            if not isinstance(w, (int, float)) or w <= 0:
                rep.error(rel, rid, f"roles[{k}].w", "weight must be a positive number")
            else:
                total += w
            if not isinstance(role.get("min_level"), int) or role["min_level"] < 1:
                rep.error(rel, rid, f"roles[{k}].min_level", "integer >= 1")
            if not isinstance(role.get("lvl_off"), int):
                rep.error(rel, rid, f"roles[{k}].lvl_off", "integer")
        if total != 100:
            rep.warn(rel, rid, "roles", f"weights add up to {total}, not 100")
    ids[rel] = seen


def schema_threats(rel: str, doc: Any, rep: Report, ids: dict[str, set[str]]) -> None:
    f = DATA / "raid_templates.json"
    try:
        templates = {r["id"] for r in json.loads(f.read_text(encoding="utf-8-sig")).get("rows", [])}
    except (OSError, ValueError, KeyError):
        templates = set()
    text = _text_keys()
    seen: set[str] = set()
    for i, r in enumerate(doc.get("rows", []) if isinstance(doc, dict) else []):
        rid = r.get("id", str(i))
        if rid in seen:
            rep.error(rel, rid, "id", "duplicate")
        seen.add(rid)
        if r.get("type") not in THREAT_TYPES:
            rep.error(rel, rid, "type", "one of " + ", ".join(sorted(THREAT_TYPES)))
        if r.get("template") not in templates:
            rep.error(rel, rid, "template", f"'{r.get('template')}' is not in raid_templates.json")
        if r.get("name_key") not in text:
            rep.error(rel, rid, "name_key", f"unknown text key '{r.get('name_key')}' (run tools/raid/build_raid_data.py)")
        for fld in ("x", "y"):
            if not isinstance(r.get(fld), int) or not 0 <= r[fld] < 2048:
                rep.error(rel, rid, fld, "tile inside the world (0..2047)")
        lo, hi = r.get("level_lo"), r.get("level_hi")
        if not (isinstance(lo, int) and isinstance(hi, int) and 1 <= lo <= hi <= 100):
            rep.error(rel, rid, "level_lo/level_hi", "1 <= lo <= hi <= 100")
        if not isinstance(r.get("members"), int) or r["members"] < 2:
            rep.error(rel, rid, "members", "integer >= 2")
        if not isinstance(r.get("aggression"), (int, float)) or not 0 <= r["aggression"] <= 1:
            rep.error(rel, rid, "aggression", "0..1")
        for fld in ("raid_cooldown_days", "radius"):
            if not isinstance(r.get(fld), int) or r[fld] < 1:
                rep.error(rel, rid, fld, "integer >= 1")
        for s in r.get("seasons", []):
            if s not in ("spring", "summer", "autumn", "winter"):
                rep.error(rel, rid, "seasons", f"unknown season '{s}'")
    ids[rel] = seen


EVENT_TARGETS = {"town", "road", "region", "world"}


def schema_events(rel: str, doc: Any, rep: Report, ids: dict[str, set[str]]) -> None:
    text = _text_keys()
    seen: set[str] = set()
    for i, r in enumerate(doc.get("rows", []) if isinstance(doc, dict) else []):
        rid = r.get("id", str(i))
        if rid in seen:
            rep.error(rel, rid, "id", "duplicate")
        seen.add(rid)
        if r.get("name_key") not in text:
            rep.error(rel, rid, "name_key", f"unknown text key '{r.get('name_key')}' (run tools/raid/build_raid_data.py)")
        if r.get("target") not in EVENT_TARGETS:
            rep.error(rel, rid, "target", "one of " + ", ".join(sorted(EVENT_TARGETS)))
        if r.get("scope") not in ("target", "event"):
            rep.error(rel, rid, "scope", "target or event")
        for fld, lo in (("weight", 0.01), ("cooldown_days", 1), ("cost", 0), ("days", 0)):
            if not isinstance(r.get(fld), (int, float)) or isinstance(r.get(fld), bool) or r[fld] < lo:
                rep.error(rel, rid, fld, f"number >= {lo}")
        if not isinstance(r.get("effect"), str) or not r["effect"]:
            rep.error(rel, rid, "effect", "a handler id (raid_director_register)")
        el = r.get("elig")
        if not (isinstance(el, dict) and all(k in el for k in ("seasons", "no_weather", "min_tier", "max_tier"))):
            rep.error(rel, rid, "elig", "needs seasons, no_weather, min_tier, max_tier")
        elif not (1 <= el["min_tier"] <= el["max_tier"] <= 5):
            rep.error(rel, rid, "elig", "1 <= min_tier <= max_tier <= 5")
    ids[rel] = seen


# ------------------------------------------------------------------------------------- Step 57: quest templates

QGEN_SIGNALS = {"pressure", "elite", "caravan", "request", "missing", "raid_warning", "captive", "criminal", "calendar"}
QGEN_TARGETS = {"nest", "elite", "caravan", "request_surplus", "request_raw", "missing_npc", "raid", "captive", "criminal", "seasonal"}
QGEN_FX = {"prosperity", "safety", "stock_shock", "raid_unaided", "ambush_risk", "captive_lost", "npc_missing", "pressure"}
QGEN_ACTIONS = {"travel_to", "fight_monsters", "escort", "deliver", "gather", "scout", "patrol"}
QGEN_TYPES = {"clear_nest", "hunt_rare", "escort_caravan", "deliver_goods", "gather_materials", "investigate_disappearance",
              "defend", "rescue_npc", "bounty", "seasonal_event"}


def schema_quest_templates(rel: str, doc: Any, rep: Report, ids: dict[str, set[str]]) -> None:
    """quest_templates.json (docs/schemas/quest_templates.md)."""
    if not isinstance(doc, dict):
        rep.error(rel, "-", "-", "must be an object")
        return
    s = doc.get("settings", {})
    for fld in ("base_crowns", "xp_by_rank", "item_reward_chance", "levels_per_rank_mid"):
        if sorted(s.get(fld, {})) != sorted(GUILD_RANKS):
            rep.error(rel, "settings", fld, "one value for each rank F..S")
    if sorted(s.get("rank_levels", {})) != sorted(GUILD_RANKS[:-1]):
        rep.error(rel, "settings", "rank_levels", "upper levels for F..A (S is the rest)")
    lv = [s.get("rank_levels", {}).get(r, 0) for r in GUILD_RANKS[:-1]]
    if lv != sorted(lv):
        rep.error(rel, "settings", "rank_levels", "must rise with the rank")
    for ht in ("outpost", "branch", "hq"):
        if not isinstance(s.get("generated_cap", {}).get(ht), int):
            rep.error(rel, "settings.generated_cap", ht, "whole number")
    mults = s.get("repeat", {}).get("mults", [])
    if not mults or mults[0] != 1.0 or mults != sorted(mults, reverse=True):
        rep.error(rel, "settings.repeat", "mults", "starts at 1.0 and falls")
    if s.get("item_reward_table") and s["item_reward_table"] not in _ids_of("loot_tables.json"):
        rep.error(rel, "settings", "item_reward_table", f"unknown loot table '{s['item_reward_table']}'")
    goods = _ids_of("goods.json")
    quests = _quest_ids()
    seen: set[str] = set()
    for t in doc.get("templates", []):
        tid = t.get("id", "?")
        if tid in seen:
            rep.error(rel, tid, "id", "duplicate template")
        seen.add(tid)
        if tid not in QGEN_TYPES:
            rep.error(rel, tid, "id", "one of the 10 Step 57 template types")
        q = quests.get(t.get("quest", ""))
        if q is None or not q.get("template") or q.get("type") != "dynamic":
            rep.error(rel, tid, "quest", f"'{t.get('quest')}' must be a dynamic template quest")
        tr = t.get("trigger", {})
        if tr.get("signal") not in QGEN_SIGNALS:
            rep.error(rel, tid, "trigger.signal", f"unknown signal '{tr.get('signal')}'")
        if not isinstance(tr.get("threshold"), (int, float)) or not isinstance(tr.get("full"), (int, float)) or tr["full"] < tr["threshold"]:
            rep.error(rel, tid, "trigger", "threshold and full are numbers, full >= threshold")
        if t.get("target") not in QGEN_TARGETS:
            rep.error(rel, tid, "target", f"unknown target resolver '{t.get('target')}'")
        if not isinstance(t.get("base_days"), (int, float)) or t["base_days"] < 1:
            rep.error(rel, tid, "base_days", "number >= 1")
        if t.get("deadline", "base") not in ("base", "raid_eta", "season_end"):
            rep.error(rel, tid, "deadline", "base, raid_eta or season_end")
        if t.get("funding") not in ("town", "request"):
            rep.error(rel, tid, "funding", "town or request")
        if t.get("gone_taken") not in ("cancel", "fail", "keep"):
            rep.error(rel, tid, "gone_taken", "cancel, fail or keep")
        if t.get("repeat_key") not in ("town", "zone"):
            rep.error(rel, tid, "repeat_key", "town or zone")
        for i, fx in enumerate(t.get("failure_effects", [])):
            if fx.get("kind") not in QGEN_FX:
                rep.error(rel, tid, f"failure_effects[{i}]", f"unknown effect '{fx.get('kind')}'")
        if not t.get("npc_actions") or not set(t["npc_actions"]) <= QGEN_ACTIONS:
            rep.error(rel, tid, "npc_actions", "Step 47 actions: " + ", ".join(sorted(QGEN_ACTIONS)))
        for g in t.get("raw_goods", []):
            if g not in goods:
                rep.error(rel, tid, "raw_goods", f"unknown good '{g}'")
        for fld in ("cooldown_days", "max_open"):
            if not isinstance(t.get(fld), int) or t[fld] < 0:
                rep.error(rel, tid, fld, "whole number >= 0")
    if seen != QGEN_TYPES:
        rep.error(rel, "templates", "id", "missing: " + ", ".join(sorted(QGEN_TYPES - seen)))


SCHEMAS: dict[str, Callable[[str, Any, Report, dict[str, set[str]]], None]] = {
    "actions": schema_npc_ai, "goals": schema_npc_ai,
    "schedules": schema_npc_life,
    "npc_classes": _npc_schema, "npc_abilities": _npc_schema, "jobs": _npc_schema, "traits": _npc_schema,
    "name_pools": _npc_schema, "npcs_named": _npc_schema,
    "flags": schema_flags,
    "dialogue": schema_dialogue,
    "quests": schema_quests,
    "barks": schema_barks,
    "shops": schema_shops,
    "recipes": schema_recipes,
    "station_places": schema_station_places,
    "stations": schema_stations,
    "balance": schema_balance,
    "input": schema_input,
    "text": schema_text,
    "structures": schema_structures,
    "maps": schema_maps,
    "climate": schema_climate,
    "lighting": schema_lighting,
    "game_rules": schema_game_rules,
    "appearance": schema_appearance,
    "actor_defs": schema_actor_defs,
    "factions": schema_factions,
    "ui_theme": schema_ui_theme,
    "attributes": schema_attributes,
    "titles": schema_titles,
    "attacks": schema_attacks,
    "creatures": schema_creatures,
    "statuses": schema_statuses,
    "projectiles": schema_projectiles,
    "vfx": schema_vfx,
    "spells": schema_spells,
    "legion": schema_legion,
    "skill_tree": schema_skill_tree,
    "items": schema_items,
    "affixes": schema_affixes,
    "rarities": schema_rarities,
    "backgrounds": schema_backgrounds,
    "grudges": schema_grudges,
    "markers": schema_markers,
    "cutscene": schema_cutscene,
    "raid_templates": schema_raid_templates,
    "threats": schema_threats,
    "events": schema_events,
    "guild": schema_guild,
    "quest_templates": schema_quest_templates,
}

# Cross-reference registry: (file, row field, target file). Every value of `field` in `file` (a string or an
# array of strings) must be an id of `target` (rows) or a key of it (text). Later steps add entries, e.g.
#   ("data/items.json", "name", "data/text/en.json"), ("data/monsters.json", "loot", "data/loot.json").
CROSS_REFS: list[tuple[str, str, str]] = [
    ("data/actor_defs.json", "faction", "data/factions.json"),
]


def schema_for(rel: str) -> str | None:
    p = Path(rel)
    if p.parent.name == "quests":
        return "quests"
    if p.name == "markers.json":
        return "markers"
    if p.parent.name == "cutscenes":
        return "cutscene"
    if p.parent.name == "dialogue":
        return "dialogue"
    if p.name in ("flags.json", "barks.json", "backgrounds.json", "grudges.json", "raid_templates.json", "threats.json", "events.json", "guild.json",
                  "quest_templates.json"):
        return p.stem
    if p.name == "shops.json":
        return "shops"
    if p.name == "station_places.json":
        return "station_places"
    if p.name == "recipes.json":
        return "recipes"
    if p.name == "stations.json":
        return "stations"
    if p.name in ("npc_classes.json", "npc_abilities.json", "jobs.json", "traits.json", "name_pools.json", "npcs_named.json"):
        return p.stem
    if p.name == "schedules.json":
        return "schedules"
    if p.name in ("actions.json", "goals.json"):
        return p.stem
    if p.name == "balance.json":
        return "balance"
    if p.name == "input.json":
        return "input"
    if p.name == "structures.json":
        return "structures"
    if p.name == "maps.json":
        return "maps"
    if p.name == "climate.json":
        return "climate"
    if p.name == "lighting.json":
        return "lighting"
    if p.name == "game_rules.json":
        return "game_rules"
    if p.name == "appearance.json":
        return "appearance"
    if p.name == "actor_defs.json":
        return "actor_defs"
    if p.name == "factions.json":
        return "factions"
    if p.name in ("monsters.json", "animals.json"):
        return "creatures"
    if p.name == "ui_theme.json":
        return "ui_theme"
    if p.name == "attributes.json":
        return "attributes"
    if p.name == "titles.json":
        return "titles"
    if p.name == "spells.json":
        return "spells"
    if p.name == "legion.json":
        return "legion"
    if p.name == "skill_tree.json":
        return "skill_tree"
    if p.name == "items_gear.json":
        return "items"
    if p.name in ("items.json", "affixes.json", "rarities.json"):
        return p.stem
    if p.name in ("attacks.json", "statuses.json", "projectiles.json", "vfx.json"):
        return p.stem
    if p.parent.name == "text" or re.match(r"^[a-z]{2}(_[a-z]{2})?\.json$", p.name):
        return "text"
    return None


def load_json(path: Path, rel: str, rep: Report) -> Any:
    try:
        return json.loads(path.read_text(encoding="utf-8-sig"))
    except UnicodeDecodeError as ex:
        rep.error(rel, "-", "-", f"not valid UTF-8: {ex}")
    except json.JSONDecodeError as ex:
        rep.error(rel, "-", "-", f"invalid JSON: {ex.msg} (line {ex.lineno}, column {ex.colno})")
    except OSError as ex:
        rep.error(rel, "-", "-", f"cannot read: {ex}")
    return None


def check_cross_refs(docs: dict[str, Any], ids: dict[str, set[str]], rep: Report) -> None:
    for src, fld, target in CROSS_REFS:
        doc = docs.get(src)
        if doc is None:
            continue
        if target not in ids:
            rep.error(src, "-", fld, f"cross-reference target {target} was not loaded")
            continue
        for row in doc.get("rows", []) if isinstance(doc, dict) else []:
            if not isinstance(row, dict) or fld not in row:
                continue
            vals = row[fld] if isinstance(row[fld], list) else [row[fld]]
            for v in vals:
                if v not in ids[target]:
                    rep.error(src, str(row.get("id")), fld, f"'{v}' is not an id in {target}")


def validate(files: list[tuple[Path, str]], forced: str | None, rep: Report) -> int:
    docs: dict[str, Any] = {}
    ids: dict[str, set[str]] = {}
    for path, rel in files:
        doc = load_json(path, rel, rep)
        if doc is None:
            continue
        docs[rel] = doc
        name = forced or schema_for(rel)
        if name is None:
            rep.warn(rel, "-", "-", "no schema registered in tools/validate_data.py (only JSON syntax checked)")
            continue
        SCHEMAS[name](rel, doc, rep, ids)
    check_cross_refs(docs, ids, rep)
    return len(files)


def validate_world_meta(rep: Report) -> int:
    """Step 10: schema of the generated datafiles/world/world_meta.json (rules in tools/worldgen/validate.py)."""
    path = ROOT / "datafiles" / "world" / "world_meta.json"
    if not path.exists():
        return 0
    doc = load_json(path, "world/world_meta.json", rep)
    if doc is None:
        return 1
    sys.path.insert(0, str(ROOT / "tools" / "worldgen"))
    try:
        from validate import check_meta  # noqa: PLC0415  (worldgen validator; needs numpy)
    except ImportError as ex:
        rep.warn("world/world_meta.json", "-", "-", f"worldgen validator not importable ({ex}); schema not checked")
        return 1
    errs: list[str] = []
    check_meta(doc, errs)
    for e in errs:
        parts = e.split(" :: ")
        rep.error("world/world_meta.json", parts[1] if len(parts) > 1 else "-",
                  parts[2] if len(parts) > 2 else "-", parts[-1])
    return 1


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description="Grave Sovereign data validator (Step 04)")
    ap.add_argument("--file", type=Path, help="validate one file instead of datafiles/data/")
    ap.add_argument("--schema", choices=sorted(SCHEMAS), help="schema for --file (default: by file name)")
    args = ap.parse_args(argv)
    rep = Report()
    if args.file:
        p = args.file.resolve()
        if not p.is_file():
            print(f"ERROR {p} :: - :: - :: file not found")
            return 1
        try:
            rel = "data/" + p.relative_to(DATA).as_posix()
        except ValueError:
            rel = p.name if p.parent.name != "text" else "text/" + p.name
        n = validate([(p, rel)], args.schema, rep)
    else:
        files = []
        for p in sorted(DATA.rglob("*.json")):
            relp = p.relative_to(DATA)
            if relp.parts and relp.parts[0] in SKIP_DIRS:
                continue
            files.append((p, "data/" + relp.as_posix()))
        n = validate(files, None, rep)
        n += validate_world_meta(rep)
        n += validate_small_maps(rep)
    for line in rep.lines:
        print(line)
    print(f"validate_data: {n} files, {rep.errors} errors, {rep.warns} warnings")
    return 1 if rep.errors else 0


if __name__ == "__main__":
    sys.exit(main())
