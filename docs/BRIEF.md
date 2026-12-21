# Hero Card Game: backend kickoff brief (repo base, saving, RNG)

Paste this whole file into Claude Code as the task. Before starting, put `export_balancing.py` (next to this file) in the repo's `tools/` folder and your copy of `Game_Character_Balancing.xlsx` in the repo root (don't commit the xlsx if it holds anything private).

---

## 0. Context for Claude Code

Roblox game, AFK roll-and-collect hero card game. 8 players per server, one place, no teleports (battles/raids are animations in the same server). Team of 6; devs are Johanes, Binar and Andra. Launch target Jan 10 2027.

Hard rules:
- **Server-authoritative.** The client only asks (toggle auto-roll, pick tier, request grade reroll). The server rolls, validates and writes data. Never trust a number the client sends.
- **Original parody names only.** The balancing sheet uses third-party character names and two real people as *working names*. Store them as `workingName` for internal reference; players must only ever see `displayName` (to be filled by art/design). Never render `workingName` in UI.
- **Paid rolls are paid random items**, so the roll UI must be able to show the player's current odds.
- **Rewarded-ad rewards are timed, non-random boosts.** Grade rerolls are never sold for Robux.

## 1. Repo base

Tooling: Rojo 7 + Rokit (rojo, selene, stylua, luau). Luau with `--!strict` on every file.

```
hero-card-game/
  default.project.json
  rokit.toml            # rojo, selene, stylua, luau
  selene.toml           # std = "roblox"
  stylua.toml           # tabs, 120 cols
  .gitignore            # *.rbxl, *.rbxlx, Packages/, sourcemap.json
  README.md
  tools/export_balancing.py
  src/
    shared/                     -> ReplicatedStorage.Shared
      Config/
        Rarities.luau  Tiers.luau  Roles.luau  Rebirths.luau
        Weather.luau  Grades.luau  Game.luau  Monetization.luau
        Generated/Characters.luau   # written by the export script, never by hand
      RollMath.luau             # pure math, no requires, no randomness
      Util/Signal.luau
    server/                     -> ServerScriptService.Server
      Main.server.luau          # requires services, calls Start() in order
      Remotes.luau              # creates ReplicatedStorage.Remotes
      Services/
        DataTemplate.luau  DataService.luau
        CardCatalog.luau   RollService.luau
        EconomyService.luau  WeatherService.luau  PurchaseService.luau
    client/                     -> StarterPlayer.StarterPlayerScripts.Client
      Main.client.luau
  tests/RollMath.spec.luau      # runs with the plain `luau` CLI
```

Start order in `Main.server.luau`: Remotes, DataService, GamePasses, WeatherService, EconomyService, RollService, PurchaseService. Hook `DataService.Loaded` for offline earnings and the first data sync.

Keep `RollMath.luau` free of `require` so the tests can load it with `require("../src/shared/RollMath")` outside Roblox.

## 2. Data from the sheet

Run `python3 tools/export_balancing.py Game_Character_Balancing.xlsx`. It reads the STATS tab and writes `Generated/Characters.luau`: 67 characters, each with `id`, `workingName`, `displayName = nil`, `role`, `flag` (number of `*` after the sheet name), and per tier `{ rarity, money, attack, hp }`. NOTE (implementation deviation): the shipped export deliberately does NOT write `workingName`, because the repo is public and the sheet holds third-party names. Characters carry an opaque `id` plus a `displayName` that art/design fills. Rarity per tier comes from the cell **fill colour** (legend in STATS row 2). Ignore the SKILL TREE tab for now.

**Pin point: the sheet's numbers are locale-mangled.** It was typed with European separators, so `2.160` became the number `2.16` and `1.584.000` stayed text. Every real stat is a whole number, so the script treats fractional values as x1000 and strips dots from text (fixes about 1,000 cells). Same applies when hand-copying prices, rebirth costs etc. below (I already corrected them).

Hand-written config (from the sheet, already corrected):

