# Roll-a-Hero: notes for Claude Code

Roblox AFK roll-and-collect hero card game (8 players per server, one place). Rojo 7.7.1 via Rokit, Luau `--!strict`.
Launch week: Jan 10 to 16, 2027. Feature freeze: Jan 3.

Read first, in this order:
1. `docs/SPRINT2.md`: where the build stands and what to build next (the current task list).
2. `docs/ARCHITECTURE.md`: module APIs, save shape, remotes, attributes, odds rules.
3. `docs/PRD.md`: product scope (what ships in January and what doesn't).
4. `docs/BRIEF.md`: original backend spec plus the as-built log (section 8).

## Team rules (from ana, the PM)

- **Never push to `main` without asking ana first.** Work on a branch, push the branch, open a PR when asked.
- **Never merge a PR** unless ana says so.
- **Simulations run in the cloud, not on ana's PC**, unless ana says otherwise. A local multi-process sim clogged a
  12-core CPU. Small one-off checks (a few seconds, one process) are fine.
- The balancing sheet (`*.xlsx` in the repo root) **stays out of git** (`.gitignore` has `*.xlsx`). It holds
  working names of third-party characters and real people. The export's name guard keeps them out of generated
  files: never weaken it, never print sheet names to the console or into docs.
- Players see original parody names only (`displayName`), or `Hero h014` until art fills them in.

## Hard code rules

- **Server-authoritative.** The client only asks. Every remote validates type, range and ownership and is
  rate-limited (`Remotes.allow`). Never trust a number from the client.
- **One odds function.** Every roll and every odds display goes through `RollMath.currentOdds`, after the tier
  landing step (`Tiers.pickLanding` / `Tiers.landing`). Paid rolls are paid random items under Roblox policy: odds
  must be shown as percentages before spending, live, for every outcome.
- **A tier is a cap, not a pool.** A Roll lands on its own tier or a lower one (PACING v7 table), then rolls rarity
  with the landed tier's odds.
- **Numbers come from the sheet.** `src/shared/Config/Generated/*.luau` is written by `tools/export_balancing.py`;
  never edit it by hand. Hand-written `Config/*.luau` files are thin wrappers (colours, order, Roblox ids).
- Paid luck multiplies, earned luck adds (`LuckService`). Grade rerolls are never sold for Robux.
- `RollMath.luau`, `CardRules.luau`, `CardValue.luau` and `Util/OddsFormat.luau` stay require-free and pure so the
  plain `luau` CLI can test them.

## Commands (Git Bash; tools live in `~/.rokit/bin`)

```sh
stylua src tests                      # format (CI-less: the pre-push hook checks it)
selene src tests                      # lint
for f in tests/*.spec.luau; do luau "$f" || echo "FAIL $f"; done
rojo build default.project.json -o build.rbxl
rojo build dev.project.json -o dev.rbxl
rojo serve dev.project.json           # Studio sync, includes tests/studio dev commands
uv run --with openpyxl python tools/export_balancing.py "<sheet>.xlsx"   # re-export the balancing sheet
```

The pre-push hook (`.githooks/pre-push`, enabled with `scripts/setup-hooks.*`) runs all of the above except serve
and export. Don't skip it with `--no-verify` unless ana asks.

When the sheet changes on purpose, update the spot values in `tools/export_balancing.py` (`PRICE_SETS`) and in
`tests/Generated.spec.luau` together with the regenerated files.

## Studio

Studio dev commands (dev project only): `/money n`, `/weather Aurora|clear`, `/tier Gold`, `/slots n`, `/resetdata`.
Acceptance checks live in `tests/studio/README.md`. Run them in the separate test experience, never the live one.
