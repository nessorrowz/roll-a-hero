--!strict
-- Robux store (MON-01 game passes, MON-02 developer products). Lists the items in Config/Monetization whose id is
-- created for this environment (id 0 = hidden; nothing created yet -> a "Store coming soon" empty state).
--
-- * Prices are read at runtime with MarketplaceService:GetProductInfo (InfoType.GamePass for passes,
--   InfoType.Product for products): pcall, one retry, cached per session. Never hard-coded Robux.
-- * Luck passes show "Your luck: xA now -> xB with it" plus the top two rarities before and after
--   (OddsPanel.passPrompt, overall tier x rarity odds), live while luck changes.
-- * Rolls products are paid random items: an Odds button (opens OddsPanel for the selected tier, the tier the
--   rolls use) sits before the Buy button, with a line saying so.
-- * Buying only opens Roblox's purchase prompt. Granting is server-side (GamePasses / PurchaseService); "Owned"
--   follows the `Pass_<key>` attributes the server sets.
-- Pure selection and text rules live in shared/Util/StoreFormat.luau (tests/StoreFormat.spec.luau).

local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Monetization = require(Shared:WaitForChild("Config"):WaitForChild("Monetization"))
local StoreFormat = require(Shared:WaitForChild("Util"):WaitForChild("StoreFormat"))

local Theme = require(script.Parent.Theme)
local Components = require(script.Parent.Components)
local OddsPanel = require(script.Parent.OddsPanel)
local State = require(script.Parent.Parent.State)

local player = Players.LocalPlayer

local RETRY_DELAY = 1.5 -- seconds before the one retry of a failed GetProductInfo
local BUY_WIDTH = 110
local ODDS_WIDTH = 80

local Store = {}

local modal: Components.Modal? = nil
local isOpen = false
local renderQueued = false

-- priceKey -> last lookup result (successes stay for the session; failures are retried on the next open).
local prices: { [string]: StoreFormat.PriceState } = {}
local pending: { [string]: boolean } = {}

local function owns(key: string): boolean
	return player:GetAttribute("Pass_" .. key) == true
end

local function lookup(item: StoreFormat.Item): StoreFormat.PriceState
	local infoType = if item.kind == "pass" then Enum.InfoType.GamePass else Enum.InfoType.Product
	local state: StoreFormat.PriceState = { ok = false, price = nil, forSale = nil }
	for attempt = 1, 2 do
		local ok, info = pcall(MarketplaceService.GetProductInfo, MarketplaceService, item.id, infoType)
		if ok then
			state = StoreFormat.parseInfo(info)
			if state.ok then
				return state
			end
		else
			warn(string.format("[Store] price lookup %s (%d) failed: %s", item.key, item.id, tostring(info)))
		end
		if attempt == 1 then
			task.wait(RETRY_DELAY)
		end
	end
	return state
end

-- Starts a lookup unless the price is known or one is already running. Redraws when it lands.
local function fetchPrice(item: StoreFormat.Item)
	local key = StoreFormat.priceKey(item.kind, item.id)
	if prices[key] ~= nil or pending[key] then
		return
	end
	pending[key] = true
	task.spawn(function()
		prices[key] = lookup(item)
		pending[key] = nil
		Store.refresh()
	end)
end

local function prompt(item: StoreFormat.Item)
	local ok, err = pcall(function()
		if item.kind == "pass" then
			MarketplaceService:PromptGamePassPurchase(player, item.id)
		else
			MarketplaceService:PromptProductPurchase(player, item.id)
		end
	end)
	if not ok then
		warn("[Store] purchase prompt failed: " .. tostring(err))
	end
end

