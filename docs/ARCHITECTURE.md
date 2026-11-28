# Architecture and service contracts

Source of truth for the original spec: `../superhero/CLAUDE_CODE_BRIEF.md` (the "brief").
This file pins down the module APIs so each service can be built and reviewed on its own.

## Rules (from the brief, non-negotiable)

- `--!strict` on every Luau file. Tabs, 120 cols (stylua). selene `std = "roblox"` must pass.
- Server-authoritative: clients only send requests. Validate type, range and ownership of every remote argument. Rate-limit every client->server remote with `Remotes.allow(player, name, perSecond, burst?)`.
- `workingName` is never sent to or shown on the client. Use `displayName or id` in anything player-facing.
- All save-table keys are strings.
- Paid rolls show odds: the server publishes the `Luck` Player attribute; the client runs `RollMath.probabilities`.
- Grade rerolls are never sold for Robux.

## Layout

```
src/shared  -> ReplicatedStorage.Shared
  Config/{Rarities,Tiers,Roles,Rebirths,Weather,Grades,Game,Monetization}.luau
  Config/Generated/Characters.luau     (tools/export_balancing.py, never hand-edited)
  RollMath.luau                         (pure; no require)
  Util/Signal.luau
src/server  -> ServerScriptService.Server
  Main.server.luau     start order: Remotes, DataService, WeatherService, EconomyService, RollService, PurchaseService
  Remotes.luau
  Services/
    DataTemplate.luau  DataService.luau
    CardCatalog.luau   InventoryService.luau  RollService.luau
    EconomyService.luau  WeatherService.luau
    GamePasses.luau    PurchaseService.luau
src/client  -> StarterPlayer.StarterPlayerScripts.Client
  Main.client.luau
tests/RollMath.spec.luau   (luau CLI)
tests/studio/*.server.luau (synced only by dev.project.json)
```

Requiring shared code from the server: `local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")`,
then `require(Shared.Config.Tiers)` etc. Sibling services: `require(script.Parent.DataService)`.

### Dependency graph (no cycles allowed)

```
DataTemplate  <- DataService
CardCatalog   (Config only)
GamePasses    (Config only)
WeatherService(Config only)
InventoryService <- DataService, CardCatalog, DataTemplate, GamePasses
EconomyService   <- DataService, WeatherService, GamePasses, InventoryService, CardCatalog
RollService      <- DataService, CardCatalog, InventoryService, WeatherService, GamePasses
PurchaseService  <- DataService, RollService, GamePasses
```

## Save shape

See `src/server/Services/DataTemplate.luau` (`Save`, `Card`, `Boost` types, `stackKey`, `parseStackKey`).

## Module APIs

### DataService

```lua
export type Profile = {
	player: Player,
	userId: number,
	data: DataTemplate.Save,
	isNew: boolean,          -- true if no save existed
	loaded: boolean,
	sessionLost: boolean,
}
DataService.Start()
DataService.Loaded: Signal<(Player, Profile)>     -- after load + lock acquired
DataService.Releasing: Signal<(Player, Profile)>  -- just before the final save on leave/shutdown
DataService.Get(player): Profile?                 -- nil unless loaded and not released
DataService.WaitForProfile(player, timeout: number): Profile?
DataService.SaveNow(player, reason: string): boolean   -- yields; serialised per player
DataService.MarkReceiptPending(player, purchaseId: string)
DataService.IsReceiptPending(player, purchaseId: string): boolean
DataService.Replicate(player, keys: { string }?)  -- fires Remotes "DataSync" with those top-level keys
                                                  -- (nil = whole save minus `receipts`)
```

### CardCatalog

```lua
CardCatalog.byId: { [string]: Characters.Character }
CardCatalog.pool(tierId, rarity): { string }      -- character ids
CardCatalog.rank(tierId, rarity): number?         -- 0..5
CardCatalog.stats(charId, tierId): TierStats?
CardCatalog.publicName(charId): string            -- displayName or id; NEVER workingName
```
Asserts at require time that every tier rarity has >= 1 character.

### InventoryService (plain module, no Start)

```lua
InventoryService.AddPull(profile, charId, tier, mutation): "stacked" | "deleted"
InventoryService.Promote(profile, stackKey): string?     -- stack -> unique card uid; nil if cap/empty
InventoryService.PlotCards(profile): { DataTemplate.Card }
InventoryService.Place(profile, source: string, slot: string): (boolean, string?)
InventoryService.Unplace(profile, slot: string): (boolean, string?)
InventoryService.SlotCount(profile, player): number      -- Rebirths.slots + pass extra slots
```

### WeatherService

```lua
WeatherService.Start()
WeatherService.active(): Weather.Weather?
WeatherService.setActive(id: string?, duration: number?)  -- testing; fires Changed + Remotes "WeatherChanged"
WeatherService.Changed: Signal<(Weather.Weather?)>
WeatherService.endsAt(): number?                        -- os.time() the active weather ends
```

### GamePasses (plain module, Start hooks PlayerAdded)

```lua
GamePasses.Start()
GamePasses.Owns(player, key: string): boolean
GamePasses.Changed: Signal<(Player, string)>
GamePasses.perk(player, field): number      -- combined perk value from owned passes
                                            -- ("moneyMult"/"rollSpeedMult"/"rollsPerTick" multiply from 1,
                                            --  "luckBonus"/"extraSlots"/"extraStorage" add from 0)
```

### EconomyService

```lua
EconomyService.Start()     -- 1 s income loop, offline earnings on DataService.Loaded, BuyTier/Rebirth/PlaceCard/UnplaceCard remotes
EconomyService.AddMoney(player, amount, reason)
EconomyService.SpendMoney(player, amount): boolean
EconomyService.BaseIncome(profile): number    -- sum(plot money x level x grade x mutation) x rebirth money; NO weather/potions/passes
EconomyService.Income(player): number         -- online: base x (1 + weather.baseMoney + money skill + money boost) x pass moneyMult
```

### RollService

```lua
RollService.Start()
RollService.ComputeLuck(player, tierId: string?): number   -- default: selected tier
RollService.RollOnce(player, tierId): RollResult?
RollService.GrantPaidRolls(player, n): { RollResult }
export type RollResult = { id: string, name: string, tier: string, rarity: string, rank: number, mutation: string, kept: boolean }
```

### PurchaseService

```lua
PurchaseService.Start()    -- MarketplaceService.ProcessReceipt, receipt pruning
PurchaseService._forceSaveFail: boolean   -- test hook (acceptance check: failed save during ProcessReceipt)
```

## Player attributes (server -> client)

- `Luck`: full luck for the selected tier (`luckPower x (1 + bonuses)`).
- `LuckMultiplier`: `1 + bonuses`. Odds for ANY tier = `RollMath.probabilities(tier.baseWeights, tier.luckPower x LuckMultiplier, 0.4)`.
  Paid rolls use the best unlocked tier, so a purchase UI must show odds for that tier with this attribute.

## Gameplay notes

- Placing a card already on another slot moves it; placing onto an occupied slot unplaces the old card (it stays in `cards`).
- `autoDeleteBelowRank` also discards mutated / Doomed pulls (as the brief says). Exempting mutations is a one-line change in `InventoryService.AddPull`.
- `Game.BASE_STORAGE` / pass `extraStorage` are not enforced yet; only `MAX_UNIQUE_CARDS` (500) is.
- `GrantPaidRolls` is capped at 1,000 per call and never saves; PurchaseService saves after granting.

