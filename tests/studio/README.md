# Studio acceptance checks

Manual checks from section 5 of the brief ([`docs/BRIEF.md`](../../docs/BRIEF.md)). The automated one
(`luau tests/RollMath.spec.luau`, `luau tests/Odds.spec.luau`) runs locally. Everything below needs Roblox Studio.

The scripts in this folder sync **only** with the dev project:

```sh
rojo serve dev.project.json
```

They land in `ServerScriptService.DevTests`. `default.project.json` (what gets published) never includes them.

| Script | What it does |
| --- | --- |
| `DevCommands.server.luau` | Studio-only `_G.Dev` helpers: `setWeather`, `giveMoney`, `forceSaveFail`, `saveNow`, `receipts`, `setTestProduct`, `luck`. It does nothing outside Studio. |
| `TestOverrides.luau` | Test-only config: the one test developer product id from the **test** experience (check 7). Never put it in `Config/Monetization.luau`. |
| `RollDistribution.server.luau` | 100,000 Coal rolls at luck 1, compared with the Coal base weights. |
| `Smoke.luau` | One-command smoke test of the core game (`/smoke`, `_G.Dev.smoke()`), see below. |

Chat dev commands (Studio only, any Play mode): `/money 1e6`, `/weather Aurora`, `/weather clear`, `/tier Gold`
(unlocks up to Gold and selects it), `/slots 5` (plot slot override), `/resetdata` (fresh save, receipts kept),
`/smoke` (the smoke test below).
`Config/Playtest.luau` (`incomeMultiplier`, `startSlots`) only applies in Studio or the test place.

## 0. Smoke test (one command, about a minute)

1. `rojo serve dev.project.json`, connect, press **Play** (solo is fine). Wait for `[Dev] Studio dev commands ready`.
2. Type `/smoke` in chat (or `_G.Dev.smoke()` in the server command bar).
3. Don't move or press keys until it finishes: check 7 moves your character onto the tower 1 pad for a real
   ~10 s fight and puts it back.
4. Read the Output: one `PASS <name>` or `FAIL <name>: <detail>` line per check, then the last line
   `SMOKE: N passed, M failed`. Pass = `0 failed`.

It backs up your save first, runs every check on a fresh save, then puts your save back and saves it
(`[Smoke] save restored and saved`). If you stop Play or leave mid-run, the backup is put back before the leave save.
Weather active at the start is put back with its time left. The `[Dev] reset data` and `[Dev] ... tier` lines and
the toasts during the run are the checks at work.

The checks call the real server code: the services' public functions, and (through `Remotes._handlers`, filled only
in Studio) the exact functions the client remotes `BuyTier`, `Rebirth`, `BuySkill`, `SellCards`, `RerollGrade` and
`SetBattleTeam` reach, rate limits and validation included.

