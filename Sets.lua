-- Item sets: warns when a change of gear would break or complete a set bonus.
--
-- Pawn scores stats only, so a set bonus counts for nothing when sets are chosen. This
-- file doesn't change the choice. It only says what the choice does to your bonuses.
--
-- Everything is read from item tooltips, which show a set like this:
--   Battlegear of Might (3/8)        the set's name, pieces worn, pieces in the set
--   Set: +10 Shadow Resistance.      a bonus you have now
--   (5) Set: Improves your ...       a bonus you don't, and the pieces it needs
-- A bonus you have now doesn't show how many pieces it needs. So the numbers are saved
-- (in MikeModDB.setBonuses) whenever a bonus is seen without being worn. A bonus that was
-- never seen that way is reported as one you "may" lose.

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

-- Says what going from one group of set pieces to another does to set bonuses. before
-- and after come from ns.SetCounts. Returns a list of
--   { kind, set, was, now, threshold, text }
-- where kind is "lost", "gained", or "maybe": a bonus you have now that might be lost,
-- because the number of pieces it needs isn't known (threshold is nil).
function ns.SetChanges(before, after)
	local changes = {}
	local names = {}
	for name in pairs(before) do names[name] = true end
	for name in pairs(after) do names[name] = true end

	for name in pairs(names) do
		local was, now = before[name] or 0, after[name] or 0
		if was ~= now then
			for _, bonus in ipairs(Bonuses(name)) do
				local needs = bonus.threshold
				local kind
				if needs then
					if now < needs and needs <= was then
						kind = "lost"
					elseif was < needs and needs <= now then
						kind = "gained"
					end
				elseif now < was and now < (WornCounts()[name] or 0) then
					-- You have this bonus, so it needs no more pieces than you're wearing.
					-- Fewer than that might be too few.
					kind = "maybe"
				end
				if kind then
					changes[#changes + 1] = { kind = kind, set = name, was = was, now = now, threshold = needs, text = bonus.text }
				end
			end
		end
	end
	return changes
end

-- Finds bonuses you could have with gear you own but a plan doesn't use. pieces is the
-- gear the plan was built from. Returns a list of { set, own, threshold, text }, the
-- nearest such bonus for each set.
local function Reachable(pieces, after)
	local own, taken = {}, {}
	local level = UnitLevel("player")
	for _, piece in ipairs(pieces) do
		local name = (piece.equipped or piece.minLevel <= level) and ns.SetOf(piece.link)
		if name then
			-- Two helms from one set only count once: each piece needs a slot of its own.
			local slot1, slot2 = PawnGetSlotsForItemType(piece.equipLoc)
			slot1 = slot1 or piece.equipLoc
			taken[name] = taken[name] or {}
			local slot = (not taken[name][slot1] and slot1) or (slot2 and not taken[name][slot2] and slot2)
			if slot then
				taken[name][slot] = true
				own[name] = (own[name] or 0) + 1
			end
		end
	end

	local found = {}
	for name, count in pairs(own) do
		local now = after[name] or 0
		for _, bonus in ipairs(Bonuses(name)) do
			if bonus.threshold and now < bonus.threshold and bonus.threshold <= count then
				found[#found + 1] = { set = name, own = count, threshold = bonus.threshold, text = bonus.text }
				break
			end
		end
	end
	return found
end

-- Returns the lines to print under a plan: what it does to the set bonuses you have on
-- now, and bonuses you own enough pieces for that it passes up.
function ns.SetNotes(pieces, plan)
	local lines = {}
	local after = ns.SetCounts(plan)
	for _, change in ipairs(ns.SetChanges(WornCounts(), after)) do
		local count = ("%s goes from %d to %d piece(s)"):format(change.set, change.was, change.now)
		if change.kind == "lost" then
			lines[#lines + 1] = ("|cffff7070Breaks a set bonus:|r %s, losing (%d) %s"):format(count, change.threshold, change.text)
		elseif change.kind == "maybe" then
			lines[#lines + 1] = ("|cffffd100May break a set bonus:|r %s. You have: %s"):format(count, change.text)
		else
			lines[#lines + 1] = ("|cff40ff40Completes a set bonus:|r %s, giving (%d) %s"):format(count, change.threshold, change.text)
		end
	end
	for _, bonus in ipairs(Reachable(pieces, after)) do
		lines[#lines + 1] = ("|cffffd100Set bonus passed up:|r you own %d piece(s) of %s, and this set wears %d. (%d) %s"):format(
			bonus.own, bonus.set, after[bonus.set] or 0, bonus.threshold, bonus.text)
	end
	return lines
end

local frame = CreateFrame("Frame")
frame:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
frame:SetScript("OnEvent", function()
	bonusesOf, worn = {}, nil
end)
