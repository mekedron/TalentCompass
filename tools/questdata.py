#!/usr/bin/env python3
"""Generate Data/Quests/<CLASS>.lua from an installed QuestieDB.

Collects for one class:
  * class quests (quests limited to the class, required level up to 55), grouped into
    the level bands described in guides/quests/<CLASS>.json;
  * quests that reward gear the class can use (armor, shields, weapons, rings,
    necks, trinkets, cloaks), so the addon can rank rewards against equipped items.

For every quest it stores level, race mask, prerequisites, quest givers (name in
English and Russian, side, UiMapID and Forever map coordinates) and reward items.
Item quality and stats are not in QuestieDB; the addon reads them from the game.

Usage: tools/questdata.py WARRIOR [--questiedb <path to QuestieDB addon>]
Requires: pip install cbor2
"""
import argparse
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from questiedb import ALLIANCE, CLASS_MASK, DEFAULT_ADDON, HORDE, ITEM, NPC, OBJECT, QUEST, QuestieDB  # noqa: E402
from json2lua import lua_str  # noqa: E402

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
MAX_CLASS_QUEST_LEVEL = 55
MAX_STARTERS = 6

# Item class 4 (armor) subclasses and class 2 (weapon) subclasses each class can use.
# Armor: 0 misc (rings, necks, trinkets), 1 cloth (cloaks), 2 leather, 3 mail, 4 plate, 6 shield.
# Weapons: 0 1H axe, 1 2H axe, 2 bow, 3 gun, 4 1H mace, 5 2H mace, 6 polearm, 7 1H sword,
# 8 2H sword, 10 staff, 13 fist, 15 dagger, 16 thrown, 18 crossbow.
USABLE = {
    "WARRIOR": {"armor": {0, 1, 2, 3, 4, 6}, "weapon": {0, 1, 2, 3, 4, 5, 6, 7, 8, 10, 13, 15, 16, 18}},
}

REPEATABLE = 1


def side_of(races):
    if not races:
        return None
    if races & ALLIANCE and not races & HORDE:
        return "A"
    if races & HORDE and not races & ALLIANCE:
        return "H"
    return None


