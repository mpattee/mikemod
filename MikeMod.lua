-- MikeMod: pick the best gear for a spec out of what you're wearing, carrying and
-- keeping in the bank, scored by Pawn.
--
--   /mm               show the best set for your current talent spec
--   /mm equip         equip it
--   /mm <spec>        show the best set for a spec of your class, such as /mm fury
--   /mm equip <spec>  equip it
--   /mm fishing       show your best fishing gear (/mm equip fishing puts it on)
--   /mm unused        list gear that no spec's best set uses
--   /mm config        open the settings panel
--
-- Specs, their stat weights and their weapon preferences all come from Pawn's scales
-- for your class.

-- ns is a table shared by every file in the addon. This file puts the gear-picking
-- functions on it for Upgrades.lua; Options.lua puts the saved settings on it as ns.db.
local _, ns = ...

local PREFIX = "|cffc79c6eMikeMod|r: "
local STEP_DELAY = 0.2 -- seconds between item swaps, so item locks can clear

-- Not a spec: a fishing pole plus anything with a Fishing bonus, ranked by that bonus.
local FISHING = { name = "Fishing", command = "fishing", fishing = true }

-- Which Pawn spec each talent tree stands for, left to right. Classes not listed use
-- 1, 2, 3. Druids have one Feral tree but two Feral scales (2 damage, 3 tank).
local DRUID_CLASS_ID = 11
local TREE_TO_SPEC = { [DRUID_CLASS_ID] = { 1, 2, 4 } }

-- Extra names people use for a spec: class ID -> typed word -> Pawn spec ID.
local SPEC_ALIASES = {
	[4] = { combat = 2 },                             -- Rogue: Pawn calls it Outlaw
	[DRUID_CLASS_ID] = { cat = 2, bear = 3, tank = 3 },
}
local DUAL_WIELD_SPELL_ID = 674

-- How each spec chooses between a two-hander and a main hand + off hand:
--   "2h"   take the two-hander unless a one-hander outscores it on its own, in which
--          case that one-hander is used with nothing in the off hand
--   "pair" take main hand + off hand whenever a main hand exists
--   "any"  take whichever has the higher total score (the default)
-- Class ID -> Pawn spec ID -> style. Pawn has a setting for this, but on Forever its
-- scales come without one, so the usual choices are listed here.
local WEAPON_STYLE = {
	[1] = { "2h", "any", "pair" },      -- Warrior: Arms, Fury, Protection
	[2] = { "pair", "pair", "2h" },     -- Paladin: Holy, Protection, Retribution
	[4] = { "pair", "pair", "pair" },   -- Rogue
	[7] = { [2] = "2h" },               -- Shaman: Enhancement
}
-- Tank specs that hold a shield: they never put a weapon in the off hand.
local SHIELD_SPECS = {
	[1] = { [3] = true }, -- Warrior: Protection
	[2] = { [2] = true }, -- Paladin: Protection
}
-- A weapon in the off hand hits for about half damage, so it counts for half its score.
-- Without this, two one-handers nearly always outscore a two-hander.
local OFF_HAND_WEAPON = { INVTYPE_WEAPON = true, INVTYPE_WEAPONOFFHAND = true }
local OFF_HAND_WEAPON_WEIGHT = 0.5
local FORCE_BONUS = 1000000 -- added to an item's score to make a plan use it; see BuildForcedPlan
local MIN_GAIN = 0.005 -- a set bonus must add more than this to be worth changing the plan for

-- The heaviest armor some classes wear can't be learned until level 40, even though pieces
-- of it can have a lower level requirement. Class ID -> that armor's item subclass.
local HEAVY_ARMOR_LEVEL = 40
local ITEM_CLASS_ARMOR, ARMOR_SUBCLASS_MAIL, ARMOR_SUBCLASS_PLATE = 4, 3, 4
local HEAVY_ARMOR = {
	[1] = ARMOR_SUBCLASS_PLATE, -- Warrior
	[2] = ARMOR_SUBCLASS_PLATE, -- Paladin
	[3] = ARMOR_SUBCLASS_MAIL,  -- Hunter
	[7] = ARMOR_SUBCLASS_MAIL,  -- Shaman
}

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

-- Profession tools you equip or carry, from the Forever client's tool categories.
local PROFESSION_TOOLS = {
	[2901] = true,   -- Mining Pick
	[6206] = true,   -- Rock Chipper
	[259229] = true, -- Vindael's Spectral Pickaxe
	[7005] = true,   -- Skinning Knife
	[269716] = true, -- Keen Skinning Knife
	[5956] = true,   -- Blacksmith Hammer
	[285280] = true, -- Mithril Blacksmith Hammer
	[285281] = true, -- Arcanite Blacksmith Hammer
	[6219] = true,   -- Arclight Spanner
	[10498] = true,  -- Gyromatic Micro-Adjustor
	[260811] = true, -- Gnomish Army Knife
}
-- Skills whose bonuses make gear worth keeping. English client only.
local PROFESSION_SKILLS = { "Fishing", "Skinning", "Mining", "Herbalism" }
local ITEM_CLASS_WEAPON, WEAPON_SUBCLASS_FISHING_POLE = 2, 20

local scanTooltip = CreateFrame("GameTooltip", "MikeModScanTooltip", nil, "GameTooltipTemplate")

