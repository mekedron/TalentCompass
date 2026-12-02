local addonName, ns = ...

-- Quest guide: class quests, quest rewards ranked against equipped gear, Auction House
-- tips, and map integration (TomTom, the game's map pin, Guidelime, Auctionator).

ns.questData = {}

function ns.RegisterQuests(classFile, data)
	ns.questData[classFile] = data
end

function ns.GetQuestData()
	return ns.questData[ns.GetPlayerClass()]
end

---------------------------------------------------------------------------
-- Player and quest state
---------------------------------------------------------------------------

-- requiredRaces bits (QuestieDB): race ID - 1, Forever's Skyborne races 95/96 use bits 32/33.
local RACE_BIT = { [95] = 2 ^ 32, [96] = 2 ^ 33 }

local function HasBit(mask, bit)
	return math.floor(mask / bit) % 2 == 1
end

function ns.PlayerRaceBit()
	local _, _, raceID = UnitRace("player")
	if not raceID then
		return nil
	end
	return RACE_BIT[raceID] or 2 ^ (raceID - 1)
end

function ns.PlayerSide()
	return UnitFactionGroup("player") == "Horde" and "H" or "A"
end

-- True if the quest is offered to the player's race.
function ns.QuestForPlayer(quest)
	if not quest.races or quest.races == 0 then
		return true
	end
	local bit = ns.PlayerRaceBit()
	return bit == nil or HasBit(quest.races, bit)
end

local function IsCompleted(questID)
	if C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted then
		return C_QuestLog.IsQuestFlaggedCompleted(questID)
	end
	return IsQuestFlaggedCompleted and IsQuestFlaggedCompleted(questID)
end
ns.IsQuestCompleted = IsCompleted

local function IsInLog(questID)
	if C_QuestLog and C_QuestLog.GetLogIndexForQuestID then
		return C_QuestLog.GetLogIndexForQuestID(questID) ~= nil
	end
	return false
end

-- "done", "active", "available", "locked" (prerequisite missing) or "low" (level too low).
function ns.QuestStatus(questID, quest)
	if IsCompleted(questID) then
		return "done"
	end
	if IsInLog(questID) then
		return "active"
	end
	for _, pre in ipairs(quest.pre or {}) do
		if not IsCompleted(pre) then
			return "locked"
		end
	end
	if quest.any and #quest.any > 0 then
		local any = false
		for _, pre in ipairs(quest.any) do
			any = any or IsCompleted(pre)
		end
		if not any then
			return "locked"
		end
	end
	if UnitLevel("player") < (quest.min or 0) then
		return "low"
	end
	return "available"
end

-- Localized quest title: the game's own if cached, otherwise QuestieDB's en/ru name.
function ns.QuestTitle(questID, quest)
	local title = C_QuestLog and C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(questID)
	if title and title ~= "" then
		return title
	end
	return ns.GetLanguage() == "ru" and quest.name[2] or quest.name[1]
end

function ns.MapName(mapID)
	local info = mapID and C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(mapID)
	return info and info.name or nil
end

-- Quest givers (or turn-in NPCs) friendly to the player, the one on the player's map first.
-- Each: { name, mapID, x, y }.
function ns.QuestGivers(quest, finish)
	local side = ns.PlayerSide()
	local here = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
	local ru = ns.GetLanguage() == "ru"
	local result = {}
	for _, g in ipairs((finish and quest.finish or quest.start) or {}) do
		if g[3] == "AH" or g[3] == side then
			local giver = { name = ru and g[2] or g[1], map = g[4], x = g[5], y = g[6] }
			if g[4] == here then
				table.insert(result, 1, giver)
			else
				table.insert(result, giver)
			end
		end
	end
	return result
end

---------------------------------------------------------------------------
-- Waypoints
---------------------------------------------------------------------------

function ns.WaypointProvider()
	if TomTom and TomTom.AddWaypoint then
		return "TomTom"
	end
	if C_Map and C_Map.SetUserWaypoint and UiMapPoint then
		return "map"
	end
end

-- Puts a waypoint on the map. Returns true when one was set.
function ns.SetWaypoint(mapID, x, y, title, silent)
	if not mapID then
		return false
	end
	local ok = false
	if TomTom and TomTom.AddWaypoint then
		ok = pcall(TomTom.AddWaypoint, TomTom, mapID, x / 100, y / 100, {
			title = title,
			from = addonName,
			persistent = false,
		})
	end
	if not ok and C_Map and C_Map.SetUserWaypoint and UiMapPoint then
		local can = not C_Map.CanSetUserWaypointOnMap or C_Map.CanSetUserWaypointOnMap(mapID)
		if can then
			C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(mapID, x / 100, y / 100))
			if C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then
				C_SuperTrack.SetSuperTrackedUserWaypoint(true)
			end
			ok = true
		end
	end
	if not silent then
		local where = ("%s, %s %.1f %.1f"):format(title or "", ns.MapName(mapID) or ("#" .. mapID), x, y)
		ns.Print(ok and ns.L.WAYPOINT_SET or ns.L.WAYPOINT_FAILED, where)
	end
	return ok
