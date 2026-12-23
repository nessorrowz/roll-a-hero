# Architecture and service contracts

Source of truth for the original spec: [`BRIEF.md`](BRIEF.md) (the "brief"). The product scope is
in [`PRD.md`](PRD.md).
This file pins down the module APIs so each service can be built and reviewed on its own.

## Rules (from the brief, non-negotiable)

- `--!strict` on every Luau file. Tabs, 120 cols (stylua). selene `std = "roblox"` must pass.
- Server-authoritative: clients only send requests. Validate type, range and ownership of every remote argument. Rate-limit every client->server remote with `Remotes.allow(player, name, perSecond, burst?)`.
- Sheet (working) names are never exported into the game; characters have opaque ids (`h001`...). Use `displayName or id` in anything player-facing.
- All save-table keys are strings.
- Paid rolls show odds: the server publishes the `Luck` (and `LuckBreakdown`) Player attributes; the roll and every
  odds display call the ONE odds function `RollMath.currentOdds`. A pull first lands on a tier (`Tiers.pickLanding`:
  own tier or lower, from `Generated.RollShop.tierLanding`), then rolls rarity with the landed tier's odds.
- Grade rerolls are never sold for Robux.

## Layout

```
src/shared  -> ReplicatedStorage.Shared
  Config/{Rarities,Tiers,Roles,Rebirths,Weather,Grades,Economy,Game,Monetization,Playtest}.luau
  Config/Generated/*.luau              (tools/export_balancing.py, one per sheet tab, never hand-edited)
  RollMath.luau                         (pure; no require): currentOdds, pickLanding, composeLuck, rollInterval, ...
  CardRules.luau                        (pure; no require): storage count/limit, auto-sell keep rules, SellCards validation
  WeatherSchedule.luau                  (pure; no require): daily UTC weather schedule (forDay, at, nextWindow, pendingDoomsday)
  CardValue.luau                        card income + sell price + display name (server and client use the same one)
  Util/Signal.luau
  Util/OddsFormat.luau                  (pure; no require; odds/luck text for the UI)
  Util/StoreFormat.luau                 (pure; no require; Robux store visibility, perk and price text)
src/server  -> ServerScriptService.Server
  Main.server.luau     start order: Remotes, DataService, GamePasses, WeatherService, LuckService, EconomyService, PlotService, RollService, PurchaseService, SkillService, LeaderboardService, VipPerks, BattleService
  Remotes.luau
  Services/
    DataTemplate.luau  DataService.luau
    CardCatalog.luau   InventoryService.luau  RollService.luau  LuckService.luau
    EconomyService.luau  WeatherService.luau  PlotService.luau
    GamePasses.luau    PurchaseService.luau  VipPerks.luau
    SkillService.luau  LeaderboardService.luau  BattleService.luau  VillainService.luau
src/client  -> StarterPlayer.StarterPlayerScripts.Client
  Main.client.luau     builds the screens, forwards remotes; debug keys R/T/B (Studio / DEV_USER_IDS only)
  State.luau           mirror of DataSync (no game state of its own) + Changed signal
  VipChat.luau         VIP chat tag (TextChatService.OnIncomingMessage, reads the sender's Pass_VIP attribute)
  UI/{Theme,Components,OddsPanel,Hud,Reveal,Inventory,Shop,Store,Popup,PlotClient}.luau
tests/*.spec.luau          (luau CLI, all run by the pre-push hook)
  RollMath, Odds (currentOdds, 200k seeded pick, tier landing x rarity, composeLuck, roll interval), OddsFormat, Characters, Generated,
  CardRules (storage, auto-sell keep rules, SellCards validation), StoreFormat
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
LuckService      <- DataService, WeatherService, GamePasses
EconomyService   <- DataService, WeatherService, GamePasses, InventoryService, LuckService
PlotService      <- DataService, GamePasses, InventoryService, CardCatalog
RollService      <- DataService, CardCatalog, InventoryService, WeatherService, GamePasses, LuckService, EconomyService
PurchaseService  <- DataService, RollService, GamePasses, LuckService
VipPerks         <- GamePasses
```

