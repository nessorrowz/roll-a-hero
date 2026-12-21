# Sprint 2 handover: where the build stands and what to build next

Dec 22, 2026 · written for Claude Code in the `roll-a-hero` repo. Read `CLAUDE.md` first (team and code rules).

**Sprint 2 (tracker phase, Dec 21 to Jan 3):** upgrades, rebirth, weather, combat, gamepasses. **Feature freeze
Jan 3.** Holiday weeks, so expect fewer hours: build in the order of section 4 and cut from the bottom.

- **W4 milestone (Dec 21 to 27), "Progression in":** a tester reaches a first rebirth and sees at least one weather.
- **W5 milestone (Dec 28 to Jan 3), "Feature freeze":** every MVP feature is in the build. After that, only fixes
  and balance.

Each task below is one branch and one PR, with a unit test or a Studio check noted in the PR. Never push `main`
without asking ana.

---

## 1. What's on `main` (commit 836869c)

Everything below passes stylua, selene, all 6 specs in `tests/` and both rojo builds. ana has played the loop in
Studio (rolling, auto-roll, inventory, auto-sell and card farming work), but **the six Studio acceptance checks are
not recorded yet** (section 2).

**Data and odds**
- `tools/export_balancing.py` exports every sheet tab into `src/shared/Config/Generated/` (Characters, RollShop,
  Rebirth, Weather, Grades, Upgrades, SkillTree, Raids, Relics, Potions, Villains), with header-based table lookup,
  strict parsers, a name guard, locale repair and spot checks per price set.
- The live sheet is **"Game_Character Balancing UPDATED VILLAIN 3.xlsx" (PACING v7)**: 3 starter slots up to 12 at
  rebirth 15. Bronze costs 250K, Obsidian 35.2B and rebirth 15 232B.
- **Tier landing:** a Roll lands on its own tier or lower (own tier most likely, each lower tier 0.6x the one above),
  then rolls rarity with the landed tier's odds. See `Tiers.landing`, `Tiers.pickLanding` and `RollMath.pickLanding`.
- `RollMath.currentOdds` is the one odds function. `LuckService` publishes the `Luck` and `LuckBreakdown`
  attributes (sources: tier, rebirth, skill, weather, passes, boosts).

**Server**
- DataService: session lock, UpdateAsync only, 6.5 s save spacing, pending receipts, Studio in-memory mode.
- RollService: auto-roll, `RollOnce` gated by the player's interval, paid rolls on the selected tier, grade rerolls.
- InventoryService: stacks, unique cards, storage (100 base, +25 per Character Storage level), auto-sell rules
  (`CardRules`), `SellCards`.
- EconomyService: income tick, offline earnings (25%, 12 h cap, 60 s minimum), BuyTier, **Rebirth (server only, no
  UI)**, place and unplace, settings.
- PlotService: 8 plots, 12 pads and stands each, owner sign, `PlotIndex`.
- WeatherService: **manual only** (`/weather`); mutations already roll during weather (`RollService.rollOne`).
- GamePasses and PurchaseService: perks by key, ProcessReceipt with the failed-save guard. **Every id is still 0.**

**Client** (built in code, `Theme.luau` holds every colour, font and size)
- HUD, reveal with ticker, inventory with selling, shop, odds panel (tier x rarity), plot stands with card picker,
  offline popup.

**Exported but not used yet:** SkillTree, Upgrades (card levels), Raids (5 towers), Villains, Relics, Potions, the
weather schedule.

---

## 2. Finish Sprint 1 first

**S1-A. Studio acceptance (TECH-03, TECH-05).** This comes before anything else touches DataService. Run the checks
in `tests/studio/README.md` in the **test experience**, and record pass or fail plus the date in that README:
1. Rejoin save.
2. Server-hop lock (max players 1).
3. Shutdown save.
4. 100k distribution.
5. Failed-purchase save (needs one test dev product id in `tests/studio/TestOverrides.luau`).
6. The exploit pass.

ana runs these in Studio. Claude Code can only prepare scripts and read the output.

**S1-B. QA-02 core loop.** Follow section 6 of the Sprint 1 brief: fresh data, roll, odds panel with
`/weather Aurora`, place, fill storage, sell, buy Bronze, rejoin. Set `Config/Playtest.luau` `incomeMultiplier` to
fit it in 15 minutes. Log bugs in the QA-01 form.