end

function ns.OpenMap(mapID)
	if not mapID then
		return
	end
	if OpenWorldMap then
		OpenWorldMap(mapID)
	elseif WorldMapFrame then
		if not WorldMapFrame:IsShown() then
			ToggleWorldMap()
		end
		WorldMapFrame:SetMapID(mapID)
	end
end

---------------------------------------------------------------------------
-- Guidelime
---------------------------------------------------------------------------

ns.GUIDELIME_GROUP = "Talent Compass"

function ns.HasGuidelime()
	return Guidelime and Guidelime.registerGuide ~= nil
end

-- Registers a Guidelime guide that accepts and turns in the given quests in order.
-- Returns the guide name, or nil when Guidelime is not loaded.
function ns.RegisterGuidelimeGuide(title, questIDs, minLevel, maxLevel)
	if not ns.HasGuidelime() or #questIDs == 0 then
		return nil
	end
	local data = ns.GetQuestData()
	local name = ("%d-%d %s"):format(minLevel, maxLevel, title)
	local lines = {
		"[N" .. name .. "]",
		"[D Talent Compass]",
		"[GA " .. (ns.PlayerSide() == "H" and "Horde" or "Alliance") .. "]",
	}
	for _, questID in ipairs(questIDs) do
		local quest = data.quests[questID]
		if quest and not quest.startItem then
			table.insert(lines, "[QA" .. questID .. "]")
		end
		table.insert(lines, "[QT" .. questID .. "]")
	end
	local ok, err = pcall(Guidelime.registerGuide, table.concat(lines, "\n"), ns.GUIDELIME_GROUP)
	if not ok then
		geterrorhandler()(err)
		return nil
	end
	return ns.GUIDELIME_GROUP .. " " .. name
end

---------------------------------------------------------------------------
-- Auctionator
---------------------------------------------------------------------------

function ns.HasAuctionator()
	return Auctionator and Auctionator.API and Auctionator.API.v1 ~= nil
end

function ns.AuctionPrice(itemID)
	if not ns.HasAuctionator() then
		return nil
	end
	local ok, price = pcall(Auctionator.API.v1.GetAuctionPriceByItemID, addonName, itemID)
	return ok and price or nil
end

function ns.AuctionSearch(names)
	if not ns.HasAuctionator() then
		return false
	end
	local ok = pcall(Auctionator.API.v1.MultiSearchExact, addonName, names)
	return ok
end

function ns.AuctionShoppingList(listName, names)
	if not ns.HasAuctionator() or not Auctionator.API.v1.CreateShoppingList then
		return false
	end
	local terms = {}
	for _, name in ipairs(names) do
		local ok, term = pcall(Auctionator.API.v1.ConvertToSearchString, addonName, { searchString = name, isExact = true })
		table.insert(terms, ok and term or name)
	end
	return pcall(Auctionator.API.v1.CreateShoppingList, addonName, listName, terms)
