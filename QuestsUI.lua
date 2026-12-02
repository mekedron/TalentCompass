local addonName, ns = ...
local L = ns.L
local T = ns.T
local C = ns.COLORS

-- "Quests & gear" window: class quests, quest rewards ranked for the build, Auction House picks.

local WIDTH, HEIGHT = 560, 640
local CONTENT_WIDTH = WIDTH - 62
local TOP_UPGRADES = 5
local MAX_GEAR_ROWS = 30
local LEVELS_BELOW, LEVELS_ABOVE = 3, 6

local frame
local currentTab = 1
local showAll = false

local STATUS_ICON = {
	active = "Interface\\GossipFrame\\ActiveQuestIcon",
	available = "Interface\\GossipFrame\\AvailableQuestIcon",
	locked = "Interface\\GossipFrame\\AvailableQuestIcon",
	low = "Interface\\GossipFrame\\AvailableQuestIcon",
}

local function QualityColor(quality)
	local c = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[quality or 1]
	if c then
		return c.r, c.g, c.b
	end
	return 1, 1, 1
end

local function DifficultyColor(level)
	if GetQuestDifficultyColor then
		local ok, c = pcall(GetQuestDifficultyColor, level)
		if ok and c then
			return c.r, c.g, c.b
		end
	end
	return C.WHITE[1], C.WHITE[2], C.WHITE[3]
end

local function GiverText(giver)
	if not giver then
		return ""
	end
	return ("%s, %s %.0f %.0f"):format(giver.name, ns.MapName(giver.map) or "?", giver.x, giver.y)
end

---------------------------------------------------------------------------
-- Tooltips and menus shared by quest and gear rows
---------------------------------------------------------------------------

local function AddQuestLines(tooltip, questID, quest, status)
	local r, g, b = DifficultyColor(quest.lvl)
	tooltip:AddLine(("[%d] %s"):format(quest.lvl, ns.QuestTitle(questID, quest)), r, g, b)
	tooltip:AddLine(L.QUEST_MIN_LEVEL:format(quest.min), 0.8, 0.8, 0.8)
	if quest.dungeon then
		tooltip:AddLine(L.QUEST_DUNGEON:format(quest.dungeon), 1, 0.5, 0.25)
	end
	local givers = ns.QuestGivers(quest)
	if givers[1] then
		tooltip:AddLine(L.QUEST_GIVER:format(GiverText(givers[1])), 1, 1, 1, true)
	elseif quest.startItem then
		local item = ns.GetItem(quest.startItem)
		tooltip:AddLine(L.QUEST_FROM_ITEM:format(item and item.name or ("#" .. quest.startItem)), 1, 1, 1, true)
	end
	local finish = ns.QuestGivers(quest, true)
	if finish[1] then
		tooltip:AddLine(L.QUEST_TURNIN:format(GiverText(finish[1])), 0.8, 0.8, 0.8, true)
	end
	if status then
		tooltip:AddLine(L["QUEST_STATUS_" .. status:upper()], 0.31, 0.76, 0.97)
	end
	if quest.rewards and #quest.rewards > 0 then
		tooltip:AddLine(" ")
		tooltip:AddLine(L.QUEST_REWARDS, 1, 0.82, 0)
		for _, itemID in ipairs(quest.rewards) do
			local item = ns.GetItem(itemID)
			if item then
				tooltip:AddLine(item.name, QualityColor(item.quality))
			end
		end
	end
end

local function QuestMenu(questID, quest, item)
	return function(_, root)
		root:CreateTitle(ns.QuestTitle(questID, quest))
		local givers = ns.QuestGivers(quest)
		for _, giver in ipairs(givers) do
			root:CreateButton(L.MENU_WAYPOINT_GIVER:format(GiverText(giver)), function()
				ns.SetWaypoint(giver.map, giver.x, giver.y, giver.name)
			end)
		end
		if #givers == 0 and quest.startItem then
			local starter = ns.GetItem(quest.startItem)
			root:CreateTitle(L.QUEST_FROM_ITEM:format(starter and starter.name or ("#" .. quest.startItem)))
		end
		for _, giver in ipairs(ns.QuestGivers(quest, true)) do
			root:CreateButton(L.MENU_WAYPOINT_TURNIN:format(GiverText(giver)), function()
				ns.SetWaypoint(giver.map, giver.x, giver.y, giver.name)
			end)
		end
		local mapID = (givers[1] and givers[1].map) or quest.zone
		if mapID then
			root:CreateButton(L.MENU_OPEN_MAP, function()
				ns.OpenMap(mapID)
			end)
		end
		if item and item.link then
			root:CreateButton(L.MENU_LINK_ITEM, function()
				if ChatEdit_InsertLink then
					ChatEdit_InsertLink(item.link)
				end
			end)
		end
	end
