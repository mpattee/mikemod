-- The gear window (/mm show, or the button in the settings panel): the gear you have on and in your bags, the specs whose
-- best set uses each piece, and a Disenchant button next to the ones in your bags that no
-- spec uses. While a vendor is open those get a Sell button too. Bank gear is listed when a spec uses it, since it can be why something in
-- your bags is unused.
--
-- The window has an "All" tab with that list, and a tab for each spec with its best set and
-- a button to equip it.
--
-- An addon can't cast a spell itself, so each button is one of the game's secure buttons:
-- your click casts Disenchant, aimed at that item's bag slot. Disenchanting can't be
-- undone, so a button does nothing until PreClick has checked it's safe, and an item
-- there's some reason to keep needs Shift held down.
--
-- Secure buttons can't be changed in combat, so the window closes when a fight starts.

local _, ns = ...

local DISENCHANT_SPELL_ID = 13262
local ITEM_CLASS_WEAPON, ITEM_CLASS_ARMOR = 2, 4
local UNCOMMON, EPIC = 2, 4 -- the item qualities that can be disenchanted, lowest and highest
local ROW_HEIGHT, HEADER_HEIGHT = 36, 24
local SETTLE_TIME = 0.6 -- seconds a button ignores clicks after its row changes to another item

-- Gear that Pawn may leave unscored even for a spec that uses it: a trinket with only a
-- proc, a warrior's gun, a rogue's off-hand dagger. For these a score of 0 proves nothing.
local OFTEN_UNSCORED = {
	INVTYPE_TRINKET = true, INVTYPE_RANGED = true, INVTYPE_RANGEDRIGHT = true,
	INVTYPE_THROWN = true, INVTYPE_RELIC = true, INVTYPE_WEAPONOFFHAND = true,
}

-- The window's headings, in order, and the kinds of item under each. All the weapons that
-- can go in the main hand are together, so a two-hander can be compared with a one-hander.
local GROUPS = {
	{ "Head", "INVTYPE_HEAD" }, { "Neck", "INVTYPE_NECK" }, { "Shoulder", "INVTYPE_SHOULDER" },
	{ "Back", "INVTYPE_CLOAK" }, { "Chest", "INVTYPE_CHEST", "INVTYPE_ROBE" }, { "Wrist", "INVTYPE_WRIST" },
	{ "Hands", "INVTYPE_HAND" }, { "Waist", "INVTYPE_WAIST" }, { "Legs", "INVTYPE_LEGS" },
	{ "Feet", "INVTYPE_FEET" }, { "Rings", "INVTYPE_FINGER" }, { "Trinkets", "INVTYPE_TRINKET" },
	{ "Main hand", "INVTYPE_WEAPON", "INVTYPE_WEAPONMAINHAND", "INVTYPE_2HWEAPON" },
	{ "Off hand", "INVTYPE_WEAPONOFFHAND", "INVTYPE_SHIELD", "INVTYPE_HOLDABLE" },
	{ "Ranged", "INVTYPE_RANGED", "INVTYPE_RANGEDRIGHT", "INVTYPE_THROWN", "INVTYPE_RELIC" },
	{ "Other" },
}
local groupOf = {} -- [equipLoc] = index into GROUPS
for i, group in ipairs(GROUPS) do
	for j = 2, #group do groupOf[group[j]] = i end
end

local window
local rows, headers, checks, tabs = {}, {}, {}, {}
local selected -- the ID of the spec whose tab is open, or nil for the All tab

local function CanDisenchant()
	for _, known in ipairs({ IsPlayerSpell or false, IsSpellKnown or false }) do
		if known and known(DISENCHANT_SPELL_ID) then return true end
	end
	return false
end

local function VendorOpen()
	return MerchantFrame ~= nil and MerchantFrame:IsShown() and true or false
end

local function IsScored(piece, specs)
	for _, spec in ipairs(specs) do
		if piece.data and (PawnGetSingleValueFromItem(piece.data, spec.scale) or 0) > 0 then return true end
	end
	return false
