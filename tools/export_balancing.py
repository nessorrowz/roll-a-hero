#!/usr/bin/env python3
"""Export the balancing spreadsheet into the Luau config the game reads.

Usage:
    uv run --with openpyxl python tools/export_balancing.py "path/to/Game_Character Balancing.xlsx"

One run writes one generated module per sheet tab into src/shared/Config/Generated/:

    Characters.luau  STATS                      ids, roles, per-tier rarity + Money/Attack/HP
    RollShop.luau    ROLL SHOP (+ STATS)        tiers, odds, base weights, pacing model, sellSeconds
    Rebirth.luau     REBIRTH                    costs, slot unlocks, boosts, offline rules
    Weather.luau     WEATHER & MUTATION, EXCLUSIVE DOOMSDAY
    Grades.luau      GRADES                     weights, income multipliers, reroll odds, supply, sources
    Upgrades.luau    CARD UPGRADES              formula constants, tier factors, cost table
    SkillTree.luau   SKILL TREE                 levels, effect per level, price of every level
    Raids.luau       RAID ENEMYS STATS, RAID DROPS, EXCLUSIVE DOOMSDAY (raid tables)
    Relics.luau      RAID DROPS relic table (+ EXCLUSIVE DOOMSDAY relics, cross-checked)
    Potions.luau     RAID DROPS potion tables
    Villains.luau    VILLAIN CARDS (+ the LIMITED card)

Re-run it every time the sheet changes. Never hand-edit the generated files. The hand-written config modules
(Tiers, Rebirths, Weather, Grades, Economy) are thin wrappers over these tables.

Rules the script enforces:
  - Tables are found by their HEADER TEXT, never by fixed cells, and read down to the first blank row. A missing
    or renamed header stops the export with an error naming the tab and the missing header.
  - Text cells ('x1.0', '2.9 s', 'Free', '+25%', '28 min', '1 + G', '0.3% / 0.8%', '1.8 h', '2.08K') go through
    strict parsers; anything they cannot read stops the export with the cell reference.
  - Working names never leave the sheet. They include real people. Characters get opaque ids (h001...) and the
    villain / LIMITED cards get v001... / l001... through hash maps (tools/character_ids.json,
    tools/card_ids.json) that store a SHA-256 of the normalised name, never the name. Ids are never reused. Any
    id that was in the previous export but is gone now is printed as a WARNING (saved cards would break).
  - Console output is redacted (no names), and after writing, every generated file is scanned for every
    working name (with and without '*', case-insensitive). A hit restores the previous files and exits 1.
  - Spot checks (prices, interval, rebirth 15, grade D, Tower 5 boss, Luck Power level 20) must pass, else
    nothing is written.

STATS locale repair: an old copy of the sheet was typed with a European locale, so "2.160" became the number
2.16 and "1.584.000" stayed as text. Every stat is a whole number, so a fractional value is read as thousands
(x1000) and dotted text has its dots removed. "21.000" became the whole number 21.0, so a second pass uses
the fact that stats always grow tier over tier: a whole number smaller than the previous tier's value is read
as thousands. EVERY changed cell is printed by sheet/cell reference. The export then fails if any stat does
not strictly grow across tiers.
"""

import re
import shutil
import subprocess
import sys
import traceback
from pathlib import Path

from openpyxl.utils import get_column_letter

sys.path.insert(0, str(Path(__file__).resolve().parent))
import balancing_lib as L  # noqa: E402
from balancing_lib import ExportError, say  # noqa: E402

ROOT = Path(__file__).resolve().parent.parent
GEN = ROOT / "src/shared/Config/Generated"
CHAR_IDS = ROOT / "tools/character_ids.json"
CARD_IDS = ROOT / "tools/card_ids.json"
ECONOMY = ROOT / "src/shared/Config/Economy.luau"

# Known price sets for the spot checks: the sheet as it was, the +7% prices decided on Dec 5, and PACING v7
# (Dec 20: 3 starting slots growing to 12, lower-tier drops, prices re-fitted per stage).
PRICE_SETS = {
    "original": {"Bronze": 244_000, "Obsidian": 34_400_000_000, "rebirth15": 114_000_000_000, "slot15": 10,
                 "luck20": 13_100_000_000},
    "+7%": {"Bronze": 261_000, "Obsidian": 36_800_000_000, "rebirth15": 122_000_000_000, "slot15": 10,
            "luck20": 13_100_000_000},
    "v7": {"Bronze": 250_000, "Obsidian": 35_200_000_000, "rebirth15": 232_000_000_000, "slot15": 12,
           "luck20": 24_900_000_000},
}  # fmt: skip

NOTES = []  # sheet inconsistencies found while exporting (printed at the end, never fatal)


def note(text):
    NOTES.append(text)


def close(a, b, rel=0.006, abs_=1e-9):
    return abs(a - b) <= max(abs_, rel * max(abs(a), abs(b)))


# ==================================================================================================
# STATS -> Characters
# ==================================================================================================


def read_stats(wb, tiers):
    ws = wb["STATS"]
    # rarity colour legend: the row holding 'Common', 'Uncommon', ... read rightwards from 'Common'
    common = L.find_cell(ws, "Common")
    legend, rarity_order = {}, []
    c = common.column
    while not L.is_blank(ws.cell(common.row, c).value):
        cell = ws.cell(common.row, c)
        legend[cell.fill.fgColor.rgb] = str(cell.value).strip()
        rarity_order.append(str(cell.value).strip())
        c += 1

    # tier group columns: the row naming every tier; each group is MONEY / ATTACK / HP
    tier_row = None
    for r in range(1, 40):
        texts = {L.norm(ws.cell(r, cc).value): cc for cc in range(1, ws.max_column + 1)}
        if all(t.lower() in texts for t in tiers):
            tier_row = r
            tier_col = {t: texts[t.lower()] for t in tiers}
            break
    if tier_row is None:
        raise ExportError("STATS: no row names every ROLL SHOP tier (tier group headers missing)")
    head = L.find_cell(ws, "CHARACTER ROLES")
    stats_head = L.find_cell(ws, "STATS")
    if head.row != stats_head.row:
        raise ExportError("STATS: 'CHARACTER ROLES' and 'STATS' headers are not on the same row")
    role_col, name_col, header_row = head.column, stats_head.column, head.row
    for t, c0 in tier_col.items():
        got = [L.norm(ws.cell(header_row, c0 + i).value) for i in range(3)]
        if got != ["money", "attack", "hp"]:
            raise ExportError(f"STATS: tier {t} group at {get_column_letter(c0)}{header_row} is not MONEY/ATTACK/HP")

    first = header_row + 1
    while L.is_blank(ws.cell(first, name_col).value):
        first += 1
        if first > header_row + 3:
            raise ExportError("STATS: no character rows under the header")
    rows = []
    r = first
    while not L.is_blank(ws.cell(r, name_col).value):
        rows.append(r)
        r += 1
    names = [str(ws.cell(r, name_col).value).strip() for r in rows]
    return ws, legend, rarity_order, tier_col, role_col, name_col, rows, names


def clean_stat(ws, row, col, fixes):
    where = f"STATS!{get_column_letter(col)}{row}"
    v = ws.cell(row, col).value
    if v is None:
        raise ExportError(f"{where}: empty stat cell (every character needs Money/Attack/HP in every tier)")
    if isinstance(v, str):
        s = v.strip()
        if re.fullmatch(r"\d{1,3}(\.\d{3})+", s):
            fixed = int(s.replace(".", ""))
            fixes.append(f"{where}: text {s!r} -> {fixed}")
            return fixed
        raise ExportError(f"{where}: unreadable stat {v!r}")
    if isinstance(v, bool):
        raise ExportError(f"{where}: unreadable stat {v!r}")
    if float(v).is_integer():
        return int(v)
    fixed = int(round(v * 1000))
    fixes.append(f"{where}: {v} -> {fixed} (fractional, read as thousands)")
    return fixed


def export_characters(wb, tiers, tier_rarities, ids):
    ws, legend, rarity_order, tier_col, role_col, name_col, rows, names = read_stats(wb, tiers)
    fixes, warnings, chars = [], [], []
    for row in rows:
        role = str(ws.cell(row, role_col).value or "").strip()
        if not role:
            raise ExportError(f"STATS!{get_column_letter(role_col)}{row}: empty role")
        raw_name = str(ws.cell(row, name_col).value).strip()
        stats = {}
        for t in tiers:
            c0 = tier_col[t]
            money_cell = ws.cell(row, c0)
            rarity = legend.get(money_cell.fill.fgColor.rgb)
            if rarity is None:
                warnings.append(f"STATS!{money_cell.coordinate}: fill colour matches no rarity in the legend")
            elif rarity not in tier_rarities[t]:
                warnings.append(f"STATS!{money_cell.coordinate}: rarity {rarity} is not rolled by the {t} tier")
            stats[t] = {
                "rarity": rarity,
                "money": clean_stat(ws, row, c0, fixes),
                "attack": clean_stat(ws, row, c0 + 1, fixes),
                "hp": clean_stat(ws, row, c0 + 2, fixes),
            }
        # Second pass: "21.000" may have become the whole number 21.0. Stats always grow tier over tier, so a
        # whole number smaller than the previous tier's value is a mangled thousands value.
        for k, stat in enumerate(("money", "attack", "hp")):
            prev = None
            for t in tiers:
                col = tier_col[t] + k
                raw = ws.cell(row, col).value
                value = stats[t][stat]
                whole = isinstance(raw, (int, float)) and float(raw).is_integer()
                if prev is not None and whole and value < prev:
                    value *= 1000
                    stats[t][stat] = value
                    fixes.append(f"STATS!{get_column_letter(col)}{row}: {raw} -> {value} (tier-growth pass)")
                if prev is not None and value <= prev:
                    warnings.append(
                        f"STATS!{get_column_letter(col)}{row}: {stat} {value} does not grow from the previous tier"
                        f" ({prev})"
                    )
                prev = value
        cid = ids.get(raw_name, "h", f"STATS row {row}")
        chars.append({"id": cid, "row": row, "role": role, "flag": raw_name.count("*"), "tiers": stats})

    for t in tiers:
        for rarity in tier_rarities[t]:
            if not any(c["tiers"][t]["rarity"] == rarity for c in chars):
                warnings.append(f"STATS: tier {t} has no {rarity} character (a roll could land on an empty pool)")
    if warnings:
        raise ExportError("STATS checks failed:\n  " + "\n  ".join(warnings))
    return chars, names, fixes, rarity_order


def characters_luau(chars, tiers):
    lines = [
        "--!strict",
        "-- GENERATED by tools/export_balancing.py from the balancing sheet (STATS tab).",
        "-- Do not edit by hand: change the sheet and re-run the script.",
        "--",
        "-- No sheet (working) names are exported: they are inspiration only and must never reach players.",
        "-- Players see displayName, which art/design fills with original parody names (the id until then).",
        "-- `flag` = number of * after the sheet name (meaning still to be confirmed by the team).",
        "",
        "export type TierStats = { rarity: string, money: number, attack: number, hp: number }",
        "export type Character = {",
        "\tid: string,",
        "\tdisplayName: string?,",
        "\trole: string,",
        "\tflag: number,",
        "\ttiers: { [string]: TierStats },",
        "}",
        "",
        "local Characters: { Character } = {",
    ]
    for c in chars:
        lines.append("\t{")
        lines.append(f'\t\tid = "{c["id"]}",')
        lines.append("\t\tdisplayName = nil, -- TODO parody name")
        lines.append(f'\t\trole = "{c["role"]}",')
        lines.append(f"\t\tflag = {c['flag']},")
        lines.append("\t\ttiers = {")
        for t in tiers:
            s = c["tiers"][t]
            lines.append(
                f'\t\t\t{t} = {{ rarity = "{s["rarity"]}", money = {s["money"]}, '
                f"attack = {s['attack']}, hp = {s['hp']} }},"
            )
        lines.append("\t\t},")
        lines.append("\t},")
    lines += ["}", "", "return Characters", ""]
    return "\n".join(lines)


# ==================================================================================================
# ROLL SHOP -> RollShop (+ sellSeconds from STATS)
# ==================================================================================================


def buy_at_hours(shop, r):
    """Hours played when a typical player buys this Roll ('-' for the free tier). Sheets before PACING v7 have no
    such column (they had 'Price in minutes of previous-tier income' instead): nil then."""
    if L.norm("Typical player buys it at (hours played)") not in shop.cols:
        return None
    v, where = shop.cell(r, "Typical player buys it at (hours played)")
    secs = L.duration(v, where, dash=True)
    return None if secs is None else round(secs / 3600, 2)


