"""Step 42: Greymoor quests, dialogue, the Warden's intro scene and text (used by build_greymoor.py)."""
from __future__ import annotations

from pathlib import Path

TEXT: dict = {}


def t(key: str, value: str) -> str:
    node = TEXT
    parts = key.split(".")
    for p in parts[:-1]:
        node = node.setdefault(p, {})
    node[parts[-1]] = value
    return key


# ------------------------------------------------------------------ quests

def obj(qid, sid, oid, kind, text, **kw):
    return {"id": oid, "kind": kind, **kw, "text": t(f"quest.{qid}.{sid}.{oid}", text)}


def stage(qid, sid, title, text, objectives, **kw):
    return {"id": sid, "title": t(f"quest.{qid}.{sid}.title", title), "text": t(f"quest.{qid}.{sid}.text", text),
            "objectives": objectives, **kw}


def tut(step):
    return [{"type": "tutorial", "step": step}]


def whispers() -> dict:
    q = "whispers"
    mk = {"map": "overworld", "marker": "gm_crypt"}
    stages = [
        stage(q, "crypt", "The Cairn on the Moor", "Maera's voice pulls you north-west, to a cairn on the moor.", [
            obj(q, "crypt", "reach", "reach", "Reach the Hollow Crypt", at={"map": "hollow_crypt", "tile": [24, 30]},
                radius=8, marker=mk)]),
        stage(q, "slimes", "Practice", "Even the weakest thing on the moor will teach you something.", [
            obj(q, "slimes", "kill", "kill", "Destroy slimes", family="slime", count=5)]),
        stage(q, "grow", "Strength Enough", "The art asks for more than you have. Keep fighting.", [
            obj(q, "grow", "level", "level", "Reach level 3", level=3)]),
        stage(q, "learn", "Raise Dead", "Learn the first art in the Skill Tree, then put it on your hotbar.", [
            obj(q, "learn", "tree", "event", "Learn Raise Dead (Skill Tree)", event="greymoor_never",
                done_if="spell_known('raise_dead')"),
            obj(q, "learn", "bar", "event", "Put Raise Dead on the hotbar (Skill Book)", event="greymoor_never",
                done_if="spell_on_hotbar('raise_dead')")], on_enter=tut("gm_tree")),
        stage(q, "first", "The First Servant", "Kill a beast and call it back while the body is fresh.", [
            obj(q, "first", "raise", "raise", "Raise a minion", done_if="legion_count() > 0")], on_enter=tut("gm_book")),
        stage(q, "legion", "Keeping Them", "A servant can wait in the dark until you need it. Open the Legion screen.", [
            obj(q, "legion", "store", "event", "Store a minion", event="legion_stored",
                done_if="flag('greymoor.legion_stored')"),
            obj(q, "legion", "summon", "event", "Summon it again", event="legion_summoned",
                done_if="flag('greymoor.legion_summoned')")], on_enter=tut("gm_legion")),
        stage(q, "shape", "Shape Yourself", "Spend what you have learned on the Character screen.", [
            obj(q, "shape", "points", "event", "Spend your attribute points", event="greymoor_never",
                done_if="unspent_points() == 0")], on_enter=tut("gm_character")),
        stage(q, "torch", "A Light Below", "Make a torch at the workbench in the Crypt, then look through your pack.", [
            obj(q, "torch", "craft", "craft", "Craft a torch", item="torch"),
            obj(q, "torch", "pack", "event", "Open the Inventory", event="ui_screen_opened", match={"screen": "inventory"})],
            on_enter=[{"type": "give_item", "item": "wood", "count": 1}, {"type": "give_item", "item": "animal_fat", "count": 1},
                      {"type": "give_item", "item": "linen_cloth", "count": 1}] + tut("gm_inventory")),
        stage(q, "warden", "The Weeping Barrow", "Something old keeps the barrow to the south-west. Take its watch from it.", [
            obj(q, "warden", "kill", "kill", "Defeat the Barrow Warden", **{"def": "barrow_warden"},
                done_if="flag('greymoor.warden_dead')", marker={"map": "overworld", "marker": "gm_barrow"})]),
    ]
    return {"id": q, "type": "main", "name": t("quest.whispers.name", "Whispers of the Grave"),
            "summary": t("quest.whispers.summary", "Maera, who burned before you, teaches what the Empire killed her for."),
            "level_hint": 1, "giver": "auto", "turn_in": "auto", "prereq": {"expr": "flag('prologue.complete')"},
            "stages": stages,
            "rewards": {"effects": [{"type": "grant_xp", "amount": 400}, {"type": "give_item", "item": "soul_shard", "count": 2},
                                    {"type": "learn_recipe", "recipe": "bone_charm"},
                                    {"type": "flag", "key": "act1.crypt_hideout"}]}}