**Tiers (ROLL SHOP).** A tier is a cap, not a pool: a tier's Roll gives cards of that tier or any lower tier (PRD). Each pull first lands on a tier (PACING v7 "TIER LANDING CHANCE PER ROLL": own tier most likely, each lower tier 0.6x the one above, e.g. an Obsidian Roll lands on Obsidian 40.68%), then rolls a rarity with the landed tier's odds. The odds panel shows both steps.

| Tier | Luck power | Price | Roll interval | 6 rarities (rank 0..5) | Odds at stage-average luck |
|---|---|---|---|---|---|
| Coal | 1.0 | free | 2.9 s | Common, Uncommon, Rare, Epic, Legendary, Mythic | 56.1 / 25.2 / 9.6 / 3.7 / 4.9 / 0.56 |
| Bronze | 1.1 | 244,000 | 2.6 s | same as Coal | 54.0 / 26.6 / 11.0 / 4.6 / 3.4 / 0.43 |
| Silver | 1.2 | 1,720,000 | 2.4 s | Uncommon .. Celestial | 52.0 / 27.8 / 12.5 / 5.7 / 1.8 / 0.25 |
| Gold | 1.3 | 24,100,000 | 2.1 s | Uncommon .. Celestial | 49.6 / 28.6 / 13.9 / 6.8 / 0.93 / 0.14 |
| Platinum | 1.4 | 139,000,000 | 1.8 s | Rare .. Cosmic | 47.1 / 29.1 / 15.2 / 8.0 / 0.58 / 0.09 |
| Emerald | 1.5 | 1,120,000,000 | 1.6 s | Rare .. Cosmic | 44.6 / 29.4 / 16.4 / 9.2 / 0.36 / 0.06 |
| Diamond | 1.6 | 5,290,000,000 | 1.3 s | Epic .. Exotic | 42.2 / 29.6 / 17.5 / 10.4 / 0.22 / 0.04 |
| Obsidian | 1.8 | 34,400,000,000 | 1.1 s | Epic .. Exotic | 39.1 / 29.6 / 18.9 / 12.2 / 0.14 / 0.03 |

Rarities, lowest first: Common, Uncommon, Rare, Epic, Legendary, Mythic, Celestial, Cosmic, Exotic; Divine, Transcendent, Eternal, Omniversal are reserved (never roll at launch). Colours: 999999, 00FF00, 4A86E8, FF00FF, FFFF00, DD7E6B, D0E0E3, 8E7CC3, EA9999, FFE599, 741B47, 3D85C6, 000000.

**Rebirths (REBIRTH).** Each: +10% money, +2% luck, stacking; max 15. Costs: 81.6K, 122K, 1.43M, 8.04M, 12M, 46.1M, 69.1M, 374M, 558M, 886M, 1.32B, 2.21B, 11.5B, 17.2B, 114B. Slot unlocks at rebirth 1,2,3,4,5,7,9,12,15 (slots 2..10).

**Weather (WEATHER & MUTATION, EXCLUSIVE DOOMSDAY).**

| Weather | Per day | Duration | Luck | Mutation | Mutation chance (rank 0) |
|---|---|---|---|---|---|
| Aurora | 4 | 30 min | +25% (and +20% base money) | Money x1.5 | 5% |
| Comix | 4 | 30 min | +20% | Money x1.3, ATK x1.15, HP x1.15 | 5% |
| Eclipse | 2 | 30 min | +50% | ATK x1.4, HP x1.4 | 3% |
| Blood Moon | 2 | 30 min | +50% | ATK x1.75, HP x0.85 | 3% |
| Doomsday | 2 | 60 min | +80% | "Doomed": all x1.8 | 1% |

Mutation chance multiplier by rank 0..5: x1.0, 0.8, 0.6, 0.4, 0.2, 0.1. One mutation per card, permanent, only rollable during its own weather.

**Grades (GRADES).** D 40 (x1.2 income), C 28 (x1.5), B 19 (x2), A 9 (x4), S 3 (x10), SS 0.9 (x30), SSS 0.1 (x100).

**Offline (REBIRTH).** 25% of base income, max 12 h, no rolls/raids/weather/potions offline.

**Card upgrades.** Level 1..100, income multiplier `1 + 9 x (level - 1) / 99`.

## 3. Saving system (DataService)