## Generated config and wrappers

`tools/export_balancing.py` writes one `--!strict`, deep-frozen module per sheet tab into `Config/Generated/`
(Characters, RollShop, Rebirth, Weather, Grades, Upgrades, SkillTree, Raids, Relics, Potions, Villains). Each
exports its types (`RollShop.Tier`, `Raids.Stage`, `Villains.Villain`, ...). They have no requires, so the luau CLI
can load them (`tests/Generated.spec.luau`).

Services keep reading the hand-written wrappers, whose public shape did not change:

| Wrapper | Reads | Adds (not in the sheet) |
|---|---|---|
| `Tiers` (`list`, `byId`, `TOP_RANK`, `rankOf`, `landing`, `pickLanding`) | `Generated.RollShop.tiers`, `.tierLanding` | `TOP_RANK` |
| `Rebirths` (`MAX`, `MONEY_PER_REBIRTH`, `LUCK_PER_REBIRTH`, `BASE_SLOTS`, `costs`, `slotUnlocks`, functions) | `Generated.Rebirth` | the functions |
| `Weather` (`list`, `byId`, `mutations`, `mutationLabel`, `MUTATION_RANK_MULT`, `DOOMED`, `NONE`, `ENABLED`, `DOOMSDAY_ID`, `SLOT_HOURS`, `DOOMSDAY_WARNING`) | `Generated.Weather` | mutation ids saved on cards (`Doomed`, `BloodMoon`, ...), `ENABLED` (weathers the schedule may pick) |
| `Grades` (`list`, `byId`, `LUCK_PER_LEVEL`, `MAX_LUCK_LEVEL`, `UNGRADED_INCOME`) | `Generated.Grades`, `Generated.SkillTree` (Grade Luck) | `luckBoosted` from the Grade Luck targets |
| `Economy` (`sellIncomeShare`, `sellSeconds`, `sellPrice(cardIncome, tierId)`) | `Generated.RollShop` (`sellSeconds` per tier) | `sellIncomeShare = 0.05` (the export reads it) |

Data the sheet has but no service reads yet (raids, relics, potions, villain cards, card upgrades, the rest of the
skill tree) is only in the generated modules; require them directly when those systems are built.
`Game.OFFLINE_*` and `Game.SKILL` still hold hand-typed copies of `Generated.Rebirth.offline` and
`Generated.SkillTree`; move them to the generated data when those files are next touched.

## Save shape

See `src/server/Services/DataTemplate.luau` (`Save`, `Card`, `Boost` types, `stackKey`, `parseStackKey`).

- `battleTeam = { mode = "auto" | "custom", uids = { string } }` (ana, Dec 22; default `{ mode = "auto", uids = {} }`):
  the player's battle team choice, at most `Raids.cardsPerFight` unique card uids. Added in schema 3 without a bump
  (reconcile fills the default into older saves). Set only through `SetBattleTeam`.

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
InventoryService.AddPull(profile, charId, tier, mutation): ("stacked" | "sold", coins)  -- caller pays the coins
                                                         -- over the storage limit: sells the cheapest sellable fresh
                                                         -- cards (<= 50 per pull) until back under; "sold" if one
                                                         -- came from the pull's own stack
InventoryService.Sell(profile, request): (coins?, soldCountOrReason)   -- SellCards; all or nothing
InventoryService.StorageUsed(profile) / StorageMax(profile): number    -- 100 + 25 x Character Storage + pass
InventoryService.PublishStorage(profile)                 -- StorageUsed / StorageMax Player attributes
InventoryService.PlotChanged: Signal<Player>             -- PlotService rebuilds that player's stands
InventoryService.Promote(profile, stackKey): string?     -- stack -> unique card uid; nil if cap/empty
InventoryService.PlotCards(profile): { DataTemplate.Card }
InventoryService.Place(profile, source: string, slot: string): (boolean, string?)
InventoryService.Unplace(profile, slot: string): (boolean, string?)
InventoryService.SlotCount(profile, player): number      -- Rebirths.slots + pass extra slots (max Game.PLOT_SLOTS;
                                                         -- Playtest.startSlots / the /slots dev override in Studio)