def read_tier_landing(wb, ids):
    """PACING v7: which tier a pulled card comes from, per Roll. Row = the Roll's tier, columns = landing tiers.
    Returns {rollTier: {landTier: p}} with p summing to 1, or None for a sheet without the tab (own tier only)."""
    tab = next((n for n in wb.sheetnames if n.upper().startswith("PACING V")), None)
    if tab is None:
        note("no PACING tab: every Roll lands on its own tier only")
        return None, None
    ws = wb[tab]
    t = L.find_table(ws, ["Roll"] + ids, after="TIER LANDING CHANCE PER ROLL")
    out = {}
    for r in t.rows:
        name, where = t.cell(r, "Roll")
        m = re.fullmatch(r"(\w+) Roll", str(name).strip())
        if not m or m.group(1) not in ids:
            raise ExportError(f"{where}: expected '<Tier> Roll', got {name!r}")
        roll = m.group(1)
        k = ids.index(roll)
        row = {}
        for j, land in enumerate(ids):
            v, w = t.cell(r, land)
            if j > k:
                if not L.is_blank(v):
                    raise ExportError(f"{w}: a {roll} Roll cannot land on the higher tier {land}")
                continue
            p = L.number(v, w)
            if not 0 < p < 1 + 1e-9:
                raise ExportError(f"{w}: landing chance {p} is not in (0, 1]")
            row[land] = p
        total = sum(row.values())
        if abs(total - 1) > 0.002:
            raise ExportError(f"{tab} row {r}: {roll} Roll landing chances add up to {total:.4f}, not 1")
        if max(row, key=row.get) != roll:
            note(f"{tab} row {r}: the {roll} Roll is not most likely to land on its own tier")
        out[roll] = {land: p / total for land, p in row.items()}
    if set(out) != set(ids):
        raise ExportError(f"{tab}: tier landing rows {sorted(out)} != tiers {sorted(ids)}")
    return out, tab


def read_roll_shop(wb):
    ws = wb["ROLL SHOP"]
    shop = L.find_table(
        ws,
        ["Roll", "Luck power", "Shop price (coins)", "Roll interval at that stage", "Rolls per hour"],
    )
    tiers = []
    for r in shop.rows:
        name, where = shop.cell(r, "Roll")
        m = re.fullmatch(r"(\w+) Roll", str(name).strip())
        if not m:
            raise ExportError(f"{where}: expected '<Tier> Roll', got {name!r}")
        tiers.append(
            {
                "id": m.group(1),
                "order": len(tiers) + 1,
                "luckPower": L.multiplier(*shop.cell(r, "Luck power")),
                "price": L.price(*shop.cell(r, "Shop price (coins)")),
                "rollInterval": L.duration(*shop.cell(r, "Roll interval at that stage")),
                "rollsPerHour": L.number(*shop.cell(r, "Rolls per hour")),
                "buyAtHours": buy_at_hours(shop, r),
                "firstTopTime": L.duration(*shop.cell(r, "First top-rarity card")),
                "fiveTopTime": L.duration(*shop.cell(r, "5 top-rarity cards")),
                "_row": r,
            }
        )
    ids = [t["id"] for t in tiers]

    odds = L.find_table(ws, ["Roll", "Rarity 1", "Rarity 2", "Rarity 3", "Rarity 4", "Rarity 5", "Rarity 6 (top)"])
    rarity_heads = ["Rarity 1", "Rarity 2", "Rarity 3", "Rarity 4", "Rarity 5", "Rarity 6 (top)"]
    assumed_col = None
    for c, text in odds.headers():
        if L.norm(text).startswith("assumed luck"):
            assumed_col = c
    odds_rows = {}
    for r in odds.rows:
        tid = str(odds.value(r, "Roll")).strip()
        if tid not in ids:
            raise ExportError(f"{odds.ref(r, 'Roll')}: tier {tid!r} is not in the ROLL SHOP tier table")
        rarities, pct = [], []
        for h in rarity_heads:
            v, where = odds.cell(r, h)
            m = re.fullmatch(r"([A-Za-z]+)\s+(\d+(?:\.\d+)?)\s*%", str(v).strip()) if isinstance(v, str) else None
            if not m:
                raise ExportError(f"{where}: expected '<Rarity> 12.3%', got {v!r}")
            rarities.append(m.group(1))
            pct.append(L.tidy(m.group(2)))
        assumed = None
        if assumed_col:
            assumed = L.number(ws.cell(r, assumed_col).value, f"ROLL SHOP!{get_column_letter(assumed_col)}{r}")
        odds_rows[tid] = (rarities, pct, assumed, r)
    if set(odds_rows) != set(ids):
        raise ExportError(f"ROLL SHOP odds table tiers {sorted(odds_rows)} != tier table {sorted(ids)}")

    pace = L.find_table(
        ws,
        ["Tier stage", "Target hours", "Cumulative hours", "Avg slots", "Card money/s", "Grade baseline"]
        + ["Card lvl at end", "Money skill x rebirth", "Income/s", "Stage budget (coins)"],
    )
    pacing = []
    for r in pace.rows:
        tid = str(pace.value(r, "Tier stage")).strip()
        if tid not in ids:
            raise ExportError(f"{pace.ref(r, 'Tier stage')}: unknown tier {tid!r}")
        pacing.append(
            {
                "tier": tid,
                "targetHours": L.number(*pace.cell(r, "Target hours")),
                "cumulativeHours": L.number(*pace.cell(r, "Cumulative hours")),
                "avgSlots": L.number(*pace.cell(r, "Avg slots")),
                "cardMoney": L.number(*pace.cell(r, "Card money/s")),
                "gradeBaseline": L.multiplier(*pace.cell(r, "Grade baseline")),
                "cardLevelAtEnd": L.number(*pace.cell(r, "Card lvl at end")),
                "moneySkillRebirth": L.multiplier(*pace.cell(r, "Money skill x rebirth")),
                "incomePerSecond": L.number(*pace.cell(r, "Income/s")),
                "stageBudget": L.number(*pace.cell(r, "Stage budget (coins)")),
            }
        )
    if [p["tier"] for p in pacing] != ids:
        raise ExportError("ROLL SHOP pacing model tiers are not the tier table's tiers in the same order")

    rule = L.find_cell(ws, "Luck = ")
    where = f"ROLL SHOP!{rule.coordinate}"
    exponent = L.tidy(
        L.search(r"Luck\^\((\d+(?:\.\d+)?)\s*x\s*rank\)", rule.value, where, "the luck exponent").group(1)
    )
    split_cell = L.find_cell(ws, "Each stage budget is split")
    where = f"ROLL SHOP!{split_cell.coordinate}"
    split = {}
    for key, label in (("roll", "roll purchase"), ("rebirths", "rebirths"), ("upgrades", "card upgrades")):
        split[key] = L.percent(L.search(rf"(\d+%) {label}", split_cell.value, where, label).group(1), where)
    split["skills"] = L.percent(L.search(r"(\d+%) skill tree", split_cell.value, where, "skill tree").group(1), where)
    if not close(sum(split.values()), 1):
        note(f"{where}: the stage budget split does not add up to 100%")
    return tiers, odds_rows, pacing, exponent, split, assumed_col is not None


def avg_card_money(chars, tier_id, rarities, pct):
    """Odds-weighted average money of one roll from a tier: sum over the tier's rarities of
    p(rarity) x mean money of that tier's cards of that rarity (p = sheet odds / 100, as in SELL_PRICE_REPORT)."""
    total = 0.0
    for rarity, p in zip(rarities, pct):
        money = [c["tiers"][tier_id]["money"] for c in chars if c["tiers"][tier_id]["rarity"] == rarity]
        total += p / 100 * (sum(money) / len(money))
    return total


def sell_seconds(share, stage_income, roll_interval, avg_money):
    """sellSeconds = s / (1 - s) x stageIncome x rollInterval / avgCardMoney (SELL_PRICE_REPORT)."""
    return share / (1 - share) * stage_income * roll_interval / avg_money


def read_sell_share():
    text = ECONOMY.read_text(encoding="utf-8") if ECONOMY.exists() else ""
    m = re.search(r"^local SELL_INCOME_SHARE = (\d+(?:\.\d+)?)\b", text, re.M)
    if not m:
        raise ExportError(f"{ECONOMY.relative_to(ROOT)}: 'local SELL_INCOME_SHARE = <number>' not found")
    return float(m.group(1))


def build_roll_shop(tiers, odds_rows, pacing, exponent, split, has_assumed, chars, share):
    out_tiers = []
    pace_by = {p["tier"]: p for p in pacing}
    for t in tiers:
        rarities, pct, assumed, _ = odds_rows[t["id"]]
        if abs(sum(pct) - 100) > 0.005:
            note(f"ROLL SHOP row {odds_rows[t['id']][3]}: {t['id']} odds add up to {sum(pct):.2f}%, not 100%")
        if has_assumed:
            w = [p / assumed ** (exponent * rank) for rank, p in enumerate(pct)]
            s = sum(w)
            base = [float(f"{x / s * 100:.4g}") for x in w]
        else:
            base = list(pct)
        avg = avg_card_money(chars, t["id"], rarities, pct)
        secs = sell_seconds(share, pace_by[t["id"]]["incomePerSecond"], t["rollInterval"], avg)
        record = {k: v for k, v in t.items() if not k.startswith("_")}
        record.update(
            {
                "rarities": rarities,
                "odds": pct,
                "assumedLuck": assumed,
                "baseWeights": base,
                "avgCardMoney": round(avg, 2),
                "sellSeconds": round(secs, 1),
            }
        )
        out_tiers.append(record)
    return {
        "luckExponent": exponent,
        "baseWeightsSource": "back-solved from Assumed luck" if has_assumed else "sheet odds (no Assumed luck column)",
        "sellIncomeShare": share,
        "budgetSplit": split,
        "tiers": out_tiers,
        "pacing": pacing,
    }


ROLL_SHOP_TYPES = """
export type Tier = {
	id: string,
	order: number,
	luckPower: number,
	price: number, -- coins; 0 = free
	rollInterval: number, -- seconds: the AVERAGE interval at this stage (feeds sellSeconds, not the roll loop)
	rollsPerHour: number,
	buyAtHours: number?, -- hours played when a typical player buys this Roll (nil: free tier, or an old sheet)
	firstTopTime: number, -- seconds to the first top-rarity card
	fiveTopTime: number, -- seconds to five top-rarity cards
	rarities: { string }, -- 6 entries, per-tier rank 0..5
	odds: { number }, -- percent, at the stage's average luck (the sheet's odds table)
	assumedLuck: number?, -- the luck those odds were computed at, when the sheet gives it
	baseWeights: { number }, -- percent at Luck = 1 (back-solved from assumedLuck, else = odds)
	avgCardMoney: number, -- odds-weighted average money/s of one roll from this tier
	sellSeconds: number, -- sell price = card income x this (Economy.sellPrice)
}

export type Stage = {
	tier: string,
	targetHours: number,
	cumulativeHours: number,
	avgSlots: number,
	cardMoney: number,
	gradeBaseline: number,
	cardLevelAtEnd: number,
	moneySkillRebirth: number,
	incomePerSecond: number,
	stageBudget: number,
}

export type RollShop = {
	luckExponent: number, -- weight x Luck^(luckExponent x rank)
	baseWeightsSource: string,
	sellIncomeShare: number, -- the Economy.sellIncomeShare sellSeconds was computed with
	budgetSplit: { roll: number, rebirths: number, upgrades: number, skills: number },
	tierLandingSource: string, -- the PACING tab the landing table came from
	-- tierLanding[rollTier][landTier] = chance a card pulled with a rollTier Roll comes from landTier. Only the
	-- roll tier and the tiers below it appear; each row sums to 1. Rarity is then rolled with landTier's odds.
	tierLanding: { [string]: { [string]: number } },
	tiers: { Tier },
	pacing: { Stage },
}
"""


# ==================================================================================================
# REBIRTH -> Rebirth
# ==================================================================================================