**S1-C. Recheck PACING v7 in Studio:**
- A fresh save shows 3 open slots out of 12.
- `/tier Gold` gives mostly Gold cards plus some lower ones.
- The Gold odds panel's four tier sections add up to 100%.

---

## 3. Sprint 2 tasks

### PROG-02 Upgrade tree v1 (Must, 5 pts)

Data: `Generated/SkillTree.luau`. Each skill has `prices[level]` and `perLevel`. The table prices are final: the
export spot-checks Luck Power level 20 at 24.9B against the sheet, so don't apply any extra factor at purchase.

Already wired (they read `data.skills[id]`):

| Skill | Effect | Read by |
| --- | --- | --- |
| LuckPower | +5% luck per level (add) | `LuckService` |
| RollSpeed | -0.1 s interval per level, 1.0 s floor | `RollService.Interval` |
| MoneyObtainment | +5% income per level | `EconomyService.Income` |
| CharacterStorage | +25 storage per level | `InventoryService` |

To build:
- **`BuySkill(skillId)` remote** in EconomyService (or a new SkillService):
  - Validate the id, `level < maxLevel` and money ≥ `prices[level + 1]`.
  - Deduct on the server, bump `data.skills[id]` and replicate `skills` and `money`.
  - Call `LuckService.refresh` for luck skills and `InventoryService.PublishStorage` for storage.
  - Rate-limit it with `Remotes.allow`, and `SaveNow` on big purchases.
- **Walkspeed:** +1% per level on `Humanoid.WalkSpeed`, applied on spawn and on level-up.
- **UnitHealth, UnitDamage, RaidFightSpeed:** store the levels now. CMB-01 reads them.
- **GradeObtainment and GradeLuck:** grades are post-launch (PRD). Hide them in the UI unless ana says otherwise.
- **UI:** an "Upgrades" screen listing each skill with its level, effect now and next, the next price, and a Buy
  button. Mobile first, buttons at least 44 px. Reuse `Components` and `Theme`.
- **Tests:** a pure cost/effect helper with a spec. Studio: buy Luck Power 1 and watch `Luck` and the odds panel
  change.
- **Open:** the PRD's January set also lists chain luck and a sell multiplier. Neither is in the SKILL TREE tab, so
  ask ana before inventing numbers.

### PROG-03 Rebirth (Must, 3 pts)

The server is done (`EconomyService.onRebirth`): it resets money only and keeps tiers and cards, adds +10% money
and +2% luck per rebirth, unlocks slots per `Rebirth.slotUnlocks`, and calls `SaveNow`.