end

---------------------------------------------------------------------------
-- Items: loading, scoring, comparing with equipped gear
---------------------------------------------------------------------------

-- Build weights use these names; each maps to the keys GetItemStats returns.
local STAT_KEYS = {
	STRENGTH = { "ITEM_MOD_STRENGTH_SHORT" },
	AGILITY = { "ITEM_MOD_AGILITY_SHORT" },
	STAMINA = { "ITEM_MOD_STAMINA_SHORT" },
	INTELLECT = { "ITEM_MOD_INTELLECT_SHORT" },
	SPIRIT = { "ITEM_MOD_SPIRIT_SHORT" },
	ARMOR = { "RESISTANCE0_NAME" },
	DEFENSE = { "ITEM_MOD_DEFENSE_SKILL_RATING_SHORT" },
	DODGE = { "ITEM_MOD_DODGE_RATING_SHORT" },
	PARRY = { "ITEM_MOD_PARRY_RATING_SHORT" },
	BLOCK = { "ITEM_MOD_BLOCK_RATING_SHORT" },
	BLOCK_VALUE = { "ITEM_MOD_BLOCK_VALUE_SHORT" },
	HIT = { "ITEM_MOD_HIT_RATING_SHORT", "ITEM_MOD_HIT_MELEE_RATING_SHORT" },
	CRIT = { "ITEM_MOD_CRIT_RATING_SHORT", "ITEM_MOD_CRIT_MELEE_RATING_SHORT" },
	HASTE = { "ITEM_MOD_HASTE_RATING_SHORT" },
	EXPERTISE = { "ITEM_MOD_EXPERTISE_RATING_SHORT" },
	ATTACK_POWER = { "ITEM_MOD_ATTACK_POWER_SHORT", "ITEM_MOD_MELEE_ATTACK_POWER_SHORT" },
	DPS = { "ITEM_MOD_DAMAGE_PER_SECOND_SHORT" },
}
ns.STAT_KEYS = STAT_KEYS

-- Fallback weights by role when a build has none.
local ROLE_WEIGHTS = {
	TANK = { STAMINA = 1, ARMOR = 0.04, DEFENSE = 1, AGILITY = 0.6, STRENGTH = 0.5, DODGE = 1, PARRY = 0.9, BLOCK_VALUE = 0.2, DPS = 1 },
	DPS = { STRENGTH = 1, AGILITY = 0.7, ATTACK_POWER = 0.5, CRIT = 1, HIT = 1, STAMINA = 0.3, DPS = 2.5 },
	LEVELING = { STRENGTH = 1, AGILITY = 0.7, ATTACK_POWER = 0.5, STAMINA = 0.5, DPS = 3 },
	HEAL = { INTELLECT = 1, SPIRIT = 0.8, STAMINA = 0.3 },
}

function ns.BuildWeights(build)
	return (build and build.weights) or ROLE_WEIGHTS[build and build.role or "DPS"] or ROLE_WEIGHTS.DPS
end

local function GetStats(link)
	if C_Item and C_Item.GetItemStats then
		return C_Item.GetItemStats(link)
	end
	return GetItemStats and GetItemStats(link)
end

function ns.ScoreItem(link, weights)
	local stats = link and GetStats(link)
	if not stats then
		return 0
	end
	local score = 0
	for stat, weight in pairs(weights) do
		for _, key in ipairs(STAT_KEYS[stat] or {}) do
			score = score + (stats[key] or 0) * weight
		end
	end
	return score
end