```

### PlotService (BASE-01)

```lua
PlotService.Start()             -- builds Workspace.Plots (grey boxes) unless one exists, assigns plots on join
PlotService.Refresh(player)     -- redraws the owner sign and every stand of that player's plot
PlotService.PlotOf(player): number?
```
8 plots (`Plot1..8`, each `Slot1..12` pads + `Stand1..12`, `Sign`, `Spawn`). Art can build its own `Workspace.Plots`
with those names. Stands are server parts (everyone sees them); the owner's client handles taps (ClickDetector) and
only sends PlaceCard / UnplaceCard. Attributes: `Player.PlotIndex`, plot `OwnerUserId`, stand `Slot`, `State`
(`locked` / `empty` / `card`), `Uid`, `Income` (the card's own money/s, for the floating "+money").

### WeatherService

```lua
WeatherService.Start()
WeatherService.active(): Weather.Weather?
WeatherService.setActive(id: string?, duration: number?)  -- manual override (/weather); nil clears the current window
WeatherService.Changed: Signal<(Weather.Weather?)>
WeatherService.endsAt(): number?                        -- os.time() the active weather ends
WeatherService.today(): { WeatherSchedule.Window }      -- today's UTC schedule (dev tools)
```

A 1 s tick applies `WeatherSchedule.at(Generated.Weather, os.time(), Weather.ENABLED)` (rules in the
WeatherSchedule header: 12 UTC-aligned 2 h slots, a per-day shuffle seeded from the UTC day number so every server
agrees, 30-min weathers at slot start, 2 Doomsdays per day in the last hour of a slot, which preempt any overlap)
and fires `Notify` to everyone `DOOMSDAY_WARNING` s before each Doomsday. Doomsday mutation chance: `chanceLowest`
at rank 0, `chanceTop` at the top rank (`Weather.mutationChanceTop`, `RollMath.mutationChance(..., top)`).

### GamePasses (plain module, Start hooks PlayerAdded)

```lua
GamePasses.Start()
GamePasses.Owns(player, key: string): boolean
GamePasses.Changed: Signal<(Player, string)>
GamePasses.perk(player, field): number      -- combined numeric perk value from owned passes
                                            -- ("moneyMult"/"rollSpeedMult"/"rollsPerTick" multiply from 1,
                                            --  "extraSlots"/"extraStorage" add from 0). Luck: LuckService.
```
Each owned pass is mirrored as the `Pass_<key>` = true Player attribute (display only: store "Owned", VIP chat tag).
`VipPerks.Start()` (after GamePasses) puts the VIP name tag (BillboardGui `VipTag` on Head) and trail (`VipTrail` on
HumanoidRootPart) on every character of a VIP owner, including when ownership resolves after spawn.

### Monetization (Config, shared)

```lua
Monetization.ENVIRONMENT: "test" | "live"   -- live only if game.GameId == GAME_IDS.live (and that is not 0)
Monetization.gamePasses / devProducts       -- ids resolved from ids[ENVIRONMENT] at require time
Monetization.passByKey[key] / productByKey[key]
Monetization.passById[id] / productById[id] -- created items only (id ~= 0)
Monetization.passId(key) / productId(key): number   -- 0 = not created: hide the item
export type Perk = { kind: "add" | "mult", value: number }
```
Code uses keys (`"LuckPass"`, `"ExtraLuck"`, `"VIP"`, `"DoubleCash"`, `"RollSpeed"`, `"DoubleRoll"`, products
`"Rolls10"`, `"Rolls100"`, `"Luck15m"`, `"Money15m"`), never numbers. No Robux prices in config (read at runtime
with `GetProductInfo`). Pass luck perks (`luck = { kind = "mult", value = 1.5 }`) become LuckService sources.
The `"luck"` boost (Luck15m) is a Robux timed boost and multiplies; its `amount` is the factor.

### EconomyService

```lua
EconomyService.Start()     -- 1 s income loop, offline earnings on DataService.Loaded, BuyTier/Rebirth/PlaceCard/UnplaceCard remotes
EconomyService.AddMoney(player, amount, reason)
EconomyService.SpendMoney(player, amount): boolean
EconomyService.BaseIncome(profile): number    -- sum(plot money x level x grade x mutation) x rebirth money; NO weather/potions/passes
EconomyService.Income(player): number         -- online: base x (1 + weather.baseMoney + money skill + money boost) x pass moneyMult
```

### LuckService

The only place luck is computed. `RollMath.composeLuck(sources)` = product of `"mult"` values x (1 + sum of
`"add"` values). Paid luck multiplies, earned luck adds:
`luck = tierPower x (1 + rebirth + skill + relic + weather + potion) x LuckPass x ExtraLuck x VIP x boost x chain`.

```lua
export type LuckSource = { source: string, kind: "add" | "mult", value: number }   -- = RollMath.LuckSource
LuckService.Start()                          -- refresh on DataService.Loaded, WeatherService.Changed, GamePasses.Changed
LuckService.sources(player, tierId: string?): { LuckSource }   -- default: selected tier; {} if not loaded
LuckService.luck(player, tierId: string?): number              -- composeLuck(sources); 0 if not loaded / unknown tier
LuckService.refresh(player)                  -- recompute and republish Luck / LuckBreakdown if changed
LuckService.rollLuck(player): number         -- the PUBLISHED Luck (every roll uses it: rolled odds = shown odds;
                                             -- a boost counts until the refresh at its expiry removes it)