To build:
- A rebirth panel showing the next cost (`Rebirths.costs[n + 1]`), what you gain (money xA to xB, luck +2%, "unlocks
  slot N" when `slotUnlocks[n + 1]` exists) and a confirm step that says money resets to 0.
- A progress bar of money vs cost on the HUD.
- Rebirth sends a `Notify` plus a small celebration. The new slot shows on the plot (`PlotChanged` already fires).
- **Check:** at max rebirth (15) the button is disabled.
- **Test:** Studio with `/money` at the rebirth 1 cost. Rebirth, then check that slot 4 opens, the money multiplier
  shows x1.1 and the save persists after a rejoin.

### WTH-01 Weather cycle + announcements (Must, 3 pts)

Data: `Generated/Weather.luau`.
- **Schedule:** 12 slots a day, 2 h each.
- **`perDay` per weather:** Aurora 4, Comix 4, Eclipse 2, Blood Moon 2. Each lasts 30 min.
- **Doomsday:** its own table, 2 a day, 1 h long, with a 5-minute warning (`doomsdayWarning = 300`).

Re-read the WEATHER & MUTATION tab before coding the exact rule.

To build:
- A server timer in WeatherService: one weather per 2 h slot, drawn so each type hits its `perDay` count over a day
  (a per-day shuffle beats independent random draws). Doomsday gets its own slots, with a `Notify` to everyone at
  T-5 min.
- Keep `/weather` working: a manual weather overrides the current slot.
- **Client:**
  - An announcement banner on `WeatherChanged`.
  - A HUD chip with the weather name and a countdown from `endsAt`. The value is already sent, but nothing displays
    it yet.
  - Odds panel: already shows weather luck and the mutation chance.
- **Open (ana):** the PRD and the tracker say January ships **3 weathers** (Aurora, Eclipse and Doomsday styles),
  but the code and sheet hold 5. Ask before shipping 5. Parody names are needed for IP reasons.

### WTH-02 Mutations (Must, 2 pts, mostly done)

Mutations already roll during weather, with a lower chance at higher ranks (`RollMath.mutationChance`).
- Verify mutation money in `CardValue.income` and the keep rules (DOOMED is always kept; mutated cards at rank 2 and
  up are kept).
- Show the mutation on the reveal, inventory tile and stand.
- Doomsday mutation chances use `doomsday.chanceLowest` and `chanceTop`. Check that RollService uses them.
- Known sheet mismatch: Comix ATK/HP is x1.15 on WEATHER & MUTATION but x1.1 on RAID ENEMYS STATS. The export uses
  x1.15.

### CMB-01 Auto-battle on villain stages (Must, 8 pts: split before starting)

Data: `Generated/Raids.luau`.
- 5 towers, each with stages S1, S2, S3 and Boss. Each stage has enemy groups with per-unit attack and HP, plus
  drops.
- Fight constants: `cardsPerFight = 4`, `minFightTime = 8` s, `retryTime = 3` s.
- `teamAttack` and `teamHp` give a benchmark team per tower, and `mutationBuffs` holds the weather buffs.

The PRD calls these "villain stages". In January they are not the post-launch "raids", which come with relics and
potions.

Suggested split:
- **CMB-01a `BattleMath.luau` (pure, tested):**
  - The team is the player's 4 strongest cards (placed or stored, ask ana) by attack and HP.
  - Apply the UnitDamage and UnitHealth skills and the active weather's mutation buff.
  - Resolve a stage as power vs HP over time, so the fight lasts at least `minFightTime`. RaidFightSpeed shortens
    it, down to that floor.
  - Spec: the benchmark team from `teamAttack` and `teamHp` clears its tower in a sane time, and a team at half
    stats does not.
- **CMB-01b `BattleService`:**
  - Zones on the map, one per tower.
  - Standing in a zone starts or continues the fight. Leaving cancels it. A loss retries after `retryTime`.
  - The server runs the clock and sends progress to the client. Clearing a stage unlocks the next one: save that as
    `data.battle = { [towerId] = clearedStage }`, and add it to `DataTemplate` with a migration default.
  - Pay money on a clear and roll the drop table.
  - Rate-limit everything. The client sends nothing about zones: the server checks membership from the
    character position.
- **CMB-01c UI:** a progress bar plus enemy and boss HP bars, and a "cleared" toast. The PRD cut order allows "no
  animation, power vs HP with a progress bar" if time runs short.
- **Drops:** each stage has `drops` with a kind of `relic` or `villain`. Relics are a January non-goal, so skip relic
  drops unless ana says otherwise.

### CMB-02 Villain card drops (Must, 3 pts)

Data: `Generated/Villains.luau`.
- 5 villains (v001 to v005) and the LIMITED card.
- A villain's money is `moneyMultiplier x referenceMoney[player's highest tier]`, so it depends on the owner.
- Stars come from duplicate copies (`stars`). Extra copies past max stars turn into grade rerolls
  (`duplicateRerollsPerTower`).

To build:
- Grant villain cards as unique cards (one copy per villain, plus star count), and let them be placed on the plot.
- Add villain income to EconomyService.
- They are not sellable: `CardValue.sellable` already returns false and auto-sell skips them.
- Show them in the inventory with their own frame.
- Test the star math and the owner-dependent income in a spec.

### MON-01 Gamepasses (Must, 3 pts) and MON-02 developer products (Should, 2 pts)

Code exists: `Config/Monetization.luau` (passes LuckPass, ExtraLuck, VIP, DoubleCash, RollSpeed, DoubleRoll;
products Rolls10, Rolls100, Luck15m, Money15m), `GamePasses` and `PurchaseService`.

To build:
- A store screen that lists passes and products. Read prices at runtime with `MarketplaceService:GetProductInfo` and
  never hard-code Robux. Hide any item whose id is 0.
- Pass prompts show "Your luck: xA now -> xB with it" plus the top two rarities before and after, using
  `OddsPanel.passPrompt`, which already uses overall tier x rarity odds.
- VIP extras: a trail, a chat tag and a user tag.
- Ids: ana creates passes and products in the **test experience** first, and the live ids come later. Put test ids
  in `ids.test`.
- **Open (ana):** sizes for DoubleCash, RollSpeed and DoubleRoll are still drafts (TODOs in `Monetization.luau`).
  Roll throughput multiplies sell income, so set them with that in mind.

### TECH-07 Leaderboards (Must, 2 pts)

- `leaderstats` with Money (abbreviated) and Rebirths in the player list.
- Optional: global top-50 boards from an OrderedDataStore for highest rebirths, updated every few minutes. Keep it
  inside DataStore budgets.

### ROLL-06 Chain luck (Should, 2 pts)

Chain luck multiplies luck on one roll: 2x, 4x, 8x, 16x, up to 32x. `LuckService` already reserves a "chain"
multiplier, so it shows in the odds panel.
- **Open (ana):** there's no trigger chance or step rule in the sheet yet. Don't build it without numbers.

---

## 4. Order (cut from the bottom if behind)

1. S1-A Studio acceptance, S1-B QA-02 (ana in Studio). In parallel: PROG-02 server + UI.
2. PROG-03 rebirth UI, then WTH-01 timer + banner and WTH-02 checks. That meets the **W4 milestone** (first rebirth
   and a weather).
3. CMB-01a, 01b, 01c, then CMB-02.
4. MON-01 store + pass prompts, then MON-02 products.
5. TECH-07 leaderboards.
6. ROLL-06 chain luck (Should). WTH-03 sky effects belong to the art team.

PRD cut order if behind: custom analytics, dev products and the Discord alert, weather sky effects, roster down to
25, then battle without animation.

---

## 5. Balance follow-ups (not code tasks)

- Binar proposed **v8 = v7 + top-rarity weight ÷15** (maybe not for Coal), with a price refit (×0.95 by our sim,
  ×0.89 by theirs). When the v8 sheet arrives:
  - Re-export it and add a `v8` entry to `PRICE_SETS`.
  - Update `tests/Generated.spec.luau` spot values.
  - Run verification sims **in the cloud**. The kit is `sim-kit.zip` in the project files, with a README and the
    `SIM_WORKERS` env var.
- The economy write-up "Economy rerun: lower-tier drops and income scaling" is in the project files (.md).
- Small sheet notes the export prints (not fatal):
  - ROLL SHOP odds rows sum to 99.96 to 100.18%.
  - Two WEATHER multipliers are written without the `x`.
  - One placeholder relic row.
  - The Comix mismatch above.

## 6. Decisions to ask ana (don't guess)

1. ~~Weathers in January: 3 or 5, and their parody names.~~ **Answered (ana, Dec 22):** all 5 weathers.
2. ~~Battle team: the 4 strongest placed cards, or the 4 strongest owned cards?~~ **Answered (ana, Dec 22):** the
   player picks their own 4-card team, or uses "Auto (strongest)" (strongest owned cards, `TEAM_SOURCE` "owned").
   Built: `data.battleTeam`, `SetBattleTeam`, `UI/BattleTeam`, `BattleMath.resolveTeam`. Only unique cards (placed,
   levelled or graded once) can be picked; missing picks drop out and empty spots auto-fill with the strongest.
   Stage pay: none for now, drops are the reward (`Battle.CLEAR_PAY_SHARE = 0`).
3. ~~Tower relic drops in January: skip (PRD non-goal) or include?~~ **Answered (ana, Dec 22):** relic / potion data
   for towers 2-5 is coming; until then only villain cards drop. Tower unlock: all towers open from the start.
4. Grade skills (GradeObtainment, GradeLuck) and the grade reroll UI: hidden until post-launch?
5. Chain luck and sell multiplier numbers (not in the sheet).
6. Draft pass sizes: DoubleCash, RollSpeed, DoubleRoll.
7. Still open from earlier: OK to download the luau-lsp Roblox type definitions for local type checking?
