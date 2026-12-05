# Hero Card Game

Roblox AFK roll-and-collect hero card game: 8 players per server, one place, no teleports. Players auto-roll
cards from tiers (Coal to Obsidian), place them on a plot for income, rebirth, and chase weather mutations.

This repo is the Luau backend plus a minimal debug client. Rojo 7 project, tools pinned with Rokit.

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

## Regenerating characters from the balancing sheet

`src/shared/Config/Generated/Characters.luau` is written by `tools/export_balancing.py` from the sheet's STATS tab.
Never edit it by hand; change the sheet and re-run:

```sh
uv run --with openpyxl python tools/export_balancing.py "path/to/Game_Character Balancing.xlsx"
```

or without uv:

```sh
pip install openpyxl
python tools/export_balancing.py "path/to/Game_Character Balancing.xlsx"
```

The script fixes the sheet's locale-mangled numbers (see "Open questions") and prints how many cells it fixed and
The script fixes the sheet's locale-mangled numbers (see "Open questions") and prints how many cells it fixed. It
**fails** if any stat does not strictly grow from tier to tier, which is what caught the `21.0`-means-`21000` cells.
The xlsx stays out of git (`.gitignore`). Commit `tools/character_ids.json` with the generated
file: renaming a character in the sheet gives it a new id (the script reports the old one as orphaned).

## Tests and checks

```sh
stylua --check src tests
selene src tests
for f in tests/*.spec.luau; do luau "$f" || echo "FAILED: $f"; done
rojo build default.project.json -o build.rbxl
```

Everything is run locally; there is no CI. Run all four before you push. The tools are pinned in `rokit.toml`
(rojo 7.7.1, stylua 2.6.0, selene 0.32.0, luau 0.748.0); `rokit install` sets them up, or install them individually.
Also run `python -m py_compile tools/export_balancing.py` after touching the export script (it cannot be run
without the sheet, which is not in git).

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
tools/export_balancing.py   sheet -> Generated/Characters.luau
docs/ARCHITECTURE.md        module APIs and dependency graph
docs/BRIEF.md               original backend spec (the "brief") + as-built log of deviations
docs/PRD.md                 product spec: MVP scope, launch content, risks, post-launch
src/
  shared/  -> ReplicatedStorage.Shared
    Config/                 Rarities, Tiers, Roles, Rebirths, Weather, Grades, Game, Monetization
    Config/Generated/       Characters.luau (generated, never hand-edited)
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
  *.spec.luau               luau CLI unit tests (RollMath, Odds, OddsFormat, Characters)
  studio/                   Studio-only check scripts (dev project only)
```

Saving: one DataStore (`PlayerData_v1`), one key per player, session-locked with `UpdateAsync`. Robux purchases
are only acknowledged after a save that contains the receipt has succeeded (see `PurchaseService.luau`).
Game pass ownership is cached per session and never saved.

## Open questions for the sheet (Binar/Andra)

1. **Base weights.** The sheet lists odds at each stage's *average* luck, not at Luck = 1. They are used as base
   weights for now (TODO in `Config/Tiers.luau`). Please add a Luck = 1 column.
2. **Coal Legendary 4.9%: RESOLVED.** Confirmed typo. Coal is now 57.7 / 25.9 / 9.8 / 3.8 / 2.2 / 0.58
   (`Config/Tiers.luau`). Please update the sheet to match.
3. **Grade Luck rule: CONFIRMED.** The SKILL TREE tab gives +5% weight on B/A/S/SS/SSS per Grade Luck level, which
   matches the GRADES "lvl 10" column (`RollMath.gradeProbabilities`, `Game.SKILL.GradeLuck`).
4. **Locale formatting.** The sheet was typed with European separators (`2.160` became 2.16, `1.584.000` stayed
   text). The export script repairs it, but switching the sheet to a plain number format would stop it.
5. **`*` and `**` after some character names.** Meaning unknown; exported as `flag`.
6. **Monetization.** Perk sizes (VIP, luck pass, fast rolls, multi-roll) and all game pass / product ids in
   `Config/Monetization.luau` are placeholders. Id 0 = not created yet, skipped by the code.