def export_rebirth(wb, tier_ids):
    ws = wb["REBIRTH"]
    t = L.find_table(
        ws, ["Rebirth", "Unlocks", "Reached during", "Money cost", "Money boost after it", "Luck boost after it"]
    )
    costs, slots, during, money, luck = [], {}, [], [], []
    for i, r in enumerate(t.rows, start=1):
        n = L.integer(*t.cell(r, "Rebirth"))
        if n != i:
            raise ExportError(f"{t.ref(r, 'Rebirth')}: expected rebirth {i}, got {n}")
        costs.append(L.number(*t.cell(r, "Money cost")))
        s = L.slot(*t.cell(r, "Unlocks"))
        if s is not None:
            slots[n] = s
        stage = str(t.value(r, "Reached during")).strip()
        if stage not in tier_ids:
            raise ExportError(f"{t.ref(r, 'Reached during')}: unknown tier {stage!r}")
        during.append(stage)
        money.append(L.number(*t.cell(r, "Money boost after it")))
        luck.append(L.number(*t.cell(r, "Luck boost after it")))
    # boosts must be linear (the game stores one per-rebirth step)
    money_step = L.tidy(str(round(money[0] - 1, 6)))
    luck_step = luck[0]
    for i, (m, lk) in enumerate(zip(money, luck), start=1):
        if not close(m, 1 + money_step * i) or not close(lk, luck_step * i):
            raise ExportError(
                f"REBIRTH row {t.rows[i - 1]}: boosts are not linear (+{money_step} money, +{luck_step} luck)"
            )
    for a, b in zip(costs, costs[1:]):
        if b <= a:
            note("REBIRTH: rebirth costs do not strictly increase")
    unlock_values = list(slots.values())
    if unlock_values != sorted(unlock_values) or len(set(unlock_values)) != len(unlock_values):
        raise ExportError("REBIRTH: slot unlocks are not increasing")
    base_slots = min(unlock_values) - 1

    afk = L.find_table(ws, ["Mode", "Money", "Rolls", "Raids", "Weather / potions"])
    modes = {}
    for r in afk.rows:
        label = str(afk.value(r, "Mode")).strip()
        money_v, where = afk.cell(r, "Money")
        if label.lower().startswith("online"):
            key, rate, cap = "online", L.percent(money_v, where), None
        elif label.lower().startswith("fully offline"):
            key = "offline"
            rate = L.percent(L.search(r"^(\d+%)", str(money_v), where, "offline money %").group(1), where)
            capm = L.search(r"\(max (\d+(?:\.\d+)? h)\)", label, afk.ref(r, "Mode"), "offline cap '(max N h)'")
            cap = L.duration(capm.group(1), afk.ref(r, "Mode"))
        else:
            raise ExportError(f"{afk.ref(r, 'Mode')}: unknown mode {label!r}")

        def yes(header, r=r):
            v, w = afk.cell(r, header)
            if str(v).strip() not in ("Yes", "No"):
                raise ExportError(f"{w}: expected Yes/No, got {v!r}")
            return str(v).strip() == "Yes"

        modes[key] = {
            "moneyRate": rate,
            "capSeconds": cap,
            "rolls": yes("Rolls"),
            "raids": yes("Raids"),
            "weatherAndPotions": yes("Weather / potions"),
        }
    if set(modes) != {"online", "offline"}:
        raise ExportError("REBIRTH: AFK AND OFFLINE INCOME table needs an Online and a Fully offline row")
    # the rules note moved from its own cell into the intro line in PACING v7, so search by content
    hits = [c for row in ws.iter_rows() for c in row if isinstance(c.value, str) and "Max rebirth at launch" in c.value]
    if len(hits) != 1:
        raise ExportError(f"REBIRTH: expected one note with 'Max rebirth at launch', found {len(hits)}")
    rules = hits[0]
    where = f"REBIRTH!{rules.coordinate}"
    m = re.search(r"start with (\d+) base slots", rules.value)
    if m and int(m.group(1)) != base_slots:
        raise ExportError(f"{where}: says {m.group(1)} base slots, but the first unlock implies {base_slots}")
    max_rebirth = int(L.search(r"Max rebirth at launch: (\d+)", rules.value, where, "max rebirth").group(1))
    if max_rebirth != len(costs):
        note(f"{where}: says max rebirth {max_rebirth} but the table has {len(costs)} rows")
    return {
        "max": len(costs),
        "moneyPerRebirth": money_step,
        "luckPerRebirth": luck_step,
        "baseSlots": base_slots,
        "costs": costs,
        "slotUnlocks": slots,
        "reachedDuring": during,
        "moneyMultiplier": money,
        "luckBonus": luck,
        "online": modes["online"],
        "offline": modes["offline"],
    }


REBIRTH_TYPES = """
export type Mode = {
	moneyRate: number, -- share of base income earned in this mode
	capSeconds: number?, -- max seconds counted (offline only)
	rolls: boolean,
	raids: boolean,
	weatherAndPotions: boolean,
}

export type Rebirth = {
	max: number,
	moneyPerRebirth: number, -- additive, stacking
	luckPerRebirth: number, -- additive luck bonus, stacking
	baseSlots: number, -- plot slots before any rebirth
	costs: { number }, -- costs[n] = coins to perform rebirth n
	slotUnlocks: { [number]: number }, -- rebirth n -> plot slot it unlocks
	reachedDuring: { string }, -- tier stage the sheet expects rebirth n in
	moneyMultiplier: { number }, -- after rebirth n
	luckBonus: { number }, -- after rebirth n
	online: Mode,
	offline: Mode,
}
"""


# ==================================================================================================
# WEATHER & MUTATION + EXCLUSIVE DOOMSDAY -> Weather
# ==================================================================================================

WORD_NUMBERS = {"one": 1, "two": 2, "three": 3, "four": 4, "six": 6, "eight": 8, "ten": 10, "twelve": 12}


def export_weather(wb):
    ws = wb["WEATHER & MUTATION"]
    t = L.find_table(
        ws,
        ["Weather", "Rarity", "Per day", "Duration", "Time/Day", "Luck", "Base Money", "Mutation Effect"]
        + ["Mutation Chance (lowest rarity)"],
    )
    weathers = []
    for r in t.rows:
        name = str(t.value(r, "Weather")).strip()
        per_day = L.number(*t.cell(r, "Per day"))
        dur = L.duration(*t.cell(r, "Duration"))
        per_day_time = L.duration(*t.cell(r, "Time/Day"))
        if not close(per_day * dur, per_day_time):
            note(f"{t.ref(r, 'Time/Day')}: Time/Day != Per day x Duration")
        weathers.append(
            {
                "id": L.camel(name),
                "name": name,
                "rarity": str(t.value(r, "Rarity")).strip(),
                "perDay": per_day,
                "duration": dur,
                "luck": L.percent(*t.cell(r, "Luck")),
                "baseMoney": L.percent(*t.cell(r, "Base Money"), dash=True) or 0,
                "mutation": L.mutation_effect(*t.cell(r, "Mutation Effect")),
                "mutationChance": L.fraction(*t.cell(r, "Mutation Chance (lowest rarity)")),
            }
        )
        raw = str(t.value(r, "Mutation Effect"))
        if re.search(r"(ATK|HP|Money)\s+\d", raw):
            note(f"{t.ref(r, 'Mutation Effect')}: multiplier written without 'x' ({raw.strip()!r})")

    rank_cell = L.find_cell(ws, "Mutation chance multiplier")
    rank_mult = []
    c = rank_cell.column + 1
    while not L.is_blank(ws.cell(rank_cell.row, c).value):
        rank_mult.append(
            L.multiplier(ws.cell(rank_cell.row, c).value, f"{ws.title}!{get_column_letter(c)}{rank_cell.row}")
        )
        c += 1
    if len(rank_mult) != 6:
        raise ExportError(f"{ws.title}!{rank_cell.coordinate}: expected 6 rank multipliers, got {len(rank_mult)}")

    sched = L.find_cell(ws, "Split the day into")
    where = f"{ws.title}!{sched.coordinate}"
    m = L.search(r"into (\w+) (\d+)-hour slots", sched.value, where, "'into N M-hour slots'")
    word = m.group(1).lower()
    slots_per_day = int(word) if word.isdigit() else WORD_NUMBERS.get(word)
    if slots_per_day is None:
        raise ExportError(f"{where}: unknown number word {m.group(1)!r}")
    slot_hours = int(m.group(2))
    counts = L.search(r"\(([^)]*)\)", sched.value, where, "the per-weather counts")
    for part in counts.group(1).split(","):
        pm = re.fullmatch(r"\s*(\d+) ([A-Za-z ]+?)\s*", part)
        if not pm:
            raise ExportError(f"{where}: unreadable schedule count {part!r}")
        match = [w for w in weathers if w["name"].lower() == pm.group(2).lower()]
        if not match or match[0]["perDay"] != int(pm.group(1)):
            note(f"{where}: schedule says {part.strip()!r}, the weather table disagrees")
    dsched = L.find_cell(ws, "Doomsday: one random")
    where = f"{ws.title}!{dsched.coordinate}"
    warning = int(L.search(r"(\d+)-minute countdown", dsched.value, where, "the countdown length").group(1)) * 60

    # EXCLUSIVE DOOMSDAY weather facts, cross-checked against the weather table
    ex = wb["EXCLUSIVE DOOMSDAY"]
    kv = L.find_table(ex, ["Item", "Value"], after="DOOMSDAY WEATHER")
    facts = {L.norm(kv.value(r, "Item")): kv.cell(r, "Value") for r in kv.rows}
    for key in ("frequency", "luck while active", "mutation", "mutation chance"):
        if key not in facts:
            raise ExportError(f"EXCLUSIVE DOOMSDAY weather table: row {key!r} missing")
    v, where = facts["frequency"]
    fm = L.search(r"(\d+) times per day, (\d+) minutes each", v, where, "'N times per day, M minutes each'")
    v, where = facts["mutation"]
    mm = L.search(r"^([A-Za-z]+):\s*(.+)$", v, where, "'NAME: effects'")
    doomed_name, doomed_effect = mm.group(1), L.mutation_effect(mm.group(2), where)
    v, where = facts["mutation chance"]
    cm = L.search(r"([\d.]+%) on the lowest rarity.*?([\d.]+%) on the top rarity", v, where, "lowest/top chances")
    doomsday = {
        "perDay": int(fm.group(1)),
        "duration": int(fm.group(2)) * 60,
        "luck": L.percent(*facts["luck while active"]),
        "mutationName": doomed_name,
        "mutation": doomed_effect,
        "chanceLowest": L.percent(cm.group(1), where),
        "chanceTop": L.percent(cm.group(2), where),
    }
    dw = [w for w in weathers if w["id"] == "Doomsday"]
    if not dw:
        raise ExportError("WEATHER & MUTATION: no Doomsday row")
    dw = dw[0]
    for key, mine in (("perDay", dw["perDay"]), ("duration", dw["duration"]), ("luck", dw["luck"])):
        if not close(doomsday[key], mine):
            note(f"EXCLUSIVE DOOMSDAY {key} {doomsday[key]} != WEATHER & MUTATION {mine}")
    if doomsday["mutation"] != dw["mutation"]:
        note("EXCLUSIVE DOOMSDAY mutation effect != WEATHER & MUTATION Doomsday effect")
    if not close(doomsday["chanceLowest"], dw["mutationChance"]) or not close(
        doomsday["chanceTop"], dw["mutationChance"] * rank_mult[-1]
    ):
        note("EXCLUSIVE DOOMSDAY mutation chances disagree with WEATHER & MUTATION chance x rank multiplier")
    return {
        "weathers": weathers,
        "mutationRankMult": rank_mult,
        "schedule": {"slotsPerDay": slots_per_day, "slotHours": slot_hours, "doomsdayWarning": warning},
        "doomsday": doomsday,
    }


WEATHER_TYPES = """
export type Mutation = { money: number, attack: number, hp: number }

export type Weather = {
	id: string, -- sheet name without spaces ("BloodMoon")
	name: string, -- sheet display name ("Blood Moon")
	rarity: string,
	perDay: number,
	duration: number, -- seconds
	luck: number, -- additive luck bonus (0.25 = +25%)
	baseMoney: number, -- additive base-money bonus while active (online only)
	mutation: Mutation,
	mutationChance: number, -- at per-tier rank 0, before mutationRankMult
}

export type WeatherData = {
	weathers: { Weather },
	mutationRankMult: { number }, -- by per-tier rank 0..5
	schedule: { slotsPerDay: number, slotHours: number, doomsdayWarning: number },
	doomsday: {
		perDay: number,
		duration: number,
		luck: number,
		mutationName: string,
		mutation: Mutation,
		chanceLowest: number,
		chanceTop: number,
	},
}
"""


# ==================================================================================================
# GRADES -> Grades
# ==================================================================================================