def sides() -> list:
    herbs = {"id": "gm_herbs", "type": "side", "name": t("quest.gm_herbs.name", "Leaves for the Hermit"),
             "summary": t("quest.gm_herbs.summary", "Ansa's knees will not take the moor any more."), "level_hint": 3,
             "giver": "hermit_herbalist", "turn_in": "hermit_herbalist", "stages": [
                 stage("gm_herbs", "pick", "Marsh Leaf", "Beasts of the moor carry it in their fur and bellies.", [
                     obj("gm_herbs", "pick", "have", "collect", "Gather marsh leaf", mode="have", item="marsh_leaf", count=5),
                     obj("gm_herbs", "pick", "hand", "deliver", "Bring it to Ansa", item="marsh_leaf", count=5,
                         npc="hermit_herbalist")])],
             "rewards": {"effects": [{"type": "grant_xp", "amount": 180}, {"type": "gold", "amount": 30},
                                     {"type": "give_item", "item": "minor_healing_draught", "count": 2}]}}
    bandage = {"id": "gm_bandage", "type": "side", "name": t("quest.gm_bandage.name", "Bandages for a Stranger"),
               "summary": t("quest.gm_bandage.summary", "A traveller bleeds by the road and does not care what you are."),
               "level_hint": 1, "giver": "wounded_traveller", "turn_in": "wounded_traveller", "stages": [
                   stage("gm_bandage", "bring", "A Clean Bandage", "The Crypt workbench can make one.", [
                       obj("gm_bandage", "bring", "hand", "deliver", "Give the traveller a bandage", item="bandage", count=1,
                           npc="wounded_traveller")])],
               "rewards": {"effects": [{"type": "grant_xp", "amount": 90}, {"type": "gold", "amount": 20}]}}
    camp = {"id": "gm_camp", "type": "side", "name": t("quest.gm_camp.name", "Crowfoot"),
            "summary": t("quest.gm_camp.summary", "The outlaws take a toll Brannoc is tired of paying."), "level_hint": 7,
            "giver": "frontier_trader", "turn_in": "frontier_trader", "stages": [
                stage("gm_camp", "clear", "Break the Camp", "Their captain keeps the camp together.", [
                    obj("gm_camp", "clear", "kill", "kill", "Kill the Crowfoot captain", **{"def": "crowfoot_captain"},
                        done_if="flag('greymoor.camp_cleared')", marker={"map": "overworld", "marker": "gm_camp"})])],
            "rewards": {"effects": [{"type": "grant_xp", "amount": 500}, {"type": "gold", "amount": 120}]}}
    return [herbs, bandage, camp]


# ------------------------------------------------------------------ dialogue

def talk(sid, first, hub, rumours, job, quest=None, offer=None, shop=None, extra=None) -> dict:
    p = f"dlg.{sid}"
    choices = []
    if quest:
        choices.append({"text": t(f"{p}.ask", offer[0]), "if": f"quest_state('{quest}') == 'available'", "next": "offer"})
    if shop:
        choices.append({"text": t(f"{p}.trade", "Show me what you have."),
                        "effects": [{"type": "open_shop", "shop": shop, "after_shop": "hub"}]})
    choices.append({"text": t(f"{p}.rumour_q", "Heard anything?"), "next": "rumour"})
    choices.append({"text": t(f"{p}.job_q", "What do you do out here?"), "next": "job"})
    nodes = [{"id": "first", "text": t(f"{p}.first", first), "next": "hub"}]
    if extra:
        choices += extra[0]
        nodes += extra[1]
    choices.append({"text": t(f"{p}.bye_q", "Farewell."), "next": "bye"})
    nodes += [
        {"id": "hub", "text": t(f"{p}.hub", hub), "choices": choices},
        {"id": "rumour", "text": t(f"{p}.rumour", rumours), "next": "hub"},
        {"id": "job", "text": t(f"{p}.job", job), "next": "hub"},
        {"id": "bye", "text": t(f"{p}.bye", "Walk quietly."), "end": True},
    ]
    if quest:
        nodes.append({"id": "offer", "text": t(f"{p}.offer", offer[1]), "choices": [
            {"text": t(f"{p}.yes", "I will do it."), "effects": [{"type": "start_quest", "quest": quest}], "next": "hub"},
            {"text": t(f"{p}.no", "Not now."), "next": "hub"}]})
    return {"schema": 1, "id": sid, "speaker": "$npc", "entry": "hub", "situations": {
        "first_meeting": [{"node": "first", "priority": 0}], "greeting_neutral": [{"node": "hub", "priority": 0}]},
        "nodes": nodes}