end

local function WaypointToGiver(quest)
	local giver = ns.QuestGivers(quest)[1]
	if giver then
		ns.SetWaypoint(giver.map, giver.x, giver.y, giver.name)
	else
		ns.Print(L.NO_GIVER)
	end
end

---------------------------------------------------------------------------
-- Rows
---------------------------------------------------------------------------

local function CreatePin(row)
	local pin = CreateFrame("Button", nil, row)
	pin:SetSize(22, 22)
	pin:SetPoint("RIGHT", -2, 0)
	pin.Icon = pin:CreateTexture(nil, "ARTWORK")
	pin.Icon:SetAllPoints()
	pin.Icon:SetTexture("Interface\\Icons\\INV_Misc_Map_01")
	pin.Icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	pin:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
	pin:SetScript("OnClick", function(self)
		WaypointToGiver(self:GetParent().quest)
	end)
	pin:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText(L.PIN_TOOLTIP, 1, 1, 1)
		GameTooltip:AddLine(L["WAYPOINT_VIA_" .. (ns.WaypointProvider() or "NONE"):upper()], 0.7, 0.7, 0.7, true)
		GameTooltip:Show()
	end)
	pin:SetScript("OnLeave", GameTooltip_Hide)
	return pin
end

local function RowBase(parent, height)
	local row = CreateFrame("Button", nil, parent)
	row:SetHeight(height)
	row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	row.Bg = row:CreateTexture(nil, "BACKGROUND")
	row.Bg:SetAllPoints()
	row.Bg:SetColorTexture(1, 0.82, 0, 0.1)
	row.Hl = row:CreateTexture(nil, "HIGHLIGHT")
	row.Hl:SetAllPoints()
	row.Hl:SetColorTexture(1, 1, 1, 0.06)
	row.Pin = CreatePin(row)
	row:SetScript("OnClick", function(self)
		if self.menu and MenuUtil and MenuUtil.CreateContextMenu then
			MenuUtil.CreateContextMenu(self, self.menu)
		end
	end)
	row:SetScript("OnLeave", GameTooltip_Hide)
	return row
end

local function CreateRewardIcon(row)
	local b = CreateFrame("Button", nil, row)
	b:SetSize(20, 20)
	b.Icon = b:CreateTexture(nil, "ARTWORK")
	b.Icon:SetAllPoints()
	b.Border = b:CreateTexture(nil, "OVERLAY")
	b.Border:SetTexture("Interface\\Common\\WhiteIconFrame")
	b.Border:SetAllPoints()
	b:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetItemByID(self.itemID)
		GameTooltip:Show()
	end)
	b:SetScript("OnLeave", GameTooltip_Hide)
	b:SetScript("OnClick", function(self)
		local item = ns.GetItem(self.itemID)
		if IsModifiedClick("CHATLINK") and item and ChatEdit_InsertLink then
			ChatEdit_InsertLink(item.link)
		end
	end)
	return b
end

local function CreateQuestRow(parent)
	local row = RowBase(parent, 36)
	row.Status = row:CreateTexture(nil, "ARTWORK")
	row.Status:SetSize(16, 16)
	row.Status:SetPoint("LEFT", 2, 0)
	row.Check = row:CreateTexture(nil, "ARTWORK")
	row.Check:SetAtlas("common-icon-checkmark")
	row.Check:SetSize(16, 16)
	row.Check:SetPoint("LEFT", 2, 0)
	row.Level = ns.CreateText(row, "OVERLAY", "GameFontNormalSmall")
	row.Level:SetPoint("LEFT", 22, 0)
	row.Level:SetWidth(28)
	row.Level:SetJustifyH("LEFT")
	row.Name = ns.CreateText(row, "OVERLAY", "GameFontHighlight")
	row.Name:SetPoint("TOPLEFT", 52, -3)
	row.Name:SetPoint("RIGHT", -100, 0)
	row.Name:SetJustifyH("LEFT")
	row.Name:SetWordWrap(false)
	row.Sub = ns.CreateText(row, "OVERLAY", "GameFontHighlightSmall")
	row.Sub:SetPoint("TOPLEFT", row.Name, "BOTTOMLEFT", 0, -2)
	row.Sub:SetPoint("RIGHT", -100, 0)
	row.Sub:SetJustifyH("LEFT")
	row.Sub:SetWordWrap(false)
	ns.Color(row.Sub, C.GREY)
	row.Rewards = {}
	for i = 1, 3 do
		local b = CreateRewardIcon(row)
		b:SetPoint("RIGHT", -30 - (i - 1) * 23, 0)
		row.Rewards[i] = b
	end
	row:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		AddQuestLines(GameTooltip, self.questID, self.quest, self.status)
		GameTooltip:AddLine(" ")
		GameTooltip:AddLine(L.ROW_MENU_HINT, 0.6, 0.6, 0.6, true)
		GameTooltip:Show()
	end)
	return row
