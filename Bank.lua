-- The bank: which gear is in it, as of the last time it was open.
--
-- The game only gives out the bank's contents while the bank window is open. So they are
-- read then, and kept in MikeModCharDB.bank (saved per character) for the rest of the time.

local ADDON_NAME, ns = ...

local open = false

-- Returns the bag IDs that hold the bank's contents on this client.
local function BankBags()
	local bags = {}
	local index = Enum and Enum.BagIndex
	if index and index.CharacterBankTab_1 then
		-- Forever's bank is in tabs. Bag -1 is left out here: it can still answer, but with
		-- items the bank window doesn't show.
		local tab = 1
		while index["CharacterBankTab_" .. tab] do
			bags[#bags + 1] = index["CharacterBankTab_" .. tab]
			tab = tab + 1
		end
	else
		-- Older layout: the bank's own slots, then the bags bought for it.
		bags[1] = BANK_CONTAINER or -1
		local first = (NUM_BAG_SLOTS or 4) + 1
		for bag = first, first + (NUM_BANKBAGSLOTS or 7) - 1 do
			bags[#bags + 1] = bag
		end
	end
	return bags
end

-- Reads the gear in the bank and saves it. Only call this while the bank is open.
local function Read()
	if not MikeModCharDB then return end
	local items = {}
	for _, bag in ipairs(BankBags()) do
		for slot = 1, C_Container.GetContainerNumSlots(bag) do
			local link = C_Container.GetContainerItemLink(bag, slot)
			if link then
				local _, _, _, equipLoc = C_Item.GetItemInfoInstant(link)
				if equipLoc and ns.IsManagedGear(equipLoc) then
					items[#items + 1] = { link = link, bag = bag, slot = slot }
				end
			end
		end
	end
	MikeModCharDB.bank = items
end

-- Returns the gear in the bank as a list of { link, bag, slot }, and whether the bank is
-- open. While it's open the list is read fresh; otherwise it's what was there last time,
-- and bag and slot can't be used to pick the items up.
function ns.BankItems()
	if open then Read() end
	return MikeModCharDB and MikeModCharDB.bank or {}, open
end

function ns.BankIsOpen()
	return open
end

-- False until the bank has been opened once on this character with the addon loaded.
function ns.BankSeen()
	return MikeModCharDB ~= nil and MikeModCharDB.bank ~= nil
end

local frame = CreateFrame("Frame")
frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("BANKFRAME_OPENED")
frame:RegisterEvent("BANKFRAME_CLOSED")
frame:RegisterEvent("PLAYERBANKSLOTS_CHANGED")
frame:RegisterEvent("BAG_UPDATE_DELAYED")
frame:SetScript("OnEvent", function(_, event, name)
	if event == "ADDON_LOADED" then
		if name == ADDON_NAME then MikeModCharDB = MikeModCharDB or {} end
	elseif event == "BANKFRAME_OPENED" then
		open = true
		Read()
	elseif event == "BANKFRAME_CLOSED" then
		open = false
	elseif open then
		Read()
	end
end)