One DataStore (`PlayerData_v1`), **one key per player** (`u_<UserId>`), holding the whole save. Record shape: `{ data = <save>, lock = { jobId, placeId, time }? }`.

Build it in this order:

1. **DataTemplate.luau**: the save shape plus `SCHEMA_VERSION`, a `Migrations[fromVersion]` table, `new()` and `prepare(raw)` (run migrations, then fill missing keys from the template). If a save's schema is newer than the server, refuse to load (rolling-update safety).
2. **Load with a session lock.** Use `UpdateAsync` (never `SetAsync` or `GetAsync` + write). Inside the transform: if `lock` belongs to another JobId and is younger than 5 minutes, cancel (`return nil`) and report "locked"; otherwise write our lock and read the data. Retry "locked" 6 times, 5 s apart (the other server is usually mid-release because the player just hopped), then kick with a friendly message. If the player left during loading, release immediately.
3. **Save** = `UpdateAsync` that writes only if the lock is still ours. If another server owns it now, do not write; mark the session lost and kick. Set `data.lastOnline = os.time()` on every save. Pass `{ userId }` as the second return of the transform (GDPR erase support).
4. **One write at a time per player.** Serialise saves: a save requested while one is in flight gets folded into a single follow-up write, and its caller gets that write's result. Keep at least 6.5 s between writes to the same key (Roblox limit: 1 write per key per 6 s).
5. **Triggers:** autosave every 90 s, staggered across players; `PlayerRemoving` = save + release (lock = nil); `BindToClose` = release everyone in parallel and wait up to 25 s.
6. **`SaveNow(player, reason) -> boolean`**, yields. Call it after Robux purchases, top-rank pulls (rank 5 of the tier, or any Doomed card), rebirths.
7. Wrap each DataStore call in retries with backoff (1, 2, 4, 8 s, max 5 tries). Warn when a save's JSON passes 3 MB (limit 4 MB).

**Save shape** (top level): `schemaVersion, money, rebirths, unlockedTiers {Coal=true}, selectedTier, autoRoll, stacks, cards, nextCardUid, plot, gradeRerolls, gradeLuckLevel, skills, relics, potions, boosts, settings {autoDeleteBelowRank, music}, stats {totalRolls, bestPull, firstJoin, playSeconds}, receipts, lastOnline`.

**Pin point: inventory size.** Auto-roll is up to ~3,300 rolls per hour. Do not save every pulled card as its own entry. Identical fresh pulls go into `stacks["charId|tier|mutation"] = count`. A card becomes its own entry in `cards[uid] = { c, t, m, g, l, at }` only when placed on the plot, levelled or graded. Cap unique cards (500) and add the `autoDeleteBelowRank` setting. All DataStore table keys must be strings (plot slots too).

**Offline earnings:** on load (not for new players), `elapsed = os.time() - lastOnline`; ignore gaps under 60 s; `coins = floor(min(elapsed, 12h) x baseIncome x 0.25)`. `baseIncome` = sum over plot cards of `money x levelMult x grade x mutation`, times the rebirth money boost, **without** weather and potions. Fire a remote so the client shows "While you were away".

**Robux (PurchaseService) — pin point, easy to get wrong:**
```
ProcessReceipt(receipt):
  player not in server            -> NotProcessedYet
  profile not loaded within 10 s  -> NotProcessedYet
  receipts[PurchaseId] exists and already written -> PurchaseGranted
  receipts[PurchaseId] exists but still unsaved   -> SaveNow; Granted if ok, else NotProcessedYet
  otherwise: grant in memory, receipts[PurchaseId] = os.time(), mark it pending,
             SaveNow -> PurchaseGranted only if the save succeeded, else NotProcessedYet
```
Track "pending receipts" per profile and clear an id only after a write that included it succeeds (autosave counts). This avoids both double grants and lost purchases without needing rollback. Prune receipts older than 30 days. Game passes: check `UserOwnsGamePassAsync` on join, cache, update on `PromptGamePassPurchaseFinished`; never save pass ownership.

## 4. RNG and rarity rolls (RollService + RollMath)