class Builder:
    def __init__(self, db, cls):
        self.db = db
        self.cls = cls
        self.class_bit = CLASS_MASK[cls]
        self.area_map = db.area_to_uimap()
        self.dungeons = db.dungeons()
        self.transforms = db.era_transforms()

    def point(self, spawns, convert):
        """Picks the zone with the most spawns and returns (uiMapID, x, y) in Forever percentages."""
        best = None
        if isinstance(spawns, list):  # CBOR encodes a map keyed 1..n as a list
            spawns = {i + 1: v for i, v in enumerate(spawns) if v}
        for area, points in (spawns or {}).items():
            points = [p for p in points if p and p[0] >= 0]
            if points and (best is None or len(points) > len(best[1])):
                best = (int(area), points)
        if not best:
            return None
        area, points = best
        x, y = points[0][0], points[0][1]
        t = self.transforms.get(area)
        if t and convert:
            x, y = x * t[0] + t[1], y * t[2] + t[3]
        ui_map = self.area_map.get(area)
        if not ui_map:
            return None
        return ui_map, round(x, 1), round(y, 1)

    def npc(self, npc_id):
        spawns = self.db.get("Npc", npc_id, NPC["spawns"])
        # Era-framed spawns of classic NPCs in the four redrawn zones need the Forever projection;
        # Forever-only NPCs (IDs from 200000) are already in Forever coordinates.
        where = self.point(spawns, npc_id < 200000)
        if not where:
            return None
        side = self.db.get("Npc", npc_id, NPC["friendlyToFaction"]) or "AH"
        return [self.db.name("Npc", npc_id), self.db.name("Npc", npc_id, "ruRU"), side, *where]

    def obj(self, obj_id):
        where = self.point(self.db.get("Object", obj_id, OBJECT["spawns"]), obj_id < 500000)
        if not where:
            return None
        return [self.db.name("Object", obj_id), self.db.name("Object", obj_id, "ruRU"), "AH", *where]

    def givers(self, started):
        started = started if isinstance(started, dict) else {i + 1: v for i, v in enumerate(started or []) if v}
        result = []
        for npc_id in started.get(1) or []:
            entry = self.npc(npc_id)
            if entry:
                result.append(entry)
        for obj_id in started.get(2) or []:
            entry = self.obj(obj_id)
            if entry:
                result.append(entry)
        return result[:MAX_STARTERS], list(started.get(3) or [])

    def quest(self, qid, rewards, with_finisher):
        get = lambda field: self.db.get("Quest", qid, QUEST[field])  # noqa: E731
        start, start_items = self.givers(get("startedBy"))
        zone = get("zoneOrSort") or 0
        q = {
            "name": (self.db.name("Quest", qid), self.db.name("Quest", qid, "ruRU")),
            "lvl": get("questLevel") or 0,
            "min": get("requiredLevel") or 0,
            "races": get("requiredRaces") or 0,
            "start": start,
            "startItem": start_items[0] if start_items else None,
            "pre": get("preQuestGroup") or [],
            "any": get("preQuestSingle") or [],
            "rewards": sorted(rewards.get(qid, [])),
            "zone": self.area_map.get(zone) if zone > 0 else None,
            "dungeon": self.dungeons.get(zone) if zone > 0 else None,
        }
        if with_finisher:
            finish, _ = self.givers(get("finishedBy"))
            q["finish"] = finish
        return q

    def build(self):
        db = self.db
        usable = USABLE[self.cls]
        items, rewards = {}, {}
        for item_id in db.ids("Item"):
            row = db.row("Item", item_id) or {}
            quests = db.get("Item", item_id, ITEM["questRewards"])
            if not quests:
                continue
            cls, sub = row.get(ITEM["cls"]) or 0, row.get(ITEM["subClass"]) or 0
            gear = (cls == 4 and sub in usable["armor"]) or (cls == 2 and sub in usable["weapon"])
            for qid in quests:
                rewards.setdefault(qid, []).append(item_id)
            if gear and (row.get(ITEM["requiredLevel"]) or 0) <= 60:
                items[item_id] = {"req": row.get(ITEM["requiredLevel"]) or 0, "ilvl": row.get(ITEM["itemLevel"]) or 0,
                                  "cls": cls, "sub": sub, "quests": quests}

        quests, class_quests = {}, []
        for qid in db.ids("Quest"):
            row = db.row("Quest", qid) or {}
            classes = row.get(QUEST["requiredClasses"]) or 0
            if classes and not classes & self.class_bit:
                continue
            if (row.get(QUEST["specialFlags"]) or 0) & REPEATABLE:
                continue
            is_class = classes and bin(classes).count("1") <= 2 and (row.get(QUEST["requiredLevel"]) or 0) <= MAX_CLASS_QUEST_LEVEL
            has_gear = any(i in items for i in rewards.get(qid, []))
            if not is_class and not has_gear:
                continue
            if db.get("Quest", qid, QUEST["requiredSkill"]):
                continue
            q = self.quest(qid, rewards, is_class)
            if not q["start"] and not q["startItem"] and not is_class:
                continue
            quests[qid] = q
            if is_class:
                class_quests.append(qid)

        class_quests.sort(key=lambda q: (quests[q]["min"], quests[q]["lvl"], q))
        used_items = {i for q in quests.values() for i in q["rewards"] if i in items}
        items = {i: d for i, d in items.items() if i in used_items}
        return quests, class_quests, items


def lua_list(values):
    return "{ " + ", ".join(str(v) for v in values) + " }" if values else "{}"


def loc(pair):
    en, ru = pair
    return f"{{ {lua_str(en or '')}, {lua_str(ru or en or '')} }}"


