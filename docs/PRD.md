# Hero Card Game PRD and MVP

Nov 26, 2026 · ana (Johanes)

## Summary

An AFK roll-and-collect Roblox game for a global English-speaking audience. Players roll parody superhero cards, place them on their plot in a shared map to earn money while online or away, spend that money on better rolls and upgrades, and send their cards into auto-battles against villain stages for rare villain cards. Timed weather events boost luck and add mutations to fresh rolls.

The January build launches in the week of **10 to 16 January 2027**. That date is fixed because the team wants to ride the hype around the new superhero movie. The first-month goal is **1,000 peak CCU with healthy retention**. 20k CCU stays as a stretch goal.

The title is not decided yet. "Hero Card Game" is a working name.

Milestones, tasks and owners live in the Hero Card Game Tracker spreadsheet (`Hero_Card_Game_Tracker.xlsx`, kept with the private project files, not in this repo).

## Goals and success metrics

The launch succeeds if the game reaches 1,000 peak CCU within its first month and keeps players coming back. The retention and session numbers below are suggested starting targets, not researched benchmarks. Adjust them after the closed playtest.

| Metric | Target | When we check |
| --- | --- | --- |
| Peak CCU | 1,000 (stretch: 20,000) | Daily, first 30 days |
| Day-1 retention | 25% (suggested) | Day 2 onward |
| Day-7 retention | 8% (suggested) | Day 8 onward |
| Average session | 20 minutes (suggested) | Weekly |
| Robux revenue | Track only, no target yet | Weekly |
| Crash, data-loss or purchase bugs | Zero open at launch | Release candidate, Jan 9 |

Non-goals for January: trading, PvP, raids, relics and card fusion. These are planned updates, not launch features.

## Audience and positioning

The target is global, English-speaking Roblox players who already play roll, gacha and AFK games, the crowd behind Anime Dice- and Anime Card Clash-style hits. They want fast early progress, number-go-up moments, rare pulls they can show off, and progress while they are away.

- **Language:** English only at launch.
- **Hook:** a superhero parody theme that lands while the movie is in the news, plus rolls that can chain into 32x luck multipliers.
- **Session shape:** short active bursts (roll, upgrade, check weather) with long AFK stretches in between (income and auto-battle).
- **Age:** not set. Keep content suitable for Roblox's general audience.

## Core loop and systems

The loop is roll, place, earn, upgrade, roll again. Villain auto-battles, weather and rebirth feed back into it.

1. **Roll** a card. Roll power sets the highest tier; luck sets the rarity.
2. **Place** the card on a slot of your plot in the shared map.
3. **Earn** money every second from placed cards, including offline earnings when you rejoin.
4. **Upgrade:** buy a better roll tier in the shop, or spend on the upgrade tree.
5. **Fight:** stand on a villain stage and your cards auto-battle. Wins give money and a chance at a villain card.
6. **Rebirth** when money is high enough: money resets, while luck, money multiplier and plot slots go up.

### Cards

Every card has a tier, a rarity, three stats and an optional mutation.

| Attribute | Decided by | Notes |
| --- | --- | --- |
| Tier (Coal to Obsidian) | Roll power bought in the shop | A Coal roll gives Coal cards only. A higher roll can land on its own tier or lower. |
| Rarity (Common to Exotic) | Luck | In the character sheet each character has a fixed rarity per tier, and the whole roster moves up about one rarity every two tiers. Luck picks the rarity band, then a random character from that band. |
| Stats: Money, Attack, HP | Character, tier, rarity | Money feeds income; Attack and HP feed auto-battle. Base numbers come from the STATS sheet. |
| Mutation | Weather active at roll time | One per card. Only cards rolled during the weather get it. |
| Traits and Grades | Roll (later) | Change Money, Attack and HP. Not in the January build (see MVP scope). |

### Rolling

- **Luck** comes from the upgrade tree, rebirths, weather and gamepasses.
- **Chain luck:** a roll can trigger a chain that doubles a multiplier step by step: 2x, 4x, 8x, 16x, up to 32x. The multiplier applies to luck on that one roll.
- **Auto-roll** keeps rolling while AFK. Faster roll speed is an upgrade.
- **Odds** for every tier and rarity are shown in the roll UI, because rolls can be bought with Robux.
- **Backpack** has a size limit. Extra cards are sold for money; sell value is an upgrade.

### Plots, income and shop

- Shared map with one plot per player, so players can see each other's collections.
- Plot slots start small and grow with rebirths and gamepasses.
- The shop sells roll tiers, one tier after another, priced in money.

### Upgrade tree (January set)

Luck, chain luck, money multiplier, sell multiplier, roll speed, backpack size, walk speed, and HP/Attack for battles. Trait and grade upgrades come with that update.

