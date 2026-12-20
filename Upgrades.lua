-- Item tooltips: says which of your specs an item would be an upgrade for.
--
-- An item is an upgrade for a spec if adding it to everything you own changes that
-- spec's best set, and the set's total score goes up. Comparing whole sets, not single
-- slots, is what makes a shield comparable when you're holding a two-hander.
--
-- Tooltips are shown constantly, so the work is cached:
--   - each spec's best set is built once, and thrown away when bags, bank or gear change
--   - each item's answer is kept until then, so hovering it again costs nothing

local _, ns = ...

local GREEN = { 0.25, 1, 0.25 }
local GREY = { 0.5, 0.5, 0.5 }
local RED = { 1, 0.45, 0.45 }
local YELLOW = { 1, 0.82, 0 }
local MIN_GAIN = 0.005 -- score gains smaller than this are rounding noise
local FORCE_BONUS = 1000000 -- added to an item's score to make a set use it; see Evaluate

-- The cached sets, or nil when they need rebuilding:
--   specs    the class's specs
--   sets     per spec index: { items, plan, total, inPlan = { [link] = true },
--            setCounts = pieces of each item set in the plan }
--   owned    { [link] = true } for gear that's equipped, in the bags or in the bank
--   results  { [link] = answer } for items already evaluated; false means "not gear"
--   level    player level when built
local cache

-- Timings in milliseconds, shown by /mm debug.
local stats = {
	rebuilds = 0, lastRebuild = 0, maxRebuild = 0,
	evaluations = 0, lastEvaluation = 0, maxEvaluation = 0,
	cacheHits = 0, lastError = nil,
}

local function PlanTotal(plan)
	local total = 0
	for _, item in pairs(plan) do total = total + item.score end
	return total
end

-- Builds every spec's best set from what you own. Returns nil if Pawn isn't ready or
-- an item hasn't loaded yet, so the next tooltip tries again.
local function Rebuild()
	if not (PawnGetItemData and PawnCommon and PawnCommon.Scales) then return end
	local started = debugprofilestop()

	local gear, pending = ns.ScanGear()
	if pending > 0 then return end

	local built = { specs = ns.GetSpecs(), sets = {}, owned = {}, results = {}, level = UnitLevel("player") }
	for _, piece in ipairs(gear) do built.owned[piece.link] = true end
	for i, spec in ipairs(built.specs) do
		local items = ns.ScoreGear(gear, spec.scale)
		local plan = ns.BuildPlan(spec, items)
		local inPlan = {}
		for _, item in pairs(plan) do inPlan[item.link] = true end
		built.sets[i] = { items = items, plan = plan, total = PlanTotal(plan), inPlan = inPlan,
			setCounts = ns.SetCounts(plan) }
	end

	local elapsed = debugprofilestop() - started
	stats.rebuilds = stats.rebuilds + 1
	stats.lastRebuild = elapsed
	stats.maxRebuild = math.max(stats.maxRebuild, elapsed)
	cache = built
	return built
end