def export_grades(wb):
    ws = wb["GRADES"]
    t = L.find_table(ws, ["Grade", "Income Multiplier", "Weight", "Chance per Reroll", "w/ Grade Luck lvl 10"])
    grades, ungraded = [], None
    for r in t.rows:
        gid = str(t.value(r, "Grade")).strip()
        income = L.multiplier(*t.cell(r, "Income Multiplier"))
        if gid.lower() == "ungraded":
            ungraded = income
            continue
        weight = L.number(*t.cell(r, "Weight"))
        chance = L.fraction(*t.cell(r, "Chance per Reroll"))
        if not close(chance, weight / 100):
            note(f"{t.ref(r, 'Chance per Reroll')}: chance != weight / 100")
        grades.append(
            {
                "id": gid,
                "income": income,
                "weight": weight,
                "chance": float(f"{chance:.6g}"),
                "chanceLuck10": float(f"{L.fraction(*t.cell(r, 'w/ Grade Luck lvl 10')):.6g}"),
            }
        )
    if ungraded is None:
        raise ExportError("GRADES: no 'Ungraded' row")
    if not close(sum(g["weight"] for g in grades), 100, rel=1e-6):
        note("GRADES: weights do not add up to 100")

    tg = L.find_table(
        ws,
        [
            "Target",
            "Chance per reroll",
            "Expected rerolls",
            "Chance (Grade Luck 10)",
            "Expected rerolls (Grade Luck 10)",
        ],
    )
    targets = []
    for r in tg.rows:
        targets.append(
            {
                "target": str(tg.value(r, "Target")).strip(),
                "chance": L.fraction(*tg.cell(r, "Chance per reroll")),
                "expectedRerolls": L.number(*tg.cell(r, "Expected rerolls")),
                "chanceLuck10": L.fraction(*tg.cell(r, "Chance (Grade Luck 10)")),
                "expectedRerollsLuck10": L.number(*tg.cell(r, "Expected rerolls (Grade Luck 10)")),
            }
        )

    sp = L.find_table(
        ws,
        ["Stage", "Best stage to farm", "Grade Obtainment / Grade Luck level", "Grade rerolls per hour"]
        + [
            "B or better per hour",
            "Time per A or better",
            "Time per S or better",
            "Time per SS or better",
            "Time per SSS",
        ],
    )
    supply, garbled = [], []
    for r in sp.rows:
        best, where = sp.cell(r, "Best stage to farm")
        m = re.fullmatch(r"Tower (\d+) (\S) (S\d|Boss)", str(best).strip())
        if not m:
            raise ExportError(f"{where}: expected 'Tower N <sep> S3', got {best!r}")
        if m.group(2) != "\u00b7":  # middle dot
            garbled.append(where)
        lv, where = sp.cell(r, "Grade Obtainment / Grade Luck level")
        lm = re.fullmatch(r"(\d+)\s*/\s*(\d+)", str(lv).strip())
        if not lm:
            raise ExportError(f"{where}: expected 'N / M', got {lv!r}")
        supply.append(
            {
                "stage": str(sp.value(r, "Stage")).strip(),
                "tower": int(m.group(1)),
                "fight": m.group(3),
                "gradeObtainment": int(lm.group(1)),
                "gradeLuck": int(lm.group(2)),
                "rerollsPerHour": L.number(*sp.cell(r, "Grade rerolls per hour")),
                "bOrBetterPerHour": L.number(*sp.cell(r, "B or better per hour")),
                "timePerA": L.duration(*sp.cell(r, "Time per A or better")),
                "timePerS": L.duration(*sp.cell(r, "Time per S or better")),
                "timePerSS": L.duration(*sp.cell(r, "Time per SS or better")),
                "timePerSSS": L.duration(*sp.cell(r, "Time per SSS")),
            }
        )
    if garbled:
        note(f"GRADES: 'Best stage to farm' separator is a broken character (U+FFFD) in {garbled[0]}..{garbled[-1]}")

    so = L.find_table(ws, ["Source", "Amount", "Notes"])
    src = {}
    for r in so.rows:
        src[L.norm(so.value(r, "Source"))] = (so.value(r, "Amount"), so.value(r, "Notes"), r)

    def row(prefix):
        for k, v in src.items():
            if k.startswith(prefix):
                return v
        raise ExportError(f"GRADES 'WHERE GRADE REROLLS COME FROM': no row starting with {prefix!r}")

    amount, notes_, r = row("raid sub-fight win")
    sub_chance = L.percent(L.search(r"(\d+(?:\.\d+)?%) chance per win", notes_, f"GRADES!C{r}", "chance").group(1), "")
    amount, notes_, r = row("first clear")
    first_clear = int(L.search(r"^(\d+)", str(amount), f"GRADES!B{r}", "first-clear amount").group(1))
    amount, notes_, r = row("duplicate tower relic")
    dm = L.search(r"(\d+) x tower number / (\d+) x tower number", str(amount), f"GRADES!B{r}", "duplicate amounts")
    amount, notes_, r = row("shop")
    sold = str(amount).strip().lower() != "not sold"
    return {
        "ungradedIncome": ungraded,
        "grades": grades,
        "rerollTargets": targets,
        "supply": supply,
        "sources": {
            "subFightChance": sub_chance,
            "firstClearRerolls": first_clear,
            "relicDuplicatePerTower": int(dm.group(1)),
            "villainDuplicatePerTower": int(dm.group(2)),
            "soldForRobux": sold,
        },
    }


GRADES_TYPES = """
export type Grade = {
	id: string,
	income: number, -- income multiplier
	weight: number, -- percent
	chance: number, -- per reroll, 0..1 (= weight / 100)
	chanceLuck10: number, -- per reroll at Grade Luck level 10 (the sheet's check column)
}

export type RerollTarget = {
	target: string,
	chance: number,
	expectedRerolls: number,
	chanceLuck10: number,
	expectedRerollsLuck10: number,
}

export type Supply = {
	stage: string, -- player's tier stage
	tower: number, -- best tower to farm
	fight: string, -- "S1".."S3" or "Boss"
	gradeObtainment: number,
	gradeLuck: number,
	rerollsPerHour: number,
	bOrBetterPerHour: number,
	timePerA: number, -- seconds
	timePerS: number,
	timePerSS: number,
	timePerSSS: number,
}

export type GradesData = {
	ungradedIncome: number,
	grades: { Grade },
	rerollTargets: { RerollTarget },
	supply: { Supply },
	sources: {
		subFightChance: number,
		firstClearRerolls: number,
		relicDuplicatePerTower: number,
		villainDuplicatePerTower: number,
		soldForRobux: boolean,
	},
}
"""


# ==================================================================================================
# CARD UPGRADES -> Upgrades
# ==================================================================================================


def export_upgrades(wb, tier_ids):
    ws = wb["CARD UPGRADES"]
    a = L.find_cell(ws, "Levels 1-")
    where = f"{ws.title}!{a.coordinate}"
    max_level = int(L.search(r"Levels 1-(\d+)", a.value, where, "'Levels 1-N'").group(1))
    im = L.search(r"1 \+ (\d+(?:\.\d+)?) x \(level - 1\) / (\d+)", a.value, where, "the income formula")
    income_gain, income_div = L.tidy(im.group(1)), int(im.group(2))
    if income_div != max_level - 1:
        note(f"{where}: income formula divides by {income_div}, expected max level - 1 = {max_level - 1}")
    b = L.find_cell(ws, "Cost from level L to L+1")
    where = f"{ws.title}!{b.coordinate}"
    cm = L.search(
        r"Money x (\d+(?:\.\d+)?) x (\d+(?:\.\d+)?)\^\(L - 1\) x tier factor", b.value, where, "the cost formula"
    )
    cost_base, cost_growth = L.tidy(cm.group(1)), L.tidy(cm.group(2))

    tf = L.find_table(ws, ["Card tier", "Tier factor"])
    factors = {}
    for r in tf.rows:
        tid = str(tf.value(r, "Card tier")).strip()
        if tid not in tier_ids:
            raise ExportError(f"{tf.ref(r, 'Card tier')}: unknown tier {tid!r}")
        factors[tid] = L.number(*tf.cell(r, "Tier factor"))
    if list(factors) != tier_ids:
        raise ExportError("CARD UPGRADES tier factor table must list every tier in order")

    ct = L.find_table(
        ws, ["Level", "Income multiplier", "Total cost to reach this level", "Payback of the last upgrade"]
    )
    levels = []
    for r in ct.rows:
        lvl = L.integer(*ct.cell(r, "Level"))
        inc = L.multiplier(*ct.cell(r, "Income multiplier"))
        tv, where = ct.cell(r, "Total cost to reach this level")
        m = re.fullmatch(r"([\d.,]+[KMBT]?) x card money x tier factor", str(tv).strip())
        if not m:
            raise ExportError(f"{where}: expected '<N> x card money x tier factor', got {tv!r}")
        total = L.number(m.group(1), where)
        expect_inc = 1 + income_gain * (lvl - 1) / income_div
        if not close(inc, expect_inc, rel=0.006):
            note(f"{ct.ref(r, 'Income multiplier')}: x{inc} but the formula gives x{expect_inc:.2f}")
        expect_total = sum(cost_base * cost_growth ** (k - 1) for k in range(1, lvl))
        if not close(total, expect_total, rel=0.006):
            note(f"{where}: total cost factor {total} but the formula gives {expect_total:.0f}")
        levels.append(
            {
                "level": lvl,
                "incomeMultiplier": inc,
                "totalCostFactor": total,
                "payback": L.duration(*ct.cell(r, "Payback of the last upgrade"), dash=True),
            }
        )

    rt = L.find_table(
        ws, ["Tier", "Reference card money/s", "Cost to level 25", "Cost to level 50", "Cost to level 100"]
    )
    # PACING v7 dropped the 'Level 100 cost in minutes' column (replaced by 'Price change vs v6'): optional
    t100_head = "Level 100 cost in minutes of that tier's income"
    has_t100 = L.norm(t100_head) in rt.cols
    refs = []
    for r in rt.rows:
        tid = str(rt.value(r, "Tier")).strip()
        if tid not in tier_ids:
            raise ExportError(f"{rt.ref(r, 'Tier')}: unknown tier {tid!r}")
        ref = {
            "tier": tid,
            "cardMoney": L.number(*rt.cell(r, "Reference card money/s")),
            "costTo25": L.number(*rt.cell(r, "Cost to level 25")),
            "costTo50": L.number(*rt.cell(r, "Cost to level 50")),
            "costTo100": L.number(*rt.cell(r, "Cost to level 100")),
        }
        if has_t100:
            ref["level100Time"] = L.duration(*rt.cell(r, t100_head))
        refs.append(ref)
    return {
        "maxLevel": max_level,
        "incomeGain": income_gain,
        "costBase": cost_base,
        "costGrowth": cost_growth,
        "tierFactor": factors,
        "levels": levels,
        "referenceCards": refs,
    }


UPGRADES_TYPES = """
export type LevelRow = {
	level: number,
	incomeMultiplier: number,
	totalCostFactor: number, -- x card money x tier factor = coins to reach this level from level 1
	payback: number?, -- seconds
}

export type ReferenceCard = {
	tier: string,
	cardMoney: number,
	costTo25: number,
	costTo50: number,
	costTo100: number,
	level100Time: number?, -- seconds of that tier's income (sheets before PACING v7 only)
}

export type Upgrades = {
	maxLevel: number,
	incomeGain: number, -- income multiplier = 1 + incomeGain x (level - 1) / (maxLevel - 1)
	costBase: number, -- cost L -> L+1 = card money x costBase x costGrowth^(L - 1) x tierFactor
	costGrowth: number,
	tierFactor: { [string]: number },
	levels: { LevelRow },
	referenceCards: { ReferenceCard },
}
"""


# ==================================================================================================
# SKILL TREE -> SkillTree
# ==================================================================================================


def export_skills(wb):
    ws = wb["SKILL TREE"]
    s = L.find_table(ws, ["Skill", "Levels", "Effect per Level", "Max effect", "Level 1", "Max Level", "Total Cost"])
    p = L.find_table(ws, ["Level", "Luck Power", "Roll Speed"])
    price_cols = {L.norm(text): c for c, text in p.headers()}
    skills = []
    for r in s.rows:
        name = str(s.value(r, "Skill")).strip()
        levels = L.integer(*s.cell(r, "Levels"))
        eff, where = s.cell(r, "Effect per Level")
        m = re.match(r"([+-]?\d+(?:\.\d+)?)(%|s)?\s", str(eff))
        if not m:
            raise ExportError(f"{where}: effect per level must start with a number, got {eff!r}")
        per = L.tidy(m.group(1))
        if m.group(2) == "%":
            per = L.tidy(str(float(m.group(1)) / 100))
        targets = None
        tm = re.search(r"weight on ([A-Z/]+) per level", str(eff))
        if tm:
            targets = tm.group(1).split("/")
        if L.norm(name) not in price_cols:
            raise ExportError(f"SKILL TREE: price table has no column for skill row {r}")
        col = price_cols[L.norm(name)]
        prices = []
        for pr in p.rows:
            lvl = L.integer(ws.cell(pr, p.col("Level")).value, p.ref(pr, "Level"))
            v = ws.cell(pr, col).value
            where_p = f"SKILL TREE!{get_column_letter(col)}{pr}"
            if lvl <= levels:
                if lvl != len(prices) + 1:
                    raise ExportError(f"{where_p}: price levels out of order")
                prices.append(L.number(v, where_p))
            elif not L.is_dash(v):
                raise ExportError(f"{where_p}: price above max level {levels} should be '-', got {v!r}")
        if len(prices) != levels:
            raise ExportError(f"SKILL TREE row {r}: {levels} levels but {len(prices)} prices")
        lv1 = L.number(*s.cell(r, "Level 1"))
        top = L.number(*s.cell(r, "Max Level"))
        total = L.number(*s.cell(r, "Total Cost"))
        if not close(lv1, prices[0], rel=0.006) or not close(top, prices[-1], rel=0.006):
            note(f"SKILL TREE row {r}: Level 1 / Max Level summary disagrees with the price table")
        if not close(total, sum(prices), rel=0.006):
            note(f"{s.ref(r, 'Total Cost')}: total {total} but the level prices add up to {sum(prices)}")
        skills.append(
            {
                "id": L.camel(name),
                "name": name,
                "maxLevel": levels,
                "perLevel": per,
                "effect": str(eff).strip(),
                "maxEffect": str(s.value(r, "Max effect")).strip(),
                "targets": targets,
                "prices": prices,
                "totalCost": sum(prices),
            }
        )
    return {"skills": skills}


SKILLS_TYPES = """
export type Skill = {
	id: string, -- name without spaces ("LuckPower"), matches Game.SKILL keys
	name: string,
	maxLevel: number,
	perLevel: number, -- effect per level (percent effects as fractions: 0.05 = 5%)
	effect: string, -- the sheet's effect text
	maxEffect: string, -- the sheet's max-effect text
	targets: { string }?, -- grades the Grade Luck weight bonus applies to
	prices: { number }, -- prices[n] = coins for level n
	totalCost: number,
}

export type SkillTree = { skills: { Skill } }
"""


