# Architecture and service contracts

Source of truth for the original spec: [`BRIEF.md`](BRIEF.md) (the "brief"). The product scope is
in [`PRD.md`](PRD.md).
This file pins down the module APIs so each service can be built and reviewed on its own.

## Rules (from the brief, non-negotiable)

- `--!strict` on every Luau file. Tabs, 120 cols (stylua). selene `std = "roblox"` must pass.
- Server-authoritative: clients only send requests. Validate type, range and ownership of every remote argument. Rate-limit every client->server remote with `Remotes.allow(player, name, perSecond, burst?)`.
- Sheet (working) names are never exported into the game; characters have opaque ids (`h001`...). Use `displayName or id` in anything player-facing.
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
  Util/OddsFormat.luau                  (pure; no require; odds/luck text for the UI)
src/server  -> ServerScriptService.Server
  Main.server.luau     start order: Remotes, DataService, GamePasses, WeatherService, EconomyService, RollService, PurchaseService
  Remotes.luau
  Services/
    DataTemplate.luau  DataService.luau
    CardCatalog.luau   InventoryService.luau  RollService.luau
    EconomyService.luau  WeatherService.luau
    GamePasses.luau    PurchaseService.luau
src/client  -> StarterPlayer.StarterPlayerScripts.Client
  Main.client.luau
  UI/{Theme,Components,OddsPanel}.luau
tests/{RollMath,OddsFormat}.spec.luau   (luau CLI)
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
CardCatalog.publicName(charId): string            -- displayName or id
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
  Every roll, including paid roll packs, uses the selected tier, so `Luck` gives the exact odds of the next roll.

## Gameplay notes

- Placing a card already on another slot moves it; placing onto an occupied slot unplaces the old card (it stays in `cards`).
- `autoDeleteBelowRank` never discards a mutated card or a top-rank (rank 5) pull.
- `Game.BASE_STORAGE` / pass `extraStorage` are not enforced yet; only `MAX_UNIQUE_CARDS` (500) is.
- `GrantPaidRolls` is capped at 1,000 per call and never saves; PurchaseService saves after granting.

## Client UI

Sprint 1 UI is built in code under `src/client/UI/`, one module per screen. The client keeps no game state: it shows
what DataSync, the server remotes and player attributes say, and only sends requests.

- **`Theme.luau`**: every colour, font, text size, px size and display order (`Theme.colors`, `Theme.fonts`,
  `Theme.textSize`, `Theme.sizes`, `Theme.scale`, `Theme.displayOrder`, `Theme.transparency`). Screens never
  hard-code a look; art restyles here or swaps a screen for an `.rbxmx` that keeps the element names.
- **`Components.luau`**: builders (`label`, `button`, `group`, `list`, `corner`, `stroke`, `padding`) and
  `bindScale(target, onScale?)`.
- **Mobile first**: scale sizes capped by `UISizeConstraint`, scrolling lists, buttons have a word on them and are
  at least `Theme.sizes.touchTarget` (48) px, input is `.Activated` only (no hover, no keyboard). `UIScale` only
  scales up (viewport short side / 720, clamped 1..1.5) and scale-sized frames divide by it, so nothing overflows
  and no touch target drops below 48 px.
- **Debug input**: Main.client binds R/T/B only in Studio or for `DEV_USER_IDS` (top of Main.client.luau). The
  temporary "Odds" button is shown to everyone until the roll HUD (2b) replaces it.

### OddsPanel (ROLL-05)

```lua
OddsPanel.open(tierId: string, luck: number?)  -- open or retarget; luck nil = live from attributes
OddsPanel.close()
OddsPanel.isOpen(): boolean
OddsPanel.openTier(): string?
OddsPanel.setSelectedTier(tierId: string?)     -- Main.client forwards DataSync `selectedTier`
OddsPanel.setWeather(id: string?, endsAt: number?)  -- Main.client forwards every WeatherChanged
OddsPanel.passPrompt(pass: { kind: "add" | "mult", value: number }): OddsFormat.PassPrompt?  -- selected tier
```

- Odds come from `RollMath.currentOdds(tier, luck)`, the function the server rolls with.
- Luck when `luck` is nil: the `Luck` attribute for the selected tier. For any other tier (shop) the panel assumes
  every non-tier source is tier-independent: `luck = tier.luckPower x (Luck / selectedTier.luckPower)`
  (`OddsFormat.scaleLuck`). The breakdown is shown with the tier entry (kind `mult`, source containing "tier")
  swapped for that tier's luck power (`OddsFormat.retargetTier`). A numeric `luck` pins the luck and hides the
  breakdown (previews).
- `LuckBreakdown` is decoded with `HttpService:JSONDecode` and validated by `OddsFormat.parseSources`; if it is
  missing or invalid the panel shows the luck total only.
- Live: rebuilds (coalesced per frame) on `Luck` / `LuckBreakdown` attribute changes, `setWeather` and
  `setSelectedTier` while open.
- Card lists come from `Config/Generated/Characters` (`tiers[tierId].rarity`), named `displayName` or `Hero h014`.
  Never a sheet name.

### Odds display rules (Roblox paid random items; all mandatory)

- A percentage on every row; "1 in X" only next to it (and only at or below 10%, where the rounded X is meaningful):
  `Mythic 0.62% (1 in 161)`. Two significant figures under 1%, one decimal from 1%, exactly 100% as `100%`.
- Every rarity is listed, with "each of these N cards X%" and the card grid.
- If the displayed rarity percentages, or the displayed per-card percentages x card counts, do not add up to exactly
  100, the panel shows `OddsFormat.ROUNDING_NOTICE` verbatim.
- The luck breakdown is shown in numbers (`Tier x1.2`, `Rebirth +30%`, `Luck Pass x1.5`, `Total x2.34`), and during
  weather the mutation chance per rarity (`RollMath.mutationChance(weather.mutationChance, rank,
  Weather.MUTATION_RANK_MULT)`).
- Pass purchase prompts use `OddsFormat.passPrompt` ("Your luck: xA now -> xB with it" plus the top two rarities
  before/after, both from `currentOdds`).

All text formatting lives in `src/shared/Util/OddsFormat.luau` (pure, covered by `tests/OddsFormat.spec.luau`).