end

function ns.Content:QuestRow(questID, quest, status)
	local row = self:Acquire("quest", CreateQuestRow)
	row:SetPoint("TOPLEFT", self.child, "TOPLEFT", 0, -self.y)
	row:SetWidth(self.width)
	row.questID, row.quest, row.status = questID, quest, status
	row.menu = QuestMenu(questID, quest)
	local done = status == "done"
	row.Check:SetShown(done)
	row.Status:SetShown(not done)
	if not done then
		row.Status:SetTexture(STATUS_ICON[status])
		row.Status:SetDesaturated(status == "locked" or status == "low")
		row.Status:SetAlpha((status == "locked" or status == "low") and 0.5 or 1)
	end
	row.Bg:SetShown(status == "available" or status == "active")
	row.Level:SetText("[" .. quest.lvl .. "]")
	row.Name:SetText(ns.QuestTitle(questID, quest))
	if done then
		ns.Color(row.Name, C.GREY)
		ns.Color(row.Level, C.GREY)
	else
		row.Name:SetTextColor(DifficultyColor(quest.lvl))
		ns.Color(row.Level, C.GOLD)
	end
	local giver = ns.QuestGivers(quest)[1]
	local sub = giver and GiverText(giver) or (quest.startItem and L.QUEST_ITEM_START) or ""
	if status ~= "done" and status ~= "available" and status ~= "active" then
		sub = L["QUEST_STATUS_" .. status:upper()] .. (sub ~= "" and (" – " .. sub) or "")
	end
	row.Sub:SetText(sub)
	row.Pin:SetShown(giver ~= nil and not done)
	for i, b in ipairs(row.Rewards) do
		local itemID = quest.rewards and quest.rewards[i]
		local item = itemID and ns.GetItem(itemID)
		b:SetShown(item ~= nil)
		if item then
			b.itemID = itemID
			b.Icon:SetTexture(item.icon)
			b.Icon:SetDesaturated(done)
			b.Border:SetVertexColor(QualityColor(item.quality))
		end
	end
	row:Show()
	self.y = self.y + 38
	return row
end

local function CreateGearRow(parent)
	local row = RowBase(parent, 42)
	row.Icon = CreateRewardIcon(row)
	row.Icon:SetSize(34, 34)
	row.Icon:SetPoint("LEFT", 2, 0)
	row.Name = ns.CreateText(row, "OVERLAY", "GameFontHighlight")
	row.Name:SetPoint("TOPLEFT", 42, -4)
	row.Name:SetPoint("RIGHT", -86, 0)
	row.Name:SetJustifyH("LEFT")
	row.Name:SetWordWrap(false)
	row.Sub = ns.CreateText(row, "OVERLAY", "GameFontHighlightSmall")
	row.Sub:SetPoint("TOPLEFT", row.Name, "BOTTOMLEFT", 0, -3)
	row.Sub:SetPoint("RIGHT", -86, 0)
	row.Sub:SetJustifyH("LEFT")
	row.Sub:SetWordWrap(false)
	ns.Color(row.Sub, C.GREY)
	row.Gain = ns.CreateText(row, "OVERLAY", "GameFontNormal")
	row.Gain:SetPoint("RIGHT", -30, 0)
	row.Gain:SetJustifyH("RIGHT")
	row:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		AddQuestLines(GameTooltip, self.questID, self.quest, self.status)
		GameTooltip:AddLine(" ")
		GameTooltip:AddLine(L.GAIN_HINT, 0.6, 0.6, 0.6, true)
		GameTooltip:AddLine(L.ROW_MENU_HINT, 0.6, 0.6, 0.6, true)
		GameTooltip:Show()
	end)
	return row