| Check | Passes when |
| --- | --- |
| fresh data shape | schema 3, money 0, rebirths 0, 3 of 12 slots open (SlotCount and the plot's stands), storage 0 / 100 |
| 200 Gold rolls | after `Dev.tier("Gold")`, every `RollService.RollOnce` card is Gold or lower, Gold is the most common, no always-kept card (top rank, DOOMED, mutated at rank >= 2) was sold |
| BuyTier | Bronze refused at price - 1 (money unchanged); at price + 7 it unlocks, auto-selects and leaves 7 |
| BuySkill LuckPower | level 1, money 0, `Luck` = before x (1 + adds + 0.05) / (1 + adds) |
| BuySkill Character Storage | `StorageMax` +25; at max level refused, money unchanged |
| Rebirth | refused at cost - 1; at cost: money 0, rebirths 1, slot 4 open (stand unlocked, a card can go there), base income x1.1, `Luck` +2% (additive); refused at 15 |
| weather | manual Aurora is active and raises `Luck` by its +25%; clear removes it and `Luck` is back; today's schedule has 12 normal + 2 Doomsday windows |
| battle (BattleMath) | the tower 1 benchmark team beats S1 |
| battle (live) | 4 benchmark cards (Bronze Epic) + typical skills, character on the tower 1 pad: `BattleService` clears S1 within 45 s and money does not move (`CLEAR_PAY_SHARE` 0) |
| villain grant | first copy adds the card, second copy raises stars |
| villain not sellable | `SellCards` refuses the villain card |
| villain reroll | `RerollGrade` refuses the villain card and spends no reroll |
| SetBattleTeam | an owned hero card is accepted; a non-owned uid and the villain uid leave the team unchanged |
| SellCards | 3 + 2 Coal cards pay exactly `CardValue.sellPrice` x count, the cards leave the stacks |
| leaderstats | `Money` shows `MoneyFormat.abbreviate(money)` and `Rebirths` matches the save |

A `weather changed during the check: run /smoke again` failure means a scheduled weather started mid-check; rerun.
Not covered (still manual): rejoin persistence (check 4), server hop (5), shutdown saves (6), purchases (7), the
client UI itself (screens, reveal, odds panel text) and boss drops at their real chances.

## Before you start

1. Publish the place once (File > Publish to Roblox). DataStores and purchases need a real universe.
2. Game Settings > Security: turn on **Enable Studio Access to API Services**.
3. `rojo serve dev.project.json` and connect the Rojo plugin.
4. Open the Output window. Every check below reads it.
5. To run `_G.Dev...` lines: start Play, switch the command bar to the server (the "Current: Client/Server" toggle
   on the Home/Test tab), then type into the command bar.

Logs to look for: `[Server] started`, `[Plots] 8 plots ready`, `[Client] client ready`, `[Data] synced ...`, `[Roll] ...`, `[Odds] ...`.

---

## 1. RollMath unit tests (local)

```sh
luau tests/RollMath.spec.luau
luau tests/Odds.spec.luau
```

Pass: `N passed, 0 failed` for both. `Odds.spec` covers `RollMath.currentOdds` (sums to 1, luck 1 = base weights,
more luck raises the top rarity), a 200,000-draw seeded `pick()` run at luck 1.6 on Coal within 0.3 pp, luck
composition (`mult x (1 + sum of add)`) and the 3.0 s / -0.1 s per level / 1.0 s floor roll interval. It covers: luck 1 keeps base weights, probabilities sum to 1, more luck raises the top
rarity, grade luck 10 gives D 34.48% / B 24.57% / SSS 0.13%, offline earnings cap at 12 h and ignore gaps under 60 s.

## 2. 100k Coal distribution

1. Play (solo is fine).
2. `RollDistribution.server.luau` runs on its own and prints one line per Coal rarity: observed % next to the base
   weight %.
3. Pass: every rarity is within about **0.3 percentage points** of its base weight
   (Coal luck-1 base weights from the PACING v7 export: 59.31 / 25.74 / 9.43 / 3.50 / 1.51 / 0.50; the script
   prints the expected value next to each observed one).

## 3. Odds disclosure (paid rolls show the current odds)

1. Play. Output shows `[Odds] Coal @ luck 1.000: Common ...%`.
2. Command bar (server): `_G.Dev.setWeather("Doomsday")`.
3. Pass: the client prints a new `[Odds]` line with a higher luck and a higher top-rarity %, computed with the same
   odds math the server rolls with (`RollMath.currentOdds`). `_G.Dev.setWeather(nil)` brings it back.
   `_G.Dev.luck()` prints the luck and every source (`tier` mult, `weather` add, ...), which is what the
   `LuckBreakdown` attribute carries (Properties panel > the Player > Attributes).
4. Press **T** after unlocking a second tier (see check 4): the odds line follows the selected tier.

## 4. Rejoin persistence

1. Play. Press **R** (auto-roll on). Wait for a few `[Roll]` lines.
2. `_G.Dev.giveMoney(300000)`, then press **B** (buys Bronze), then **T** (selects Bronze).
3. Note `money`, the selected tier and the number of rolls (`[Data] synced ...` lines).
4. Stop Play. Output shows the leave save (no `[DataService]` save warnings).
5. Play again.
6. Pass: money, Bronze unlocked and selected, auto-roll state and the pulled stacks are all back. If you were gone
   longer than 60 s with cards on the plot, `While you were away: +N coins` is printed.

## 5. Server hop: session lock wait, no duplication

Needs the published place and two servers. Studio cannot do this alone.

1. Publish the current build (`rojo build default.project.json -o build.rbxl`, open it, publish), or sync and publish.
2. Join server A from the Roblox client. Roll until you have some stacks. Note the counts.
3. Leave and **immediately** join a different server (a friend's server, or "Join" a specific server from the
   server list, or start a second server with two accounts).
4. Pass:
   - server B logs that the save is locked and retries (up to 6 times, 5 s apart) instead of loading at once,
   - it loads as soon as server A has released (usually within a few seconds),
   - card counts are exactly what server A had: no duplicates, nothing lost.
5. Optional: if A never releases (kill it while you are in B's retry loop), B kicks after the retries with a
   friendly message. Rejoining after 5 minutes works because the lock goes stale.

## 6. BindToClose saves everyone on shutdown

1. In the published place, join with one or two accounts. Roll and buy something so the save is dirty.
2. Creator Dashboard > your experience > Servers (or the place's "..." menu > **Shut Down All Servers**).
3. Rejoin.
4. Pass: everything done right before the shutdown is there. In Studio you can approximate it: Play with
   "Clients and Servers" (2 players), make changes, then press Stop on the server window; the Output shows the
   parallel release saves finishing inside 25 s.

## 7. Failed save during ProcessReceipt: never granted twice

Needs one developer product. Monetization ids are still 0, so use the **test-only override** instead of
`Config/Monetization.luau`:

- Create one developer product in the **test experience** (never the live one) on the Creator Dashboard.
- Put its id in `tests/studio/TestOverrides.luau` (`testProductId`). `testProductKey` picks which Monetization
  product it behaves as (default `Rolls10`: a Rolls product is easiest to count). Or, without editing the file, run
  `_G.Dev.setTestProduct(<productId>, "Rolls10")` in the server command bar after Play starts (the file is better
  for step 7: redelivered receipts arrive on join, before you can type).
- DevCommands registers it with `PurchaseService._testProducts`, which ProcessReceipt honours **only in Studio**.
  The dev project is the only one that syncs `tests/studio`, so the id can never grant anything in a live server.

1. Play. Output shows `[Dev] test product <id> -> Rolls10`. Note your stack counts / `stats.totalRolls` (`[Data] synced ...`).
2. Command bar (server): `_G.Dev.forceSaveFail(true)`
   (or tick the `ForceSaveFail` attribute on `ServerScriptService.DevTests.DevCommands`).
3. Buy the product from a test prompt, e.g. in the command bar (client view):
   `game:GetService("MarketplaceService"):PromptProductPurchase(game.Players.LocalPlayer, <productId>)`.
4. Output shows `[PurchaseService] _forceSaveFail is on: treating SaveNow as failed`. The rolls appear once in
   `[Roll]` lines, and ProcessReceipt answered **NotProcessedYet**.
5. `_G.Dev.receipts()` shows the PurchaseId with `pending=true` (or `pending=false` if an autosave already wrote it,
   which is correct: autosave counts as a write).
6. `_G.Dev.forceSaveFail(false)`.
7. Make Roblox retry: stop Play and Play again (Roblox redelivers unfinished receipts on join), or wait for the
   periodic retry.
8. Pass:
   - no new `[Roll]` lines for that purchase and roll counts did not go up a second time,
   - the receipt is answered PurchaseGranted (it is not delivered again on the next join),
   - `_G.Dev.receipts()` shows the id with `pending=false`.
9. Also try the rejoin path with the save still failing: leave while `forceSaveFail` is on. The leave save is a
   normal DataService save (not forced to fail), so the receipt reaches the DataStore; on rejoin ProcessReceipt
   finds it already written and answers PurchaseGranted without granting again.