-- Returns the text of tooltip lines for an item, leaving out its name: every line if
-- all is true, otherwise only the lines that could be a skill bonus.
local function TooltipLines(link, all)
	local lines = {}
	scanTooltip:SetOwner(UIParent, "ANCHOR_NONE")
	scanTooltip:ClearLines()
	scanTooltip:SetHyperlink(link)
	for i = 2, scanTooltip:NumLines() do -- line 1 is the item's name
		local line = _G["MikeModScanTooltipTextLeft" .. i]
		local text = line and line:GetText()
		-- A skill name with a number is a bonus ("Fishing +5"); "Requires Mining (100)" is not.
		if text and (all or (text:find("%d") and not text:find("^Requires"))) then
			lines[#lines + 1] = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
		end
	end
	return lines
end

local function IsFishingPole(link)
	local _, _, _, _, _, classID, subclassID = C_Item.GetItemInfoInstant(link)
	return classID == ITEM_CLASS_WEAPON and subclassID == WEAPON_SUBCLASS_FISHING_POLE
end

-- Adds up the Fishing bonuses on an item's tooltip, including any from an enchant or lure.
local function FishingBonus(link)
	local bonus = 0
	for _, text in ipairs(TooltipLines(link)) do
		if text:find("Fishing", 1, true) then
			bonus = bonus + (tonumber(text:match("%d+")) or 0)
		end
	end
	return bonus
end

-- True if the item is a profession tool, a fishing pole, or has a line on its tooltip
-- that gives a gathering or fishing bonus (including from an enchant).
local function IsProfessionGear(link)
	if PROFESSION_TOOLS[(C_Item.GetItemInfoInstant(link))] or IsFishingPole(link) then return true end
	for _, text in ipairs(TooltipLines(link)) do
		for _, skill in ipairs(PROFESSION_SKILLS) do
			if text:find(skill, 1, true) then return true end
		end
	end
	return false
end

-- Higher score first. On a tie, prefer what's already equipped so we don't swap for
-- nothing, and what's in the bags over what's in the bank so we don't send you there.
local function Better(a, b)
	if a.score ~= b.score then return a.score > b.score end
	local function Closeness(item) return item.equipped and 2 or item.bank and 0 or 1 end
	return Closeness(a) > Closeness(b)
end

-- Returns the specs Pawn has a scale for on this character's class, in Pawn's order.
-- Each is { id, name, command, scale, weapons, shield }: weapons is the spec's style from
-- WEAPON_STYLE, or Pawn's own setting where it has one; shield is true for SHIELD_SPECS.
local function GetSpecs()
	local specs = {}
	local _, _, classID = UnitClass("player")
	for id = 1, 4 do
		local scaleName = PawnFindScaleForSpec(classID, id)
		local scale = scaleName and PawnCommon.Scales[scaleName]
		if scale then
			-- Pawn names its scales "Class: Spec".
			local name = (scale.LocalizedName or scaleName):match(":%s*(.+)$") or scale.LocalizedName or scaleName
			specs[#specs + 1] = {
				id = id,
				name = name,
				command = name:lower():gsub("[^%a]", ""),
				scale = scaleName,
				weapons = (WEAPON_STYLE[classID] or {})[id]
					or (scale.DoNotShow1HUpgrades and "2h") or (scale.DoNotShow2HUpgrades and "pair") or "any",
				shield = (SHIELD_SPECS[classID] or {})[id] or false,
			}
		end
	end
	return specs, classID
end

-- True if a spec counts when deciding what's used. All do until they're unticked in the
-- gear window. The choice is saved per character.
local function IsSpecTracked(spec)
	local ignored = MikeModCharDB and MikeModCharDB.ignoredSpecs
	return not (ignored and ignored[spec.id])
end

-- Returns the specs that count for the gear window, tooltips and /mm unused. If none
-- would, returns them all, so that not everything looks unused.
local function TrackedSpecs()
	local specs, tracked = GetSpecs(), {}
	for _, spec in ipairs(specs) do
		if IsSpecTracked(spec) then tracked[#tracked + 1] = spec end
	end
	return #tracked > 0 and tracked or specs
end

-- Makes a spec count or not. Returns false, changing nothing, if it's the last that does.
local function TrackSpec(spec, track)
	if not track then
		local tracked = TrackedSpecs()
		if #tracked == 1 and tracked[1].id == spec.id then return false end
	end
	MikeModCharDB.ignoredSpecs = MikeModCharDB.ignoredSpecs or {}
	MikeModCharDB.ignoredSpecs[spec.id] = not track or nil
	ns.ForgetSets()
	return true
end

-- Finds the spec a typed word names: an alias, a spec number, the spec's name, or the
-- start of exactly one spec's name ("prot" for Protection).
local function FindSpec(specs, classID, word)
	local id = (SPEC_ALIASES[classID] or {})[word] or tonumber(word)
	local found, matches = nil, 0
	for _, spec in ipairs(specs) do
		if spec.id == id or spec.command == word then return spec end
		if spec.command:sub(1, #word) == word then
			found, matches = spec, matches + 1
		end
	end
	if matches == 1 then return found end
end

-- Lists spec names for messages, as "Arms, Fury or Protection".
local function SpecNames(specs)
	local names = {}
	for i, spec in ipairs(specs) do names[i] = spec.name end
	if #names < 2 then return names[1] or "" end
	return table.concat(names, ", ", 1, #names - 1) .. " or " .. names[#names]
end

-- True for gear that goes in a slot we manage; false for gems, consumables and so on.
local function IsManagedGear(equipLoc)
	if TWO_HAND[equipLoc] or MAIN_OK[equipLoc] or OFF_OK[equipLoc] then return true end
	local gearSlot = PawnGetSlotsForItemType(equipLoc)
	return gearSlot ~= nil and gearSlot <= LAST_SLOT
end

-- Returns the level this character can wear an item at: the item's own requirement, or the
-- level their class learns that armor type if that's higher.
local function RequiredLevel(link, minLevel)
	minLevel = minLevel or 0
	local _, _, playerClass = UnitClass("player")
	local _, _, _, _, _, classID, subclassID = C_Item.GetItemInfoInstant(link)
	if classID == ITEM_CLASS_ARMOR and subclassID == HEAVY_ARMOR[playerClass] then
		return math.max(minLevel, HEAVY_ARMOR_LEVEL)
	end
	return minLevel
end

-- Finds every piece of gear that's equipped, in the bags or in the bank, whatever spec
-- it suits. Bank gear has bank = true, and a bag and slot only while the bank is open.
-- Returns the gear list and the number of items whose data hasn't loaded yet.
local function ScanGear()
	local gear, pending = {}, 0

	local function Add(link, item)
		if not link or not PawnCanItemHaveStats(link) then return end
		local _, _, _, equipLoc = C_Item.GetItemInfoInstant(link)
		if not IsManagedGear(equipLoc) then return end

		-- No name means the client hasn't loaded the item yet.
		local name, _, _, _, minLevel = C_Item.GetItemInfo(link)
		if not name then
			pending = pending + 1
			return
		end

		item.link, item.equipLoc, item.minLevel = link, equipLoc, RequiredLevel(link, minLevel)
		-- Pawn returns nothing for gear with no stats on it; that's a score of 0, not "loading".
		item.data = PawnGetItemData(link)
		gear[#gear + 1] = item
	end

	for slot = 1, LAST_SLOT do
		Add(GetInventoryItemLink("player", slot), { equipped = slot })
	end
	for bag = 0, NUM_BAG_SLOTS do
		for bagSlot = 1, C_Container.GetContainerNumSlots(bag) do
			Add(C_Container.GetContainerItemLink(bag, bagSlot), { bag = bag, bagSlot = bagSlot })
		end
	end
	local bank, bankOpen = ns.BankItems()
	for _, entry in ipairs(bank) do
		Add(entry.link, bankOpen and { bank = true, bag = entry.bag, bagSlot = entry.slot } or { bank = true })
	end
	return gear, pending
end

-- Returns the gear that's on you: everything but what's in the bank.
local function CarriedGear(gear)
	local carried = {}
	for _, piece in ipairs(gear) do
		if not piece.bank then carried[#carried + 1] = piece end
	end
	return carried
end

-- A candidate for a plan: a piece of gear with the score it has for one purpose. base is
-- its score without enchants, and is the same as score if it isn't given.
local function MakeItem(piece, score, base)
	return {
		piece = piece, link = piece.link, equipLoc = piece.equipLoc, score = score, base = base or score,
		equipped = piece.equipped, bag = piece.bag, bagSlot = piece.bagSlot, bank = piece.bank,
	}
end

-- Scores the gear for one Pawn scale and returns the items that spec could wear.
local function ScoreGear(gear, scale)
	local items = {}
	local playerLevel = UnitLevel("player")
	for _, piece in ipairs(gear) do
		local score, base = 0, 0
		if piece.data then score, base = PawnGetSingleValueFromItem(piece.data, scale) end
		score, base = score or 0, base or score or 0
		-- Pawn scores an item 0 when the spec can't use it. Skip those, and anything too
		-- high level, unless it's already on (so it still counts as the thing to beat).
		if piece.equipped or (score > 0 and piece.minLevel <= playerLevel) then
			items[#items + 1] = MakeItem(piece, score, base)
		end
	end
	return items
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

-- Files an armor or jewelry item under the slot it goes in.
-- pools is: first slot -> { secondSlot = n or nil, items = {} }
local function AddToPool(pools, item)
	local slot1, slot2 = PawnGetSlotsForItemType(item.equipLoc)
	if slot1 and slot1 <= LAST_SLOT then
		pools[slot1] = pools[slot1] or { secondSlot = slot2, items = {} }
		table.insert(pools[slot1].items, item)
	end
end

-- Picks the best item (or best two, for rings and trinkets) from each pool.
local function AssignPools(plan, pools)
	for slot1, pool in pairs(pools) do
		table.sort(pool.items, Better)
		if pool.secondSlot then
			AssignPair(plan, slot1, pool.secondSlot, pool.items[1], pool.items[2])
		else
			plan[slot1] = pool.items[1]
		end
	end
end

-- Chooses main hand / off hand (or a two-hander) and writes them into the plan.
local function PlanWeapons(plan, spec, twoHanders, mains, offs)
	table.sort(twoHanders, Better)
	table.sort(mains, Better)
	table.sort(offs, Better)

	-- A two-hander spec that owns a two-hander only weighs it against a one-hander on its
	-- own. Adding an off hand to that comparison would let one-hander + shield win on
	-- total score, which isn't how those specs are played.
	if spec.weapons == "2h" and twoHanders[1] then offs = {} end

	-- Best main + off combination. The same item can be in both lists (a one-hander when
	-- dual wielding), so try the top two of each and skip pairing an item with itself.
	local bestMain, bestOff, bestPairScore
	for i = 1, math.min(2, #mains) do
		local main = mains[i]
		local off
		for j = 1, math.min(2, #offs) do
			if offs[j].piece ~= main.piece then off = offs[j] break end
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
		useTwoHander = twoHander.score >= bestPairScore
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

-- Returns a copy of a weapon as it would count in the off hand.
local function OffHandCopy(item)
	local copy = {}
	for key, value in pairs(item) do copy[key] = value end
	copy.score = item.score * OFF_HAND_WEAPON_WEIGHT
	copy.base = item.base * OFF_HAND_WEAPON_WEIGHT
	if item.real then copy.real = item.real * OFF_HAND_WEAPON_WEIGHT end
	copy.offHandWeapon = true
	return copy
end

-- Builds a plan, a table of inventory slot -> the item that should be there, from item
-- scores alone: the best item for each slot, with no thought for set bonuses.
local function BuildPlainPlan(spec, items)
	local plan = {}
	local pools = {}
	local twoHanders, mains, offs = {}, {}, {}
	local canDualWield = (CanDualWield and CanDualWield())
		or (IsPlayerSpell and IsPlayerSpell(DUAL_WIELD_SPELL_ID))

	for _, item in ipairs(items) do
		local loc = item.equipLoc
		if TWO_HAND[loc] then
			twoHanders[#twoHanders + 1] = item
		elseif MAIN_OK[loc] or OFF_OK[loc] then
			if MAIN_OK[loc] then mains[#mains + 1] = item end
			if OFF_HAND_WEAPON[loc] then
				if canDualWield and not spec.shield then offs[#offs + 1] = OffHandCopy(item) end
			elseif OFF_OK[loc] then
				offs[#offs + 1] = item -- a shield or held item
			end
			-- A main-hand-only weapon (INVTYPE_WEAPONMAINHAND) is never an off hand.
		else
			AddToPool(pools, item)
		end
	end

	AssignPools(plan, pools)
	PlanWeapons(plan, spec, twoHanders, mains, offs)
	return plan
end

-- Builds a plain plan that uses the pieces in forced ({ [piece] = true }) wherever the
-- spec's weapon rules allow. They're given an enormous score while the plan is chosen,
-- and their real score back afterwards.
local function BuildForcedPlan(spec, items, forced)
	if not next(forced) then return BuildPlainPlan(spec, items) end
	local boosted = {}
	for i, item in ipairs(items) do
		if forced[item.piece] then
			local real = item.score
			item = MakeItem(item.piece, real + FORCE_BONUS, item.base)
			item.real = real
		end
		boosted[i] = item
	end
	local plan = BuildPlainPlan(spec, boosted)
	for _, item in pairs(plan) do
		if item.real then item.score, item.real = item.real, nil end
	end
	return plan
end

local function PlanTotal(plan)
	local total = 0
	for _, item in pairs(plan) do total = total + item.score end
	return total
end

-- A plan's score: its items, plus the set bonuses it wears that the spec's scale can value.
local function PlanValue(plan, spec)
	return PlanTotal(plan) + (ns.ScoredBonuses(plan, spec.scale))
end

-- Returns the score of the gear you have on, counted the way a plan's is. items is the
-- spec's scored gear.
local function WornValue(spec, items)
	local worn = {}
	for _, item in ipairs(items) do
		if item.equipped then
			local offHandWeapon = item.equipped == OFFHAND and OFF_HAND_WEAPON[item.equipLoc]
			worn[item.equipped] = offHandWeapon and OffHandCopy(item) or item
		end
	end
	return PlanValue(worn, spec)
end

-- Changes a plan to wear at least count pieces of an item set, giving up as little score
-- as it can. forced is the pieces the plan was already made to use. Returns the new plan
-- and the pieces it's made to use, or nothing if the set can't be worn that way or the
-- plan wears that many already.
local function PlanWithSet(spec, items, plan, forced, set, count)
	local force, inPlan, worn = {}, {}, 0
	for piece in pairs(forced) do force[piece] = true end
	for _, item in pairs(plan) do
		inPlan[item.piece] = true
		if ns.SetOf(item.link) == set then
			force[item.piece] = true
			worn = worn + 1
		end
	end
	if worn >= count then return end

	-- What each spare piece of the set costs to wear, taken one at a time.
	local total = PlanTotal(plan)
	local options, bySlot = {}, {}
	for _, item in ipairs(items) do
		if not inPlan[item.piece] and ns.SetOf(item.link) == set then
			force[item.piece] = true
			local trial = BuildForcedPlan(spec, items, force)
			force[item.piece] = nil
			if (ns.SetCounts(trial)[set] or 0) > worn then
				local option = { piece = item.piece, cost = total - PlanTotal(trial) }
				-- Two helms can't both be worn, so keep the cheaper. Rings, trinkets and
				-- one-handers have two slots, and are left to the check at the end.
				local _, slot2 = PawnGetSlotsForItemType(item.equipLoc)
				local rival = not slot2 and bySlot[item.equipLoc]
				if not rival then
					options[#options + 1] = option
					if not slot2 then bySlot[item.equipLoc] = option end
				elseif option.cost < rival.cost then
					rival.piece, rival.cost = option.piece, option.cost
				end
			end
		end
	end
	if worn + #options < count then return end

	table.sort(options, function(a, b) return a.cost < b.cost end)
	for i = 1, count - worn do force[options[i].piece] = true end
	local candidate = BuildForcedPlan(spec, items, force)
	if (ns.SetCounts(candidate)[set] or 0) < count then return end
	return candidate, force
end

-- Builds the best plan: the plain one, or one that gives up some item score to wear
-- enough of a set for a bonus worth more. Only bonuses the spec's scale can value are
-- weighed (see ns.BonusValue). forced, if given, is pieces the plan must use.
-- Returns the plan, its score with those bonuses counted, and the pieces it was made to use.
local function BuildPlan(spec, items, forced)
	forced = forced or {}
	local plan = BuildForcedPlan(spec, items, forced)
	local tiers = ns.ScoredTiers(items, spec.scale)
	if #tiers == 0 then return plan, PlanTotal(plan), forced end

	-- Take the bonus that adds the most, then look again with those pieces kept on, so a
	-- second set can be added to the first. Each pass raises the score, so this ends.
	local total = PlanValue(plan, spec)
	while true do
		local best, bestTotal, bestForced
		for _, tier in ipairs(tiers) do
			local candidate, force = PlanWithSet(spec, items, plan, forced, tier.set, tier.threshold)
			if candidate then
				local value = PlanValue(candidate, spec)
				if value > (bestTotal or total + MIN_GAIN) then
					best, bestTotal, bestForced = candidate, value, force
				end
			end
		end
		if not best then return plan, total, forced end
		plan, total, forced = best, bestTotal, bestForced
	end
end

-- Finds gear the plan passes over only because what it picked has an enchant: pieces
-- that would win if neither one were enchanted, so they'd be the better pick once
-- enchanted the same way. Returns lines to print.
local function EnchantNotes(spec, plan, items)
	local bare = {}
	for i, item in ipairs(items) do bare[i] = MakeItem(item.piece, item.base) end
	local barePlan = BuildPlan(spec, bare)

	local inPlan, inBarePlan = {}, {}
	for _, item in pairs(plan) do inPlan[item.piece] = true end
	for _, item in pairs(barePlan) do inBarePlan[item.piece] = true end

	local lines = {}
	for _, entry in ipairs(SLOT_ORDER) do
		local slot, label = entry[1], entry[2]
		local new, old = barePlan[slot], plan[slot]
		if new and old and not inPlan[new.piece] and not inBarePlan[old.piece]
			and old.score > old.base + MIN_GAIN and new.score > old.base + MIN_GAIN then
			lines[#lines + 1] = ("|cffffd100%s:|r %s beats %s without enchants (%.1f vs %.1f). Enchant it and it's the better pick."):format(
				label, new.link, old.link, new.score, old.base)
		end
	end
	return lines
end

-- Returns the score a plan would lose by wearing count pieces of a set, or nothing if
-- it can't. forced is the pieces the plan was made to use, as BuildPlan returns them.
local function SetCost(spec, items, plan, forced, set, count)
	local candidate = PlanWithSet(spec, items, plan, forced, set, count)
	if candidate then return math.max(PlanValue(plan, spec) - PlanValue(candidate, spec), 0) end
end

-- Builds the fishing plan: the best fishing pole, plus the highest Fishing bonus for each
-- armor slot that has one. Slots with no fishing gear are left as they are.
local function BuildFishingPlan(gear)
	local plan, pools = {}, {}
	local playerLevel = UnitLevel("player")
	local bestPole

	for _, piece in ipairs(gear) do
		if piece.equipped or piece.minLevel <= playerLevel then
			local loc = piece.equipLoc
			local item = MakeItem(piece, FishingBonus(piece.link))
			if IsFishingPole(piece.link) then
				if not bestPole or Better(item, bestPole) then bestPole = item end
			elseif item.score > 0 and not (TWO_HAND[loc] or MAIN_OK[loc] or OFF_OK[loc]) then
				AddToPool(pools, item)
			end
		end
	end

	AssignPools(plan, pools)
	plan[MAINHAND] = bestPole
	return plan
end

-- Prints a plan. items is the scored gear it was built from (not used for fishing).
-- Returns how many slots it changes, and how many of those need an item
-- from the bank.
local function ShowPlan(spec, plan, items)
	local total, changes, fromBank = 0, 0, 0
	local fmt = spec.fishing and "+%d" or "%.1f"
	Print(("Best gear for |cffffffff%s|r:"):format(spec.name))
	for _, entry in ipairs(SLOT_ORDER) do
		local slot, label = entry[1], entry[2]
		local item = plan[slot]
		local current = GetInventoryItemLink("player", slot)
		if item then
			total = total + item.score
			local half = item.offHandWeapon and " |cff808080(off-hand weapon, counted at half)|r" or ""
			if item.equipped == slot then
				print(("  |cff808080%s:|r %s |cff808080" .. fmt .. "|r%s"):format(label, item.link, item.score, half))
			else
				changes = changes + 1
				if item.bank then fromBank = fromBank + 1 end
				local from = item.equipped and "worn elsewhere" or item.bank and "in bank" or "in bags"
				local replaces = current and (" replaces " .. current) or ""
				print(("  |cff40ff40%s:|r %s |cff40ff40" .. fmt .. "|r (%s)%s"):format(label, item.link, item.score, from, replaces) .. half)
			end
		elseif current and slot == OFFHAND and plan[MAINHAND] and TWO_HAND[plan[MAINHAND].equipLoc] then
			print(("  |cff808080%s:|r empty (two-hander) - removes %s"):format(label, current))
		end
	end
	if spec.fishing and not plan[MAINHAND] then
		print("  No fishing pole found on you, in your bags or in your bank.")
	end
	if not spec.fishing then
		local value, bonuses = ns.ScoredBonuses(plan, spec.scale)
		for _, bonus in ipairs(bonuses) do
			print(("  |cff808080Set bonus:|r %s (%s) |cff808080%.1f|r"):format(
				bonus.set, table.concat(bonus.thresholds, ", "), bonus.value))
		end
		total = total + value
	end
	local totalLabel = spec.fishing and "Total fishing bonus" or "Total score"
	print(("  %s |cffffffff" .. fmt .. "|r, %d change(s)."):format(totalLabel, total, changes))
	if not spec.fishing and changes > 0 then
		local worn = WornValue(spec, items)
		print(("  Wearing now |cffffffff%.1f|r (best is %+.1f)."):format(worn, total - worn))
	end
	return changes, fromBank
end

local function EquipPlan(plan)
	if InCombatLockdown() then
		Print("can't swap gear in combat.")
		return
	end

	local moves = {}
	for slot, item in pairs(plan) do
		-- Bank gear has no bag while the bank is closed, so there's nothing to pick up.
		if item.equipped ~= slot and (item.equipped or item.bag) then
			moves[#moves + 1] = { slot = slot, item = item }
		end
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

-- Says so if the bank holds better gear than what's on you. plan is the best set from
-- everything you own.
local function NoteBankUpgrades(plan)
	local better = 0
	for slot, item in pairs(plan) do
		if item.bank and item.equipped ~= slot then better = better + 1 end
	end
	if better > 0 then
		print(("  Your bank has better gear for %d slot(s). Open it and equip again to get that too."):format(better))
	end
end

-- Equips a spec's best set, for the gear window. Like /mm equip, it uses the bank's gear
-- only while the bank is open.
local function EquipSpec(spec)
	local gear, pending = ScanGear()
	if pending > 0 then
		Print("some items are still loading. Try again in a second.")
		return
	end
	local bankOpen = ns.BankIsOpen()
	local plan = BuildPlan(spec, ScoreGear(bankOpen and gear or CarriedGear(gear), spec.scale))
	local changes = 0
	for slot, item in pairs(plan) do
		if item.equipped ~= slot then changes = changes + 1 end
	end
	if changes > 0 then
		EquipPlan(plan)
	else
		Print(("you're already wearing the best %s gear you have on you."):format(spec.name))
	end
	if not bankOpen then NoteBankUpgrades((BuildPlan(spec, ScoreGear(gear, spec.scale)))) end
end

-- Returns the points spent in each of the three talent trees, left to right, or nil if
-- they can't be read.
--
-- Forever has no call for this. Its talents live in one modern trait tree, drawn as
-- three groups of columns with a wide gap between groups, so the points are added up
-- per column and the columns are split into trees at the two wide gaps.
local function TalentPointsPerTree()
	if not (C_ClassTalents and C_ClassTalents.GetActiveConfigID and C_Traits
		and C_Traits.GetConfigInfo and C_Traits.GetTreeNodes and C_Traits.GetNodeInfo) then
		return
	end
	local ok, configID = pcall(C_ClassTalents.GetActiveConfigID)
	if not ok or not configID then return end
	local okConfig, config = pcall(C_Traits.GetConfigInfo, configID)
	if not okConfig or not config or not config.treeIDs then return end

	local pointsAt, columns = {}, {}
	for _, treeID in ipairs(config.treeIDs) do
		for _, nodeID in ipairs(C_Traits.GetTreeNodes(treeID) or {}) do
			local okNode, node = pcall(C_Traits.GetNodeInfo, configID, nodeID)
			if okNode and node and node.posX then
				if not pointsAt[node.posX] then
					pointsAt[node.posX] = 0
					columns[#columns + 1] = node.posX
				end
				pointsAt[node.posX] = pointsAt[node.posX] + (node.ranksPurchased or node.currentRank or 0)
			end
		end
	end
	if #columns < 3 then return end
	table.sort(columns)

	-- A gap at least twice the normal column spacing starts a new tree.
	local spacing = math.huge
	for i = 2, #columns do
		spacing = math.min(spacing, columns[i] - columns[i - 1])
	end
	local points = { 0 }
	for i, x in ipairs(columns) do
		if i > 1 and x - columns[i - 1] >= spacing * 2 then
			points[#points + 1] = 0
		end
		points[#points] = points[#points] + pointsAt[x]
	end
	if #points == 3 then return points end
end

-- Returns the spec whose talent tree has the most points, and the points per tree.
-- Returns nil if the talents can't be read or no points are spent.
local function DetectSpec(specs, classID)
	local points = TalentPointsPerTree()
	if not points then return end
	local best = 1
	for tree = 2, 3 do
		if points[tree] > points[best] then best = tree end
	end
	if points[best] == 0 then return end

	local id = (TREE_TO_SPEC[classID] or { 1, 2, 3 })[best]
	for _, spec in ipairs(specs) do
		if spec.id == id then return spec, points end
	end
end

-- Joins the results of a pcall into one printable string.
local function Results(ok, ...)
	if not ok then return "error: " .. tostring((...)) end
	local n = select("#", ...)
	if n == 0 then return "(nothing)" end
	local parts = {}
	for i = 1, n do parts[i] = tostring((select(i, ...))) end
	return table.concat(parts, ", ")
end

-- /mm debug: prints what the client's talent APIs return, to work out how to read
-- the points spent in each talent tree on this client.
local function Debug()
	-- Print each line and keep a copy in the saved settings, which the game writes to disk
	-- on /reload or logout, so the output can be read from the SavedVariables file.
	local lines = {}
	local function say(text)
		print(text)
		lines[#lines + 1] = text
	end
	if ns.db then ns.db.debugLog = lines end
	say(PREFIX .. "talent API check (also saved to disk on /reload):")
	say("  class: " .. Results(pcall(UnitClass, "player")))
	if ns.DebugTiming then ns.DebugTiming(say) end

	say("  GetNumTalentTabs is a " .. type(GetNumTalentTabs) .. ", GetTalentTabInfo is a " .. type(GetTalentTabInfo))
	if type(GetNumTalentTabs) == "function" then
		say("  GetNumTalentTabs(): " .. Results(pcall(GetNumTalentTabs)))
	end
	if type(GetTalentTabInfo) == "function" then
		for tab = 1, 3 do
			say(("  GetTalentTabInfo(%d): %s"):format(tab, Results(pcall(GetTalentTabInfo, tab))))
		end
	end
	if C_SpecializationInfo and C_SpecializationInfo.GetSpecialization then
		say("  GetSpecialization(): " .. Results(pcall(C_SpecializationInfo.GetSpecialization)))
	end

	if not (C_ClassTalents and C_ClassTalents.GetActiveConfigID and C_Traits and C_Traits.GetConfigInfo) then
		say("  No trait tree API (C_ClassTalents / C_Traits) on this client.")
		return
	end
	local ok, configID = pcall(C_ClassTalents.GetActiveConfigID)
	say("  active trait config: " .. Results(ok, configID))
	local okInfo, config = pcall(C_Traits.GetConfigInfo, configID)
	if not (ok and configID and okInfo and config and config.treeIDs) then
		say("  Couldn't read the trait config.")
		return
	end

	for _, treeID in ipairs(config.treeIDs) do
		-- Group the tree's talents by horizontal position, to see whether they fall into
		-- three bands (one per classic talent tree).
		local columns, order = {}, {}
		local nodes = C_Traits.GetTreeNodes(treeID) or {}
		for _, nodeID in ipairs(nodes) do
			local okNode, node = pcall(C_Traits.GetNodeInfo, configID, nodeID)
			if okNode and node and node.posX then
				local column = columns[node.posX]
				if not column then
					column = { nodes = 0, points = 0 }
					columns[node.posX] = column
					order[#order + 1] = node.posX
				end
				column.nodes = column.nodes + 1
				column.points = column.points + (node.ranksPurchased or node.currentRank or 0)
			end
		end
		table.sort(order)
		say(("  trait tree %s: %d talents in %d columns (x: talents/points)"):format(tostring(treeID), #nodes, #order))
		local parts = {}
		for _, x in ipairs(order) do
			parts[#parts + 1] = ("%d: %d/%d"):format(x, columns[x].nodes, columns[x].points)
		end
		for i = 1, #parts, 6 do
			say("    " .. table.concat(parts, "   ", i, math.min(i + 5, #parts)))
		end
	end

	say("  CanDualWield is a " .. type(CanDualWield) .. (CanDualWield and (": " .. Results(pcall(CanDualWield))) or "")
		.. ", knows Dual Wield spell: " .. (IsPlayerSpell and Results(pcall(IsPlayerSpell, DUAL_WIELD_SPELL_ID)) or "can't tell"))
	if not (PawnCommon and PawnCommon.Scales) then
		say("  Pawn isn't ready, so no specs to list.")
		return
	end
	local specs, classID = GetSpecs()
	for _, spec in ipairs(specs) do
		say(("  spec %d: %s (/mm %s), weapons %s%s, scale %s"):format(spec.id, spec.name, spec.command, spec.weapons,
			spec.shield and " with shield" or "", spec.scale))
	end
	local spec, points = DetectSpec(specs, classID)
	say("  detected spec: " .. (spec and ("%s (%d/%d/%d)"):format(spec.name, points[1], points[2], points[3]) or "none"))
end

local function Usage(specs)
	Print("usage:")
	print("  /mm - show the best gear you own for your current talent spec, bank included")
	print("  /mm equip - equip it")
	print("  /mm <spec> - show the best gear for a spec you name")
	print("  /mm equip <spec> - equip it")
	if specs and #specs > 0 then
		local commands = {}
		for i, spec in ipairs(specs) do commands[i] = spec.command end
		print("    your specs: " .. table.concat(commands, ", "))
	end
	print("  /mm fishing - show your best fishing gear (/mm equip fishing puts it on)")
	print("  /mm unused - list gear that isn't in the best set for any spec")
	print("  /mm show - open a window of your gear, with the specs that use each piece")
	print("  /mm config - open the settings panel")
end

-- Returns { [piece] = { spec names } } for the gear that's in some spec's best set.
local function SpecsUsing(gear, specs)
	local users = {}
	for _, spec in ipairs(specs) do
		for _, item in pairs((BuildPlan(spec, ScoreGear(gear, spec.scale)))) do
			users[item.piece] = users[item.piece] or {}
			table.insert(users[item.piece], spec.name)
		end
	end
	return users
end

-- Lists the gear that no spec's best set uses.
local function ShowUnused(gear, specs)
	local used = SpecsUsing(gear, specs)

	local playerLevel = UnitLevel("player")
	local count, kept = 0, 0
	Print(("gear not in the best set for %s:"):format(SpecNames(specs)))
	for _, piece in ipairs(gear) do
		if used[piece] then
			-- in a set
		elseif IsProfessionGear(piece.link) then
			kept = kept + 1
		else
			count = count + 1
			local note = piece.equipped and " |cff808080(worn)|r" or piece.bank and " |cff808080(in bank)|r" or ""
			if piece.minLevel > playerLevel then
				note = note .. (" |cffffd100(needs level %d - may be an upgrade later)|r"):format(piece.minLevel)
			end
			print("  " .. piece.link .. note)
		end
	end
	if count == 0 then
		print("  Nothing - every piece is in a set or is profession gear.")
	else
		print(("  %d item(s)."):format(count))
	end
	if kept > 0 then
		print(("  Left out %d profession or fishing item(s)."):format(kept))
	end
end

local function Run(msg)
	local command = msg:lower():match("^%s*(%S+)%s*$")
	if command == "debug" then
		Debug()
		return
	elseif command == "config" or command == "options" or command == "settings" then
		ns.OpenOptions()
		return
	end
	if not (PawnGetItemData and PawnCommon and PawnCommon.Scales) then
		Print("Pawn isn't ready yet. Try again in a moment.")
		return
	end
	local specs, classID = GetSpecs()

	local spec, equip, unused
	local showGear = command == "show"
	for word in msg:lower():gmatch("%S+") do
		if showGear then
			break
		elseif word == "equip" then
			equip = true
		elseif word == "unused" then
			unused = true
		elseif word == "fishing" or word == "fish" then
			spec = FISHING
		else
			spec = FindSpec(specs, classID, word)
			if not spec then
				-- Covers "help" and anything else we don't recognise.
				Usage(specs)
				return
			end
		end
	end
	if unused and (spec or equip) then
		Usage(specs)
		return
	end
	if not (spec and spec.fishing) and #specs == 0 then
		Print("Pawn has no scales for your class, so there's nothing to score gear with.")
		return
	end
	if not spec and not unused and not showGear then
		-- No spec named: use the talent tree with the most points.
		local points
		spec, points = DetectSpec(specs, classID)
		if not spec then
			Print("couldn't tell your spec from your talents, so name one.")
			Usage(specs)
			return
		end
		Print(("your talents are %s (%d/%d/%d)."):format(spec.name, points[1], points[2], points[3]))
	end

	if showGear then
		ns.ShowGearList()
		return
	end

	local gear, pending = ScanGear()
	if pending > 0 then
		Print(("%d item(s) are still loading. Try again in a second."):format(pending))
		return
	end

	if unused then
		ShowUnused(gear, TrackedSpecs())
		return
	end

	-- Returns the plan, and for a spec the scored items it was built from and the pieces
	-- it was made to use for a set bonus.
	local function PlanFor(pieces)
		if spec.fishing then return BuildFishingPlan(pieces) end
		local items = ScoreGear(pieces, spec.scale)
		local plan, _, forced = BuildPlan(spec, items)
		return plan, items, forced
	end

	-- Bank gear can only be put on while the bank is open. Away from it, equipping uses
	-- the best of what's on you, so you don't end up in half of a set.
	local bankOpen = ns.BankIsOpen()
	local pieces = (equip and not bankOpen) and CarriedGear(gear) or gear
	local plan, items, forced = PlanFor(pieces)
	local changes, fromBank = ShowPlan(spec, plan, items)
	if not spec.fishing then
		for _, line in ipairs(EnchantNotes(spec, plan, items)) do print("  " .. line) end
	end
	if ns.db.setWarnings and not spec.fishing then
		for _, line in ipairs(ns.SetNotes(spec, items, plan, forced)) do print("  " .. line) end
	end
	if equip then
		if changes > 0 then EquipPlan(plan) end
		if not bankOpen then NoteBankUpgrades((PlanFor(gear))) end
	elseif changes > 0 then
		print(("  Type |cffffffff/mm equip %s|r to put it on."):format(spec.command))
		if fromBank > 0 and not bankOpen then
			print("  Gear in the bank is only equipped while the bank is open.")
		end
	end
	if not ns.BankSeen() then
		print("  Your bank hasn't been read yet. Open it once to include its gear.")
	end
end

ns.PREFIX = PREFIX
ns.Print = Print
ns.IsManagedGear = IsManagedGear
ns.TooltipLines = TooltipLines
ns.RequiredLevel = RequiredLevel
ns.ScanGear = ScanGear
ns.SpecsUsing = SpecsUsing
ns.IsProfessionGear = IsProfessionGear
ns.ScoreGear = ScoreGear
ns.MakeItem = MakeItem
ns.BuildPlan = BuildPlan
ns.SetCost = SetCost
ns.WornValue = WornValue
ns.EquipSpec = EquipSpec
ns.SLOT_ORDER = SLOT_ORDER
ns.GetSpecs = GetSpecs
ns.IsSpecTracked = IsSpecTracked
ns.TrackedSpecs = TrackedSpecs
ns.TrackSpec = TrackSpec

SLASH_MIKEMOD1 = "/mm"
SLASH_MIKEMOD2 = "/mikemod"
SlashCmdList["MIKEMOD"] = Run