end

local function SlotName(equipLoc)
	return (equipLoc and _G[equipLoc]) or ""
end

function ns.Content:GearRow(c, highlight)
	local row = self:Acquire("gear", CreateGearRow)
	row:SetPoint("TOPLEFT", self.child, "TOPLEFT", 0, -self.y)
	row:SetWidth(self.width)
	row.questID, row.quest, row.status = c.questID, c.quest, c.status
	row.menu = QuestMenu(c.questID, c.quest, c.item)
	row.Bg:SetShown(highlight)
	row.Icon.itemID = c.itemID
	row.Icon.Icon:SetTexture(c.item.icon)
	row.Icon.Icon:SetDesaturated(false)
	row.Icon.Border:SetVertexColor(QualityColor(c.item.quality))
	row.Name:SetText(c.item.name)
	row.Name:SetTextColor(QualityColor(c.item.quality))
	local req = c.usableNow and L.LEVEL_SHORT:format(tostring(c.req)) or ("|cffff5040" .. L.LEVEL_SHORT:format(tostring(c.req)) .. "|r")
	local quest = ("[%d] %s"):format(c.quest.lvl, ns.QuestTitle(c.questID, c.quest))
	if c.status ~= "available" and c.status ~= "active" then
		quest = quest .. " (" .. L["QUEST_STATUS_" .. c.status:upper()] .. ")"
	end
	row.Sub:SetText(SlotName(c.item.equipLoc) .. ", " .. req .. " – " .. quest)
	if c.gain > 0 then
		row.Gain:SetText(("+%.0f"):format(c.gain))
		ns.Color(row.Gain, C.GREEN)
	else
		row.Gain:SetText(L.NO_GAIN)
		ns.Color(row.Gain, C.GREY)
	end
	row.Pin:SetShown(ns.QuestGivers(c.quest)[1] ~= nil)
	row:Show()
	self.y = self.y + 44
	return row
end

local function CreateAuctionRow(parent)
	local row = RowBase(parent, 42)
	row.Pin:Hide()
	row.Icon = CreateRewardIcon(row)
	row.Icon:SetSize(34, 34)
	row.Icon:SetPoint("LEFT", 2, 0)
	row.Name = ns.CreateText(row, "OVERLAY", "GameFontHighlight")
	row.Name:SetPoint("TOPLEFT", 42, -4)
	row.Name:SetPoint("RIGHT", -110, 0)
	row.Name:SetJustifyH("LEFT")
	row.Name:SetWordWrap(false)
	row.Sub = ns.CreateText(row, "OVERLAY", "GameFontHighlightSmall")
	row.Sub:SetPoint("TOPLEFT", row.Name, "BOTTOMLEFT", 0, -3)
	row.Sub:SetPoint("RIGHT", -110, 0)
	row.Sub:SetJustifyH("LEFT")
	row.Sub:SetWordWrap(false)
	ns.Color(row.Sub, C.GREY)
	row.Price = ns.CreateText(row, "OVERLAY", "GameFontHighlightSmall")
	row.Price:SetPoint("RIGHT", -4, 0)
	row.Price:SetJustifyH("RIGHT")
	row:SetScript("OnClick", function(self)
		local item = ns.GetItem(self.itemID)
		if item and ns.HasAuctionator() and AuctionHouseFrame and AuctionHouseFrame:IsShown() then
			ns.AuctionSearch({ item.name })
		elseif item and IsModifiedClick("CHATLINK") and ChatEdit_InsertLink then
			ChatEdit_InsertLink(item.link)
		end
	end)
	row:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetItemByID(self.itemID)
		GameTooltip:AddLine(" ")
		GameTooltip:AddLine(self.why or "", 1, 0.82, 0, true)
		GameTooltip:AddLine(ns.HasAuctionator() and L.AH_ROW_HINT or L.AH_NO_AUCTIONATOR, 0.6, 0.6, 0.6, true)
		GameTooltip:Show()
	end)
	return row
end