# ==================================================================================================
# VILLAIN CARDS (+ LIMITED) -> Villains
# ==================================================================================================


def read_villain_names(wb):
    """Villain card names and the LIMITED card name (they go into the name guard and the id map)."""
    ws = wb["VILLAIN CARDS"]
    t = L.find_table(
        ws, ["Boss", "Villain card", "Money multiplier (1 star)", "Relic", "Relic chance", "Villain card chance"]
    )
    villains = [(r, str(t.value(r, "Villain card")).strip()) for r in t.rows]
    mt = L.find_table(ws, ["Player's highest Roll", "Reference card money/s"])
    limited = None
    for c, text in mt.headers():
        if text.upper().startswith("LIMITED"):
            m = re.fullmatch(r"(.+?)\s*\(x\d+(?:\.\d+)?\)", text)
            if not m:
                raise ExportError(f"VILLAIN CARDS!{get_column_letter(c)}{mt.header_row}: expected '<name> (xN)'")
            limited = m.group(1).strip()
    if limited is None:
        raise ExportError("VILLAIN CARDS money table: no LIMITED card column")
    return villains, limited


def export_villains(wb, tier_ids, ids, villain_names, limited_name, relic_ids):
    ws = wb["VILLAIN CARDS"]
    t = L.find_table(
        ws,
        ["Boss", "Villain card", "Money multiplier (1 star)", "Relic", "Relic chance", "Villain card chance"]
        + ["First villain (player who just cleared it)", "First villain (endgame team)"],
    )
    all_copies_head = [text for _, text in t.headers() if L.norm(text).startswith("all ") and "5 stars" in text]
    if not all_copies_head:
        raise ExportError("VILLAIN CARDS boss table: no 'All N copies for 5 stars' column")
    villains = []
    for r in t.rows:
        boss, where = t.cell(r, "Boss")
        bm = re.fullmatch(r"Tower (\d+) boss", str(boss).strip())
        if not bm:
            raise ExportError(f"{where}: expected 'Tower N boss', got {boss!r}")
        name = str(t.value(r, "Villain card")).strip()
        relic_name, where = t.cell(r, "Relic")
        rid = relic_ids.get(L.norm(relic_name))
        if rid is None:
            raise ExportError(f"{where}: relic {relic_name!r} is not in the RAID DROPS relic table")
        villains.append(
            {
                "id": ids.get(name, "v", f"VILLAIN CARDS row {r}"),
                "tower": int(bm.group(1)),
                "moneyMultiplier": L.number(*t.cell(r, "Money multiplier (1 star)")),
                "dropChance": L.fraction(*t.cell(r, "Villain card chance")),
                "relic": rid,
                "relicChance": L.fraction(*t.cell(r, "Relic chance")),
                "firstTimeJustCleared": L.duration(*t.cell(r, "First villain (player who just cleared it)")),
                "firstTimeEndgame": L.duration(*t.cell(r, "First villain (endgame team)")),
                "maxStarsTimeEndgame": L.duration(*t.cell(r, all_copies_head[0])),
            }
        )

    st = L.find_table(ws, ["Stars", "Copies needed in total", "Money bonus"])
    stars = []
    for r in st.rows:
        v, where = st.cell(r, "Stars")
        m = re.fullmatch(r"(\d+) stars?(?: \(max\))?", str(v).strip())
        if not m:
            raise ExportError(f"{where}: expected 'N stars', got {v!r}")
        stars.append(
            {
                "stars": int(m.group(1)),
                "copies": L.integer(*st.cell(r, "Copies needed in total")),
                "moneyBonus": L.number(*st.cell(r, "Money bonus")),
            }
        )

    mt = L.find_table(ws, ["Player's highest Roll", "Reference card money/s"])
    reference = {}
    villain_cols, limited_mult_head = [], None
    by_name = {L.norm(n): v for (_, n), v in zip(villain_names, villains)}
    for c, text in mt.headers():
        m = re.fullmatch(r"(.+?)\s*\(x(\d+(?:\.\d+)?)\)", text)
        if not m:
            continue
        if L.norm(m.group(1)) == L.norm(limited_name):
            limited_mult_head = L.tidy(m.group(2))
        elif L.norm(m.group(1)) in by_name:
            villain_cols.append((c, by_name[L.norm(m.group(1))], L.tidy(m.group(2))))
        else:
            raise ExportError(f"VILLAIN CARDS!{get_column_letter(c)}{mt.header_row}: column for an unknown card")
    for r in mt.rows:
        tid = str(mt.value(r, "Player's highest Roll")).strip()
        if tid not in tier_ids:
            raise ExportError(f"{mt.ref(r, 'Player' + chr(39) + 's highest Roll')}: unknown tier {tid!r}")
        ref_money = L.number(*mt.cell(r, "Reference card money/s"))
        reference[tid] = ref_money
        for c, v, mult in villain_cols:
            cell = f"VILLAIN CARDS!{get_column_letter(c)}{r}"
            got = L.number(mt.ws.cell(r, c).value, cell)
            if abs(got - ref_money * v["moneyMultiplier"]) > 1:
                note(f"{cell}: villain money {got} != reference x multiplier ({ref_money * v['moneyMultiplier']:.0f})")
            if not close(mult, v["moneyMultiplier"]):
                note(f"VILLAIN CARDS!{get_column_letter(c)}{mt.header_row}: header multiplier != boss table multiplier")
    if list(reference) != tier_ids:
        raise ExportError("VILLAIN CARDS money table must list every tier in order")

    rules = " ".join(str(ws.cell(r, 1).value or "") for r in range(1, 12))
    max_stationed = int(
        L.search(r"Only (\d+) copy of each villain", rules, "VILLAIN CARDS rules", "stationed limit").group(1)
    )
    max_stars = int(L.search(r"up to (\d+) stars", rules, "VILLAIN CARDS rules", "max stars").group(1))
    dup = int(L.search(r"\((\d+) x tower number each\)", rules, "VILLAIN CARDS rules", "duplicate rerolls").group(1))
    if stars[-1]["stars"] != max_stars:
        note("VILLAIN CARDS: stars table max != 'up to N stars' rule")

    pt = L.find_table(
        ws,
        ["Stage", "Hours without villains", "Hours with villains", "Speed-up", "Average income boost"]
        + ["Income boost at end of stage"],
    )
    pacing = []
    for r in pt.rows:
        pacing.append(
            {
                "stage": str(pt.value(r, "Stage")).strip(),
                "hoursWithout": L.number(*pt.cell(r, "Hours without villains")),
                "hoursWith": L.number(*pt.cell(r, "Hours with villains")),
                "speedUp": L.number(*pt.cell(r, "Speed-up")),
                "avgIncomeBoost": L.number(*pt.cell(r, "Average income boost")),
                "endIncomeBoost": L.number(*pt.cell(r, "Income boost at end of stage")),
            }
        )

    kv = L.find_table(ws, ["Item", "Value"], after="LIMITED DOOMSDAY")
    facts = {L.norm(kv.value(r, "Item")): kv.cell(r, "Value") for r in kv.rows}
    for key in ("source", "stat"):
        if key not in facts:
            raise ExportError(f"VILLAIN CARDS LIMITED table: row {key!r} missing")
    v, where = facts["source"]
    drop = L.percent(L.search(r"(\d+(?:\.\d+)?%) per kill", v, where, "'N% per kill'").group(1), where)
    v, where = facts["stat"]
    mult = L.tidy(L.search(r"(\d+(?:\.\d+)?)x the reference card", v, where, "'Nx the reference card'").group(1))
    max_mult = L.tidy(L.search(r"\((\d+(?:\.\d+)?)x at (\d+) stars\)", v, where, "'(Nx at 5 stars)'").group(1))
    if limited_mult_head is not None and not close(limited_mult_head, mult):
        note("VILLAIN CARDS: LIMITED multiplier in the money table header != the LIMITED table")
    if not close(mult * stars[-1]["moneyBonus"], max_mult):
        note("VILLAIN CARDS: LIMITED max-star multiplier != multiplier x 5-star money bonus")
    # cross-check with EXCLUSIVE DOOMSDAY's copy of the LIMITED facts
    ex = wb["EXCLUSIVE DOOMSDAY"]
    ekv = L.find_table(ex, ["Item", "Value"], after="LIMITED DOOMSDAY")
    efacts = {L.norm(ekv.value(r, "Item")): ekv.cell(r, "Value") for r in ekv.rows}
    if "drop chance" in efacts:
        v, where = efacts["drop chance"]
        if not close(L.percent(L.search(r"(\d+(?:\.\d+)?%)", v, where, "chance").group(1), where), drop):
            note("EXCLUSIVE DOOMSDAY LIMITED drop chance != VILLAIN CARDS")
    limited = {
        "id": ids.get(limited_name, "l", "VILLAIN CARDS LIMITED column"),
        "moneyMultiplier": mult,
        "maxStarsMultiplier": max_mult,
        "dropChance": drop,
        "source": "DoomsdayBoss",
    }
    return {
        "villains": villains,
        "limited": limited,
        "stars": stars,
        "maxStars": max_stars,
        "maxStationed": max_stationed,
        "duplicateRerollsPerTower": dup,
        "sellable": False,
        "referenceMoney": reference,
        "pacing": pacing,
    }


VILLAINS_TYPES = """
export type Villain = {
	id: string, -- opaque id (v001...); the sheet's card names are never exported
	tower: number, -- dropped by this tower's boss
	moneyMultiplier: number, -- money = multiplier x referenceMoney[player's highest tier] (1 star)
	dropChance: number, -- per boss kill
	relic: string, -- relic the same boss drops (Relics.luau id)
	relicChance: number,
	firstTimeJustCleared: number, -- seconds
	firstTimeEndgame: number,
	maxStarsTimeEndgame: number,
}

export type Limited = {
	id: string, -- opaque id (l001)
	moneyMultiplier: number,
	maxStarsMultiplier: number,
	dropChance: number, -- per Doomsday raid boss kill
	source: string,
}

export type Star = { stars: number, copies: number, moneyBonus: number }

export type VillainPacing = {
	stage: string,
	hoursWithout: number,
	hoursWith: number,
	speedUp: number,
	avgIncomeBoost: number,
	endIncomeBoost: number,
}

export type Villains = {
	villains: { Villain },
	limited: Limited,
	stars: { Star },
	maxStars: number,
	maxStationed: number, -- copies of one villain on the plot at a time
	duplicateRerollsPerTower: number, -- extra copies beyond max stars -> N x tower grade rerolls
	sellable: boolean, -- villain and LIMITED cards are trade-only
	referenceMoney: { [string]: number }, -- by the player's highest roll tier
	pacing: { VillainPacing },
}
"""


# ==================================================================================================
# RAID DROPS (relics, potions) -> Relics, Potions
# ==================================================================================================


def relic_id(name, where):
    """'Upper (Tower 1)' / 'Back (Tower 3), endgame' / 'Head (Doomsday), endgame' -> 'Tower1Upper' / ..."""
    m = re.fullmatch(r"(\w+) \((Tower \d+|Doomsday)\)(?:, endgame)?", str(name).strip())
    if not m:
        raise ExportError(f"{where}: expected '<Slot> (Tower N)' relic name, got {name!r}")
    return L.camel(m.group(2)) + m.group(1), m.group(1), m.group(2)


