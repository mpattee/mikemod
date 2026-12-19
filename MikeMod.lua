-- MikeMod: pick the best gear for a spec out of what you're wearing and carrying,
-- scored by Pawn.
--
--   /mm arms          show the best set for Arms
--   /mm equip arms    equip it
--
-- Specs: arms, fury, prot

local PREFIX = "|cffc79c6eMikeMod|r: "
local WARRIOR_CLASS_ID = 1
local STEP_DELAY = 0.2 -- seconds between item swaps, so item locks can clear

-- weapons: how the spec chooses between a two-hander and a main hand + off hand.
--   "2h"   take the two-hander unless a one-hander outscores it on its own
--   "pair" take main hand + off hand (shield) whenever a main hand exists
--   "any"  take whichever has the higher total score
local SPECS = {
	arms = { id = 1, name = "Arms", weapons = "2h" },
	fury = { id = 2, name = "Fury", weapons = "any" },
	prot = { id = 3, name = "Protection", weapons = "pair" },
}
SPECS.protection = SPECS.prot

local MAINHAND, OFFHAND, LAST_SLOT = 16, 17, 18

local SLOT_ORDER = {
	{ 1, "Head" }, { 2, "Neck" }, { 3, "Shoulder" }, { 15, "Back" }, { 5, "Chest" },
	{ 9, "Wrist" }, { 10, "Hands" }, { 6, "Waist" }, { 7, "Legs" }, { 8, "Feet" },
	{ 11, "Ring 1" }, { 12, "Ring 2" }, { 13, "Trinket 1" }, { 14, "Trinket 2" },
	{ MAINHAND, "Main hand" }, { OFFHAND, "Off hand" }, { 18, "Ranged" },
}

local TWO_HAND = { INVTYPE_2HWEAPON = true }
local MAIN_OK = { INVTYPE_WEAPON = true, INVTYPE_WEAPONMAINHAND = true }
local OFF_OK = { INVTYPE_WEAPONOFFHAND = true, INVTYPE_SHIELD = true, INVTYPE_HOLDABLE = true }

local function Print(msg)
	print(PREFIX .. msg)
end

-- Higher score first; on a tie, prefer what's already equipped so we don't swap for nothing.
local function Better(a, b)
	if a.score ~= b.score then return a.score > b.score end
	return (a.equipped and 1 or 0) > (b.equipped and 1 or 0)
end

-- Returns the Pawn scale name for a warrior spec, or nil.
local function FindScale(spec)
	local scale = PawnFindScaleForSpec(WARRIOR_CLASS_ID, spec.id)
	if not scale then
		scale = PawnGetProviderScaleName("Classic", "WARRIOR" .. spec.id)
	end
	if PawnCommon and PawnCommon.Scales and PawnCommon.Scales[scale] then return scale end
end

