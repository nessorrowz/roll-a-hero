--!strict
-- Developer product receipts (MarketplaceService.ProcessReceipt).
--
-- The rule that avoids both double grants and lost purchases without any rollback:
--   * the grant and `receipts[PurchaseId]` land in the same in-memory save,
--   * DataService tracks the id as "pending" until a write that contains it succeeds (autosave counts),
--   * we only answer PurchaseGranted once that write has succeeded.
-- If the save fails we answer NotProcessedYet; Roblox retries later, finds the receipt already in the save
-- and only has to (re)save, never re-grant.
--
-- Products are found by receipt id -> key (Monetization, per-environment ids) -> handler (`grant`).
-- Id 0 = not created, so it can never match a receipt. Game pass ownership lives in GamePasses and is never saved.

local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Monetization = require(Shared.Config.Monetization)

local DataTemplate = require(script.Parent.DataTemplate)
local DataService = require(script.Parent.DataService)
local RollService = require(script.Parent.RollService)
local GamePasses = require(script.Parent.GamePasses)
local LuckService = require(script.Parent.LuckService)

local PROFILE_TIMEOUT = 10

local PurchaseService = {}

-- TEST HOOK (acceptance check "fake a failed save during ProcessReceipt"): when true, every SaveNow made by
-- this service is treated as failed. Toggle it from tests/studio/DevCommands.server.luau. Never set in live code.
PurchaseService._forceSaveFail = false

-- TEST HOOK (Studio acceptance check 5, failed-purchase save): extra product id -> Monetization product key,
-- for ONE test developer product created in the test experience. Filled by tests/studio/DevCommands.server.luau
-- from tests/studio/TestOverrides.luau, never by game code. Honoured only in Studio, so the id stays out of
-- Monetization.luau and can never grant anything in a live server.
PurchaseService._testProducts = {} :: { [number]: string }

-- PurchaseIds currently being processed, so an overlapping retry cannot grant the same receipt twice
-- while the first call is still yielding in SaveNow.
local inFlight: { [string]: boolean } = {}

local function saveNow(player: Player): boolean
	if PurchaseService._forceSaveFail then
		warn("[PurchaseService] _forceSaveFail is on: treating SaveNow as failed")
		return false
	end
	return DataService.SaveNow(player, "purchase")
end

-- Add a timed boost, or extend it if already active: expiry stacks, the larger amount wins.
local function addBoost(data: DataTemplate.Save, key: string, amount: number, duration: number)
	local now = os.time()
	local boosts = data.boosts
	local current = boosts[key]
	if current and current.expires > now then
		current.amount = math.max(current.amount, amount)
		current.expires += duration
	else
		boosts[key] = { amount = amount, expires = now + duration }
	end
end

-- Applies the product to the in-memory save. Returns the top-level save keys it changed.
local function grant(player: Player, data: DataTemplate.Save, product: Monetization.DevProduct): { string }
	if product.kind == "Rolls" then
		local rolls = product.rolls
		assert(type(rolls) == "number" and rolls > 0, "Rolls product without a roll count: " .. product.key)
		RollService.GrantPaidRolls(player, rolls)
		return { "stacks", "cards", "stats" }
	elseif product.kind == "Boost" then
		local boost, amount, duration = product.boost, product.amount, product.duration
		assert(
			type(boost) == "string" and type(amount) == "number" and type(duration) == "number",
			"Boost product missing boost/amount/duration: " .. product.key
		)
		addBoost(data, boost, amount, duration)
		return { "boosts" }
	end
	error("unknown product kind " .. tostring(product.kind))
end

-- receipt ProductId -> product (and so its key and handler); nil if unknown or not created.
local function productFor(productId: number): Monetization.DevProduct?
	local product = Monetization.productById[productId]
	if product then
		return product
	end
	local testKey = PurchaseService._testProducts[productId]
	if testKey and RunService:IsStudio() then
		return Monetization.productByKey[testKey]
	end
	return nil
end

local function processReceipt(receipt: { [string]: any }): Enum.ProductPurchaseDecision
	local NOT_YET = Enum.ProductPurchaseDecision.NotProcessedYet
	local GRANTED = Enum.ProductPurchaseDecision.PurchaseGranted

	local player = Players:GetPlayerByUserId(receipt.PlayerId)
	if not player then
		return NOT_YET -- Roblox retries when the player is back
	end

	local profile = DataService.WaitForProfile(player, PROFILE_TIMEOUT)
	if not profile or profile.sessionLost then
		return NOT_YET
	end

	-- DataStore keys must be strings; PurchaseId already is, tostring guards against surprises.
	local purchaseId = tostring(receipt.PurchaseId)
	local data = profile.data

	if data.receipts[purchaseId] ~= nil then
		if not DataService.IsReceiptPending(player, purchaseId) then
			return GRANTED -- already granted and written
		end
		-- granted in memory earlier but that write failed: only the save is missing
		return if saveNow(player) then GRANTED else NOT_YET
	end

	local product = productFor(receipt.ProductId)
	if not product then
		warn(
			string.format(
				"[PurchaseService] unknown product id %s (PurchaseId %s)",
				tostring(receipt.ProductId),
				purchaseId
			)
		)
		return NOT_YET
	end

	local ok, result = pcall(grant, player, data, product)
	if not ok then
		warn(
			string.format("[PurchaseService] grant of %s failed for %s: %s", product.key, player.Name, tostring(result))
		)
		return NOT_YET
	end

	data.receipts[purchaseId] = os.time()
	DataService.MarkReceiptPending(player, purchaseId)
	DataService.Replicate(player, result)
	LuckService.refresh(player) -- a luck boost is a luck source

	return if saveNow(player) then GRANTED else NOT_YET
end

-- Wrapper: one call per PurchaseId at a time, and any unexpected error means "not yet" (never a silent grant).
local function onProcessReceipt(receipt: { [string]: any }): Enum.ProductPurchaseDecision
	local purchaseId = tostring(receipt.PurchaseId)
	if inFlight[purchaseId] then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	inFlight[purchaseId] = true
	local ok, decision = pcall(processReceipt, receipt)
	inFlight[purchaseId] = nil
	if not ok then
		warn("[PurchaseService] ProcessReceipt error: " .. tostring(decision))
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	return decision
end

-- Drop receipt ids older than RECEIPT_TTL. Roblox stops retrying long before that, so they can never
-- be replayed; keeping them would only grow the save. Pending ids are kept until written.
local function pruneReceipts(player: Player, data: DataTemplate.Save)
	local cutoff = os.time() - Monetization.RECEIPT_TTL
	for purchaseId, grantedAt in data.receipts do
		if grantedAt < cutoff and not DataService.IsReceiptPending(player, purchaseId) then
			data.receipts[purchaseId] = nil
		end
	end
end

function PurchaseService.Start()
	GamePasses.Start() -- idempotent; ownership cache must be running before any purchase prompt

	DataService.Loaded:Connect(function(player: Player, profile)
		pruneReceipts(player, profile.data)
	end)
	for _, player in Players:GetPlayers() do
		local profile = DataService.Get(player)
		if profile then
			pruneReceipts(player, profile.data)
		end
	end

	MarketplaceService.ProcessReceipt = onProcessReceipt
end

return PurchaseService