-- Equip locations and the inventory slots they go to, per weapon style of the build.
local ARMOR_SLOTS = {
	INVTYPE_HEAD = { 1 }, INVTYPE_NECK = { 2 }, INVTYPE_SHOULDER = { 3 }, INVTYPE_CHEST = { 5 },
	INVTYPE_ROBE = { 5 }, INVTYPE_WAIST = { 6 }, INVTYPE_LEGS = { 7 }, INVTYPE_FEET = { 8 },
	INVTYPE_WRIST = { 9 }, INVTYPE_HAND = { 10 }, INVTYPE_FINGER = { 11, 12 }, INVTYPE_TRINKET = { 13, 14 },
	INVTYPE_CLOAK = { 15 }, INVTYPE_RANGED = { 18 }, INVTYPE_RANGEDRIGHT = { 18 }, INVTYPE_THROWN = { 18 },
}
local WEAPON_SLOTS = {
	ONE_HAND_SHIELD = { INVTYPE_WEAPON = { 16 }, INVTYPE_WEAPONMAINHAND = { 16 }, INVTYPE_SHIELD = { 17 } },
	TWO_HAND = { INVTYPE_2HWEAPON = { 16 } },
	DUAL_WIELD = { INVTYPE_WEAPON = { 16, 17 }, INVTYPE_WEAPONMAINHAND = { 16 }, INVTYPE_WEAPONOFFHAND = { 17 } },
}
local ANY_WEAPON = {
	INVTYPE_WEAPON = { 16 }, INVTYPE_WEAPONMAINHAND = { 16 }, INVTYPE_WEAPONOFFHAND = { 17 },
	INVTYPE_SHIELD = { 17 }, INVTYPE_2HWEAPON = { 16 }, INVTYPE_HOLDABLE = { 17 },
}

-- Armor subclasses a class wears as body armor (cloaks and jewelry are always allowed).
local BODY_ARMOR = {
	WARRIOR = { [3] = true, [4] = true },
}
local NOT_BODY = { INVTYPE_CLOAK = true, INVTYPE_NECK = true, INVTYPE_FINGER = true, INVTYPE_TRINKET = true }

-- Inventory slots an item would go to for this build, or nil when the build does not use it.
function ns.ItemSlots(build, equipLoc, itemClass, subClass)
	local weapons = build and build.weapons and WEAPON_SLOTS[build.weapons] or ANY_WEAPON
	if weapons[equipLoc] then
		return weapons[equipLoc]
	end
	if ANY_WEAPON[equipLoc] then
		return nil
	end
	local slots = ARMOR_SLOTS[equipLoc]
	if not slots then
		return nil
	end
	local body = BODY_ARMOR[ns.GetPlayerClass()]
	if itemClass == 4 and body and not NOT_BODY[equipLoc] and not body[subClass] then
		return nil
	end
	return slots
end

-- Score of the weakest equipped item among the slots (0 for an empty slot).
local function EquippedScore(slots, weights)
	local worst
	for _, slot in ipairs(slots) do
		local link = GetInventoryItemLink("player", slot)
		local score = link and ns.ScoreItem(link, weights) or 0
		if not worst or score < worst then
			worst = score
		end
	end
	return worst or 0
end

local itemInfo = {}
local pendingLoads = {}

local function ItemInfo(itemID)
	local GetInfo = C_Item and C_Item.GetItemInfo or GetItemInfo
	local name, link, quality, _, _, _, _, _, equipLoc, icon, _, classID, subClassID = GetInfo(itemID)
	if not name then
		return nil
	end
	return { name = name, link = link, quality = quality, equipLoc = equipLoc, icon = icon, classID = classID, subClassID = subClassID }
end

-- Item info from the client cache. Missing items are requested and trigger a refresh when they arrive.
function ns.GetItem(itemID)
	local info = itemInfo[itemID]
	if info then
		return info
	end
	info = ItemInfo(itemID)
	if info then
		itemInfo[itemID] = info
		return info
	end
	if not pendingLoads[itemID] and Item and Item.CreateFromItemID then
		pendingLoads[itemID] = true
		Item:CreateFromItemID(itemID):ContinueOnItemLoad(function()
			pendingLoads[itemID] = nil
			if ns.OnQuestDataLoaded then
				ns.OnQuestDataLoaded()
			end
		end)
	end
	return nil
end

