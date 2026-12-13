"""Registered art sets. Each module defines SET (name, group, preload, version, tint_slots), DEFINITIONS
(declarative dicts with a unique 'id') and generate(defn, rng, pal) -> (frames, anims).
Later steps append their set names here; order does not matter (outputs are sorted)."""
REGISTRY = [
    "test",
    "craft",
    "portrait",
    "test_lazy",
    "terrain",
    "nature",
    "structures",
    "hero",
    "ui",
    "font",
    "combat",
    "creatures",
    "vfx_spells",
    "spell_icons",
    "skill_tree",
    "death",
    "loot",
    "item_icons",
    "prologue",
    "guild",
]
