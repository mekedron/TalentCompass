#!/usr/bin/env python3
"""Offline check of the quest guide logic (Quests.lua) against Data/Quests/<CLASS>.lua.

Mocks the WoW API: a character of the given race and level, a quest log where every
quest below `done_below` is completed, equipped items without stats, and fake item
info (green quality, stats from item level) for quest rewards.

Usage: tools/simulate_quests.py WARRIOR [level] [raceID]
Requires: pip install lupa
"""
import os
import sys

from lupa import LuaRuntime

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")

MOCK = r"""
local ns = {}
TalentCompassDB = { lang = "en", highlight = true, chatHints = true }
TalentCompassCharDB = {}
function GetLocale() return "enUS" end
function UnitClass() return "Warrior", __class end
function UnitLevel() return __level end
function UnitRace() return "Race", "Race", __race end
function UnitFactionGroup() return __faction end
DEFAULT_CHAT_FRAME = { AddMessage = function(_, m) print(m) end }
C_Timer = { After = function() end }
function geterrorhandler() return error end
-- Frames: every field is another stub, and calling a stub returns 0 (numbers for sizes,
-- truthy for IsShown), so methods and child regions (TitleContainer, CloseButton) both work.
local function Stub()
  local mt = {}
  mt.__index = function(t, k)
    local child = Stub()
    rawset(t, k, child)
    return child
  end
  mt.__call = function() return 0 end
  return setmetatable({}, mt)
end
function CreateFrame()
  local f = Stub()
  f.CreateTexture = function() return Stub() end
  f.CreateFontString = function() return Stub() end
  f.CreateAnimationGroup = function() return Stub() end
  f.GetChecked = function() return false end
  return f
end
function CreateFont() return Stub() end
UIParent = CreateFrame()
GameFontNormal = Stub()
GameTooltip = Stub()
SOUNDKIT = {}
UISpecialFrames = {}
function tinsert(t, v) table.insert(t, v) end
function wipe(t) for k in pairs(t) do t[k] = nil end return t end
function PanelTemplates_SetNumTabs() end
function PanelTemplates_SetTab() end
function PanelTemplates_TabResize() end
function GetMoneyString(c) return tostring(c) end
EventUtil = { ContinueOnAddOnLoaded = function() end }
EventRegistry = { RegisterCallback = function() end }
FACTION_ALLIANCE, FACTION_HORDE = "Alliance", "Horde"
SlashCmdList = {}
C_ClassTalents = { GetActiveConfigID = function() return nil end }
C_Traits = nil
C_Map = {
  GetBestMapForUnit = function() return 1429 end,
  GetMapInfo = function(id) return { name = "Map" .. id } end,
}
C_QuestLog = {
  IsQuestFlaggedCompleted = function(id) return __done[id] == true end,
  GetLogIndexForQuestID = function() return nil end,
  GetTitleForQuestID = function() return nil end,
}
local EQUIP = { [0] = "INVTYPE_TRINKET", [1] = "INVTYPE_CLOAK", [2] = "INVTYPE_CHEST", [3] = "INVTYPE_CHEST", [4] = "INVTYPE_LEGS", [6] = "INVTYPE_SHIELD" }
local WEAPON = { [0] = "INVTYPE_WEAPON", [4] = "INVTYPE_WEAPON", [7] = "INVTYPE_WEAPON", [15] = "INVTYPE_WEAPON",
  [1] = "INVTYPE_2HWEAPON", [5] = "INVTYPE_2HWEAPON", [6] = "INVTYPE_2HWEAPON", [8] = "INVTYPE_2HWEAPON", [10] = "INVTYPE_2HWEAPON",
  [2] = "INVTYPE_RANGED", [3] = "INVTYPE_RANGEDRIGHT", [18] = "INVTYPE_RANGED", [16] = "INVTYPE_THROWN", [13] = "INVTYPE_WEAPON" }
C_Item = {
  GetItemInfo = function(id)
    local data = __ns.questData[__class]
    local meta = data.items[id]
    if not meta then return nil end
    local loc = meta[3] == 2 and WEAPON[meta[4]] or EQUIP[meta[4]] or "INVTYPE_CHEST"
    return "Item" .. id, "item:" .. id, 2, meta[2], meta[1], "", "", 1, loc, 1000 + id, 0, meta[3], meta[4]
  end,
  GetItemStats = function(link)
    local id = tonumber(link:match("item:(%d+)"))
    local meta = __ns.questData[__class].items[id]
    return { ITEM_MOD_STAMINA_SHORT = meta[2] / 4, ITEM_MOD_STRENGTH_SHORT = meta[2] / 5, RESISTANCE0_NAME = meta[2] * 3 }
  end,
}
function GetInventoryItemLink() return nil end
Guidelime = { registerGuide = function(text, group) __guide = text; return {} end }
return ns
"""