-- Quest rewards worth taking now: usable by the build, not completed, near the player's level.
-- Returns a list (upgrades first, quests you can take now first, then by gain over the equipped
-- item), plus the number of items still loading.
-- Each: { itemID, item, questID, quest, status, score, gain, slots }
function ns.GearCandidates(build, fromLevel, toLevel)
	local data = ns.GetQuestData()
	local result, loading = {}, 0
	if not data then
		return result, loading
	end
	local weights = ns.BuildWeights(build)
	local level = UnitLevel("player")
	local best = {}
	for questID, quest in pairs(data.quests) do
		if quest.rewards and ns.QuestForPlayer(quest) and (quest.min or 0) <= toLevel then
			local status = ns.QuestStatus(questID, quest)
			if status ~= "done" then
				for _, itemID in ipairs(quest.rewards) do
					local meta = data.items[itemID]
					if meta and meta[1] >= fromLevel and meta[1] <= toLevel then
						local item = ns.GetItem(itemID)
						if not item then
							loading = loading + 1
						elseif (item.quality or 0) >= 2 then
							local slots = ns.ItemSlots(build, item.equipLoc, item.classID, item.subClassID)
							if slots then
								local score = ns.ScoreItem(item.link, weights)
								local gain = score - EquippedScore(slots, weights)
								local candidate = {
									itemID = itemID, item = item, questID = questID, quest = quest, status = status,
									score = score, gain = gain, slots = slots, req = meta[1],
									usableNow = meta[1] <= level,
									reachable = status == "available" or status == "active",
								}
								-- One entry per item: the quest that is easiest to reach.
								local prev = best[itemID]
								if not prev or (prev.status ~= "available" and status == "available") then
									best[itemID] = candidate
								end
							end
						end
					end
				end
			end
		end
	end
	for _, candidate in pairs(best) do
		table.insert(result, candidate)
	end
	table.sort(result, function(a, b)
		if (a.gain > 0) ~= (b.gain > 0) then
			return a.gain > 0
		end
		if a.reachable ~= b.reachable then
			return a.reachable
		end
		if a.gain ~= b.gain then
			return a.gain > b.gain
		end
		return a.itemID < b.itemID
	end)
	return result, loading
end

-- Class quests for the player's race, grouped into the curated level bands.
-- Returns { { band, quests = { { questID, quest, status } } } }.
function ns.ClassQuestGroups()
	local data = ns.GetQuestData()
	local groups = {}
	if not data then
		return groups
	end
	for _, band in ipairs(data.bands or {}) do
		table.insert(groups, { band = band, quests = {} })
	end
	local other = { band = nil, quests = {} }
	for _, questID in ipairs(data.classQuests or {}) do
		local quest = data.quests[questID]
		if quest and ns.QuestForPlayer(quest) then
			local entry = { questID = questID, quest = quest, status = ns.QuestStatus(questID, quest) }
			local placed = false
			for _, group in ipairs(groups) do
				if not placed and group.band and quest.min >= group.band.min and quest.min <= group.band.max then
					table.insert(group.quests, entry)
					placed = true
				end
			end
			if not placed then
				table.insert(other.quests, entry)
			end
		end
	end
	if #other.quests > 0 then
		table.insert(groups, other)
	end
	return groups
end

-- Auction House picks for the player's level: { bracket, items = { ... } } or nil.
function ns.AuctionBracket(level)
	local data = ns.GetQuestData()
	for _, bracket in ipairs(data and data.auction or {}) do
		if level >= bracket.from and level <= bracket.to then
			return bracket
		end
	end
end

---------------------------------------------------------------------------
-- Debug: /tc stats <item link> prints the stat keys the client reports.
---------------------------------------------------------------------------

function ns.PrintItemStats(link)
	local stats = link and GetStats(link)
	if not stats then
		ns.Print(ns.L.STATS_USAGE)
		return
	end
	for key, value in pairs(stats) do
		ns.Print("%s = %s", key, tostring(value))
	end
end