def export_relics(wb):
    ws = wb["RAID DROPS"]
    t = L.find_table(ws, ["Relic", "Source", "Fixed stats", "Boss drop chance"])
    heads = [text for _, text in t.headers()]
    relics, reserved, by_name = [], [], {}
    for r in t.rows:
        name, where = t.cell(r, "Relic")
        if all(L.is_dash(t.ws.cell(r, c).value) for c in range(t.col("Fixed stats"), t.span[1] + 1)):
            reserved.append(str(name).strip())
            continue
        rid, slot_name, source = relic_id(name, where)
        src, where_s = t.cell(r, "Source")
        expect_src = f"{source} boss" if source.startswith("Tower") else "Doomsday raid boss"
        if str(src).strip() != expect_src:
            raise ExportError(f"{where_s}: expected {expect_src!r}, got {src!r}")
        rec = {
            "id": rid,
            "slot": slot_name,
            "tower": int(source.split()[1]) if source.startswith("Tower") else None,
            "doomsday": source == "Doomsday",
            "endgame": str(name).strip().endswith("endgame"),
            "stats": L.relic_stats(*t.cell(r, "Fixed stats")),
            "dropChance": L.fraction(*t.cell(r, "Boss drop chance")),
        }
        for h in heads:
            if L.norm(h).startswith("expected time (player who just cleared it)"):
                rec["expectedTimeJustCleared"] = L.duration(*_duration_prefix(t, r, h))
            elif L.norm(h).startswith("expected time (endgame team)"):
                rec["expectedTimeEndgame"] = L.duration(*_duration_prefix(t, r, h))
        relics.append(rec)
        by_name[L.norm(name)] = rid
        by_name[L.norm(re.sub(r", endgame$", "", str(name).strip()))] = rid
    if reserved:
        note(
            f"RAID DROPS relic table: {len(reserved)} placeholder relic row(s) with no stats skipped"
            f" ({', '.join(reserved)})"
        )
    endgame = L.find_cell(ws, "Endgame set:")
    where = f"RAID DROPS!{endgame.coordinate}"
    per_tower = int(
        L.search(r"grade rerolls \((\d+) x tower number", endgame.value, where, "duplicate rerolls").group(1)
    )
    doomsday_dup = int(L.search(r"(\d+) for a Doomsday relic", endgame.value, where, "Doomsday duplicate").group(1))
    slots_cell = L.find_cell(wb["RAID ENEMYS STATS"], "Relics (")
    slots = int(
        L.search(
            r"Relics \((\d+) slots", slots_cell.value, f"RAID ENEMYS STATS!{slots_cell.coordinate}", "slots"
        ).group(1)
    )

    # cross-check EXCLUSIVE DOOMSDAY's copy of the Doomsday relics
    ex = wb["EXCLUSIVE DOOMSDAY"]
    et = L.find_table(ex, ["Relic", "Source", "Fixed stats", "Boss drop chance"])
    for r in et.rows:
        rid, _, _ = relic_id(*et.cell(r, "Relic"))
        mine = [x for x in relics if x["id"] == rid]
        if not mine:
            note(f"{et.ref(r, 'Relic')}: relic missing from RAID DROPS")
            continue
        if L.relic_stats(*et.cell(r, "Fixed stats")) != mine[0]["stats"] or not close(
            L.fraction(*et.cell(r, "Boss drop chance")), mine[0]["dropChance"]
        ):
            note(f"{et.ref(r, 'Relic')}: stats or chance differ from RAID DROPS")
    data = {
        "relics": relics,
        "slots": slots,
        "duplicateRerollsPerTower": per_tower,
        "doomsdayDuplicateRerolls": doomsday_dup,
    }
    return data, by_name


def _duration_prefix(t, r, header):
    """Expected-time cells like '16 days (one window a day)': parse the leading duration only."""
    v, where = t.cell(r, header)
    m = re.match(r"\s*([\d.,]+\s*(?:s|min|h|days?))\b", str(v))
    if not m:
        raise ExportError(f"{where}: expected a duration, got {v!r}")
    return m.group(1), where


RELICS_TYPES = """
export type RelicStats = {
	attack: number?, -- fraction (0.08 = +8% ATK)
	luck: number?, -- fraction, additive luck bonus
	walkspeed: number?, -- flat walkspeed points
	hp: number?,
}

export type Relic = {
	id: string, -- source + slot ("Tower1Upper", "DoomsdayHead")
	slot: string,
	tower: number?, -- tower whose boss drops it (nil for Doomsday relics)
	doomsday: boolean,
	endgame: boolean,
	stats: RelicStats,
	dropChance: number, -- per boss kill
	expectedTimeJustCleared: number?, -- seconds
	expectedTimeEndgame: number?,
}

export type Relics = {
	relics: { Relic },
	slots: number, -- relic slots at launch
	duplicateRerollsPerTower: number, -- duplicate tower relic -> N x tower grade rerolls
	doomsdayDuplicateRerolls: number,
}
"""


POTION_KEYS = {"luck potion": "Luck", "damage boost": "Damage", "money boost": "Money"}
POTION_EFFECT = {"Luck": "luck", "Damage": "ATK", "Money": "income"}


def export_potions(wb):
    ws = wb["RAID DROPS"]
    t = L.find_table(ws, ["Item", "Tier 1", "Tier 2", "Tier 3", "Source / chance"], after="POTIONS")
    potions, reroll_ranges, chances = [], None, None
    for r in t.rows:
        label = L.norm(t.value(r, "Item"))
        if label in POTION_KEYS:
            pid = POTION_KEYS[label]
            tiers = []
            for h in ("Tier 1", "Tier 2", "Tier 3"):
                v, where = t.cell(r, h)
                m = re.fullmatch(rf"(\+\d+(?:\.\d+)?%)\s+{POTION_EFFECT[pid]}", str(v).strip())
                if not m:
                    raise ExportError(f"{where}: expected '+N% {POTION_EFFECT[pid]}', got {v!r}")
                tiers.append(L.percent(m.group(1), where))
            v, where = t.cell(r, "Source / chance")
            cm = L.search(r"^([\d.]+%) / ([\d.]+%) / ([\d.]+%) per win", str(v), where, "'a% / b% / c% per win'")
            ch = [L.percent(x, where) for x in cm.groups()]
            if chances is not None and ch != chances:
                note(f"{where}: potion chances differ between potion types")
            chances = ch
            potions.append({"id": pid, "boost": tiers})
        elif label == "grade reroll":
            reroll_ranges = [L.grade_drop(*t.cell(r, h)) for h in ("Tier 1", "Tier 2", "Tier 3")]
        else:
            raise ExportError(f"{t.ref(r, 'Item')}: unknown potion row {t.value(r, 'Item')!r}")
    if len(potions) != 3 or reroll_ranges is None:
        raise ExportError("RAID DROPS potions table: expected Luck, Damage, Money and Grade reroll rows")

    d = L.find_table(ws, ["Potion duration (minutes)", "Tower 1", "Tower 2", "Tower 3", "Tower 4", "Tower 5"])
    towers = [c for c, text in d.headers() if text.startswith("Tower")]
    durations = []
    for i, r in enumerate(d.rows, start=1):
        label, where = d.cell(r, "Potion duration (minutes)")
        if not str(label).startswith(f"Tier {i}"):
            raise ExportError(f"{where}: expected 'Tier {i} ...', got {label!r}")
        row = []
        for k, c in enumerate(towers, start=1):
            minutes = L.number(ws.cell(r, c).value, f"RAID DROPS!{get_column_letter(c)}{r}")
            if minutes != i + k:
                note(f"RAID DROPS!{get_column_letter(c)}{r}: duration {minutes} min != tier + tower ({i + k})")
            row.append(minutes * 60)
        durations.append(row)

    u = L.find_table(ws, ["Average uplift, endgame team auto-farming Sub-fight 3", "Tower 1", "Tower 5"])
    uplift = {}
    for r in u.rows:
        key = L.norm(u.value(r, "Average uplift, endgame team auto-farming Sub-fight 3"))
        if key not in ("luck", "income"):
            raise ExportError(f"{u.ref(r, 'Average uplift, endgame team auto-farming Sub-fight 3')}: unknown row")
        uplift[key] = [L.percent(ws.cell(r, c).value, f"RAID DROPS!{get_column_letter(c)}{r}") for c in towers]
    one = L.find_cell(wb["RAID ENEMYS STATS"], "Damage potion")
    one_note = wb["RAID ENEMYS STATS"].cell(one.row, one.column + 3).value
    return {
        "potions": potions,
        "chancePerWin": chances,
        "durations": durations,
        "gradeRerollRanges": reroll_ranges,
        "averageUplift": uplift,
        "oneAtATime": bool(re.search(r"one potion at a time", str(one_note), re.I)),
    }


POTIONS_TYPES = """
export type Potion = {
	id: string, -- "Luck" | "Damage" | "Money"
	boost: { number }, -- by potion tier 1..3, fraction (0.25 = +25%)
}

export type GradeRange = { min: number, max: number } -- + Grade Obtainment level

export type Potions = {
	potions: { Potion },
	chancePerWin: { number }, -- by sub-fight 1..3 (= potion tier), each type rolls separately
	durations: { { number } }, -- [potion tier][tower] seconds
	gradeRerollRanges: { GradeRange }, -- by sub-fight 1..3, across towers
	averageUplift: { luck: { number }, income: { number } }, -- by tower, endgame team farming sub-fight 3
	oneAtATime: boolean, -- TODO(sheet): one potion in total, or one per type?
}
"""


# ==================================================================================================
# RAID ENEMYS STATS + RAID DROPS + EXCLUSIVE DOOMSDAY -> Raids
# ==================================================================================================


def read_drops(
    t,
    r,
    raid_header,
    stage_header,
    reroll_header,
    potion_header,
    pchance_header,
    pdur_header,
    boss_header,
    boss_chance_header,
    relic_by_name,
    villain_by_name,
    limited_id,
):
    stage = L.stage_id(*t.cell(r, stage_header))
    if stage == "Boss":
        items_v, where = t.cell(r, boss_header)
        chances = L.percent_list(*t.cell(r, boss_chance_header))
        items = [s.strip() for s in str(items_v).split("/")]
        if len(items) != len(chances):
            raise ExportError(f"{where}: {len(items)} drops but {len(chances)} chances")
        drops = []
        for item, chance in zip(items, chances):
            if re.fullmatch(r"LIMITED card", item):
                drops.append({"kind": "limited", "id": limited_id, "chance": chance})
                continue
            m = re.fullmatch(r"(.+) card", item)
            if m and L.norm(m.group(1)) in villain_by_name:
                drops.append({"kind": "villain", "id": villain_by_name[L.norm(m.group(1))], "chance": chance})
                continue
            m = re.fullmatch(r"(\w+ \((?:Tower \d+|Doomsday)\)) relic", item) or re.fullmatch(r"Doomsday (\w+)", item)
            if m:
                name = m.group(1) if "(" in m.group(1) else f"{m.group(1)} (Doomsday)"
                if L.norm(name) in relic_by_name:
                    drops.append({"kind": "relic", "id": relic_by_name[L.norm(name)], "chance": chance})
                    continue
            raise ExportError(f"{where}: unknown boss drop item (item {len(drops) + 1})")
        return stage, {"bossDrops": drops}
    potion_v, where = t.cell(r, potion_header)
    pm = re.fullmatch(r"Luck / ATK / Money, Tier (\d)", str(potion_v).strip())
    if not pm:
        raise ExportError(f"{where}: expected 'Luck / ATK / Money, Tier N', got {potion_v!r}")
    return stage, {
        "gradeRerolls": L.grade_drop(*t.cell(r, reroll_header))["base"],
        "rerollChance": L.fraction(*t.cell(r, "Reroll chance per win")),
        "potionTier": int(pm.group(1)),
        "potionChance": L.fraction(*t.cell(r, pchance_header)),
        "potionDuration": L.duration(*t.cell(r, pdur_header)),
    }


def read_enemy_rows(t, rows, stage_col_header, has_tower, has_groups):
    """Enemy unit rows -> {tower or 0: {stage: {...}}}; blank Tower/Stage cells continue the row above."""
    out, cur_tower, cur_stage = {}, None, None
    for r in rows:
        if has_tower and not L.is_blank(t.value(r, "Tower")):
            cur_tower = L.tower(*t.cell(r, "Tower"))
        if not L.is_blank(t.value(r, stage_col_header)):
            cur_stage = L.stage_id(*t.cell(r, stage_col_header))
            stage = {
                "id": cur_stage,
                "groups": [],
                "totalAttack": L.number(*t.cell(r, "Stage total ATK")),
                "totalHp": L.number(*t.cell(r, "Stage total HP")),
                "margin": L.number(*t.cell(r, [h for h in t.cols if h.startswith("margin")][0])),
                "clearTime": L.number(*t.cell(r, "Clear time (s)")),
            }
            out.setdefault(cur_tower if has_tower else 0, []).append(stage)
        if cur_stage is None or (has_tower and cur_tower is None):
            raise ExportError(f"{t.ws.title} row {r}: enemy row before any tower/stage")
        group = {
            "enemy": str(t.value(r, "Enemy")).strip(),
            "count": L.integer(*t.cell(r, "Count")),
            "attack": L.number(*t.cell(r, "ATK each")),
            "hp": L.number(*t.cell(r, "HP each")),
        }
        if has_groups:
            if not close(L.number(*t.cell(r, "Group ATK")), group["count"] * group["attack"]) or not close(
                L.number(*t.cell(r, "Group HP")), group["count"] * group["hp"]
            ):
                note(f"{t.ws.title} row {r}: Group ATK/HP != count x each")
        out[cur_tower if has_tower else 0][-1]["groups"].append(group)
    for stages in out.values():
        for s in stages:
            atk = sum(g["count"] * g["attack"] for g in s["groups"])
            hp = sum(g["count"] * g["hp"] for g in s["groups"])
            if not close(atk, s["totalAttack"], rel=0.002) or not close(hp, s["totalHp"], rel=0.002):
                note(f"{t.ws.title}: stage {s['id']} totals != sum of its groups")
    return out


