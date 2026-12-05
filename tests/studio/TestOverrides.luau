--!strict
-- Studio-only test overrides (dev project only; see tests/studio/README.md, check 7).
-- The ONE test developer product created in the TEST experience goes here, not in Config/Monetization.luau.
-- DevCommands.server.luau registers it with PurchaseService._testProducts, which only honours it in Studio.
-- 0 = no test product yet.

return {
	testProductId = 0, -- developer product id from the test experience's Creator Dashboard
	testProductKey = "Rolls10", -- Monetization product key whose handler it runs (a Rolls product is easiest to count)
}