### Weather

A server timer starts a weather every few minutes and announces it in-game. Each weather raises luck and gives a chance of its mutation on new rolls. January ships three weathers: a common income weather (Aurora-style), an uncommon combat weather (Eclipse-style) and a rare all-stats weather (Doomsday-style). Names follow the IP rules below.

### Auto-battle and villains

- Each villain stage is a zone on the map. Standing in it starts an auto-battle between your strongest cards and the stage's villain.
- Your cards fight through the villain's army first, then the villain. Clearing a stage unlocks the next one and gives money, plus a small chance at that villain's card.
- Villain cards are rare. In January they can be placed on a plot like heroes and earn extra money. Fusion and other uses come later.

### Rebirth

Resets money only. Each rebirth adds luck, a money multiplier and plot slots. The cost goes up each time; the curve lives in the economy sheet.

### Monetization

- **Gamepasses:** 2x money, extra luck, faster auto-roll, extra plot slots, bigger backpack.
- **Developer products:** roll packs and timed luck boosts.
- **Admin-abuse events:** weekly server-wide boosts before each update, to bring players back.

## MVP scope

The January build is the full AFK loop with auto-battle and three weathers, and nothing that needs a stable economy first. If time runs short, "If time allows" items move to update 1 without a team discussion.

| Area | Must ship in January | If time allows | After launch |
| --- | --- | --- | --- |
| Rolling | Tier cap, luck rarity, auto-roll, odds display, backpack and selling | Chain luck | Traits and grades |
| Plots and income | Shared map with plots, slots, passive income, offline earnings | Plot decorations | Plot visits and likes |
| Progression | Shop roll tiers, upgrade tree (January set), rebirth | Extra upgrade branches | Card fusion |
| Weather | Timer, announcements, 3 weathers with mutations | Sky and lighting effects per weather | 2 more weathers, Discord alert for the rare one |
| Combat | Auto-battle villain stages, villain card drops, villain cards earning money | Boss stage at the end | Raids, relics and gear, PvP |
| Monetization | 4 to 5 gamepasses, roll packs | Timed luck boosts | Limited-time event passes |
| Social | Leaderboards (money, rebirths) | Server announcements for rare pulls | In-game trading |
| Tech | Data save, server-side rolls and money, basic analytics | Admin panel for events | Anti-dupe checks for trading |

### MVP goals

1. A new player understands the loop and rolls their first upgrade within 5 minutes, with no tutorial text wall.
2. A player can reach a first rebirth in their first or second session.
3. Leaving and coming back always pays: offline earnings on rejoin, every time.
4. Zero data loss and zero failed purchases in the release candidate.
5. The game page, icon, thumbnails and odds are live on launch day.

## Launch content

The character sheet already sets up 8 tiers and a 67-character roster that is reused on every tier. That reuse is the biggest content saver we have: one portrait per character, with the tier shown by the card frame and material.

| Content | January | Source and notes |
| --- | --- | --- |
| Tiers | 8: Coal, Bronze, Silver, Gold, Platinum, Emerald, Diamond, Obsidian | Character sheet tabs. Confirmed: all 8, up to Obsidian. |
| Rarities in use | 9: Common, Uncommon, Rare, Epic, Legendary, Mythic, Celestial, Cosmic, Exotic | Divine, Transcendent, Eternal and Omniversal are kept for future tiers. |
| Rarity spread | Coal: Common to Mythic. Obsidian: Epic to Exotic | Each tier moves the roster up about one rarity every two tiers. |
| Hero roster | 30 to 35 at launch, the rest added weekly (suggested) | Sheet has 67 inspirations. Names and looks will be original parodies, drawn as 2D card portraits. |
| Card stats | Base stats for every character, tier and rarity | STATS sheet has 2 of 67 filled so far (Common Coal: 10 money, 7 attack, 100 HP; top Common: 15, 15, 200). A formula (base x tier multiplier x rarity multiplier) fills the rest faster than hand entry. |
| Villain stages | 5 stages, one villain card each | Inspired by five classic comic archetypes (a cosmic titan, a genocidal AI, a demon sorcerer, a world-devourer and a fascist super-soldier) as original parody versions. The inspiration is for internal design only: never ship the source names. Each stage has an army of minions to clear before the villain. |
| Weathers | 3 with mutations | From the five drafted on the board. |
| Gamepasses | 4 to 5 | See Monetization. |

## Capacity check

The plan fits only if the team works toward the top of its 10 to 20 hours a week, and development is the tightest part. These are rough sizes from the tracker, so treat them as a starting point, not a quote.