def export_raids(wb, tier_ids, rarity_ids, relic_by_name, villain_by_name, limited_id):
    ws = wb["RAID ENEMYS STATS"]
    b = L.find_table(
        ws,
        ["Tower", "Benchmark card", "Typical skills / relics / potion", "Typical ATK buff", "Typical HP buff"]
        + ["Enemy scale", "Benchmark team ATK", "Benchmark team HP"],
    )
    towers = {}
    for r in b.rows:
        n = L.tower(*b.cell(r, "Tower"))
        tier, rarity = L.tier_rarity(*b.cell(r, "Benchmark card"), tier_ids, rarity_ids)
        v, where = b.cell(r, "Typical skills / relics / potion")
        m = re.fullmatch(r"lvl (\d+) / (\d+) relics / (none|T(\d))", str(v).strip())
        if not m:
            raise ExportError(f"{where}: expected 'lvl N / N relics / none|TN', got {v!r}")
        towers[n] = {
            "id": n,
            "benchmark": {"tier": tier, "rarity": rarity},
            "typicalSkillLevel": int(m.group(1)),
            "typicalRelics": int(m.group(2)),
            "typicalPotionTier": int(m.group(4)) if m.group(4) else 0,
            "attackBuff": L.number(*b.cell(r, "Typical ATK buff")),
            "hpBuff": L.number(*b.cell(r, "Typical HP buff")),
            "enemyScale": round(L.number(*b.cell(r, "Enemy scale")), 6),
            "teamAttack": L.number(*b.cell(r, "Benchmark team ATK")),
            "teamHp": L.number(*b.cell(r, "Benchmark team HP")),
        }
    e = L.find_table(
        ws,
        ["Tower", "Stage", "Enemy", "Count", "ATK each", "HP each", "Group ATK", "Group HP", "Stage total ATK"]
        + ["Stage total HP", "Margin (on-pace team)", "Clear time (s)"],
    )
    enemies = read_enemy_rows(e, e.rows, "Stage", True, True)
    if set(enemies) != set(towers):
        raise ExportError("RAID ENEMYS STATS: enemy table towers != benchmark table towers")

    drops_ws = wb["RAID DROPS"]
    d = L.find_table(
        drops_ws,
        ["Raid", "Stage", "Grade rerolls per drop", "Reroll chance per win", "Potions (each type)"]
        + ["Potion chance per win", "Potion duration", "Boss drops", "Chance per kill"],
    )
    drops, cur = {}, None
    for r in d.rows:
        if not L.is_blank(d.value(r, "Raid")):
            raw = str(d.value(r, "Raid")).strip()
            cur = 0 if raw.lower() == "doomsday raid" else L.tower(*d.cell(r, "Raid"))
        stage, drop = read_drops(d, r, "Raid", "Stage", "Grade rerolls per drop", "Potions (each type)",
                                 "Potion chance per win", "Potion duration", "Boss drops", "Chance per kill",
                                 relic_by_name, villain_by_name, limited_id)  # fmt: skip
        drops.setdefault(cur, {})[stage] = drop

    def attach(stages, raid_drops, label):
        for s in stages:
            if s["id"] not in raid_drops:
                raise ExportError(f"{label}: stage {s['id']} has no drop row")
            s.update(raid_drops[s["id"]])
        return stages

    tower_list = []
    for n in sorted(towers):
        t = towers[n]
        t["stages"] = attach(enemies[n], drops.get(n, {}), f"RAID DROPS Tower {n}")
        tower_list.append(t)

    # Doomsday raid (EXCLUSIVE DOOMSDAY), drops cross-checked against RAID DROPS' Doomsday rows
    ex = wb["EXCLUSIVE DOOMSDAY"]
    de = L.find_table(
        ex,
        ["Stage", "Enemy", "Count", "ATK each", "HP each", "Stage total ATK", "Stage total HP", "Margin"]
        + ["Clear time (s)"],
    )
    dstages = read_enemy_rows(de, de.rows, "Stage", False, False)[0]
    dd = L.find_table(
        ex,
        ["Stage", "Grade rerolls per drop", "Reroll chance per win", "Potions (each type)", "Potion chance per win"]
        + ["Potion duration", "Relic", "Relic chance per kill"],
    )
    ddrops = {}
    for r in dd.rows:
        stage, drop = read_drops(dd, r, None, "Stage", "Grade rerolls per drop", "Potions (each type)",
                                 "Potion chance per win", "Potion duration", "Relic", "Relic chance per kill",
                                 relic_by_name, villain_by_name, limited_id)  # fmt: skip
        ddrops[stage] = drop
    if 0 in drops and drops[0] != ddrops:
        note("RAID DROPS 'Doomsday raid' rows differ from EXCLUSIVE DOOMSDAY 'DOOMSDAY RAID DROPS'")
    title = L.find_cell(ex, "DOOMSDAY RAID ENEMIES")
    bm = L.search(r"benchmark: (\w+) (\w+) team, skills lvl (\d+), (\d+) relics, T(\d)", title.value,
                  f"EXCLUSIVE DOOMSDAY!{title.coordinate}", "the benchmark")  # fmt: skip
    if bm.group(1) not in tier_ids or bm.group(2) not in rarity_ids:
        raise ExportError(f"EXCLUSIVE DOOMSDAY!{title.coordinate}: unknown benchmark card")
    doomsday = {
        "benchmark": {"tier": bm.group(1), "rarity": bm.group(2)},
        "typicalSkillLevel": int(bm.group(3)),
        "typicalRelics": int(bm.group(4)),
        "typicalPotionTier": int(bm.group(5)),
        "onlyDuringWeather": True,
        "stages": attach(dstages, ddrops, "EXCLUSIVE DOOMSDAY drops"),
    }

    rules = L.find_cell(ws, "Players pick one stage")
    where = f"RAID ENEMYS STATS!{rules.coordinate}"
    min_fight = L.tidy(L.search(r"Minimum fight time (\d+(?:\.\d+)?) s", rules.value, where, "min fight time").group(1))
    retry = L.tidy(L.search(r"\+ about (\d+(?:\.\d+)?) s to retry", rules.value, where, "retry time").group(1))
    team = L.find_cell(ws, "4 cards per fight")
    where = f"RAID ENEMYS STATS!{team.coordinate}"
    cards = int(L.search(r"^(\d+) cards per fight", team.value, where, "cards per fight").group(1))
    weak = L.percent(L.search(r"\((\d+%) of the stats\)", team.value, where, "weak card share").group(1), where)
    return {
        "minFightTime": min_fight,
        "retryTime": retry,
        "cardsPerFight": cards,
        "weakCardShare": weak,
        "towers": tower_list,
        "doomsday": doomsday,
        "mutationBuffs": read_mutation_buffs(ws),
        "buffCaps": read_buff_caps(ws),
    }


def read_mutation_buffs(ws):
    t = L.find_table(ws, ["Source", "ATK", "HP", "Notes"])
    out = []
    for r in t.rows:
        label = str(t.value(r, "Source")).strip()
        m = re.fullmatch(r"Mutation: (\w+)", label)
        if not m:
            continue
        out.append(
            {
                "name": m.group(1),
                "attack": L.multiplier(*t.cell(r, "ATK")),
                "hp": L.multiplier(*t.cell(r, "HP")),
                "money": L.multiplier(
                    L.search(r"Also (x[\d.]+) money", str(t.value(r, "Notes")), t.ref(r, "Notes"), "money").group(1),
                    t.ref(r, "Notes"),
                )  # fmt: skip
                if re.search(r"money", str(t.value(r, "Notes")), re.I)
                else 1,
            }
        )
    return out


def read_buff_caps(ws):
    t = L.find_table(ws, ["Source", "ATK", "HP", "Notes"])
    caps = {}
    for r in t.rows:
        label = L.norm(t.value(r, "Source"))
        atk, where = t.cell(r, "ATK")
        if label.startswith("unit damage / health skill"):
            caps["skillAttack"] = L.percent(str(atk).replace(" max", ""), where)
            caps["skillHp"] = L.percent(str(t.value(r, "HP")).replace(" max", ""), t.ref(r, "HP"))
        elif label.startswith("relics"):
            caps["relicAttack"] = L.percent(str(atk).replace(" max", ""), where)
        elif label.startswith("damage potion"):
            caps["potionAttack"] = L.percent(re.sub(r" max.*$", "", str(atk)), where)
        elif label.startswith("absolute max"):
            caps["maxAttack"] = L.multiplier(*t.cell(r, "ATK"))
            caps["maxHp"] = L.multiplier(*t.cell(r, "HP"))
    for key in ("skillAttack", "skillHp", "relicAttack", "potionAttack", "maxAttack", "maxHp"):
        if key not in caps:
            raise ExportError(f"RAID ENEMYS STATS buff caps: missing {key}")
    product = (1 + caps["skillAttack"]) * (1 + caps["relicAttack"]) * (1 + caps["potionAttack"])
    if not close(product, caps["maxAttack"], rel=0.01):
        note("RAID ENEMYS STATS: absolute max ATK != skill x relic x potion caps")
    return caps


RAIDS_TYPES = """
export type EnemyGroup = { enemy: string, count: number, attack: number, hp: number } -- per unit stats

export type BossDrop = {
	kind: string, -- "relic" | "villain" | "limited"
	id: string, -- Relics / Villains id
	chance: number, -- per boss kill
}

export type Stage = {
	id: string, -- "S1" | "S2" | "S3" | "Boss"
	groups: { EnemyGroup },
	totalAttack: number,
	totalHp: number,
	margin: number, -- on-pace team power / enemy power
	clearTime: number, -- seconds
	-- sub-fight drops (nil on the boss stage)
	gradeRerolls: number?, -- + Grade Obtainment level
	rerollChance: number?,
	potionTier: number?, -- every potion type rolls separately at potionChance
	potionChance: number?,
	potionDuration: number?, -- seconds
	-- boss drops (nil on sub-fights)
	bossDrops: { BossDrop }?,
}

export type Benchmark = { tier: string, rarity: string }

export type Tower = {
	id: number,
	benchmark: Benchmark,
	typicalSkillLevel: number,
	typicalRelics: number,
	typicalPotionTier: number, -- 0 = none
	attackBuff: number,
	hpBuff: number,
	enemyScale: number,
	teamAttack: number,
	teamHp: number,
	stages: { Stage },
}

export type MutationBuff = { name: string, attack: number, hp: number, money: number }

export type Raids = {
	minFightTime: number, -- seconds
	retryTime: number,
	cardsPerFight: number,
	weakCardShare: number, -- benchmark team: 3 cards + 1 card at this share of the stats
	towers: { Tower },
	doomsday: {
		benchmark: Benchmark,
		typicalSkillLevel: number,
		typicalRelics: number,
		typicalPotionTier: number,
		onlyDuringWeather: boolean,
		stages: { Stage },
	},
	mutationBuffs: { MutationBuff }, -- the raid tab's mutation table (names as the sheet writes them)
	buffCaps: {
		skillAttack: number,
		skillHp: number,
		relicAttack: number,
		potionAttack: number,
		maxAttack: number,
		maxHp: number,
	},
}
"""


# ==================================================================================================
# Cross-tab checks, spot checks, writing, name guard
# ==================================================================================================


def cross_checks(roll_shop, upgrades, villains, weather, raids):
    ref_pacing = {p["tier"]: p["cardMoney"] for p in roll_shop["pacing"]}
    ref_up = {r["tier"]: r["cardMoney"] for r in upgrades["referenceCards"]}
    if ref_pacing != villains["referenceMoney"]:
        note("VILLAIN CARDS reference card money != ROLL SHOP pacing 'Card money/s'")
    if ref_pacing != ref_up:
        note("CARD UPGRADES reference card money != ROLL SHOP pacing 'Card money/s'")
    pairs = {"Eclipsed": "Eclipse", "Bloodstained": "Blood Moon", "DOOMED": "Doomsday", "Comix": "Comix"}
    by_name = {w["name"]: w for w in weather["weathers"]}
    for buff in raids["mutationBuffs"]:
        w = by_name.get(pairs.get(buff["name"], ""))
        if w is None:
            note(f"RAID ENEMYS STATS: mutation {buff['name']!r} matches no weather")
            continue
        m = w["mutation"]
        if not (close(m["attack"], buff["attack"]) and close(m["hp"], buff["hp"]) and close(m["money"], buff["money"])):
            note(
                f"Mutation {buff['name']}: RAID ENEMYS STATS says ATK x{buff['attack']} HP x{buff['hp']} money "
                f"x{buff['money']}, WEATHER & MUTATION says ATK x{m['attack']} HP x{m['hp']} money x{m['money']}"
                " (exported: WEATHER & MUTATION)"
            )


def spot_checks(roll_shop, rebirth, grades, raids, skills):
    tiers = {t["id"]: t for t in roll_shop["tiers"]}
    bronze = tiers["Bronze"]["price"]
    price_set = next((name for name, s in PRICE_SETS.items() if s["Bronze"] == bronze), None)
    failures = []
    if price_set is None:
        failures.append(f"Bronze price {bronze} is neither 244,000 nor 261,000")
        failures[-1] = f"Bronze price {bronze} matches no known price set ({', '.join(PRICE_SETS)})"
        price_set = "original"
    expect = PRICE_SETS[price_set]
    boss = [s for s in raids["towers"][4]["stages"] if s["id"] == "Boss"][0]
    boss_unit = [g for g in boss["groups"] if g["enemy"] == "Boss"][0]
    luck = [s for s in skills["skills"] if s["id"] == "LuckPower"][0]
    checks = [
        ("Bronze price", bronze, expect["Bronze"]),
        ("Obsidian price", tiers["Obsidian"]["price"], expect["Obsidian"]),
        ("Obsidian interval", tiers["Obsidian"]["rollInterval"], 1.1),
        ("Rebirth 15 cost", rebirth["costs"][14], expect["rebirth15"]),
        ("Rebirth 15 unlocks slot", rebirth["slotUnlocks"].get(15), expect["slot15"]),
        ("Grade D weight", [g for g in grades["grades"] if g["id"] == "D"][0]["weight"], 43),
        ("Tower 5 boss ATK", boss_unit["attack"], 315_293),
        ("Tower 5 boss HP", boss_unit["hp"], 14_021_472),
        ("Luck Power level 20 price", luck["prices"][19], expect["luck20"]),
    ]
    lines = []
    for label, got, want in checks:
        ok = got == want
        lines.append(f"  {'ok  ' if ok else 'FAIL'} {label}: {got:,} (expected {want:,})")
        if not ok:
            failures.append(f"{label}: {got} != {want}")
    return price_set, lines, failures