def dialogues() -> list:
    herm = talk(
        "greymoor_hermit",
        "I know what you are. I smelled the grave on you before you reached my door. Sit. I have buried two husbands; you do not frighten me.",
        "Well?", "Lights move on the Cairn Downs at night. Old shrines wake for those who ask.",
        "Leaves, roots, vials. The villagers pretend they never come here.", "gm_herbs",
        ("Do you need anything?", "Five marsh leaves. The beasts roll in it, and my knees are finished with the moor."),
        "shop_hermit", ([{"text": t("dlg.greymoor_hermit.teach_q", "Teach me to brew a healing draught."),
                          "once": True, "effects": [{"type": "learn_recipe", "recipe": "minor_healing_draught"}],
                          "next": "teach"}],
                        [{"id": "teach", "text": t("dlg.greymoor_hermit.teach", "Two herbs, one vial, a slow flame. Do not let it boil."),
                          "next": "hub"}]))
    trav = talk(
        "greymoor_traveller", "Please... whoever you are. I do not care about your eyes.", "Still breathing. Barely.",
        "I saw a stall and a cookfire out on the Cairn Downs. A trader who asks no questions.",
        "I was a drover. The outlaws took the herd and left me this.", "gm_bandage",
        ("You are hurt.", "A clean bandage and I might walk again. Have you one?"))
    trad = talk(
        "greymoor_trader", "Coin is coin. I have sold to worse than you, and been paid slower.", "Looking or buying?",
        "The barrow south-west of here weeps at night. Nobody who went for the grave goods came back with any.",
        "I buy what the dead leave behind and sell what the living need.", "gm_camp",
        ("Any work?", "Crowfoot outlaws, north-west. Put their captain down and I will pay you properly."),
        "shop_frontier_trader")
    mae = talk(
        "greymoor_maera",
        "So you found the cairn. This was my house, after the first one burned. The shrine will remember you if you touch it.",
        "Ask, little heir.",
        "The Inquisitor writes down every grave that opens. Let him run out of ink.",
        "I am what is left when a lesson refuses to die.", None, None, None,
        ([{"text": t("dlg.greymoor_maera.hint_q", "What should I do now?"), "next": "hint"}],
         [{"id": "hint", "text": t("dlg.greymoor_maera.hint", "Do what I have asked, one thing at a time."), "variants": [
             {"if": f"quest_stage('whispers') == '{s}'", "text": t(f"dlg.greymoor_maera.hint_{s}", v)} for s, v in (
                 ("slimes", "Kill five of the little oozes. Strike, step back, strike."),
                 ("grow", "You are not ready. Hunt until you reach your third level."),
                 ("learn", "Open the Skill Tree and learn Raise Dead. Then open the Skill Book and set it on your hotbar."),
                 ("first", "Kill a beast, stand over it and cast before it cools."),
                 ("legion", "Open the Legion screen. Put your servant away, then call it back."),
                 ("shape", "Open the Character screen and spend every point."),
                 ("torch", "The workbench is in the west chamber. Make a torch, then open your Inventory."),
                 ("warden", "The Warden waits in the barrow. When he lifts the blade, move."))], "next": "hub"}]))
    return [herm, trav, trad, mae]


def warden_scene() -> dict:
    return {"schema": 1, "id": "greymoor_warden", "version": 1, "skippable": True, "lock_player": True,
            "length_s": 8, "cast": {}, "tracks": {"main": [
                {"op": "letterbox", "on": True},
                {"op": "camera", "mode": "pan", "to": "marker:wb_warden", "s": 1.2},
                {"op": "say", "text": t("greymoor.warden.0", "Nothing leaves. Nothing rises. Not while I keep watch."),
                 "speaker": t("greymoor.warden.name", "The Barrow Warden")},
                {"op": "camera", "mode": "follow", "actor": "$hero"},
                {"op": "letterbox", "on": False}]}}


def other_text() -> None:
    t("greymoor.verb.crypt", "Enter the cairn")
    t("greymoor.verb.barrow", "Enter the barrow")
    t("greymoor.verb.unlock", "Unlock the gate")
    t("greymoor.verb.stash", "Open the stash")
    t("greymoor.gate.locked", "Locked. It needs a key.")
    t("greymoor.gate.opened", "The gate grinds open.")
    t("greymoor.barrow_sign", "The Weeping Barrow - for level 5 and above")
    t("greymoor.shrine.crypt", "Hollow Crypt Shrine")
    t("greymoor.camp_cleared", "The Crowfoot camp is broken.")
    t("greymoor.warden_dead", "The Barrow Warden falls to dust.")
    t("greymoor.rally", "To me, Crowfoot!")
    t("greymoor.rat_hint", "Something skitters nearby.")
    t("shop.name.shop_hermit", "Ansa's Shelves")
    t("shop.name.shop_frontier_trader", "Brannoc's Stall")
    t("prologue.tut.gm_tree", "Open the Skill Tree and learn Raise Dead")
    t("prologue.tut.gm_book", "Open the Skill Book to check your hotbar")
    t("prologue.tut.gm_legion", "Open the Legion screen")
    t("prologue.tut.gm_character", "Open the Character screen and spend your points")
    t("prologue.tut.gm_inventory", "Craft a torch, then open the Inventory")


def quests_dialogue_text(data: Path, dump) -> None:
    TEXT.clear()
    dump(data / "quests" / "whispers_of_the_grave.json", {"schema": 1, "line": "whispers_of_the_grave", "quests": [whispers()]})
    dump(data / "quests" / "greymoor_side.json", {"schema": 1, "line": "greymoor_side", "quests": sides()})
    for d in dialogues():
        dump(data / "dialogue" / f"{d['id']}.json", d)
    dump(data / "cutscenes" / "greymoor_warden.json", warden_scene())
    other_text()
    dump(data / "text" / "en_greymoor.json", TEXT)
