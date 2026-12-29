-- Item sets: values set bonuses, and warns about the ones it can't value.
--
-- Pawn scores an item's own stats only. A set bonus that is plain stats ("+40 Attack
-- Power") is valued here with the spec's Pawn scale, and BuildPlan in MikeMod.lua counts
-- it when it chooses gear. A bonus that isn't (a proc, "Improves your ...") can't be
-- valued, so the choice ignores it and you get a warning when it's broken, completed or
-- passed up.
--
-- Everything is read from item tooltips, which show a set like this:
--   Battlegear of Might (3/8)        the set's name, pieces worn, pieces in the set
--   Set: +10 Shadow Resistance.      a bonus you have now
--   (5) Set: Improves your ...       a bonus you don't, and the pieces it needs
-- A bonus you have now doesn't show how many pieces it needs. So the numbers are saved
-- (in MikeModDB.setBonuses) whenever a bonus is seen without being worn. A bonus that was
-- never seen that way can't be counted, and is reported as one you "may" lose.

local _, ns = ...

local LAST_SLOT = 18

-- Turns one of the game's tooltip formats, such as "(%d) Set: %s", into a pattern that
-- matches a whole line and captures its numbers and text.
local function Pattern(format, fallback)
	if type(format) ~= "string" then format = fallback end
	local pattern = format:gsub("%%%d%$", "%%") -- "%1$s" (other languages) -> "%s"
	pattern = pattern:gsub("[%^%$%(%)%.%[%]%*%+%-%?]", "%%%0")
	pattern = pattern:gsub("%%d", "(%%d+)"):gsub("%%s", "(.+)")
	return "^" .. pattern .. "$"
end

local SET_NAME = Pattern(ITEM_SET_NAME, "%s (%d/%d)")
local BONUS_NOT_WORN = Pattern(ITEM_SET_BONUS_GRAY, "(%d) Set: %s")
local BONUS_WORN = Pattern(ITEM_SET_BONUS, "Set: %s")