function ns.Content:AuctionRow(entry, item)
	local row = self:Acquire("auction", CreateAuctionRow)
	row:SetPoint("TOPLEFT", self.child, "TOPLEFT", 0, -self.y)
	row:SetWidth(self.width)
	row.Bg:Hide()
	row.itemID = entry.id
	row.why = T(entry.why)
	row.Icon.itemID = entry.id
	row.Icon.Icon:SetTexture(item and item.icon or 134400)
	row.Icon.Border:SetVertexColor(QualityColor(item and item.quality))
	row.Name:SetText(item and item.name or ("#" .. entry.id))
	row.Name:SetTextColor(QualityColor(item and item.quality))
	row.Sub:SetText(SlotName(item and item.equipLoc) .. ", " .. L.LEVEL_SHORT:format(tostring(entry.req)) .. " – " .. (row.why or ""))
	local price = ns.AuctionPrice(entry.id)
	if price and GetMoneyString then
		row.Price:SetText(GetMoneyString(price, true))
	else
		row.Price:SetText(ns.HasAuctionator() and L.AH_NO_PRICE or "")
	end
	row:Show()
	self.y = self.y + 44
	return row
end

---------------------------------------------------------------------------
-- Tabs
---------------------------------------------------------------------------

local function LevelWindow()
	local level = UnitLevel("player")
	if showAll then
		return 1, 60
	end
	return math.max(1, level - LEVELS_BELOW), math.min(60, level + LEVELS_ABOVE)
end