LuckService.selectedTier(profile): Tiers.Tier   -- selected tier if valid and unlocked, else Coal (the roll tier)
LuckService.SOURCE                           -- { TIER = "tier", REBIRTH = "rebirth", SKILL = "skill",
                                             --   WEATHER = "weather", BOOST = "luckBoost" }
```
Sources (Sprint 1): `tier` (mult, `tier.luckPower`, always first), `rebirth` (add), `skill` (add, Luck Power
level), `weather` (add), one entry per owned pass with a `luck` perk named by its key (`LuckPass` x1.5,
`ExtraLuck` x3, `VIP` x1.2), `luckBoost` (mult, active Robux luck boost). Neutral entries (add 0, mult 1) are left
out. Relics, potions (add) and chain luck (mult, per roll) add one entry each later.

Call `refresh` after anything that changes a source. Wired today: profile load, `SelectTier` (RollService),
`BuyTier` and `Rebirth` (EconomyService), weather change, pass ownership change, a product grant (PurchaseService),
and a timer at the luck boost's expiry. It is not recomputed every frame.

### RollService

```lua
RollService.Start()
RollService.ComputeLuck(player, tierId: string?): number   -- alias of LuckService.luck (kept for old callers)
RollService.Interval(player, profile): number              -- auto-roll interval, a PLAYER stat:
                                                           -- max(1.0, 3.0 - 0.1 x RollSpeed level) / pass rollSpeedMult
RollService.RollOnce(player): RollResult?   -- one roll of the SELECTED tier at rollLuck; no roll clock, no replicate
RollService.GrantPaidRolls(player, n): { RollResult }
export type RollResult = { id: string, name: string, tier: string, rarity: string, rank: number, mutation: string,
                           kept: boolean, sold: boolean, coins: number }
-- Remote "RollOnce" (manual Roll button): one roll (x Double Roll) of the selected tier, paid from the SAME roll
-- clock as auto-roll (RollMath.bankRollTime / takeAutoRolls / takeManualRoll): auto, manual or both together make
-- at most one roll per RollService.Interval. 5% slack on a tap, paid back before the next roll.
```

### PurchaseService

```lua
PurchaseService.Start()    -- MarketplaceService.ProcessReceipt, receipt pruning
PurchaseService._forceSaveFail: boolean   -- test hook (acceptance check: failed save during ProcessReceipt)
PurchaseService._testProducts: { [number]: string }   -- test hook: extra product id -> Monetization key,
                                                      -- honoured only in Studio (set from tests/studio/TestOverrides)
