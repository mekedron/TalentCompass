local _, ns = ...

ns.COLORS = {
	GOLD = { 1, 0.82, 0 },
	GREEN = { 0.25, 0.9, 0.35 },
	GREY = { 0.6, 0.6, 0.6 },
	RED = { 1, 0.3, 0.25 },
	WHITE = { 0.92, 0.9, 0.85 },
	BLUE = { 0.31, 0.76, 0.97 },
}

function ns.Color(fs, c)
	fs:SetTextColor(c[1], c[2], c[3])
end

---------------------------------------------------------------------------
-- Scrollable content builder: a vertical list of texts and pooled row frames,
-- rebuilt from scratch on every refresh.
---------------------------------------------------------------------------

local Content = {}
Content.__index = Content
ns.Content = Content

function ns.NewContent(parent, width)
	local self = setmetatable({}, Content)
	local scroll = CreateFrame("ScrollFrame", nil, parent, "UIPanelScrollFrameTemplate")
	scroll:SetPoint("TOPLEFT", 8, -8)
	scroll:SetPoint("BOTTOMRIGHT", -28, 8)
	local child = CreateFrame("Frame", nil, scroll)
	child:SetSize(width, 10)
	scroll:SetScrollChild(child)
	self.scroll, self.child, self.width = scroll, child, width
	self.pools = {}
	self.used = {}
	self.y = 0
	return self
end

-- Returns a pooled frame of a kind, creating it with factory(parent) when the pool is empty.
function Content:Acquire(kind, factory)
	self.pools[kind] = self.pools[kind] or {}
	local widget = table.remove(self.pools[kind]) or factory(self.child)
	widget.poolKind = kind
	table.insert(self.used, widget)
	return widget
end

function Content:Clear()
	for _, widget in ipairs(self.used) do
		widget:Hide()
		widget:ClearAllPoints()
		table.insert(self.pools[widget.poolKind], widget)
	end
	wipe(self.used)
	self.y = 0
end

function Content:Finish(keepScroll)
	self.child:SetHeight(math.max(10, self.y + 8))
	if not keepScroll then
		self.scroll:SetVerticalScroll(0)
	end
	if self.scroll.UpdateScrollChildRect then
		self.scroll:UpdateScrollChildRect()
	end
end

function Content:Space(px)
	self.y = self.y + (px or 8)
end

local function CreateTextWidget(parent)
	return ns.CreateText(parent, "OVERLAY")
end

function Content:Text(text, font, color, indent)
	local fs = self:Acquire("text", CreateTextWidget)
	fs:SetFontObject(ns.Font(font or "GameFontHighlight"))
	fs:SetJustifyH("LEFT")
	fs:SetJustifyV("TOP")
	fs:SetWordWrap(true)
	fs:SetSpacing(2)
	fs:SetWidth(self.width - (indent or 0))
	fs:SetPoint("TOPLEFT", self.child, "TOPLEFT", indent or 0, -self.y)
	fs:SetText(text)
	ns.Color(fs, color or ns.COLORS.WHITE)
	fs:Show()
	self.y = self.y + fs:GetStringHeight() + 4
	return fs
end

function Content:Header(text)
	self:Space(4)
	self:Text(text, "GameFontNormalLarge", ns.COLORS.GOLD)
	self:Space(2)
end

function Content:Bullets(items, numbered)
	for i, item in ipairs(items or {}) do
		local prefix = numbered and ("|cffffd100" .. i .. ".|r ") or "|cffffd100–|r "
		self:Text(prefix .. item, "GameFontHighlight", ns.COLORS.WHITE, 6)
		self:Space(2)
	end
end