-- Sorts what a pattern captured into its text and its numbers, whatever order they came in.
-- The text is nil if the line didn't match.
local function Captures(...)
	local text, numbers = nil, {}
	for i = 1, select("#", ...) do
		local value = select(i, ...)
		if tonumber(value) then
			numbers[#numbers + 1] = tonumber(value)
		else
			text = value
		end
	end
	return text, numbers
end

-- Reads the set an item belongs to off its tooltip. Returns the set's name and its
-- bonuses in order, each { text, threshold }, or nothing if the item isn't in a set.
-- threshold is the number of pieces the bonus needs, or nil if that isn't known yet.
local function ReadSet(link)
	local name
	local bonuses = {}
	for _, line in ipairs(ns.TooltipLines(link, true)) do
		local text, numbers = Captures(line:match(SET_NAME))
		if text and #numbers == 2 then
			name = name or text
		else
			text, numbers = Captures(line:match(BONUS_NOT_WORN))
			if text and numbers[1] then
				bonuses[#bonuses + 1] = { text = text, threshold = numbers[1] }
			else
				text = line:match(BONUS_WORN)
				if text then bonuses[#bonuses + 1] = { text = text } end
			end
		end
	end
	if not name then return end

	-- Save the piece counts we can see, and fill in the ones we can't from earlier.
	if ns.db then
		ns.db.setBonuses = ns.db.setBonuses or {}
		local known = ns.db.setBonuses[name] or {}
		ns.db.setBonuses[name] = known
		for _, bonus in ipairs(bonuses) do
			if bonus.threshold then
				known[bonus.text] = bonus.threshold
			else
				bonus.threshold = known[bonus.text]
			end
		end
	end
	return name, bonuses
end

local setOf = {}   -- [link] = set name, or false for an item that isn't in a set
local sample = {}  -- [set name] = a link to one of its pieces, to read the bonuses from
local bonusesOf = {} -- [set name] = bonuses; thrown away when the gear you wear changes
local worn         -- [set name] = pieces worn now; thrown away the same way

-- Returns the name of the set an item is in, or nil. The item must have loaded.
function ns.SetOf(link)
	local name = setOf[link]
	if name == nil then
		local bonuses
		name, bonuses = ReadSet(link)
		name = name or false
		setOf[link] = name
		if name then
			sample[name] = link
			bonusesOf[name] = bonuses
		end
	end
	return name or nil
end

local function Bonuses(name)
	if not bonusesOf[name] then
		local _, bonuses = ReadSet(sample[name])
		bonusesOf[name] = bonuses or {}
	end
	return bonusesOf[name]
end

local function WornCounts()
	if not worn then
		worn = {}
		for slot = 1, LAST_SLOT do
			local link = GetInventoryItemLink("player", slot)
			local name = link and ns.SetOf(link)
			if name then worn[name] = (worn[name] or 0) + 1 end
		end
	end
	return worn
end

-- Counts the pieces of each set among some items: a plan (slot -> item) or any other
-- table whose values have a link. Returns { [set name] = pieces }.
function ns.SetCounts(items)
	local counts = {}
	for _, item in pairs(items) do
		local name = ns.SetOf(item.link)
		if name then counts[name] = (counts[name] or 0) + 1 end
	end
	return counts
end

local statsOf = {} -- [bonus text] = the stats Pawn reads from it, or false if it reads none

-- Returns what a set bonus is worth to a Pawn scale, or nil if it can't be valued. The
-- text is read by Pawn's own tooltip parser, which knows stats as they're worded on an
-- item ("Equip: +40 Attack Power.") or an enchant ("+10 Shadow Resistance"). A bonus of
-- stats the scale gives no weight to is worth 0, which is still a value.
function ns.BonusValue(text, scale)
	local stats = statsOf[text]
	if stats == nil then
		stats = false
		if PawnLookForSingleStat and PawnRegexes then
			local equip = PawnLocal and PawnLocal.TooltipParsing and PawnLocal.TooltipParsing.Equip or "Equip:"
			for _, wording in ipairs({ equip .. " " .. text, text, (text:gsub("%.$", "")) }) do
				local found = {}
				local ok, understood = pcall(PawnLookForSingleStat, PawnRegexes, found, wording, false)
				if ok and understood and next(found) then
					stats = found
					break
				end
			end
		end
		statsOf[text] = stats
	end
	if not stats or not scale then return end
	local ok, value = pcall(PawnGetItemValue, stats, nil, nil, scale, false, false, true)
	if ok then return value end
end

-- True if a plan's score counts this bonus: its value and its piece count are both known.
local function IsScored(bonus, scale)
	return bonus.threshold ~= nil and ns.BonusValue(bonus.text, scale) ~= nil
end

-- Adds up the set bonuses worn in a plan that are worth something to a scale. items is
-- a plan or any table whose values have a link. Returns the total, and a list of
-- { set, thresholds, value } for the sets that added to it.
function ns.ScoredBonuses(items, scale)
	local total, list = 0, {}
	for name, count in pairs(ns.SetCounts(items)) do
		local value, thresholds = 0, {}
		for _, bonus in ipairs(Bonuses(name)) do
			local worth = bonus.threshold and bonus.threshold <= count and ns.BonusValue(bonus.text, scale)
			if worth and worth > 0 then
				value = value + worth
				thresholds[#thresholds + 1] = bonus.threshold
			end
		end
		if value > 0 then
			total = total + value
			list[#list + 1] = { set = name, thresholds = thresholds, value = value }
		end
	end
	return total, list
end

-- Lists the bonuses worth something to a scale that some items hold enough pieces for,
-- as { set, threshold }. These are the bonuses BuildPlan weighs.
function ns.ScoredTiers(items, scale)
	local tiers = {}
	for name, count in pairs(ns.SetCounts(items)) do
		for _, bonus in ipairs(Bonuses(name)) do
			if bonus.threshold and bonus.threshold <= count and (ns.BonusValue(bonus.text, scale) or 0) > 0 then
				tiers[#tiers + 1] = { set = name, threshold = bonus.threshold }
			end
		end
	end
	return tiers
end

-- Says what going from one group of set pieces to another does to the set bonuses a
-- scale's score doesn't count. before and after come from ns.SetCounts. Returns a list of
--   { kind, set, thresholds, label }
-- one for each set and kind. kind is "lost", "gained", or "maybe": a bonus you have now
-- that might be lost, because the number of pieces it needs isn't known. thresholds is
-- the piece counts of the bonuses, and label is the set's name with them: "Might (3, 5)".
function ns.SetChanges(before, after, scale)
	local changes, byKey = {}, {}
	local function Add(kind, name, threshold)
		local change = byKey[kind .. name]
		if not change then
			change = { kind = kind, set = name, thresholds = {} }
			byKey[kind .. name] = change
			changes[#changes + 1] = change
		end
		change.thresholds[#change.thresholds + 1] = threshold
	end

	local names = {}
	for name in pairs(before) do names[name] = true end
	for name in pairs(after) do names[name] = true end

	for name in pairs(names) do
		local was, now = before[name] or 0, after[name] or 0
		if was ~= now then
			for _, bonus in ipairs(Bonuses(name)) do
				local needs = bonus.threshold
				if IsScored(bonus, scale) then
					-- already in the score
				elseif needs then
					if now < needs and needs <= was then
						Add("lost", name, needs)
					elseif was < needs and needs <= now then
						Add("gained", name, needs)
					end
				elseif now < was and now < (WornCounts()[name] or 0) then
					-- You have this bonus, so it needs no more pieces than you're wearing.
					-- Fewer than that might be too few.
					Add("maybe", name)
				end
			end
		end
	end
	for _, change in ipairs(changes) do
		change.label = #change.thresholds > 0
			and ("%s (%s)"):format(change.set, table.concat(change.thresholds, ", ")) or change.set
	end
	return changes
end

-- Returns the lines to print under a spec's plan: what it does to the bonuses you have on
-- now that its score doesn't count, and the bonuses it passes up, with the score it would
-- cost to wear them. That's the nearest bonus in each set that can be scored, whose cost
-- is what's left after counting its value, and the nearest that can't. items is the
-- scored gear the plan was built from, and forced the pieces it was made to use.
function ns.SetNotes(spec, items, plan, forced)
	local lines = {}
	local after = ns.SetCounts(plan)
	for _, change in ipairs(ns.SetChanges(WornCounts(), after, spec.scale)) do
		if change.kind == "lost" then
			lines[#lines + 1] = "|cffff7070Breaks set bonus:|r " .. change.label
		elseif change.kind == "maybe" then
			lines[#lines + 1] = "|cffffd100May break a set bonus:|r " .. change.label
		else
			lines[#lines + 1] = "|cff40ff40Completes set bonus:|r " .. change.label
		end
	end
	for name, own in pairs(ns.SetCounts(items)) do
		local now = after[name] or 0
		local shown = {} -- "scored" and "unscored", and the piece counts already listed
		for _, bonus in ipairs(Bonuses(name)) do
			local needs = bonus.threshold
			if needs and now < needs and needs <= own then
				local worth = ns.BonusValue(bonus.text, spec.scale)
				local kind = worth and "scored" or "unscored"
				-- A bonus of stats this spec has no use for isn't worth a line.
				if worth ~= 0 and not shown[kind] then
					shown[kind] = true
					local cost = not shown[needs] and ns.SetCost(spec, items, plan, forced, name, needs)
					if cost then
						shown[needs] = true
						lines[#lines + 1] = ("|cffffd100Passes up set bonus:|r %s (%d), %.1f to wear"):format(name, needs, -cost)
					end
				end
			end
		end
	end
	return lines
end

local frame = CreateFrame("Frame")
frame:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
frame:SetScript("OnEvent", function()
	bonusesOf, worn = {}, nil
end)