```
ProcessReceipt: receipt `ProductId` -> product (and its key) -> handler (`Rolls` / `Boost`). Unknown ids answer
NotProcessedYet; id 0 never matches.

### BattleService and VillainService (CMB-01, CMB-02)

```lua
BattleService.Start()          -- builds Workspace.Towers (Tower1..5, each a `Zone` part) unless one exists; 0.25 s loop
BattleService.Cleared(player, towerId): number   -- stages cleared (data.battle["1".."5"], 0..4)
VillainService.Grant(profile, villainId): GrantResult?   -- one copy: new card, +star, or grade rerolls at max stars
```
- Zone membership comes from the character position on the server; the client sends nothing. In a zone the player
  fights the tower's next uncleared stage (a cleared tower farms its boss), leaving or dying cancels, a loss retries
  after `Raids.retryTime`. Every state change fires `BattleProgress` (`BattleService.Progress`, server clock).
- **Battle team** (ana, Dec 22): `SetBattleTeam(mode: "auto" | "custom", uids: { string })` RemoteEvent, rate-limited
  2/s (burst 4), all or nothing via `BattleMath.validateTeam` (mode, array of <= `Raids.cardsPerFight` digit uids,
  repeats dropped, each a unique hero card the player owns; villain / LIMITED cards have no hero stats and are
  rejected). Replicates `battleTeam`; a rejected request Notifies the reason and re-sends `battleTeam`. Only unique
  cards can be picked (stack copies have no stable id; they join only through auto-fill). At every fight start the
  server drops picks no longer owned from the save and builds the team with `BattleMath.resolveTeam`: custom picks
  first, empty spots filled with the strongest remaining candidates (`BattleMath.candidates`, `TEAM_SOURCE`
  "owned"). "auto" = no picks = the 4 strongest. Changes apply from the next fight. Client: `UI/BattleTeam`.
- Stage clears pay no money for now (`Battle.CLEAR_PAY_SHARE = 0`, ana Dec 22): drops are the reward.
- Fight math: `shared/BattleMath` (pure, `tests/BattleMath.spec.luau`): team = 4 strongest cards by attack x HP,
  x (1 + Unit Damage / Unit Health) x mutation buff; win when team attack x HP >= enemy attack x HP; duration
  max(minFightTime, enemy HP / team attack) / (1 + Raid Fight Speed).
- Battle settings live in `Config/Battle.luau` (team source, drop kinds, clear pay, mutation buff source); team,
  clear pay, drops and tower access are decided (ana, Dec 22: all towers open from the start).
- Villain cards: one unique card per villain (`c` = villain id, `t` = "Villain"), copies in `data.villains`. Money
  `shared/VillainValue` (math in pure `VillainMath`, `tests/VillainMath.spec.luau`), added in
  `EconomyService.BaseIncome`. Not sellable (no hero stats, so `CardValue.sellable` is false).

## Player attributes (server -> client)

- `Luck` (number): final luck for the selected tier = `RollMath.composeLuck(LuckService.sources(player))`.
  Odds of the next roll = `RollMath.currentOdds(selectedTier, Luck)`. Every roll, including paid roll packs, uses
  the selected tier, so this is exact.
- `LuckBreakdown` (string): `HttpService:JSONEncode` of `LuckService.sources(player)`, an array of
  `{ source, kind = "add" | "mult", value }`, `tier` first. Odds for ANY tier (shop panel): replace the `tier` entry's
  value with that tier's `luckPower`, `RollMath.composeLuck` it, then `RollMath.currentOdds(tier, luck)`.
- `LuckMultiplier` was removed (it assumed every bonus adds). Use `LuckBreakdown`.
- `StorageUsed`, `StorageMax` (numbers): the storage bar. `PlotIndex` (number): the player's plot.
- `Pass_<key>` (true): the player owns that game pass (set by GamePasses; never trusted for perks).

## Odds and rolling

- `RollMath.currentOdds(tier, luck, exponent?)` -> `{ { rarity, rank, p } }` in rank order (rank 0..5), summing to 1;
  `w_i = baseWeight_i x luck^(0.4 x rank_i)` renormalised. `exponent` defaults to `RollMath.LUCK_EXPONENT`, which a
  test keeps equal to `Game.LUCK_EXPONENT`. RollService rolls with `RollMath.pickOdds(currentOdds(...), u)`.
  `RollMath.probabilities` is the low-level helper behind it; new code should call `currentOdds`.
- Auto-roll interval is a player stat: `Game.ROLL_INTERVAL_BASE` 3.0 s minus `Game.ROLL_INTERVAL_STEP` 0.1 s per
  Roll Speed level, floored at `Game.ROLL_INTERVAL_MIN` 1.0 s, then divided by the pass speed-up. In Sprint 1 nobody
  has skills, so everyone rolls every 3.0 s. `tier.rollInterval` is only the stage average for the sell formula.

## Gameplay notes

- Placing a card already on another slot moves it; placing onto an occupied slot unplaces the old card (it stays in `cards`).
- **Storage** (ana, Dec 5): 100 to start, +25 per Character Storage level (350 max), + pass `extraStorage`. Every
  inventory card counts (stack copies included); plot cards do not. Unique cards are also capped at 500.
- **Auto-sell** (on by default, `settings.autoSell`): fresh pulls below `settings.autoSellBelowRank` (default 3 =
  keep the tier's top 3 rarities) are sold on the spot at the normal price. Always kept: DOOMED, top-rank, and mutated
  cards at rank >= `settings.keepMutatedFromRank` (default 2). When storage is still over the limit after a pull,
  the lowest-value fresh card that is not always-kept is sold (also with auto-sell off). Rules: `shared/CardRules`.
- **Selling**: `SellCards({ [stackKeyOrUid]: count })` RemoteFunction -> `(ok, coinsOrReason, sold?)`, all or
  nothing. Rejects placed cards, counts you don't own, villain / LIMITED cards. Price: `CardValue.sellPrice` =
  `Economy.sellPrice(card income, tier)`. Save schema 2 replaced `autoDeleteBelowRank` with these settings.
- **BuyTier** auto-selects the bought tier.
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
- **Debug input**: Main.client binds R/T/B only in Studio or for `DEV_USER_IDS` (top of Main.client.luau).
- **Screens**: `Hud` (money, luck button -> odds panel with breakdown, tier, storage bar; Auto, Roll, Cards,
  Shop), `Reveal` (best card of a batch big, rest in a ticker; big during auto-roll only for rank >= 4 or mutated;
  tap to skip), `Inventory` (rarity groups, tier filter, multi-select sell with confirm for graded / mutated /
  levelled cards, auto-sell settings; `Inventory.pick(slot)` is the plot card picker), `Shop` (8 tiers, Buy /
  Select / Odds), `Popup` (offline earnings, confirms, Notify toasts), `PlotClient` (own-plot taps, floating +money),
  `Battle` (villain-stage bars, "Team" button), `BattleTeam` (team picker: Auto toggle, 4 slots, cards by attack x
  HP, base team totals; also opened from the inventory's "Battle team" button).
- **Playtest** (`Config/Playtest.luau`, Studio / test place only): `incomeMultiplier`, `startSlots`. Chat dev
  commands (tests/studio, Studio only): `/money n`, `/weather Aurora|clear`, `/tier Gold`, `/slots n`, `/resetdata`.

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
  before/after). Each chance is `OddsFormat.overallOdds`: `currentOdds` of every tier the roll can land on x its landing
  chance, summed per rarity, so it equals the panel's rows for that rarity added up.
- Robux store (`UI/Store.luau`): items with id 0 are hidden (all hidden -> "Store coming soon"); prices come only from
  `GetProductInfo` (InfoType.GamePass / InfoType.Product, pcall + one retry, cached per session; failures retry on
  the next open). Luck passes show `OddsPanel.passPrompt`. Rolls products (paid random items) show an Odds button,
  which opens the odds panel for the selected tier, before the Buy button.

All text formatting lives in `src/shared/Util/OddsFormat.luau` (pure, covered by `tests/OddsFormat.spec.luau`).