-- Gathers every scoreable item that's equipped or in the bags.
-- Returns the item list and the number of items whose data hasn't loaded yet.
local function CollectItems(scale)
	local items, pending = {}, 0
	local playerLevel = UnitLevel("player")

	local function Add(link, item)
		if not link or not PawnCanItemHaveStats(link) then return end
		local _, _, _, equipLoc = C_Item.GetItemInfoInstant(link)
		-- Only gear that goes in a slot we manage; this drops gems, consumables and so on.
		local isWeapon = TWO_HAND[equipLoc] or MAIN_OK[equipLoc] or OFF_OK[equipLoc]
		local gearSlot = PawnGetSlotsForItemType(equipLoc)
		if not isWeapon and not (gearSlot and gearSlot <= LAST_SLOT) then return end

		-- No name means the client hasn't loaded the item yet.
		local name, _, _, _, minLevel = C_Item.GetItemInfo(link)
		if not name then
			pending = pending + 1
			return
		end

		-- Pawn returns nothing for gear with no stats on it; that's a score of 0, not "loading".
		local data = PawnGetItemData(link)
		local score = data and PawnGetSingleValueFromItem(data, scale) or 0
		-- Pawn scores an item 0 when the spec can't use it. Skip those, and anything too
		-- high level, unless it's already on (so it still counts as the thing to beat).
		if not item.equipped and (score <= 0 or (minLevel or 0) > playerLevel) then return end

		item.link, item.score, item.equipLoc = link, score, equipLoc
		items[#items + 1] = item
	end

	for slot = 1, LAST_SLOT do
		Add(GetInventoryItemLink("player", slot), { equipped = slot })
	end
	for bag = 0, NUM_BAG_SLOTS do
		for bagSlot = 1, C_Container.GetContainerNumSlots(bag) do
			Add(C_Container.GetContainerItemLink(bag, bagSlot), { bag = bag, bagSlot = bagSlot })
		end
	end
	return items, pending
end

-- Puts one or two chosen items into a pair of slots, leaving anything that's already
-- in one of those slots where it is.
local function AssignPair(plan, slot1, slot2, first, second)
	local free = { [slot1] = true, [slot2] = true }
	local loose = {}
	for _, item in ipairs({ first, second }) do
		if item.equipped and free[item.equipped] then
			plan[item.equipped] = item
			free[item.equipped] = nil
		else
			loose[#loose + 1] = item
		end
	end
	for _, item in ipairs(loose) do
		local slot = free[slot1] and slot1 or slot2
		plan[slot] = item
		free[slot] = nil
	end
end

-- Chooses main hand / off hand (or a two-hander) and writes them into the plan.
local function PlanWeapons(plan, spec, twoHanders, mains, offs)
	table.sort(twoHanders, Better)
	table.sort(mains, Better)
	table.sort(offs, Better)

	-- Best main + off combination. The same item can be in both lists (a one-hander when
	-- dual wielding), so try the top two of each and skip pairing an item with itself.
	local bestMain, bestOff, bestPairScore
	for i = 1, math.min(2, #mains) do
		local main = mains[i]
		local off
		for j = 1, math.min(2, #offs) do
			if offs[j] ~= main then off = offs[j] break end
		end
		local total = main.score + (off and off.score or 0)
		if not bestPairScore or total > bestPairScore then
			bestMain, bestOff, bestPairScore = main, off, total
		end
	end

	local twoHander = twoHanders[1]
	local useTwoHander
	if not twoHander then
		useTwoHander = false
	elseif not bestMain then
		useTwoHander = true
	elseif spec.weapons == "2h" then
		useTwoHander = twoHander.score >= mains[1].score
	elseif spec.weapons == "pair" then
		useTwoHander = false
	else
		useTwoHander = twoHander.score >= bestPairScore
	end

	if useTwoHander then
		plan[MAINHAND] = twoHander
		plan[OFFHAND] = nil
	elseif bestMain then
		plan[MAINHAND] = bestMain
		plan[OFFHAND] = bestOff
	end
end

-- Builds the plan: a table of inventory slot -> the item that should be there.
local function BuildPlan(spec, items)
	local plan = {}
	local pools = {} -- first slot -> { secondSlot = n or nil, items = {} }
	local twoHanders, mains, offs = {}, {}, {}
	local canDualWield = CanDualWield and CanDualWield()

	for _, item in ipairs(items) do
		local loc = item.equipLoc
		if TWO_HAND[loc] then
			twoHanders[#twoHanders + 1] = item
		elseif MAIN_OK[loc] or OFF_OK[loc] then
			if MAIN_OK[loc] then mains[#mains + 1] = item end
			if OFF_OK[loc] or (loc == "INVTYPE_WEAPON" and canDualWield) then offs[#offs + 1] = item end
		else
			local slot1, slot2 = PawnGetSlotsForItemType(loc)
			if slot1 and slot1 <= LAST_SLOT then
				pools[slot1] = pools[slot1] or { secondSlot = slot2, items = {} }
				table.insert(pools[slot1].items, item)
			end
		end
	end

	for slot1, pool in pairs(pools) do
		table.sort(pool.items, Better)
		if pool.secondSlot then
			AssignPair(plan, slot1, pool.secondSlot, pool.items[1], pool.items[2])
		else
			plan[slot1] = pool.items[1]
		end
	end

	PlanWeapons(plan, spec, twoHanders, mains, offs)
	return plan
end

local function ShowPlan(spec, plan)
	local total, changes = 0, 0
	Print(("Best gear for |cffffffff%s|r:"):format(spec.name))
	for _, entry in ipairs(SLOT_ORDER) do
		local slot, label = entry[1], entry[2]
		local item = plan[slot]
		local current = GetInventoryItemLink("player", slot)
		if item then
			total = total + item.score
			if item.equipped == slot then
				print(("  |cff808080%s:|r %s |cff808080%.1f|r"):format(label, item.link, item.score))
			else
				changes = changes + 1
				local from = item.equipped and "worn elsewhere" or "in bags"
				local replaces = current and (" replaces " .. current) or ""
				print(("  |cff40ff40%s:|r %s |cff40ff40%.1f|r (%s)%s"):format(label, item.link, item.score, from, replaces))
			end
		elseif current and slot == OFFHAND and plan[MAINHAND] and TWO_HAND[plan[MAINHAND].equipLoc] then
			print(("  |cff808080%s:|r empty (two-hander) - removes %s"):format(label, current))
		end
	end
	print(("  Total score |cffffffff%.1f|r, %d change(s)."):format(total, changes))
	return changes
end

local function EquipPlan(plan)
	if InCombatLockdown() then
		Print("can't swap gear in combat.")
		return
	end

	local moves = {}
	for slot, item in pairs(plan) do
		if item.equipped ~= slot then moves[#moves + 1] = { slot = slot, item = item } end
	end
	table.sort(moves, function(a, b) return a.slot < b.slot end)

	for i, move in ipairs(moves) do
		C_Timer.After((i - 1) * STEP_DELAY, function()
			local item = move.item
			if InCombatLockdown() then return end
			if GetInventoryItemLink("player", move.slot) == item.link then return end -- already there

			ClearCursor()
			if item.bag then
				if C_Container.GetContainerItemLink(item.bag, item.bagSlot) ~= item.link then
					Print("couldn't find " .. item.link .. " where it was; skipped.")
					return
				end
				C_Container.PickupContainerItem(item.bag, item.bagSlot)
			else
				PickupInventoryItem(item.equipped)
			end
			EquipCursorItem(move.slot)
		end)
	end
	Print(("equipping %d item(s)."):format(#moves))
end

local function Usage()
	Print("usage:")
	print("  /mm arms || fury || prot - show the best gear you own for that spec")
	print("  /mm equip arms || fury || prot - equip it")
end

local function Run(msg)
	local spec, equip
	for word in msg:lower():gmatch("%S+") do
		if word == "equip" then
			equip = true
		elseif SPECS[word] then
			spec = SPECS[word]
		else
			Usage()
			return
		end
	end
	if not spec then
		Usage()
		return
	end

	if not (PawnGetItemData and PawnCommon and PawnCommon.Scales) then
		Print("Pawn isn't ready yet. Try again in a moment.")
		return
	end
	local scale = FindScale(spec)
	if not scale then
		Print("couldn't find a Pawn scale for Warrior: " .. spec.name .. ".")
		return
	end
	if select(3, UnitClass("player")) ~= WARRIOR_CLASS_ID then
		Print("heads up: you're not a warrior, so this may pick gear you can't wear.")
	end

	local items, pending = CollectItems(scale)
	if pending > 0 then
		Print(("%d item(s) are still loading. Try again in a second."):format(pending))
		return
	end

	local plan = BuildPlan(spec, items)
	local changes = ShowPlan(spec, plan)
	if equip and changes > 0 then
		EquipPlan(plan)
	elseif changes > 0 then
		print(("  Type |cffffffff/mm equip %s|r to put it on."):format(spec.name:lower():sub(1, 4)))
	end
end

SLASH_MIKEMOD1 = "/mm"
SLASH_MIKEMOD2 = "/mikemod"
SlashCmdList["MIKEMOD"] = Run