-- Returns links for the items that are in the old set but not the new one, joined for
-- display, or nil if nothing was dropped (the new item filled an empty slot).
local function DroppedFrom(oldPlan, newPlan)
	local kept = {}
	for _, item in pairs(newPlan) do kept[item.piece] = true end
	local dropped = {}
	for slot = 1, 18 do
		local item = oldPlan[slot]
		if item and not kept[item.piece] then dropped[#dropped + 1] = item.link end
	end
	if #dropped > 0 then return table.concat(dropped, " and ") end
end

local function UsesPiece(plan, piece)
	for _, item in pairs(plan) do
		if item.piece == piece then return true end
	end
	return false
end

-- Works out what to say about one item. Returns:
--   false                                   it isn't gear we manage
--   nil                                     it hasn't loaded yet; ask again later
--   { owned = true, specs = { names } }     you have it; the specs whose best set uses it
--   { needsLevel = n or nil, specs = { { name, gain, versus, setChanges } } }
--                                           you don't. gain is how much the spec's set total
--                                           would change if the set used the item: positive
--                                           for an upgrade, zero or negative otherwise, and
--                                           nil if the spec can't use the item at all.
--                                           versus is what it would push out of the set.
--                                           setChanges, on an upgrade, is what the swap does
--                                           to set bonuses (see ns.SetChanges).
local function Evaluate(built, link)
	if built.owned[link] then
		local names = {}
		for i, spec in ipairs(built.specs) do
			if built.sets[i].inPlan[link] then names[#names + 1] = spec.name end
		end
		return { owned = true, specs = names }
	end

	if not PawnCanItemHaveStats(link) then return false end
	local _, _, _, equipLoc = C_Item.GetItemInfoInstant(link)
	if not ns.IsManagedGear(equipLoc) then return false end
	local name, _, _, _, minLevel = C_Item.GetItemInfo(link)
	if not name then return nil end

	minLevel = minLevel or 0
	local data = PawnGetItemData(link)
	local piece = { link = link, equipLoc = equipLoc, minLevel = minLevel, data = data }
	local result = { needsLevel = minLevel > built.level and minLevel or nil, specs = {} }

	for i, spec in ipairs(built.specs) do
		local set = built.sets[i]
		local entry = { name = spec.name }
		local score = data and PawnGetSingleValueFromItem(data, spec.scale) or 0
		if score > 0 then
			local items = { false }
			for _, item in ipairs(set.items) do items[#items + 1] = item end

			-- Rebuild this spec's set as if you also owned the item, and see if it gets used.
			items[1] = ns.MakeItem(piece, score)
			local plan = ns.BuildPlan(spec, items)
			local gain = PlanTotal(plan) - set.total
			if UsesPiece(plan, piece) and gain > MIN_GAIN then
				entry.gain = gain
				entry.versus = DroppedFrom(set.plan, plan)
				entry.setChanges = ns.SetChanges(set.setCounts, ns.SetCounts(plan))
			else
				-- Not an upgrade. To say how much worse it is, make the set use it anyway by
				-- giving it an enormous score, then add the set up with its real score.
				local forced = ns.MakeItem(piece, score + FORCE_BONUS)
				items[1] = forced
				plan = ns.BuildPlan(spec, items)
				if UsesPiece(plan, piece) then
					local total = 0
					for _, item in pairs(plan) do
						-- An off-hand copy carries a scaled score, so scale the real one to match.
						total = total + (item.piece == piece and score * (item.score / forced.score) or item.score)
					end
					entry.gain = math.min(total - set.total, 0)
					entry.versus = DroppedFrom(set.plan, plan)
				end
			end
		end
		result.specs[i] = entry
	end
	return result
end

local function AddLine(tooltip, text, color)
	tooltip:AddLine("MikeMod: " .. text, color[1], color[2], color[3])
end

local function Render(tooltip, result)
	if result.owned then
		if #result.specs > 0 then
			AddLine(tooltip, "in your best set for " .. table.concat(result.specs, ", "), GREEN)
		else
			AddLine(tooltip, "not in any spec's best set", GREY)
		end
		return
	end

	local showAll = ns.db.tooltipAllSpecs
	local lines = 0
	local levelNote = result.needsLevel and (" at level " .. result.needsLevel) or ""
	for _, entry in ipairs(result.specs) do
		local versus = entry.versus or "nothing"
		if entry.gain and entry.gain > MIN_GAIN then
			lines = lines + 1
			AddLine(tooltip, ("%s upgrade%s, +%.1f, replaces %s"):format(entry.name, levelNote, entry.gain, versus), GREEN)
			-- The score doesn't count set bonuses, so say when the swap changes one.
			for _, change in ipairs(ns.db.setWarnings and entry.setChanges or {}) do
				if change.kind == "lost" then
					AddLine(tooltip, ("%s: breaks the %d-piece bonus of %s"):format(entry.name, change.threshold, change.set), RED)
				elseif change.kind == "maybe" then
					AddLine(tooltip, ("%s: may break a set bonus of %s"):format(entry.name, change.set), YELLOW)
				else
					AddLine(tooltip, ("%s: completes the %d-piece bonus of %s"):format(entry.name, change.threshold, change.set), GREEN)
				end
			end
		elseif entry.gain and entry.gain < -MIN_GAIN then
			lines = lines + 1
			AddLine(tooltip, ("%s %.1f, worse than %s"):format(entry.name, entry.gain, versus), RED)
		elseif entry.gain then
			lines = lines + 1
			AddLine(tooltip, ("%s +0.0, same as %s"):format(entry.name, versus), GREY)
		elseif showAll then
			lines = lines + 1
			AddLine(tooltip, entry.name .. " can't use this", GREY)
		end
	end
	if lines == 0 then
		AddLine(tooltip, "no spec can use this", GREY)
	end
end

local function GetTooltipLink(tooltip)
	local getItem = (TooltipUtil and TooltipUtil.GetDisplayedItem) or tooltip.GetItem
	if not getItem then return end
	local _, link = getItem(tooltip)
	return link
end

local function OnTooltipItem(tooltip)
	-- Only the main tooltips. Pawn and this addon read item stats through hidden tooltips
	-- of their own, and those must not trigger this again.
	if tooltip ~= GameTooltip and tooltip ~= ItemRefTooltip then return end
	if not (ns.db and ns.db.tooltipUpgrades) then return end
	if InCombatLockdown() then return end

	local link = GetTooltipLink(tooltip)
	if not link then return end
	local built = cache or Rebuild()
	if not built or #built.specs == 0 then return end

	local result = built.results[link]
	if result == nil then
		local started = debugprofilestop()
		result = Evaluate(built, link)
		if result == nil then return end
		built.results[link] = result

		local elapsed = debugprofilestop() - started
		stats.evaluations = stats.evaluations + 1
		stats.lastEvaluation = elapsed
		stats.maxEvaluation = math.max(stats.maxEvaluation, elapsed)
	else
		stats.cacheHits = stats.cacheHits + 1
	end

	if result then Render(tooltip, result) end
end

-- A mistake in here must never break the game's tooltips, so errors are caught and
-- kept for /mm debug.
local function SafeOnTooltipItem(tooltip)
	local ok, err = pcall(OnTooltipItem, tooltip)
	if not ok then stats.lastError = tostring(err) end
end

local hooked = false
if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall
	and Enum and Enum.TooltipDataType and Enum.TooltipDataType.Item then
	hooked = pcall(TooltipDataProcessor.AddTooltipPostCall, Enum.TooltipDataType.Item, SafeOnTooltipItem)
end
if not hooked then
	for _, tooltip in ipairs({ GameTooltip, ItemRefTooltip }) do
		if tooltip and tooltip.HookScript then
			hooked = pcall(tooltip.HookScript, tooltip, "OnTooltipSetItem", SafeOnTooltipItem) or hooked
		end
	end
end

-- Anything that changes what you own, or what you can wear, makes the cached sets stale.
local frame = CreateFrame("Frame")
frame:RegisterEvent("BAG_UPDATE_DELAYED")
frame:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
frame:RegisterEvent("PLAYER_LEVEL_UP")
frame:RegisterEvent("BANKFRAME_OPENED")
frame:RegisterEvent("BANKFRAME_CLOSED")
frame:RegisterEvent("PLAYERBANKSLOTS_CHANGED")
frame:SetScript("OnEvent", function() cache = nil end)

-- Adds the tooltip timings to /mm debug.
function ns.DebugTiming(say)
	say("  tooltip hook: " .. (hooked and "installed" or "NOT installed")
		.. ", setting " .. ((ns.db and ns.db.tooltipUpgrades) and "on" or "off"))
	say(("  set rebuilds: %d, last %.2f ms, slowest %.2f ms"):format(stats.rebuilds, stats.lastRebuild, stats.maxRebuild))
	say(("  item evaluations: %d, last %.2f ms, slowest %.2f ms, cache hits %d"):format(
		stats.evaluations, stats.lastEvaluation, stats.maxEvaluation, stats.cacheHits))
	if stats.lastError then say("  last tooltip error: " .. stats.lastError) end
end