def write(cls, curated, quests, class_quests, items, source):
    out = [
        "-- Generated by tools/questdata.py from QuestieDB. Edit guides/quests/*.json and regenerate.",
        f"-- Source: {source}",
        "local _, ns = ...",
        "",
        f'ns.RegisterQuests("{cls}", {{',
        "\tbands = {",
    ]
    for band in curated.get("bands", []):
        out.append("\t\t{")
        out.append(f"\t\t\tmin = {band['min']}, max = {band['max']},")
        out.append(f"\t\t\ttitle = {{ en = {lua_str(band['title_en'])}, ru = {lua_str(band['title_ru'])} }},")
        out.append(f"\t\t\tnote = {{ en = {lua_str(band.get('note_en', ''))}, ru = {lua_str(band.get('note_ru', ''))} }},")
        if band.get("must"):
            out.append("\t\t\tmust = true,")
        out.append("\t\t},")
    out.append("\t},")
    out.append("\tauction = {")
    for bracket in curated.get("auction", []):
        out.append(f"\t\t{{ from = {bracket['from']}, to = {bracket['to']}, items = {{")
        for item in bracket["items"]:
            out.append(f"\t\t\t{{ id = {item['id']}, req = {item['req']}, why = {{ en = {lua_str(item['why_en'])}, ru = {lua_str(item['why_ru'])} }} }},")
        out.append("\t\t} },")
    out.append("\t},")
    out.append("\tsuffixes = {")
    for suffix in curated.get("suffixes", []):
        out.append(f"\t\t{{ name = {{ en = {lua_str(suffix['en'])}, ru = {lua_str(suffix['ru'])} }}, why = {{ en = {lua_str(suffix['why_en'])}, ru = {lua_str(suffix['why_ru'])} }} }},")
    out.append("\t},")
    if curated.get("auction_note_en"):
        out.append(f"\tauctionNote = {{ en = {lua_str(curated['auction_note_en'])}, ru = {lua_str(curated['auction_note_ru'])} }},")
    out.append(f"\tclassQuests = {lua_list(class_quests)},")
    out.append("\tquests = {")
    for qid in sorted(quests):
        q = quests[qid]
        fields = [f"name = {loc(q['name'])}", f"lvl = {q['lvl']}", f"min = {q['min']}"]
        if q["races"]:
            fields.append(f"races = {q['races']}")
        if q["zone"]:
            fields.append(f"zone = {q['zone']}")
        if q["dungeon"]:
            fields.append(f"dungeon = {lua_str(q['dungeon'])}")
        if q["pre"]:
            fields.append(f"pre = {lua_list(q['pre'])}")
        if q["any"]:
            fields.append(f"any = {lua_list(q['any'])}")
        if q["rewards"]:
            fields.append(f"rewards = {lua_list(q['rewards'])}")
        if q["startItem"]:
            fields.append(f"startItem = {q['startItem']}")
        for key in ("start", "finish"):
            if q.get(key):
                entries = ", ".join(
                    f"{{ {lua_str(e[0] or '')}, {lua_str(e[1] or e[0] or '')}, {lua_str(e[2])}, {e[3]}, {e[4]}, {e[5]} }}"
                    for e in q[key])
                fields.append(f"{key} = {{ {entries} }}")
        out.append(f"\t\t[{qid}] = {{ {', '.join(fields)} }},")
    out.append("\t},")
    out.append("\titems = {")
    for item_id in sorted(items):
        d = items[item_id]
        out.append(f"\t\t[{item_id}] = {{ {d['req']}, {d['ilvl']}, {d['cls']}, {d['sub']} }},")
    out.append("\t},")
    out.append("})")
    out.append("")
    os.makedirs(os.path.join(ROOT, "Data", "Quests"), exist_ok=True)
    path = os.path.join(ROOT, "Data", "Quests", f"{cls}.lua")
    with open(path, "w", encoding="utf-8") as f:
        f.write("\n".join(out))
    return path


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("cls", nargs="+")
    parser.add_argument("--questiedb", default=DEFAULT_ADDON)
    args = parser.parse_args()
    db = QuestieDB(args.questiedb)
    source = f"QuestieDB {db.meta.get('X-Flavor', '')}, contract {db.meta.get('X-Contract-Version', '?')}"
    for cls in args.cls:
        cls = cls.upper()
        curated_path = os.path.join(ROOT, "guides", "quests", f"{cls}.json")
        curated = json.load(open(curated_path, encoding="utf-8")) if os.path.exists(curated_path) else {}
        quests, class_quests, items = Builder(db, cls).build()
        path = write(cls, curated, quests, class_quests, items, source)
        print(f"{cls}: {len(class_quests)} class quests, {len(quests)} quests, {len(items)} gear items -> {os.path.relpath(path, ROOT)}")


if __name__ == "__main__":
    main()
