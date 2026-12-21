# Hero Card Game

Roblox AFK roll-and-collect hero card game: 8 players per server, one place, no teleports. Players auto-roll
cards from tiers (Coal to Obsidian), place them on a plot for income, rebirth, and chase weather mutations.

This repo is the Luau backend plus a minimal debug client. Rojo 7 project, tools pinned with Rokit.

- **Next work (Sprint 2 handover): [`docs/SPRINT2.md`](docs/SPRINT2.md)**; Claude Code notes: [`CLAUDE.md`](CLAUDE.md)
- Spec: [`docs/BRIEF.md`](docs/BRIEF.md)
- Product spec (PRD): [`docs/PRD.md`](docs/PRD.md)
- Module contracts: [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md)
- Studio acceptance checks: [`tests/studio/README.md`](tests/studio/README.md)

## Hard rules

- **Server-authoritative.** The client only sends requests (toggle auto-roll, pick a tier, buy a tier, reroll a
  grade). The server rolls, validates type, range and ownership of every argument, rate-limits every remote, and
  writes the data. Never trust a number the client sends.
- **Working names never enter the game.** The balancing sheet uses third-party character names and two real people as working
  names. The export script does not write them anywhere: characters get opaque ids (`h001`...) and players see
  `displayName` (original parody names, filled in by art/design) or the id until then. Names stay in the sheet only.
  `tools/character_ids.json` keeps ids stable between exports by mapping a SHA-256 of each sheet name to its id.
- **Odds disclosure.** Paid rolls are paid random items, so the client must be able to show current odds. The
  server publishes the player's luck as the `Luck` Player attribute (and its parts as `LuckBreakdown`), and the
  odds panel calls the same `RollMath.currentOdds` the server rolls with. Every roll, free or paid (roll packs), uses the player's
  selected tier, so the displayed odds are always the odds of the next roll.
- **Grade rerolls are never sold for Robux.** Rewarded-ad rewards are timed, non-random boosts.
- `--!strict` on every Luau file, all save-table keys are strings, `stylua` and `selene` must pass.

## Setup

