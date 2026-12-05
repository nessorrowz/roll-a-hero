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
  Config/{Rarities,Tiers,Roles,Rebirths,Weather,Grades,Economy,Game,Monetization}.luau
  Config/Generated/*.luau              (tools/export_balancing.py, one per sheet tab, never hand-edited)
  RollMath.luau                         (pure; no require)
  Util/Signal.luau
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
tests/RollMath.spec.luau, tests/Generated.spec.luau   (luau CLI)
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

## Generated config and wrappers

`tools/export_balancing.py` writes one `--!strict`, deep-frozen module per sheet tab into `Config/Generated/`
(Characters, RollShop, Rebirth, Weather, Grades, Upgrades, SkillTree, Raids, Relics, Potions, Villains). Each
exports its types (`RollShop.Tier`, `Raids.Stage`, `Villains.Villain`, ...). They have no requires, so the luau CLI
can load them (`tests/Generated.spec.luau`).

Services keep reading the hand-written wrappers, whose public shape did not change:

| Wrapper | Reads | Adds (not in the sheet) |
|---|---|---|
| `Tiers` (`list`, `byId`, `TOP_RANK`, `rankOf`) | `Generated.RollShop.tiers` | `TOP_RANK` |
| `Rebirths` (`MAX`, `MONEY_PER_REBIRTH`, `LUCK_PER_REBIRTH`, `BASE_SLOTS`, `costs`, `slotUnlocks`, functions) | `Generated.Rebirth` | the functions |
| `Weather` (`list`, `byId`, `mutations`, `MUTATION_RANK_MULT`, `DOOMED`, `NONE`, `SLOT_HOURS`, `DOOMSDAY_WARNING`) | `Generated.Weather` | mutation ids saved on cards (`Doomed`, `BloodMoon`, ...) |
| `Grades` (`list`, `byId`, `LUCK_PER_LEVEL`, `MAX_LUCK_LEVEL`, `UNGRADED_INCOME`) | `Generated.Grades`, `Generated.SkillTree` (Grade Luck) | `luckBoosted` from the Grade Luck targets |
| `Economy` (`sellIncomeShare`, `sellSeconds`, `sellPrice(cardIncome, tierId)`) | `Generated.RollShop` (`sellSeconds` per tier) | `sellIncomeShare = 0.05` (the export reads it) |

Data the sheet has but no service reads yet (raids, relics, potions, villain cards, card upgrades, the rest of the
skill tree) is only in the generated modules; require them directly when those systems are built.
`Game.OFFLINE_*` and `Game.SKILL` still hold hand-typed copies of `Generated.Rebirth.offline` and
`Generated.SkillTree`; move them to the generated data when those files are next touched.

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

