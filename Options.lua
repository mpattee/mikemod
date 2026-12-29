-- Saved settings and the panel that edits them (Options > AddOns > MikeMod, or /mm config).
--
-- To add a setting: add a row to SETTINGS, then read it elsewhere as ns.db.<key>.

local ADDON_NAME, ns = ...

-- Each row becomes a checkbox in the panel, in this order.
local SETTINGS = {
	{
		key = "tooltipUpgrades",
		default = true,
		name = "Show upgrades on item tooltips",
		tooltip = "Adds a line to item tooltips saying which of your specs an item would be an upgrade for, counting the gear in your bags and bank as well as what you're wearing.",
	},
	{
		key = "tooltipAllSpecs",
		default = false,
		name = "List every spec on tooltips",
		tooltip = "Lists each of your specs on the tooltip, including the ones that can't use the item at all. When off, only the specs that could wear it are listed.",
	},
	{
		key = "setWarnings",
		default = true,
		name = "Warn about set bonuses",
		tooltip = "Says when a set of gear or an upgrade would break, complete or pass up a set bonus that can't be scored. Set bonuses that are plain stats are scored and count when gear is chosen, whatever this is set to.",
	},
}

local category

local function RegisterPanel()
	if not (Settings and Settings.RegisterVerticalLayoutCategory and Settings.RegisterAddOnSetting
		and Settings.CreateCheckbox and Settings.RegisterAddOnCategory) then
		return
	end
	local layout
	category, layout = Settings.RegisterVerticalLayoutCategory("MikeMod")
	for _, row in ipairs(SETTINGS) do
		local setting = Settings.RegisterAddOnSetting(category, "MikeMod_" .. row.key, row.key, ns.db,
			Settings.VarType.Boolean, row.name, row.default)
		Settings.CreateCheckbox(category, setting, row.tooltip)
	end
	if layout and CreateSettingsButtonInitializer then
		layout:AddInitializer(CreateSettingsButtonInitializer("Your gear", "Show", function()
			-- Close the settings first, or they'd cover the window.
			if SettingsPanel and not InCombatLockdown() then HideUIPanel(SettingsPanel) end
			ns.ShowGearList()
		end, "Opens a window listing the gear you have on and in your bags, the specs that use each piece, and a Disenchant button for the unused ones. Same as /mm show.", true))
	end
	Settings.RegisterAddOnCategory(category)
end

function ns.OpenOptions()
	if category and Settings.OpenToCategory then
		Settings.OpenToCategory(category:GetID())
	else
		ns.Print("the settings panel isn't available on this client.")
	end
end

local frame = CreateFrame("Frame")
frame:RegisterEvent("ADDON_LOADED")
frame:SetScript("OnEvent", function(self, _, name)
	if name ~= ADDON_NAME then return end
	self:UnregisterEvent("ADDON_LOADED")

	MikeModDB = MikeModDB or {}
	for _, row in ipairs(SETTINGS) do
		if MikeModDB[row.key] == nil then MikeModDB[row.key] = row.default end
	end
	ns.db = MikeModDB

	RegisterPanel()
end)
