"""Read-only access to an installed QuestieDB (baked mode) for WoW Forever.

QuestieDB stores its quest, NPC, object and item tables in the TOC metadata of
QuestieDB_Forever.toc: each value is base64 CBOR, long values are split into
numbered parts ("~N~" header), ID lists are additionally zlib-compressed.
Localized names live in per-locale column blocks aligned with the ID lists.

Requires: pip install cbor2
"""
import base64
import os
import re
import zlib

import cbor2

DEFAULT_ADDON = os.path.expanduser(
    "~/Battle.net/Games/World of Warcraft/_forever_/Interface/AddOns/QuestieDB")

# Field indices (src/meta/*Meta.lua of QuestieDB).
QUEST = dict(name=1, startedBy=2, finishedBy=3, requiredLevel=4, questLevel=5, requiredRaces=6,
             requiredClasses=7, objectivesText=8, preQuestGroup=12, preQuestSingle=13, childQuests=14,
             exclusiveTo=16, zoneOrSort=17, requiredSkill=18, nextQuestInChain=22, specialFlags=24,
             breadcrumbForQuestId=27)
NPC = dict(name=1, spawns=7, zoneID=9, friendlyToFaction=13, subName=14)
OBJECT = dict(name=1, spawns=4, zoneID=5)
ITEM = dict(name=1, startQuest=5, questRewards=6, itemLevel=9, requiredLevel=10, cls=12, subClass=13, vendors=14)

# Forever race IDs 95/96 use bits 32/33 (src/corrections/enum/expansions.lua).
RACE_MASK = {1: 1, 2: 2, 3: 4, 4: 8, 5: 16, 6: 32, 7: 64, 8: 128, 9: 256, 95: 2 ** 32, 96: 2 ** 33}
ALLIANCE = 1 + 4 + 8 + 64 + 2 ** 32
HORDE = 2 + 16 + 32 + 128 + 2 ** 33
CLASS_MASK = dict(WARRIOR=1, PALADIN=2, HUNTER=4, ROGUE=8, PRIEST=16, SHAMAN=64, MAGE=128, WARLOCK=256, DRUID=1024)


def _text(value):
    return value.decode("utf-8") if isinstance(value, bytes) else value


def _plain(value):
    """CBOR rows come back as lists or dicts keyed by 1-based index; bytes are UTF-8 text."""
    if isinstance(value, bytes):
        return value.decode("utf-8")
    if isinstance(value, list):
        return [_plain(v) for v in value]
    if isinstance(value, dict):
        return {(_plain(k)): _plain(v) for k, v in value.items()}
    return value


def _indexed(value):
    if isinstance(value, list):
        return {i + 1: v for i, v in enumerate(value) if v is not None}
    return value or {}


class QuestieDB:
    def __init__(self, addon_dir=DEFAULT_ADDON):
        self.dir = addon_dir
        self.meta = {}
        with open(os.path.join(addon_dir, "QuestieDB_Forever.toc"), encoding="utf-8") as f:
            for line in f:
                m = re.match(r"^## (X-[^:]+): ?(.*)$", line.rstrip("\n"))
                if m:
                    self.meta[m.group(1)] = m.group(2)
        self._ids = {}
        self._l10n = {}

    def _stored(self, key):
        value = self.meta.get(key)
        if value is None:
            return None
        m = re.match(r"^~(\d+)~$", value)
        if m:
            value = "".join(self.meta[f"{key}-{i}"] for i in range(1, int(m.group(1)) + 1))
        return value

    def _compressed(self, key):
        raw = base64.b64decode(self._stored(key))
        return cbor2.loads(zlib.decompress(raw))

    def ids(self, entity):
        if entity not in self._ids:
            self._ids[entity] = self._compressed(f"X-{entity}-IDS")
        return self._ids[entity]

    def row(self, entity, id_):
        stored = self._stored(f"X-{entity}-{id_}-S")
        if stored is None:
            return None
        return _indexed(cbor2.loads(base64.b64decode(stored)))

    def get(self, entity, id_, field):
        stored = self._stored(f"X-{entity}-{id_}-{field}")
        if stored is not None:
            return _plain(cbor2.loads(base64.b64decode(stored)))
        row = self.row(entity, id_)
        return _plain(row.get(field)) if row else None

    def name(self, entity, id_, locale=None):
        if locale and locale != "enUS":
            if (entity, locale) not in self._l10n:
                key = f"X-l10n-{locale}-{entity}"
                names = {}
                if key in self.meta:
                    columns = self._compressed(key)
                    column = columns[0] if isinstance(columns, list) else (columns.get(1) or columns.get(0) or {})
                    if isinstance(column, list):
                        column = dict(enumerate(column))
                    ids = self.ids(entity)
                    for index, text in column.items():
                        if isinstance(index, int) and 0 <= index < len(ids) and text:
                            names[ids[index]] = _text(text)
                self._l10n[(entity, locale)] = names
            translated = self._l10n[(entity, locale)].get(id_)
            if translated:
                return translated
        return self.get(entity, id_, 1)

    def lua_table(self, relative, var):
        """Parses a `[number] = number` table stored as a Lua string in a support file."""
        with open(os.path.join(self.dir, relative), encoding="utf-8") as f:
            src = f.read()
        m = re.search(re.escape(var) + r"\s*=\s*\[\[return \{(.*?)\}\]\]", src, re.S)
        return {int(k): int(v) for k, v in re.findall(r"\[(\d+)\]\s*=\s*(\d+)", m.group(1))}

    def area_to_uimap(self):
        path = "support/Forever/Zones/areaIdToUiMapId.lua"
        table = self.lua_table(path, "ZoneDB.private.areaIdToUiMapId")
        table.update(self.lua_table(path, "ZoneDB.private.areaIdToUiMapIdOverride"))
        return table

    def dungeons(self):
        """AreaID -> dungeon name, including alternative area IDs."""
        with open(os.path.join(self.dir, "support/Forever/Zones/dungeons.lua"), encoding="utf-8") as f:
            src = f.read()
        result = {}
        for area, name, alts in re.findall(r'\[(\d+)\] = \{"([^"]+)",(\{[\d,]*\}|nil)', src):
            result[int(area)] = name
            if alts != "nil":
                for alt in re.findall(r"\d+", alts):
                    result[int(alt)] = name
        return result

    def era_transforms(self):
        """AreaID -> (scaleX, offsetX, scaleY, offsetY) for zones whose map changed in Forever."""
        with open(os.path.join(self.dir, "src/support/eraToForever.lua"), encoding="utf-8") as f:
            src = f.read()
        block = re.search(r"local transforms = \{(.*?)\n\}", src, re.S).group(1)
        return {int(a): tuple(float(x) for x in vals.split(","))
                for a, vals in re.findall(r"\[(\d+)\] = \{([^}]*)\}", block)}