**RollMath (shared, pure):**
- `luck(luckPower, bonuses, chain?) = luckPower x (1 + sum(bonuses)) x (chain or 1)`. Bonuses: skill, rebirth, weather, relic, potion/ad/dev-product boosts, paid luck passes. Chain luck (2x..32x) multiplies a single roll.
- `probabilities(baseWeights, luck, 0.4)`: `w_i x luck^(0.4 x rank_i)`, renormalised. (0- or 1-based rank gives identical results after renormalising.)
- `pick(probs, u)` with `u` in [0,1).
- `mutationChance(base, rank, rankMult)`.
- `gradeProbabilities(grades, gradeLuckLevel, 0.05)`: weights of B and above x `(1 + 0.05 x level)`, renormalised.
- `offlineEarnings(elapsed, baseIncome, rate, cap, min)`.

**RollService (server):**
- One server `Random.new()`; never roll on the client.
- **Auto-roll runs on a server loop**, not on client clicks: every ~0.25 s, per loaded player with `autoRoll`, add elapsed time; while it passes `tier.rollInterval / rollSpeedPerk`, roll `rollsPerTick` cards (MultiRoll pass). Cap the accumulator to 2 intervals so lag cannot burst.
- One roll: compute luck, get probabilities from the tier's base weights, pick a rarity, pick a character uniformly from `CardCatalog.pool(tier, rarity)`, then if a weather is active roll its mutation with the rank multiplier.
- Grant: skip if rank is below `autoDeleteBelowRank`, else add to the stack; update `stats`; if rank 5 or Doomed, `SaveNow(player, "rarePull")`.
- Publish the player's current luck as a Player attribute (`Luck`) whenever it changes, so the client computes and **shows odds** with the same RollMath. This covers the odds disclosure for paid rolls.
- `GrantPaidRolls(player, n)`: instant rolls of the player's best unlocked tier, used by PurchaseService before its SaveNow.
- `RerollGrade` remote: validate the uid belongs to the player and `gradeRerolls > 0`, spend one, roll the grade, convert from stack to unique card if needed.
- Validate `SelectTier` against `unlockedTiers`; rate-limit every remote.

**CardCatalog:** build at startup `pools[tier][rarity]`, `ranks[tier][rarity]`, `byId`. Assert every tier rarity has at least one character (the current sheet passes: each tier has 6 rarities with 5 to 16 characters).

**WeatherService:** for now just `active()` and `setActive(id)` for testing. Later: twelve 2-hour slots with one random 30-min common/uncommon weather each (4 Aurora, 4 Comix, 2 Eclipse, 2 Blood Moon), plus one 60-min Doomsday per 12-hour half with a 5-minute warning, seeded from the UTC date so all servers agree.

## 5. Acceptance checks

- `luau tests/RollMath.spec.luau` passes, including: luck 1 keeps base weights; probabilities sum to 1; higher luck raises the top rarity; grade luck 10 gives D 34.48%, B 24.57%, SSS 0.13% (matches the GRADES sheet); offline caps at 12 h and ignores gaps under 60 s.
- A Studio script that rolls 100,000 Coal rolls at luck 1 lands within about 0.3 percentage points of the Coal base weights.
- Studio with API access on: join, roll, leave, rejoin: data persists. In a published test place, leave one server and join another straight away: the second server should wait for the lock, and no cards should duplicate.
- Kill a server mid-session (shut down from the dashboard): BindToClose saves everyone.
- Fake a failed save during ProcessReceipt (force `SaveNow` to return false): the purchase is not granted twice when Roblox retries.

## 6. Sheet issues to confirm with Binar/Andra

1. **Base weights.** The sheet only lists odds at each stage's *average* luck, not at Luck = 1. Use them as base weights for now and mark a TODO; ask for the Luck = 1 column.
2. **Coal Legendary 4.9%** is higher than Coal Epic (3.7%) and higher than Bronze Legendary (3.4%). The luck formula cannot produce that, so it looks like a typo.
3. **Grade Luck rule** isn't written down; the "lvl 10" column matches "+5% per level on B and above". Confirm.
4. **Locale formatting** in the sheet (see section 2). Switching the sheet to a plain number format would stop this.
5. What `*` and `**` after some character names mean (exported as `flag`).
6. Monetization perk sizes (VIP, luck pass, fast rolls, multi-roll) and product ids are placeholders.