| | Hours of work before launch | Hours the team has (Nov 30 to Jan 9) |
| --- | --- | --- |
| Whole team | about 790 | 360 to 720 (6 people x 10 to 20 h x 6 weeks) |
| Development only | about 400 | 180 to 360 (Johanes, Binar, Andra), minus Johanes's PM time |

How the work figure was found: 150 points in the tracker before launch, counting 1 point as about 3 hours, 2 as a day, 3 as two days, 5 as a week and 8 as more than a week. The Christmas and New Year weeks will likely come in lower than the others.

### What to do about it

1. **Measure, then cut.** At the end of week 2 (Dec 13), compare points done with points planned. If the team is behind, apply the cuts below in order.
2. **Cut order if behind:**
    1. Custom analytics. Roblox's Creator Dashboard already shows retention and revenue.
    2. Version-control setup, developer products and the Discord weather alert.
    3. Weather sky effects (keep the mutation, drop the visuals).
    4. Launch roster down to 25 heroes.
    5. Auto-battle without animation: a power-versus-HP check with a progress bar.
3. **Protect at all costs:** data save, server-side rolls and money, the roll-place-earn-upgrade loop, gamepasses, and the game page. The game cannot launch without these.
4. **Split the work.** Johanes, Binar and Andra code, while Vinsen, Deo and David handle art and UI. Hand the tasks that need no code (game page, Discord, prices, teaser clips, the balance spreadsheet) to the art team in quiet weeks, so the developers stay on code.

## Post-launch roadmap

After launch the game ships a weekly update, each one opened by an admin-abuse event. Trading and PvP come only once the player count holds steady and players' inventories differ enough to trade.

| Phase | When | What ships |
| --- | --- | --- |
| Launch week | Jan 10 to 16 | Hotfixes, first admin abuse, watch retention |
| Weekly updates | Late January | More heroes weekly, two more weathers, traits and grades |
| Depth updates | February | Card fusion, relics and gear, villain raids |
| **Gate** | When met | Player count stable and inventories varied |
| Trading and PvP | After the gate | In-game trading, PvP with no wagers, second verse |

Dates after launch week are rough. Each update is planned in the Sunday review before it, based on retention and what players ask for in Discord.

## Risks and policy

The policy notes come from general knowledge of Roblox's rules, not a fresh check. Someone on the team should read the current Roblox Terms of Use and Community Standards before launch.

| Risk | Plan |
| --- | --- |
| Real-money trading | We build in-game trading only, after launch. The game, its Discord and the team's accounts should never organize, advertise or take a cut of off-platform sales. Roblox can act against the game and its owners for that, even if players start it themselves. Scarce villain cards still create demand inside the game. |
| IP and the movie hype | Original parody names and looks, as decided. The sheet's names are inspiration only. Each design should be clearly different, not a recolor. Keep studio and movie names out of the title, icon, thumbnails, tags and ads. Ride the hype with the theme, not the trademarks. |
| Real people in the roster | The sheet includes two real people (a political commentator and a streamer). Drop both, or for the streamer, use them only with their written OK. Political figures are a moderation risk on Roblox. |
| Paid rolls | Show the odds for every roll that can be bought with Robux, from day one. |
| Scope vs hours | See Capacity check. Decide on cuts on Dec 13, not in January. |
| Data loss at launch | Data save gets the earliest dev slot (week 2) and its own QA pass in week 4. |
| Discord alerts from the game | Discord blocks requests coming straight from Roblox servers. A rare-weather alert needs a relay service, so it is post-launch. |

## Team and working rhythm

Six people (Johanes, David, Binar, Deo, Vinsen, Andra), each covering about two of the six roles, at 10 to 20 hours a week. Johanes (ana) runs PM. Johanes, Binar and Andra are the main developers and also own balancing, power scaling and bug hunting. Vinsen, Deo and David cover art and UI. Everyone joins QA playthroughs. Because hours change week to week, the plan runs on a light weekly rhythm instead of fixed assignments.

| When | What | Time |
| --- | --- | --- |
| Monday | Planning: each person picks tasks for the week in the tracker and writes their name as owner | 30 min call |
| Daily | Discord check-in: done, next, blocked | 2 min each, async |
| Sunday | Review: playtest the build, mark tasks Done, move what slipped | 30 to 45 min |
| Each milestone | Go or no-go against its "done when" line | Part of Sunday review |

Ground rules:

- One person owns a task at a time. Anyone can pick up an unowned task.
- At most 3 tasks in progress per person.
- A task that is blocked for more than a day goes to ana in Discord.
- Big tasks (8 points) are split before anyone starts them.

## Open questions

- [ ] Holiday hours for each person (Dec 24 to Jan 1), entered on the Team tab of the tracker.
- [ ] Game title: to be discussed. It's needed for the game page, Discord and teasers by Dec 13.
- [ ] Parody names and looks for the 5 villains and their armies.