def ids_in(path, prefix):
    if not path.exists():
        return set()
    return set(re.findall(rf'id = "({prefix}\d+)"', path.read_text(encoding="utf-8")))


def find_stylua():
    found = shutil.which("stylua")
    if found:
        return found
    for candidate in (Path.home() / ".rokit/bin/stylua", Path.home() / ".rokit/bin/stylua.exe"):
        if candidate.exists():
            return str(candidate)
    return None


def name_guard(paths, guard_names):
    """Every working name, with and without '*', case-insensitive. Returns (path, label) hits; never the name."""
    hits = []
    for path in paths:
        text = path.read_text(encoding="utf-8").lower()
        flat = " ".join(text.split())
        for label, name in guard_names:
            variants = {name.lower(), name.replace("*", "").strip().lower(), L.normalise_name(name)}
            if any(v and (v in text or v in flat) for v in variants):
                hits.append((path, label))
    return hits


def main(argv):
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(errors="replace")  # a Windows console must never crash on a sheet character
    if len(argv) != 2:
        say(__doc__.split("\n\n")[1])
        return 2
    wb = L.load(argv[1])
    for tab in ("STATS", "ROLL SHOP", "REBIRTH", "WEATHER & MUTATION", "EXCLUSIVE DOOMSDAY", "GRADES",
                "CARD UPGRADES", "SKILL TREE", "RAID ENEMYS STATS", "RAID DROPS", "VILLAIN CARDS"):  # fmt: skip
        if tab not in wb.sheetnames:
            raise ExportError(f"tab {tab!r} not found (tabs: {', '.join(wb.sheetnames)})")

    # names first, so every later message is redacted
    shop_tiers, odds_rows, pacing, exponent, split, has_assumed = read_roll_shop(wb)
    tier_ids = [t["id"] for t in shop_tiers]
    _, _, rarity_ids, _, _, _, stat_rows, stat_names = read_stats(wb, tier_ids)
    villain_rows, limited_name = read_villain_names(wb)
    guard = [(f"STATS row {r}", n) for r, n in zip(stat_rows, stat_names)]
    guard += [(f"VILLAIN CARDS row {r}", n) for r, n in villain_rows]
    guard += [("VILLAIN CARDS LIMITED card", limited_name)]
    L.set_redactions(L.normalise_name(n) for _, n in guard)

    tier_rarities = {t: odds_rows[t][0] for t in tier_ids}
    char_ids = L.IdMap(CHAR_IDS)
    card_ids = L.IdMap(CARD_IDS)
    chars, _, fixes, rarity_order = export_characters(wb, tier_ids, tier_rarities, char_ids)
    share = read_sell_share()
    roll_shop = build_roll_shop(shop_tiers, odds_rows, pacing, exponent, split, has_assumed, chars, share)
    landing, landing_tab = read_tier_landing(wb, tier_ids)
    roll_shop["tierLandingSource"] = landing_tab or "none (own tier only)"
    roll_shop["tierLanding"] = landing or {t: {t: 1} for t in tier_ids}
    rebirth = export_rebirth(wb, tier_ids)
    weather = export_weather(wb)
    grades = export_grades(wb)
    upgrades = export_upgrades(wb, tier_ids)
    skills = export_skills(wb)
    relics, relic_by_name = export_relics(wb)
    villains = export_villains(wb, tier_ids, card_ids, villain_rows, limited_name, relic_by_name)
    villain_by_name = {L.norm(n): v["id"] for (_, n), v in zip(villain_rows, villains["villains"])}
    potions = export_potions(wb)
    raids = export_raids(wb, tier_ids, rarity_order, relic_by_name, villain_by_name, villains["limited"]["id"])
    cross_checks(roll_shop, upgrades, villains, weather, raids)

    # grade odds at Grade Luck 10 must reproduce the sheet's check column
    targets = [s for s in skills["skills"] if s["id"] == "GradeLuck"][0]
    boosted = [g["weight"] * (1 + targets["perLevel"] * targets["maxLevel"]) if g["id"] in targets["targets"]
               else g["weight"] for g in grades["grades"]]  # fmt: skip
    for g, w in zip(grades["grades"], boosted):
        if not close(w / sum(boosted), g["chanceLuck10"], rel=0.001):
            note(f"GRADES: grade {g['id']} 'w/ Grade Luck lvl 10' does not match +{targets['perLevel']:.0%}/level")

    price_set, spot_lines, failures = spot_checks(roll_shop, rebirth, grades, raids, skills)
    if failures:
        raise ExportError("spot checks failed, nothing written:\n  " + "\n  ".join(failures))

    outputs = {
        "Characters.luau": characters_luau(chars, tier_ids),
        "RollShop.luau": L.generated_file(
            "ROLL SHOP tab, plus STATS for sellSeconds",
            [
                "Tiers in shop order. odds = the sheet's table (average luck for that stage); baseWeights = Luck 1.",
                "sellSeconds[t] = s / (1 - s) x pacing incomePerSecond x rollInterval / avgCardMoney, with",
                "s = sellIncomeShare (Config/Economy.luau) and avgCardMoney = sum over rarities of",
                "p(rarity) x mean Money of that tier's cards of that rarity.",
                "tierLanding comes from the PACING tab (a Roll lands on its own tier or a lower one).",
            ],
            ROLL_SHOP_TYPES,
            "RollShop",
            roll_shop,
        ),
        "Rebirth.luau": L.generated_file(
            "REBIRTH tab",
            ["Rebirth costs, slot unlocks, boosts, AFK/offline rules."],
            REBIRTH_TYPES,
            "Rebirth",
            rebirth,
        ),  # fmt: skip
        "Weather.luau": L.generated_file(
            "WEATHER & MUTATION and EXCLUSIVE DOOMSDAY tabs",
            [
                "Weathers, their mutation multipliers and the schedule. Mutation ids saved on cards live in",
                "Config/Weather.luau (the sheet does not hold them).",
            ],
            WEATHER_TYPES,
            "WeatherData",
            weather,
        ),  # fmt: skip
        "Grades.luau": L.generated_file(
            "GRADES tab",
            ["Grade weights, income multipliers, reroll odds, supply and sources."],
            GRADES_TYPES,
            "GradesData",
            grades,
        ),  # fmt: skip
        "Upgrades.luau": L.generated_file(
            "CARD UPGRADES tab",
            ["Card level formula constants, tier factors, cost table."],
            UPGRADES_TYPES,
            "Upgrades",
            upgrades,
        ),  # fmt: skip
        "SkillTree.luau": L.generated_file(
            "SKILL TREE tab",
            ["Skills, effect per level and the price of every level."],
            SKILLS_TYPES,
            "SkillTree",
            skills,
        ),  # fmt: skip
        "Raids.luau": L.generated_file(
            "RAID ENEMYS STATS, RAID DROPS and EXCLUSIVE DOOMSDAY tabs",
            ["Towers (benchmarks, enemy units per stage, drops per stage) and the Doomsday raid."],
            RAIDS_TYPES,
            "Raids",
            raids,
        ),
        "Relics.luau": L.generated_file(
            "RAID DROPS tab, relic table", ["Relic stats and drop chances."], RELICS_TYPES, "Relics", relics
        ),  # fmt: skip
        "Potions.luau": L.generated_file(
            "RAID DROPS tab, potion tables",
            ["Potion boosts, chances and durations."],
            POTIONS_TYPES,
            "Potions",
            potions,
        ),  # fmt: skip
        "Villains.luau": L.generated_file(
            "VILLAIN CARDS tab, incl. the LIMITED card",
            [
                "Villain cards and the LIMITED card by opaque id (v001..., l001). The sheet's card names are never",
                "exported. Money = multiplier x referenceMoney[player's highest roll tier] x star bonus.",
            ],
            VILLAINS_TYPES,
            "Villains",
            villains,
        ),  # fmt: skip
    }
    side = {CHAR_IDS: char_ids.text(), CARD_IDS: card_ids.text()}

    # ids from the previous export that are gone now
    gone = sorted(ids_in(GEN / "Characters.luau", "h") - {c["id"] for c in chars})
    gone += sorted(
        ids_in(GEN / "Villains.luau", "[vl]") - {v["id"] for v in villains["villains"]} - {villains["limited"]["id"]}
    )
    old_chars = {}
    if (GEN / "Characters.luau").exists():
        for block in re.findall(
            r'id = "(h\d+)",(.*?)\n\t},', (GEN / "Characters.luau").read_text(encoding="utf-8"), re.S
        ):
            old_chars[block[0]] = block[1]

    # write (keeping the previous contents to restore if formatting or the name guard fails)
    previous = {}
    written = [GEN / n for n in outputs]
    stylua = find_stylua()

    def restore():
        for path, prev in previous.items():
            if prev is None:
                path.unlink(missing_ok=True)
            else:
                path.write_bytes(prev)

    try:
        GEN.mkdir(parents=True, exist_ok=True)
        for path, text in [(GEN / n, t) for n, t in outputs.items()] + list(side.items()):
            previous[path] = path.read_bytes() if path.exists() else None
            path.write_text(text, encoding="utf-8", newline="\n")
        if stylua:
            subprocess.run([stylua, *map(str, written)], check=True, cwd=ROOT)
        hits = name_guard(written + list(side), guard)
    except BaseException:
        restore()
        raise
    if hits:
        restore()
        for path, label in hits:
            say(f"NAME GUARD: the working name from {label} appears in {path.relative_to(ROOT)}")
        raise ExportError("name guard tripped: previous files restored, nothing exported")

    # report
    say(f"wrote {len(written)} files to {GEN.relative_to(ROOT)}" + ("" if stylua else " (stylua NOT found: run it)"))
    say(f"locale repair: {len(fixes)} cell(s) changed" + (":" if fixes else " (sheet is clean)"))
    for f in fixes:
        say("  " + f)
    new_char = [c["id"] for c in chars if c["id"] not in old_chars]
    changed = 0
    for c in chars:
        if c["id"] in old_chars:
            lines = characters_luau([c], tier_ids).split("\n")
            body = "\n".join(lines[lines.index("\t{") + 2 : lines.index("\t},")])
            if body.strip() != old_chars[c["id"]].strip():
                changed += 1
    say(f"Characters: {len(chars)} (previous export {len(old_chars)}), {changed} with changed data")
    if char_ids.new or card_ids.new:
        say("new ids: " + ", ".join(char_ids.new + card_ids.new))
    if new_char and not char_ids.new:
        say("ids new to the generated file: " + ", ".join(new_char))
    if gone:
        say("")
        say("!" * 100)
        say("WARNING: ids from the previous export are GONE: " + ", ".join(gone))
        say("Saved cards with these ids will no longer resolve. A rename in the sheet gives a new id.")
        say("!" * 100)
        say("")
    for prefix, m in (("h", char_ids), ("v", card_ids), ("l", card_ids)):
        orphaned = m.orphaned(prefix)
        if orphaned:
            say(f"note: ids in the map but not in the sheet (kept, never reused): {', '.join(orphaned)}")
    say(f"price set in the sheet: {price_set}")
    say("spot checks:")
    for line in spot_lines:
        say(line)
    say("base weights: " + roll_shop["baseWeightsSource"])
    if not has_assumed:
        say("  TODO(sheet): add an 'Assumed luck' column next to the ROLL SHOP odds table so the export can")
        say("  back-solve Luck-1 base weights (w = p / L^(0.4 x rank), renormalised).")
    say(f"sellSeconds (s = {share}): " + ", ".join(f"{t['id']} {t['sellSeconds']}" for t in roll_shop["tiers"]))
    say("avgCardMoney: " + ", ".join(f"{t['id']} {t['avgCardMoney']:.0f}" for t in roll_shop["tiers"]))
    for t in tier_ids:
        counts = {}
        for c in chars:
            r = c["tiers"][t]["rarity"]
            counts[r] = counts.get(r, 0) + 1
        say(f"  {t:9} " + ", ".join(f"{k} {v}" for k, v in counts.items()))
    if NOTES:
        say(f"sheet notes ({len(NOTES)}, not fatal):")
        for n in NOTES:
            say("  - " + n)
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv))
    except ExportError as err:
        say(f"ERROR: {err}")
        sys.exit(1)
    except Exception:  # a bug: still print through the redactor so no name reaches the console
        say(traceback.format_exc())
        sys.exit(1)