end

-- Returns why an unused item might be worth keeping, or nil if there's no sign of it.
local function ReasonToKeep(piece, quality, specs)
	local level = UnitLevel("player")
	if piece.minLevel > level then return ("needs level %d, may be an upgrade later"):format(piece.minLevel) end
	local set = ns.SetOf(piece.link)
	if set then return "part of a set: " .. set end
	if OFTEN_UNSCORED[piece.equipLoc] and not IsScored(piece, specs) then return "Pawn can't score it" end
	if quality >= EPIC then return "epic" end
end

-- Lists the gear for the window by slot, and within a slot what you're wearing first, then
-- the other used pieces. Each entry is
--   { piece, name, group, specs, status, keep, disenchant, price }
-- group is an index into GROUPS.
-- specs is the names of the specs that use it. status is "used", "unused" or
-- "profession". keep is a reason to think twice about an unused item, or nil. disenchant
-- is true for an unused item in the bags of a kind that can be disenchanted.
-- price is what a vendor pays for an unused item in the bags, or nil if they won't buy it.
function ns.GearEntries(gear, specs)
	local users = ns.SpecsUsing(gear, specs)
	local entries = {}
	for _, piece in ipairs(gear) do
		if not piece.bank or users[piece] then
			local name, _, quality, _, _, _, _, _, _, _, price = C_Item.GetItemInfo(piece.link)
			local _, _, _, _, _, classID = C_Item.GetItemInfoInstant(piece.link)
			local entry = { piece = piece, name = name or "", group = groupOf[piece.equipLoc] or #GROUPS,
				specs = users[piece] or {}, status = "unused" }
			if #entry.specs > 0 then
				entry.status = "used"
			elseif ns.IsProfessionGear(piece.link) then
				entry.status = "profession"
			elseif not piece.equipped then
				quality = quality or 0
				entry.keep = ReasonToKeep(piece, quality, specs)
				if price and price > 0 then entry.price = price end
				entry.disenchant = (classID == ITEM_CLASS_WEAPON or classID == ITEM_CLASS_ARMOR)
					and quality >= UNCOMMON and quality <= EPIC
			end
			entries[#entries + 1] = entry
		end
	end

	local function Rank(entry)
		if entry.piece.equipped then return 1 end
		if entry.status == "used" then return entry.piece.bank and 3 or 2 end
		if entry.status == "profession" then return 4 end
		return entry.keep and 5 or 6
	end
	table.sort(entries, function(a, b)
		if a.group ~= b.group then return a.group < b.group end
		if Rank(a) ~= Rank(b) then return Rank(a) < Rank(b) end
		if a.name ~= b.name then return a.name < b.name end
		-- Two of the same item. Bank gear has no bag while the bank is closed.
		local bagA, bagB = a.piece.bag or 0, b.piece.bag or 0
		if bagA ~= bagB then return bagA < bagB end
		return (a.piece.bagSlot or a.piece.equipped or 0) < (b.piece.bagSlot or b.piece.equipped or 0)
	end)
	return entries
end

local function StatusText(entry)
	local where = entry.piece.equipped and "Equipped - " or entry.piece.bank and "In bank - " or ""
	if entry.status == "used" then return where .. "|cff40ff40" .. table.concat(entry.specs, ", ") .. "|r" end
	if entry.status == "profession" then return where .. "|cff80c0ffProfession gear|r" end
	if entry.keep then return "|cffffd100Unused - " .. entry.keep .. "|r" end
	return where .. "|cff808080Unused|r"
end

-- Lists a spec's best set for its tab, in slot order, as entries like GearEntries makes
-- with the row's text filled in. Returns the entries, a summary of the scores, and the
-- lines about set bonuses.
function ns.SetEntries(gear, spec)
	local items = ns.ScoreGear(gear, spec.scale)
	local plan, total, forced = ns.BuildPlan(spec, items)
	local entries = {}
	for _, order in ipairs(ns.SLOT_ORDER) do
		local slot, label = order[1], order[2]
		local item = plan[slot]
		if item then
			local where
			if item.equipped == slot then
				where = "|cff808080equipped|r"
			else
				where = item.equipped and "worn in another slot" or item.bank and "in bank" or "in bags"
				local current = GetInventoryItemLink("player", slot)
				where = "|cff40ff40" .. where .. "|r" .. (current and ", replaces " .. current or "")
			end
			entries[#entries + 1] = { piece = item.piece, text = ("%s, %.1f - %s"):format(label, item.score, where) }
		end
	end

	local notes = {}
	local _, bonuses = ns.ScoredBonuses(plan, spec.scale)
	for _, bonus in ipairs(bonuses) do
		notes[#notes + 1] = ("Set bonus: %s (%s), %.1f"):format(bonus.set, table.concat(bonus.thresholds, ", "), bonus.value)
	end
	if ns.db.setWarnings then
		for _, line in ipairs(ns.SetNotes(spec, items, plan, forced)) do notes[#notes + 1] = line end
	end
	local summary = ("Best set %.1f, wearing now %.1f"):format(total, ns.WornValue(spec, items))
	return entries, summary, notes
end

-- Returns true if a click on one of this row's buttons should act on its item now. verb
-- is what the button does, for the message.
local function ClickAllowed(row, verb)
	local entry = row.entry
	if not entry or InCombatLockdown() then return false end
	-- The list moves up when an item goes, putting the next one under the mouse.
	if GetTime() - row.changedAt < SETTLE_TIME then return false end
	if UnitCastingInfo and UnitCastingInfo("player") then return false end
	if entry.keep and not IsShiftKeyDown() then
		ns.Print(("hold Shift to %s %s (%s)."):format(verb, entry.piece.link, entry.keep))
		return false
	end
	-- The item may have been moved since the list was made.
	return C_Container.GetContainerItemLink(entry.piece.bag, entry.piece.bagSlot) == entry.piece.link
end

local function CreateRow(parent)
	local row = CreateFrame("Frame", nil, parent)
	row:SetSize(500, ROW_HEIGHT)
	row:EnableMouse(true)
	row.changedAt = 0

	row.icon = row:CreateTexture(nil, "ARTWORK")
	row.icon:SetSize(30, 30)
	row.icon:SetPoint("LEFT", 4, 0)

	row.title = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	row.title:SetPoint("TOPLEFT", row.icon, "TOPRIGHT", 8, -1)
	row.title:SetJustifyH("LEFT")
	row.title:SetWordWrap(false)

	row.status = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	row.status:SetPoint("BOTTOMLEFT", row.icon, "BOTTOMRIGHT", 8, 1)
	row.status:SetJustifyH("LEFT")
	row.status:SetWordWrap(false)

	row:SetScript("OnEnter", function(self)
		if not self.entry then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		local piece = self.entry.piece
		if piece.equipped then
			GameTooltip:SetInventoryItem("player", piece.equipped)
		elseif piece.bank then
			GameTooltip:SetHyperlink(piece.link)
		else
			GameTooltip:SetBagItem(piece.bag, piece.bagSlot)
		end
		GameTooltip:Show()
	end)
	row:SetScript("OnLeave", function() GameTooltip:Hide() end)

	local button = CreateFrame("Button", nil, row, "SecureActionButtonTemplate,UIPanelButtonTemplate")
	button:SetSize(92, 22)
	button:SetPoint("RIGHT", -4, 0)
	button:RegisterForClicks("LeftButtonUp")
	button:SetAttribute("useOnKeyDown", false)
	button:SetAttribute("spell", DISENCHANT_SPELL_ID)
	-- With no type set, a click does nothing. PreClick sets it for one click only.
	button:SetScript("PreClick", function(self)
		if InCombatLockdown() then return end
		self:SetAttribute("type", nil)
		if row.entry and row.entry.disenchant and ClickAllowed(row, "disenchant") then
			self:SetAttribute("target-bag", row.entry.piece.bag)
			self:SetAttribute("target-slot", row.entry.piece.bagSlot)
			self:SetAttribute("type", "spell")
		end
	end)
	button:SetScript("PostClick", function(self)
		if not InCombatLockdown() then self:SetAttribute("type", nil) end
	end)
	button:SetScript("OnEnter", function(self)
		local entry = row.entry
		if not entry then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText("Disenchant")
		if entry.keep then
			GameTooltip:AddLine("Hold Shift and click. This one might be worth keeping: " .. entry.keep .. ".", 1, 0.82, 0, true)
		end
		GameTooltip:AddLine("This destroys the item and can't be undone.", 1, 1, 1, true)
		GameTooltip:Show()
	end)
	button:SetScript("OnLeave", function() GameTooltip:Hide() end)
	row.button = button

	local sell = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
	sell:SetSize(80, 22)
	sell:SetScript("OnClick", function()
		local entry = row.entry
		-- With no vendor open, using an item would equip it instead of selling it.
		if entry and entry.price and VendorOpen() and ClickAllowed(row, "sell") then
			C_Container.UseContainerItem(entry.piece.bag, entry.piece.bagSlot)
		end
	end)
	sell:SetScript("OnEnter", function(self)
		local entry = row.entry
		if not entry or not entry.price then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText("Sell")
		if entry.keep then
			GameTooltip:AddLine("Hold Shift and click. This one might be worth keeping: " .. entry.keep .. ".", 1, 0.82, 0, true)
		end
		local coins = GetCoinTextureString or (C_CurrencyInfo and C_CurrencyInfo.GetCoinTextureString)
		if coins then GameTooltip:AddLine(coins(entry.price), 1, 1, 1) end
		GameTooltip:Show()
	end)
	sell:SetScript("OnLeave", function() GameTooltip:Hide() end)
	row.sell = sell
	return row
end

local function CreateHeader(parent)
	local header = parent:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	header:SetHeight(HEADER_HEIGHT)
	header:SetJustifyV("MIDDLE")
	return header
end

local function CreateWindow()
	window = CreateFrame("Frame", "MikeModGearFrame", UIParent, "BasicFrameTemplateWithInset")
	window:Hide()
	window:SetSize(550, 520)
	window:SetPoint("CENTER")
	window:SetFrameStrata("HIGH")
	window:SetClampedToScreen(true)
	window:SetMovable(true)
	window:EnableMouse(true)
	window:RegisterForDrag("LeftButton")
	window:SetScript("OnDragStart", window.StartMoving)
	window:SetScript("OnDragStop", window.StopMovingOrSizing)
	table.insert(UISpecialFrames, "MikeModGearFrame") -- Escape closes it

	local title = window:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	title:SetPoint("TOP", 0, -6)
	title:SetText("MikeMod - your gear")

	local scroll = CreateFrame("ScrollFrame", nil, window, "UIPanelScrollFrameTemplate")
	scroll:SetPoint("TOPLEFT", 12, -88)
	scroll:SetPoint("BOTTOMRIGHT", -34, 32)
	window.list = CreateFrame("Frame", nil, scroll)
	window.list:SetSize(500, 1)
	scroll:SetScrollChild(window.list)

	window.scroll = scroll

	-- Set bonus lines, under a spec's set.
	window.notes = window.list:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	window.notes:SetWidth(490)
	window.notes:SetJustifyH("LEFT")
	window.notes:SetSpacing(3)

	-- A spec tab has these where the All tab has its checkboxes.
	window.summary = window:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	window.summary:SetPoint("TOPLEFT", 18, -65)
	window.equip = CreateFrame("Button", nil, window, "UIPanelButtonTemplate")
	window.equip:SetSize(110, 22)
	window.equip:SetPoint("TOPRIGHT", -34, -60)
	window.equip:SetText("Equip")
	window.equip:SetScript("OnClick", function()
		for _, spec in ipairs(ns.GetSpecs()) do
			if spec.id == selected then ns.EquipSpec(spec) end
		end
	end)

	window.footer = window:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	window.footer:SetPoint("BOTTOMLEFT", 14, 11)
end

local Refresh

-- Shows the tabs: All, then each of the class's specs. The open one is greyed out.
local function UpdateTabs()
	local x = 14
	local function Tab(index, id, text, width)
		local tab = tabs[index]
		if not tab then
			tab = CreateFrame("Button", nil, window, "UIPanelButtonTemplate")
			tab:SetSize(width, 24)
			tab:SetPoint("TOPLEFT", x, -30)
			tab:SetScript("OnClick", function(self)
				selected = self.id
				window.scroll:SetVerticalScroll(0)
				UpdateTabs()
				Refresh()
			end)
			tabs[index] = tab
		end
		x = x + width + 2
		tab.id = id
		tab:SetText(text)
		tab:SetEnabled(selected ~= id)
	end
	Tab(1, nil, "All", 56)
	for i, spec in ipairs(ns.GetSpecs()) do Tab(i + 1, spec.id, spec.name, 114) end
end

-- Shows a checkbox for each of the class's specs along the top.
local function UpdateChecks()
	for i, spec in ipairs(ns.GetSpecs()) do
		local check = checks[i]
		if not check then
			check = CreateFrame("CheckButton", nil, window, "UICheckButtonTemplate")
			check:SetSize(24, 24)
			check:SetPoint("TOPLEFT", 14 + (i - 1) * 130, -60)
			check.label = check:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
			check.label:SetPoint("LEFT", check, "RIGHT", 2, 0)
			check.label:SetWidth(100)
			check.label:SetJustifyH("LEFT")
			check.label:SetWordWrap(false)
			check:SetScript("OnClick", function(self)
				if not ns.TrackSpec(self.spec, self:GetChecked() and true or false) then
					ns.Print("at least one spec has to be ticked.")
				end
				UpdateChecks()
				Refresh()
			end)
			checks[i] = check
		end
		check.spec = spec
		check.label:SetText(spec.name)
		check:SetChecked(ns.IsSpecTracked(spec))
	end
end

function Refresh()
	if not window or not window:IsShown() or InCombatLockdown() then return end

	local specs = ns.TrackedSpecs()
	local gear, pending = ns.ScanGear()
	-- With gear missing from the list, something could look unused that isn't.
	local loaded = pending == 0
	local spec
	for _, candidate in ipairs(ns.GetSpecs()) do
		if candidate.id == selected then spec = candidate end
	end
	local entries, summary, notes = {}, "", {}
	if loaded and spec then
		entries, summary, notes = ns.SetEntries(gear, spec)
	elseif loaded then
		entries = ns.GearEntries(gear, specs)
	end
	for _, check in ipairs(checks) do check:SetShown(not spec) end
	window.summary:SetShown(spec ~= nil)
	window.summary:SetText(summary)
	window.equip:SetShown(spec ~= nil)
	window.equip:SetEnabled(loaded)
	local canDisenchant, vendorOpen = CanDisenchant(), VendorOpen()
	-- The text gets the room the buttons don't need.
	local textWidth = 450
	if not spec and canDisenchant then textWidth = textWidth - 96 end
	if not spec and vendorOpen then textWidth = textWidth - 84 end

	local unused, y, headerCount, group = 0, 0, 0, nil
	for i, entry in ipairs(entries) do
		if entry.group and entry.group ~= group then
			group = entry.group
			headerCount = headerCount + 1
			local header = headers[headerCount] or CreateHeader(window.list)
			headers[headerCount] = header
			header:SetPoint("TOPLEFT", 4, -y)
			header:SetText(GROUPS[group][1])
			header:Show()
			y = y + HEADER_HEIGHT
		end

		local row = rows[i] or CreateRow(window.list)
		rows[i] = row
		local old = row.entry and row.entry.piece
		if not old or old.link ~= entry.piece.link or old.bag ~= entry.piece.bag or old.bagSlot ~= entry.piece.bagSlot
			or old.equipped ~= entry.piece.equipped or row.y ~= y then
			row.changedAt = GetTime()
		end
		row.y = y
		row:SetPoint("TOPLEFT", 0, -y)
		y = y + ROW_HEIGHT
		row.entry = entry
		row.icon:SetTexture((select(5, C_Item.GetItemInfoInstant(entry.piece.link))))
		row.title:SetText(entry.piece.link)
		row.status:SetText(entry.text or StatusText(entry))
		row.button:SetText(entry.keep and "Shift + DE" or "Disenchant")
		row.button:SetShown(canDisenchant and entry.disenchant or false)
		row.sell:SetText(entry.keep and "Shift + Sell" or "Sell")
		row.sell:ClearAllPoints()
		row.sell:SetPoint("RIGHT", canDisenchant and -100 or -4, 0)
		row.sell:SetShown(vendorOpen and entry.price ~= nil)
		row.title:SetWidth(textWidth)
		row.status:SetWidth(textWidth)
		row:Show()
		if entry.status == "unused" and not entry.piece.equipped then unused = unused + 1 end
	end
	for i = #entries + 1, #rows do
		rows[i].entry = nil
		rows[i]:Hide()
	end
	for i = headerCount + 1, #headers do headers[i]:Hide() end
	window.notes:SetText(table.concat(notes, "\n"))
	window.notes:SetShown(#notes > 0)
	if #notes > 0 then
		window.notes:SetPoint("TOPLEFT", 6, -(y + 8))
		y = y + 16 + window.notes:GetStringHeight()
	end
	window.list:SetHeight(math.max(y, 1))

	if pending > 0 then
		window.footer:SetText("Loading items...")
		C_Timer.After(0.5, Refresh)
		return
	end
	local footer = spec and "Counts your bank too. Its gear is only equipped while the bank is open."
		or ("%d item(s), %d unused in your bags."):format(#entries, unused)
	if not ns.BankSeen() then footer = footer .. " Open your bank once to count its gear." end
	if not canDisenchant and not spec then footer = footer .. " This character can't disenchant." end
	window.footer:SetText(footer)
end

function ns.ShowGearList()
	if InCombatLockdown() then
		ns.Print("the gear window can't be opened in combat.")
		return
	end
	if not (PawnGetItemData and PawnCommon and PawnCommon.Scales) then
		ns.Print("Pawn isn't ready yet. Try again in a moment.")
		return
	end
	-- Without a scale to score with, every item would look unused.
	if #ns.GetSpecs() == 0 then
		ns.Print("Pawn has no scales for your class, so there's nothing to score gear with.")
		return
	end
	if not window then CreateWindow() end
	window:Show()
	UpdateTabs()
	UpdateChecks()
	Refresh()
end

local frame = CreateFrame("Frame")
frame:RegisterEvent("PLAYER_REGEN_DISABLED")
frame:RegisterEvent("BAG_UPDATE_DELAYED")
frame:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
frame:RegisterEvent("PLAYER_LEVEL_UP")
frame:RegisterEvent("BANKFRAME_OPENED")
frame:RegisterEvent("BANKFRAME_CLOSED")
frame:RegisterEvent("MERCHANT_SHOW")
frame:RegisterEvent("MERCHANT_CLOSED")
frame:SetScript("OnEvent", function(_, event)
	if event == "PLAYER_REGEN_DISABLED" then
		if window then window:Hide() end -- combat lockdown starts just after this event
	elseif event == "MERCHANT_SHOW" or event == "MERCHANT_CLOSED" then
		C_Timer.After(0, Refresh) -- once the vendor's window has opened or closed
	else
		Refresh()
	end
end)