local function RenderClassQuests(c)
	local groups = ns.ClassQuestGroups()
	if #groups == 0 then
		c:Text(L.NO_QUEST_DATA, "GameFontHighlight", C.GREY)
		return
	end
	c:Text(L.CLASS_QUESTS_INTRO, "GameFontHighlightSmall", C.GREY)
	frame.guideQuests = {}
	for _, group in ipairs(groups) do
		local open, doneCount = {}, 0
		for _, entry in ipairs(group.quests) do
			if entry.status == "done" then
				doneCount = doneCount + 1
			end
			if entry.status ~= "done" or showAll then
				table.insert(open, entry)
			end
			if entry.status ~= "done" then
				table.insert(frame.guideQuests, entry.questID)
			end
		end
		if #group.quests > 0 then
			local title = group.band and T(group.band.title) or L.OTHER_CLASS_QUESTS
			if group.band and group.band.must then
				title = title .. "  |cffff8040" .. L.MUST_HAVE .. "|r"
			end
			c:Header(title)
			if group.band and T(group.band.note) ~= "" then
				c:Text(T(group.band.note), "GameFontHighlightSmall", C.WHITE)
			end
			if doneCount > 0 then
				c:Text(L.QUESTS_DONE:format(doneCount, #group.quests), "GameFontHighlightSmall", C.GREEN)
			end
			for _, entry in ipairs(open) do
				c:QuestRow(entry.questID, entry.quest, entry.status)
			end
		end
	end
end

local function RenderGear(c, build)
	local from, to = LevelWindow()
	local candidates, loading = ns.GearCandidates(build, from, to)
	c:Text(L.GEAR_INTRO:format(from, to, T(build and build.name) or ""), "GameFontHighlightSmall", C.GREY)
	if loading > 0 then
		c:Text(L.ITEMS_LOADING:format(loading), "GameFontHighlightSmall", C.BLUE)
	end
	local now, later, rest = {}, {}, 0
	for _, candidate in ipairs(candidates) do
		if candidate.gain <= 0 then
			rest = rest + 1
		elseif candidate.reachable then
			table.insert(now, candidate)
		else
			table.insert(later, candidate)
		end
	end
	frame.topUpgrades = {}
	c:Header(L.GEAR_UPGRADES)
	if #now == 0 then
		c:Text(L.GEAR_NONE, "GameFontHighlight", C.GREY)
	else
		c:Text(L.MUST_HAVE_HINT:format(math.min(TOP_UPGRADES, #now)), "GameFontHighlightSmall", C.GOLD)
	end
	for i, candidate in ipairs(now) do
		if i > MAX_GEAR_ROWS then
			break
		end
		c:GearRow(candidate, i <= TOP_UPGRADES)
		if i <= TOP_UPGRADES then
			table.insert(frame.topUpgrades, candidate)
		end
	end
	if #later > 0 then
		c:Header(L.GEAR_LATER)
		c:Text(L.GEAR_LATER_HINT, "GameFontHighlightSmall", C.GREY)
		for i, candidate in ipairs(later) do
			if i > MAX_GEAR_ROWS then
				break
			end
			c:GearRow(candidate, false)
		end
	end
	if rest > 0 then
		c:Space(4)
		c:Text(L.GEAR_NOT_BETTER:format(rest), "GameFontHighlightSmall", C.GREY)
	end
end

local function RenderAuction(c)
	local level = UnitLevel("player")
	local bracket = ns.AuctionBracket(level)
	frame.auctionNames = {}
	if not bracket then
		c:Text(L.AH_NONE, "GameFontHighlight", C.GREY)
		return
	end
	c:Text(L.AH_INTRO, "GameFontHighlightSmall", C.GREY)
	c:Header(L.AH_BRACKET:format(bracket.from, bracket.to))
	for _, entry in ipairs(bracket.items) do
		local item = ns.GetItem(entry.id)
		c:AuctionRow(entry, item)
		if item then
			table.insert(frame.auctionNames, item.name)
		end
	end
	local data = ns.GetQuestData()
	if data.suffixes and #data.suffixes > 0 then
		c:Header(L.AH_SUFFIXES)
		local lines = {}
		for _, s in ipairs(data.suffixes) do
			table.insert(lines, ("|cffffd100%s|r – %s"):format(T(s.name), T(s.why)))
		end
		c:Bullets(lines)
	end
	if data.auctionNote then
		c:Space(4)
		c:Text(T(data.auctionNote), "GameFontHighlightSmall", C.GREY)
	end
end

---------------------------------------------------------------------------
-- Footer buttons
---------------------------------------------------------------------------

local function GuidelimeClassQuests()
	local level = UnitLevel("player")
	local quests = {}
	for _, questID in ipairs(frame.guideQuests or {}) do
		table.insert(quests, questID)
	end
	local name = ns.RegisterGuidelimeGuide(L.GUIDE_CLASS_QUESTS:format(ns.ClassName()), quests, level, 60)
	ns.Print(name and L.GUIDE_REGISTERED:format(name) or L.GUIDE_FAILED)
end

local function GuidelimeGear()
	local quests, seen = {}, {}
	local maxLevel = UnitLevel("player")
	for _, c in ipairs(frame.topUpgrades or {}) do
		if not seen[c.questID] then
			seen[c.questID] = true
			table.insert(quests, c.questID)
			maxLevel = math.max(maxLevel, c.quest.min)
		end
	end
	local name = ns.RegisterGuidelimeGuide(L.GUIDE_GEAR_QUESTS:format(ns.ClassName()), quests, UnitLevel("player"), maxLevel)
	ns.Print(name and L.GUIDE_REGISTERED:format(name) or L.GUIDE_FAILED)
end

local function WaypointsForUpgrades()
	local count = 0
	for _, c in ipairs(frame.topUpgrades or {}) do
		local giver = ns.QuestGivers(c.quest)[1]
		if giver and ns.SetWaypoint(giver.map, giver.x, giver.y, giver.name .. ": " .. c.item.name, true) then
			count = count + 1
			if ns.WaypointProvider() ~= "TomTom" then
				break -- the game's map holds a single pin
			end
		end
	end
	ns.Print(L.WAYPOINTS_SET:format(count))
end

local function UpdateFooter()
	local b1, b2, check = frame.Button1, frame.Button2, frame.ShowAll
	b1:Show()
	b2:Show()
	b1:Enable()
	b2:Enable()
	if currentTab == 1 then
		check.Label:SetText(L.SHOW_COMPLETED)
		b1:SetText(L.BUTTON_GUIDELIME)
		b1.onClick = GuidelimeClassQuests
		b1.tooltip = ns.HasGuidelime() and L.GUIDELIME_TOOLTIP or L.GUIDELIME_MISSING
		b1:SetEnabled(ns.HasGuidelime())
		b2:Hide()
	elseif currentTab == 2 then
		check.Label:SetText(L.SHOW_ALL_LEVELS)
		b1:SetText(L.BUTTON_GUIDELIME)
		b1.onClick = GuidelimeGear
		b1.tooltip = ns.HasGuidelime() and L.GUIDELIME_TOOLTIP or L.GUIDELIME_MISSING
		b1:SetEnabled(ns.HasGuidelime() and #(frame.topUpgrades or {}) > 0)
		b2:SetText(L.BUTTON_WAYPOINTS)
		b2.onClick = WaypointsForUpgrades
		b2.tooltip = L["WAYPOINT_VIA_" .. (ns.WaypointProvider() or "NONE"):upper()]
		b2:SetEnabled(#(frame.topUpgrades or {}) > 0)
	else
		check.Label:SetText(L.SHOW_ALL_LEVELS)
		local ahOpen = AuctionHouseFrame and AuctionHouseFrame:IsShown()
		b1:SetText(L.BUTTON_AH_SEARCH)
		b1.onClick = function()
			ns.AuctionSearch(frame.auctionNames or {})
		end
		b1.tooltip = ns.HasAuctionator() and (ahOpen and L.AH_SEARCH_TOOLTIP or L.AH_CLOSED) or L.AH_NO_AUCTIONATOR
		b1:SetEnabled(ns.HasAuctionator() and ahOpen and #(frame.auctionNames or {}) > 0)
		b2:SetText(L.BUTTON_AH_LIST)
		b2.onClick = function()
			local listName = "Talent Compass " .. ns.ClassName() .. " " .. UnitLevel("player")
			local ok = ns.AuctionShoppingList(listName, frame.auctionNames or {})
			ns.Print(ok and L.AH_LIST_CREATED:format(listName) or L.AH_NO_AUCTIONATOR)
		end
		b2.tooltip = ns.HasAuctionator() and L.AH_LIST_TOOLTIP or L.AH_NO_AUCTIONATOR
		b2:SetEnabled(ns.HasAuctionator() and #(frame.auctionNames or {}) > 0)
	end
	check:SetChecked(showAll)
	check:SetShown(currentTab ~= 3)
end

---------------------------------------------------------------------------
-- Window
---------------------------------------------------------------------------

function ns.ClassName()
	return (UnitClass("player"))
end

local function Render(keepScroll)
	if not frame or not frame:IsShown() then
		return
	end
	local build = ns.GetActiveBuild()
	local level = UnitLevel("player")
	frame.Summary:SetText(L.QUESTS_SUMMARY:format(ns.ClassName(), level, ns.PlayerSide() == "H" and FACTION_HORDE or FACTION_ALLIANCE, T(build and build.name) or "-"))
	local c = frame.content
	c:Clear()
	if currentTab == 1 then
		RenderClassQuests(c)
	elseif currentTab == 2 then
		RenderGear(c, build)
	else
		RenderAuction(c)
	end
	c:Finish(keepScroll)
	UpdateFooter()
end

local renderPending = false
local function RequestRender()
	if renderPending or not frame or not frame:IsShown() then
		return
	end
	renderPending = true
	C_Timer.After(0.3, function()
		renderPending = false
		Render(true)
	end)
end
ns.OnQuestDataLoaded = RequestRender

local function CreateFooterButton(parent)
	local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
	b:SetSize(150, 22)
	b:SetScript("OnClick", function(self)
		if self.onClick then
			self.onClick()
		end
	end)
	b:SetMotionScriptsWhileDisabled(true)
	b:SetScript("OnEnter", function(self)
		if self.tooltip then
			GameTooltip:SetOwner(self, "ANCHOR_TOP")
			GameTooltip:SetText(self.tooltip, 1, 1, 1, 1, true)
			GameTooltip:Show()
		end
	end)
	b:SetScript("OnLeave", GameTooltip_Hide)
	return b
end

local function CreateWindow()
	frame = CreateFrame("Frame", "TalentCompassQuests", UIParent, "PortraitFrameTemplate")
	frame:SetSize(WIDTH, HEIGHT)
	frame:SetPoint("CENTER", -200, 0)
	frame:SetToplevel(true)
	frame:SetMovable(true)
	frame:SetClampedToScreen(true)
	frame:EnableMouse(true)
	frame:SetFrameStrata("HIGH")
	frame:Hide()
	if frame.SetPortraitToAsset then
		frame:SetPortraitToAsset("Interface\\Icons\\INV_Misc_Map_01")
	end
	local drag = frame.TitleContainer or frame
	drag:EnableMouse(true)
	drag:RegisterForDrag("LeftButton")
	drag:SetScript("OnDragStart", function()
		frame:StartMoving()
	end)
	drag:SetScript("OnDragStop", function()
		frame:StopMovingOrSizing()
	end)

	frame.Summary = ns.CreateText(frame, "OVERLAY", "GameFontNormal")
	frame.Summary:SetPoint("TOPLEFT", 64, -34)
	frame.Summary:SetPoint("RIGHT", -16, 0)
	frame.Summary:SetJustifyH("LEFT")
	frame.Summary:SetWordWrap(false)

	local tabKeys = { "TAB_CLASS_QUESTS", "TAB_QUEST_GEAR", "TAB_AUCTION" }
	frame.Tabs = {}
	for i, key in ipairs(tabKeys) do
		local tab = CreateFrame("Button", "TalentCompassQuestsTab" .. i, frame, "PanelTopTabButtonTemplate")
		tab:SetID(i)
		tab.textKey = key
		tab:SetText(L[key])
		if i == 1 then
			tab:SetPoint("TOPLEFT", frame, "TOPLEFT", 16, -58)
		else
			tab:SetPoint("LEFT", frame.Tabs[i - 1], "RIGHT", -6, 0)
		end
		tab:SetScript("OnClick", function(self)
			PlaySound(SOUNDKIT.IG_CHARACTER_INFO_TAB)
			currentTab = self:GetID()
			PanelTemplates_SetTab(frame, currentTab)
			Render()
		end)
		frame.Tabs[i] = tab
	end
	PanelTemplates_SetNumTabs(frame, #tabKeys)
	PanelTemplates_SetTab(frame, currentTab)

	local inset = CreateFrame("Frame", nil, frame, "InsetFrameTemplate")
	inset:SetPoint("TOPLEFT", 10, -86)
	inset:SetPoint("BOTTOMRIGHT", -8, 40)
	frame.content = ns.NewContent(inset, CONTENT_WIDTH)

	local check = CreateFrame("CheckButton", nil, frame, "UICheckButtonTemplate")
	check:SetSize(24, 24)
	check:SetPoint("BOTTOMLEFT", 12, 10)
	check.Label = ns.CreateText(check, "OVERLAY", "GameFontHighlightSmall")
	check.Label:SetPoint("LEFT", check, "RIGHT", 2, 1)
	check:SetScript("OnClick", function(self)
		showAll = self:GetChecked() and true or false
		Render()
	end)
	frame.ShowAll = check

	frame.Button2 = CreateFooterButton(frame)
	frame.Button2:SetPoint("BOTTOMRIGHT", -12, 12)
	frame.Button1 = CreateFooterButton(frame)
	frame.Button1:SetPoint("RIGHT", frame.Button2, "LEFT", -6, 0)

	tinsert(UISpecialFrames, "TalentCompassQuests")
	frame:SetScript("OnShow", function()
		for _, tab in ipairs(frame.Tabs) do
			tab:SetText(L[tab.textKey])
			PanelTemplates_TabResize(tab, 6)
		end
		if frame.SetTitle then
			frame:SetTitle(L.QUESTS_TITLE)
		end
		Render()
	end)

	local events = CreateFrame("Frame", nil, frame)
	for _, e in ipairs({
		"QUEST_ACCEPTED", "QUEST_TURNED_IN", "QUEST_REMOVED", "PLAYER_EQUIPMENT_CHANGED",
		"PLAYER_LEVEL_UP", "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED",
	}) do
		pcall(events.RegisterEvent, events, e)
	end
	events:SetScript("OnEvent", RequestRender)
end

function ns.ToggleQuests(tab)
	if not ns.GetQuestData() then
		ns.Print(L.NO_QUEST_DATA)
		return
	end
	if not frame then
		CreateWindow()
	end
	if tab then
		currentTab = tab
		PanelTemplates_SetTab(frame, currentTab)
	end
	if frame:IsShown() and not tab then
		frame:Hide()
	else
		frame:Show()
		Render()
	end
end

-- Keeps a Guidelime guide with the class quests of this character in Guidelime's guide list.
local function RegisterClassGuide()
	local data = ns.GetQuestData()
	if not data or not ns.HasGuidelime() then
		return
	end
	local quests = {}
	for _, questID in ipairs(data.classQuests or {}) do
		local quest = data.quests[questID]
		if quest and ns.QuestForPlayer(quest) and quest.min >= 10 then
			table.insert(quests, questID)
		end
	end
	ns.RegisterGuidelimeGuide(L.GUIDE_CLASS_QUESTS:format(ns.ClassName()), quests, 10, 60)
end

local login = CreateFrame("Frame")
login:RegisterEvent("PLAYER_LOGIN")
login:SetScript("OnEvent", function()
	C_Timer.After(5, RegisterClassGuide)
end)