local function row(item: StoreFormat.Item, order: number, parent: Instance)
	local owned = item.kind == "pass" and owns(item.key)
	local price = prices[StoreFormat.priceKey(item.kind, item.id)]

	local frame = Components.group(item.key, order, parent)
	frame.BackgroundTransparency = 0
	frame.BackgroundColor3 = Theme.colors.section
	Components.corner(frame, Theme.sizes.smallCorner)
	Components.padding(frame, Theme.sizes.gap)
	Components.list(frame, 4)
	if owned then
		Components.stroke(frame, Theme.colors.good)
	end

	local n = 0
	local function nextOrder(): number
		n += 1
		return n
	end

	Components.label("Name", item.name, "heading", nextOrder(), frame)
	Components.label("Perks", table.concat(item.lines, "\n"), "body", nextOrder(), frame)

	-- Luck passes: what the pass does to this player's odds right now (selected tier, overall chances).
	local luck = item.luck
	if luck and not owned then
		local passPrompt = OddsPanel.passPrompt(luck)
		if passPrompt then
			local text =
				Components.label("LuckPrompt", table.concat(passPrompt.lines, "\n"), "body", nextOrder(), frame)
			text.TextColor3 = Theme.colors.accent
		end
	end
	if owned then
		local text = Components.label("Owned", "You own this pass.", "small", nextOrder(), frame)
		text.TextColor3 = Theme.colors.good
	end

	-- Rolls products: odds before spending (policy).
	local tierId = State.selectedTier().id
	if item.rolls then
		local text = Components.label("OddsNote", StoreFormat.rollsOddsLine(tierId), "small", nextOrder(), frame)
		text.TextColor3 = Theme.colors.notice
	end

	local actions = Instance.new("Frame")
	actions.Name = "Actions"
	actions.LayoutOrder = nextOrder()
	actions.BackgroundTransparency = 1
	actions.Size = UDim2.new(1, 0, 0, Theme.sizes.touchTarget)
	actions.Parent = frame
	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Horizontal
	layout.HorizontalAlignment = Enum.HorizontalAlignment.Right
	layout.VerticalAlignment = Enum.VerticalAlignment.Center
	layout.Padding = UDim.new(0, Theme.sizes.gap)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = actions

	local buttonsWidth = BUY_WIDTH + (if item.rolls then ODDS_WIDTH + Theme.sizes.gap else 0)
	local priceLabel = Components.label("Price", StoreFormat.priceText(price), "heading", 1, actions)
	priceLabel.AutomaticSize = Enum.AutomaticSize.None
	priceLabel.Size = UDim2.new(1, -(buttonsWidth + Theme.sizes.gap), 1, 0)
	priceLabel.TextColor3 = Theme.colors.money
	if owned then
		priceLabel.Text = ""
	end

	if item.rolls then
		local odds = Components.button("Odds", "Odds", Theme.colors.tile, UDim2.new(0, ODDS_WIDTH, 1, 0), actions)
		odds.LayoutOrder = 2
		odds.Activated:Connect(function()
			OddsPanel.open(State.selectedTier().id)
		end)
	end

	local buyable = not owned and StoreFormat.canBuy(price)
	local buy = Components.button(
		"Buy",
		StoreFormat.buyText(item, owned, price),
		if buyable then Theme.colors.good else Theme.colors.off,
		UDim2.new(0, BUY_WIDTH, 1, 0),
		actions
	)
	buy.LayoutOrder = 3
	buy.AutoButtonColor = buyable
	buy.Activated:Connect(function()
		if buyable then
			prompt(item)
		end
	end)
end

local function render()
	renderQueued = false
	local m = modal
	if not m or not isOpen then
		return
	end
	Components.clear(m.content)

	local items = StoreFormat.visibleItems(Monetization.gamePasses, Monetization.devProducts)
	if #items == 0 then
		Components.label("EmptyTitle", StoreFormat.EMPTY_TITLE, "title", 1, m.content)
		Components.label("EmptyBody", StoreFormat.EMPTY_BODY, "body", 2, m.content)
		return
	end

	local order = 0
	local lastKind: StoreFormat.ItemKind? = nil
	for _, item in items do
		if item.kind ~= lastKind then
			lastKind = item.kind
			order += 1
			Components.label(
				if item.kind == "pass" then "PassesHeading" else "ProductsHeading",
				if item.kind == "pass" then "Game passes (forever)" else "Rolls and boosts",
				"title",
				order,
				m.content
			)
		end
		order += 1
		row(item, order, m.content)
		fetchPrice(item)
	end
end

function Store.refresh()
	if renderQueued or not isOpen then
		return
	end
	renderQueued = true
	task.defer(render)
end

local function build(): Components.Modal
	local m = Components.modal("Store", "Store", Theme.displayOrder.screen, false, false, function()
		Store.close()
	end, player:WaitForChild("PlayerGui"))
	-- Live: luck (pass prompts), ownership, and the selected tier (Rolls odds line).
	player.AttributeChanged:Connect(function(name: string)
		if name == "Luck" or name == "LuckBreakdown" or string.sub(name, 1, 5) == "Pass_" then
			Store.refresh()
		end
	end)
	State.Changed:Connect(function(keys)
		if keys.selectedTier then
			Store.refresh()
		end
	end)
	return m
end

function Store.open()
	local m = modal or build()
	modal = m
	-- Retry failed price lookups on every open (successes stay cached).
	for key, state in prices do
		if not state.ok then
			prices[key] = nil
		end
	end
	isOpen = true
	m.gui.Enabled = true
	m.content.CanvasPosition = Vector2.zero
	Store.refresh()
end

function Store.close()
	isOpen = false
	if modal then
		modal.gui.Enabled = false
	end
end

function Store.isOpen(): boolean
	return isOpen
end

return Store