def main():
    cls = sys.argv[1].upper()
    level = int(sys.argv[2]) if len(sys.argv) > 2 else 21
    race = int(sys.argv[3]) if len(sys.argv) > 3 else 1
    lua = LuaRuntime(unpack_returned_tuples=True)
    g = lua.globals()
    g.__class, g.__level, g.__race = cls, level, race
    g.__faction = "Horde" if race in (2, 5, 6, 8, 96) else "Alliance"
    g.__done = lua.table()
    ns = lua.execute(MOCK)
    g.__ns = ns
    loader = lua.execute("return function(src, name, ns) assert(load(src, name))('TalentCompass', ns) end")
    for name in ("Locales.lua", "Core.lua", "Widgets.lua", "Quests.lua", f"Data/{cls}.lua", f"Data/Quests/{cls}.lua",
                 "UI.lua", "QuestsUI.lua"):
        with open(os.path.join(ROOT, name), encoding="utf-8") as f:
            loader(f.read(), name, ns)
    data = ns.GetQuestData()
    assert data, "quest data not registered"

    # Every class quest below level 10 counts as done.
    for q in data.classQuests.values():
        if data.quests[q].min < 10:
            g.__done[q] = True

    groups = ns.ClassQuestGroups()
    print(f"{cls} race {race} level {level}: class quest groups")
    total = 0
    for group in groups.values():
        title = group.band.title.en if group.band else "other"
        statuses = {}
        for e in group.quests.values():
            statuses[e.status] = statuses.get(e.status, 0) + 1
            total += 1
            givers = ns.QuestGivers(e.quest)
            assert len(givers) > 0 or e.quest.startItem or not e.quest.start, (e.questID, "no giver for this side")
        print(f"   {title}: {len(group.quests)} quests {statuses}")
    assert total > 0

    for build in ns.classes[cls].builds.values():
        cands, loading = ns.GearCandidates(build, max(1, level - 3), level + 6)
        assert loading == 0
        slots = {}
        for c in cands.values():
            slots[c.item.equipLoc] = slots.get(c.item.equipLoc, 0) + 1
            assert c.req >= level - 3 and c.req <= level + 6
            assert ns.QuestForPlayer(c.quest)
        top = cands[1] if len(cands) else None
        print(f"   {build.id}: {len(cands)} reward candidates, slots {slots}")
        if top:
            print(f"      top: item {top.itemID} gain {top.gain:.1f} from quest {top.questID} ({top.quest.name[1]}) status {top.status}")
        if build.weapons == "ONE_HAND_SHIELD":
            assert "INVTYPE_2HWEAPON" not in slots
        if build.weapons == "TWO_HAND":
            assert "INVTYPE_SHIELD" not in slots and "INVTYPE_WEAPON" not in slots

    quests = [e.questID for grp in groups.values() for e in grp.quests.values() if e.status != "done"]
    name = ns.RegisterGuidelimeGuide("Test", lua.table_from(quests), level, 60)
    assert name and g.__guide.startswith(f"[N{level}-60 Test]"), name
    print(f"   Guidelime guide: {name}, {g.__guide.count(chr(10)) + 1} lines")
    # Render every tab of the window on stub frames to catch runtime errors.
    g.TalentCompassCharDB = lua.table_from({"build": "prot_tank"})
    for tab in (1, 2, 3, 1):
        ns.ToggleQuests(tab)
    print("   window: all tabs rendered")
    bracket = ns.AuctionBracket(level)
    print(f"   Auction bracket: {bracket['from']}-{bracket['to']}, {len(bracket['items'])} items" if bracket else "   no auction bracket")


if __name__ == "__main__":
    main()