1. Install [Rokit](https://github.com/rojo-rbx/rokit) (toolchain manager).
2. From the repo root install the pinned tools (rojo, selene, stylua, luau):
   ```sh
   rokit install
   ```
   Rokit is optional. The four tools are ordinary release binaries; install them yourself and put them on
   `PATH` if you prefer (`stylua`, `selene`, `rojo`, `luau`). Only these four are used.

   **Run the hook setup once after cloning** (see "Pre-push hook" below): `sh scripts/setup-hooks.sh`
   (macOS/Linux/Git Bash) or `powershell -ExecutionPolicy Bypass -File scripts/setup-hooks.ps1` (Windows).
3. Install the Rojo plugin in Studio (`rojo plugin install`, or from the Creator Store).
4. Serve the project and connect from the plugin:
   ```sh
   rojo serve                    # default.project.json: the game only
   rojo serve dev.project.json   # also syncs tests/studio into ServerScriptService.DevTests
   ```
5. Publish the place once and turn on **Game Settings > Security > Enable Studio Access to API Services**,
   otherwise DataStores (saving) and purchases do not work in Studio.

Build a place file without Studio: `rojo build default.project.json -o build.rbxl`.

## Exporting the balancing sheet

Everything in `src/shared/Config/Generated/` is written by `tools/export_balancing.py`, one module per sheet tab.
Never edit those files by hand; change the sheet and re-run:

```sh
uv run --with openpyxl python tools/export_balancing.py "path/to/Game_Character Balancing.xlsx"
```

or without uv: `pip install openpyxl`, then `python tools/export_balancing.py "<sheet>.xlsx"`.

| Generated file | Sheet tab(s) | Read by |
|---|---|---|
| `Characters.luau` | STATS | CardCatalog |
| `RollShop.luau` | ROLL SHOP (+ STATS for `sellSeconds`) | `Config/Tiers`, `Config/Economy` |
| `Rebirth.luau` | REBIRTH | `Config/Rebirths` |
| `Weather.luau` | WEATHER & MUTATION, EXCLUSIVE DOOMSDAY | `Config/Weather` |
| `Grades.luau` | GRADES | `Config/Grades` |
| `SkillTree.luau` | SKILL TREE | `Config/Grades` (Grade Luck); the rest not wired yet |
| `Upgrades.luau` | CARD UPGRADES | not wired yet |
| `Raids.luau` | RAID ENEMYS STATS, RAID DROPS, EXCLUSIVE DOOMSDAY | not wired yet |
| `Relics.luau`, `Potions.luau` | RAID DROPS | not wired yet |
| `Villains.luau` | VILLAIN CARDS (+ the LIMITED card) | not wired yet |

`Config/Tiers`, `Rebirths`, `Weather` and `Grades` are thin wrappers: they keep their public shape and add only
what the sheet does not hold (e.g. the mutation ids stored on saved cards). `Config/Economy` holds
`sellIncomeShare` (0.05), which the script reads to compute each tier's `sellSeconds`.

What the script guarantees (it exits non-zero and writes nothing otherwise):

- **Tables are found by header text**, not by cell position, and read down to the first blank row. A renamed or
  missing header stops the export with the tab and header named.
- **Strict parsing.** Text cells like `x1.0`, `2.9 s`, `Free`, `+25%`, `28 min`, `1 + G`, `0.3% / 0.8%`, `1.8 h`,
  `2.08K` go through parsers that fail on anything they do not recognise, with the cell reference.
- **No names anywhere.** Characters get `h001`..., villain cards `v001`..., the LIMITED card `l001`, through
  `tools/character_ids.json` and `tools/card_ids.json` (SHA-256 of the normalised name -> id). Console output is
  redacted, and after writing, every generated file is scanned for every working name (with and without `*`,
  any case); a hit restores the previous files and exits 1. Ids are never reused, and an id from the previous
  export that disappears is printed as a loud WARNING (a rename in the sheet gives a new id and breaks saved cards).
- **Spot checks**: Bronze/Obsidian prices (the original or the +7% set), Obsidian interval 1.1 s, rebirth 15 cost
  and slot 10, grade D weight 43, Tower 5 boss ATK/HP, Luck Power level 20 price.
- **Locale repair** of STATS stays in, and every cell it changes is printed by cell reference (the current sheet
  is clean: 0 cells). The export fails if any stat does not strictly grow from tier to tier.
- Generated files are `--!strict`, deep-frozen, LF, and run through `stylua` (found on `PATH` or in
  `~/.rokit/bin`; if missing, the script says so and you run `stylua src` yourself).

It also prints "sheet notes": inconsistencies between tabs that do not stop the export (see "Open questions").
The xlsx stays out of git (`.gitignore`). Commit the id maps with the generated files.

**Base weights.** If the ROLL SHOP odds table gets an `Assumed luck` column, the script back-solves Luck-1 base
weights (`w_i = p_i / L^(0.4 x rank_i)`, renormalised) so the game reproduces the sheet's odds at that luck.
Without it, the odds are used as base weights and the script prints a TODO.

**Sell seconds.** `sellSeconds[t] = s / (1 - s) x incomePerSecond[t] x rollInterval[t] / avgCardMoney[t]`, with
`s = Economy.sellIncomeShare`, the pacing model's income/s, the stage-average roll interval, and
`avgCardMoney[t]` = sum over the tier's rarities of `odds% / 100 x` the mean Money of that tier's cards of that
rarity. The current sheet gives 1.4, 2.9, 8.0, 13.1, 22.7, 30.4, 38.3, 40.7 (Coal to Obsidian), as in the
sell-price report.

## Tests and checks

```sh
stylua --check src tests
selene src tests
for f in tests/*.spec.luau; do luau "$f" || echo "FAILED: $f"; done
rojo build default.project.json -o build.rbxl
```

Everything is run locally; there is no CI. Run all of them before you push. The tools are pinned in `rokit.toml`
(rojo 7.7.1, stylua 2.6.0, selene 0.32.0, luau 0.748.0); `rokit install` sets them up, or install them individually.
After touching the export script, also run its unit tests (parsers, table lookup, id map, name guard, sell
seconds); set `BALANCING_XLSX` to the sheet's path to add the end-to-end check against the real sheet:

```sh
uv run --with openpyxl python -m unittest discover -s tools/tests -v
```

The Studio checks (100k-roll distribution, rejoin persistence, server-hop lock, BindToClose, failed save during a
purchase) are step by step in [`tests/studio/README.md`](tests/studio/README.md).

### Pre-push hook

`.githooks/pre-push` (tracked, POSIX sh, so it runs under Git for Windows and on macOS/Linux) runs the checks
above before every `git push` and **blocks the push** if any fail. It replaces CI. It runs, in order:

1. `stylua --check src tests`
2. `selene src tests` (warnings count as failures)
3. `luau` on **every** `tests/*.spec.luau` (new spec files are picked up automatically; a spec fails by exiting
   non-zero, e.g. ending with `error(...)` when any test failed, as `RollMath.spec.luau` does)
4. `rojo build default.project.json` into a throwaway file under `.git/`

It adds `~/.rokit/bin` to `PATH` itself. On success it prints one `ok` line per step (about 1 s); on failure it
prints the failing step's output, lists the failed steps and exits 1.

**One-time setup per clone** (points `core.hooksPath` at `.githooks`, since `.git/hooks` is not committed):

```sh
sh scripts/setup-hooks.sh                                      # macOS / Linux / Git Bash
powershell -ExecutionPolicy Bypass -File scripts/setup-hooks.ps1   # Windows PowerShell
```

Run the hook by hand any time with `sh .githooks/pre-push`.

**Escape hatch:** `git push --no-verify` skips the hook for that one push. Use it for emergencies only, and fix
the red step right after.

## Layout

```
default.project.json        game tree (published)
dev.project.json            same + tests/studio -> ServerScriptService.DevTests
rokit.toml selene.toml stylua.toml
tools/export_balancing.py   sheet -> Config/Generated/*.luau (helpers: tools/balancing_lib.py)
tools/character_ids.json    sheet-name hash -> hero id (h001...)
tools/card_ids.json         sheet-name hash -> villain / LIMITED card id (v001..., l001)
tools/tests/                python unit tests for the export
docs/ARCHITECTURE.md        module APIs and dependency graph
docs/BRIEF.md               original backend spec (the "brief") + as-built log of deviations
docs/PRD.md                 product spec: MVP scope, launch content, risks, post-launch
src/
  shared/  -> ReplicatedStorage.Shared
    Config/                 Rarities, Tiers, Roles, Rebirths, Weather, Grades, Economy, Game, Monetization
    Config/Generated/       one module per sheet tab (generated, never hand-edited)
    RollMath.luau           pure roll/economy math, no requires (tested with the luau CLI)
    Util/Signal.luau
  server/  -> ServerScriptService.Server
    Main.server.luau        starts services in order
    Remotes.luau            creates ReplicatedStorage.Remotes, rate limiting
    Services/               DataTemplate, DataService, CardCatalog, InventoryService, RollService,
                            EconomyService, WeatherService, GamePasses, PurchaseService
  client/  -> StarterPlayer.StarterPlayerScripts.Client
    Main.client.luau        debug client: prints syncs, rolls, odds; R/T/B keybinds
tests/
  *.spec.luau               luau CLI unit tests (RollMath, Odds, OddsFormat, Characters, Generated)
  studio/                   Studio-only check scripts (dev project only)
```

Saving: one DataStore (`PlayerData_v1`), one key per player, session-locked with `UpdateAsync`. Robux purchases
are only acknowledged after a save that contains the receipt has succeeded (see `PurchaseService.luau`).
Game pass ownership is cached per session and never saved.

## Open questions for the sheet (Binar/Andra)

1. **Base weights: RESOLVED (Dec 10).** The ROLL SHOP odds table now has `Assumed luck` (1.09, 1.38, 1.69, 2.04,
   2.43, 2.87, 3.34, 4.03). The export back-solves Luck-1 base weights, so at each stage's assumed luck the game
   reproduces the sheet's odds (within 0.004 pp). A fresh player at lower luck sees slightly worse odds than the sheet.
2. **Coal Legendary 4.9%: RESOLVED.** Confirmed typo; the current sheet has 57.7 / 25.9 / 9.8 / 3.8 / 2.2 / 0.58.
3. **Grade Luck rule: CONFIRMED.** The SKILL TREE tab gives +5% weight on B/A/S/SS/SSS per Grade Luck level, which
   matches the GRADES "lvl 10" column (`RollMath.gradeProbabilities`, `Game.SKILL.GradeLuck`).
4. **Locale formatting: clean in the current sheet** (0 cells repaired). The repair stays in the script and
   prints every cell it changes.
5. **`*` and `**` after some character names.** Meaning unknown; exported as `flag`.
6. **Monetization.** Luck sizes are decided (Luck Pass x1.5, Extra Luck x3, VIP x1.2 luck and money); 2x Cash,
   Roll Speed, Double Roll and the timed boosts are drafts. All ids in `Config/Monetization.luau` (per
   environment: test / live) are 0 = not created yet, hidden and skipped by the code.
7. **Prices +7%: in the sheet (Dec 10).** Bronze 261K ... Obsidian 36.8B, rebirth 1 87.3K ... rebirth 15 122B.
8. **Comix mutation: CONFIRMED (Dec 10)** money x1.30, ATK/HP x1.15 (WEATHER & MUTATION, which the export uses).
   The RAID ENEMYS STATS buff table (B62:C62) still says x1.1; fix it in the sheet to clear the export note.
   **Aurora's mutation is named Aurora** (mutation id `Aurora`). Still open: does Aurora's +20% base money apply
   to every plot in the server or only the player's own?
9. **Odds rows do not add up to exactly 100%** (99.96% to 100.07%, display rounding). RollMath renormalises, so
   this is harmless, but the shown odds panel will carry the rounding disclaimer.
10. **Small sheet nits** the export reports as notes: Eclipse/Blood Moon mutation cells drop the `x`
    (`ATK 1.4 & HP x1.4`); CARD UPGRADES "Level 100 cost in minutes" holds hours; the relic table has a `Lower`
    placeholder row with no stats (skipped).