## 7. Suggested commit order

1. Repo skeleton, Rojo project, tooling, and the local check suite.
2. Config + export script + generated characters + CardCatalog.
3. RollMath + tests.
4. DataTemplate + DataService (session lock, autosave, release, BindToClose).
5. EconomyService offline earnings.
6. RollService (auto-roll loop, luck attribute, mutation, grade reroll).
7. PurchaseService (ProcessReceipt, game pass cache).

## 8. As-built log (appended after implementation)

Deviations from the plan above, all deliberate:

- **`workingName` is not exported.** The repo is published, and the sheet holds third-party character
  names and two real people. Characters keep an opaque `id` (`h001`...), and `tools/character_ids.json`
  maps a SHA-256 of each sheet name to its id so ids stay stable across exports. Only hashes are committed.
- **`GamePasses.Start()` was added to the start order**, right after `DataService`, so pass perks are
  cached before the income and roll loops read them.
- **LibreOffice/European locale cells.** The sheet stored `21.000` as the whole number `21.0`, which a
  simple `is_integer()` check cannot tell apart from a real `21`. The export now does a second pass using
  tier monotonicity and **fails** if any stat does not strictly grow across tiers.
- **Coal Legendary odds** were `4.9%`, above Coal Epic `3.7%`; no luck value can produce that. Confirmed
  a typo and corrected to `2.2%`, so Coal is `57.7 / 25.9 / 9.8 / 3.8 / 2.2 / 0.58`.
- **No CI.** The GitHub Actions workflow was removed on purpose; checks (stylua, selene, luau tests,
  rojo build) are run locally before pushing. Nothing enforces them on the remote, so run them yourself.
- **TECH-04: every tab is exported** (Dec 2026). `tools/export_balancing.py` writes one module per tab into
  `Config/Generated/`; `Tiers`, `Rebirths`, `Weather` and `Grades` became thin wrappers with unchanged public
  shapes, and `Config/Economy` was added for selling (`sellIncomeShare = 0.05`, `sellSeconds` per tier derived from
  ROLL SHOP + STATS). Tables are located by header text, text cells go through strict parsers, villain and
  LIMITED cards get opaque ids (`v001`..., `l001`, `tools/card_ids.json`), console output is redacted and a name
  guard scans every generated file. Mutation ids stay hand-written in `Config/Weather` because saved cards store
  them. Analysis-only tables are not exported: MUTATED CARDS PER WEATHER WINDOW, WEATHER EFFECT ON PROGRESS, the
  RAID ENEMYS team/margin studies, the Doomsday SAFETY CHECK, RAID DROPS' copy of the grade supply table (GRADES
  has it) and REBIRTH's player-type table.
- **Not yet built** (see `README.md` scope notes): the game world, UI, auto-battle, the upgrade/skill
  tree, the weather schedule, leaderboards and analytics. The backend services above are complete.
- **Luck and odds (Sprint 1, sections 3 and 9).** Luck now lives in `LuckService` as `{ source, kind, value }`
  entries published as `LuckBreakdown` next to `Luck`; `LuckMultiplier` is gone. Paid luck (passes, the Robux luck
  boost) multiplies and earned luck adds, so section 4's "paid luck passes are additive bonuses" no longer holds.
  Rolls go through `RollMath.currentOdds`, the function the odds display uses.
- **Roll interval is a player stat** (Sprint 1, 2d): `max(1.0, 3.0 - 0.1 x Roll Speed level) / pass speed-up`,
  replacing section 4's `tier.rollInterval / rollSpeedPerk` and the old 0.3 s floor. Changing tier no longer resets
  the banked roll time.
- **Monetization** ids are per environment (`ids.test` / `ids.live` by `game.GameId`) and looked up by key. The pass
  list is LuckPass, ExtraLuck, VIP, DoubleCash, RollSpeed, DoubleRoll; the old FastRolls, MultiRoll and ExtraSlots
  passes are gone. The Studio test product id lives in `tests/studio/TestOverrides.luau`, not in config.
