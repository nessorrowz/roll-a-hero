#!/usr/bin/env python3
"""Export the balancing spreadsheet into Luau config the game reads.

Usage:
    python3 tools/export_balancing.py path/to/Game_Character_Balancing.xlsx

Writes src/shared/Config/Generated/Characters.luau and prints data warnings.
Re-run it every time the STATS tab changes. Never hand-edit the generated file.

Working names never leave the sheet. The sheet's names are inspiration only (and include
real people), so the generated file carries an opaque id per character ("h001", ...) and
no name at all; players see displayName (filled by art/design) or the id. Ids stay stable
across exports through tools/character_ids.json, which maps a SHA-256 of the normalised
sheet name to its id, so the repo stores hashes, not names. Renaming a character in the
sheet gives it a new id (the old id is reported as orphaned).

What it reads (STATS tab):
  - rows 12..(first empty row): one character per row
  - column A = role, column C = working name
  - 8 tier groups of 3 columns (Money, Attack, HP) starting at column E
  - the fill colour of each group's Money cell = that character's rarity in that tier
    (colour legend is the rarity header in row 2, H2..T2)

Number clean-up: the sheet was typed with a European locale, so "2.160" became the
number 2.16 and "1.584.000" stayed as text. Every stat in the sheet is a whole
number, so a fractional value is treated as thousands (x1000) and dotted text has
its dots removed. "21.000" became the whole number 21.0, indistinguishable from a
real 21, so a second pass uses the fact that stats always grow tier over tier: a
whole number smaller than the previous tier's value is treated as thousands. The
export then fails if any stat does not strictly grow across tiers.
"""
import hashlib
import json
import re
import sys
from pathlib import Path

import openpyxl

TIERS = ["Coal", "Bronze", "Silver", "Gold", "Platinum", "Emerald", "Diamond", "Obsidian"]
FIRST_ROW = 12
ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "src/shared/Config/Generated/Characters.luau"
ID_MAP = ROOT / "tools/character_ids.json"


def col(letter):
    return openpyxl.utils.column_index_from_string(letter)


def clean_number(v, fixes, where):
    if v is None:
        raise ValueError(f"{where}: empty stat cell (every character needs Money/Attack/HP in every tier)")
    if isinstance(v, str):
        s = v.strip()
        if re.fullmatch(r"\d{1,3}(\.\d{3})+", s):
            fixes.append(s)
            return int(s.replace(".", ""))
        raise ValueError(f"{where}: unreadable number {v!r}")
    if float(v).is_integer():
        return int(v)
    fixes.append(v)
    return int(round(v * 1000))


def name_hash(name):
    normalised = " ".join(name.replace("*", "").split()).lower()
    return hashlib.sha256(normalised.encode("utf-8")).hexdigest()


def load_id_map():
    if ID_MAP.exists():
        return json.loads(ID_MAP.read_text(encoding="utf-8"))
    return {}


def next_id(id_map):
    used = [int(v[1:]) for v in id_map.values() if re.fullmatch(r"h\d+", v)]
    return f"h{(max(used) + 1) if used else 1:03d}"


def main(path):
    wb = openpyxl.load_workbook(path)
    ws = wb["STATS"]

    # rarity colour legend
    legend = {}
    for c in ws[2][col("H") - 1 : col("T")]:
        if c.value:
            legend[c.fill.fgColor.rgb] = c.value

    id_map = load_id_map()
    seen = set()
    fixes, warnings, chars, new_ids, second_pass = [], [], [], [], []
    row = FIRST_ROW
    while ws.cell(row, col("C")).value:
        role = ws.cell(row, col("A")).value.strip()
        raw_name = ws.cell(row, col("C")).value.strip()
        tiers = {}
        for i, tier in enumerate(TIERS):
            c0 = col("E") + i * 3
            money_cell = ws.cell(row, c0)
            rarity = legend.get(money_cell.fill.fgColor.rgb)
            if rarity is None:
                warnings.append(f"row {row} {tier}: unknown colour {money_cell.fill.fgColor.rgb}")
            tiers[tier] = {
                "rarity": rarity,
                "money": clean_number(money_cell.value, fixes, f"row {row} {tier} money"),
                "attack": clean_number(ws.cell(row, c0 + 1).value, fixes, f"row {row} {tier} attack"),
                "hp": clean_number(ws.cell(row, c0 + 2).value, fixes, f"row {row} {tier} hp"),
            }
        # Second pass: Excel also stored "21.000" as the whole number 21.0, which the first pass cannot
        # tell apart from a real 21. Stats always grow tier over tier, so a whole number smaller than the
        # previous tier's value is a mangled thousands value. Then every stat must strictly grow.
        for stat in ("money", "attack", "hp"):
            prev = None
            for i, tier in enumerate(TIERS):
                c0 = col("E") + i * 3 + ("money", "attack", "hp").index(stat)
                raw = ws.cell(row, c0).value
                value = tiers[tier][stat]
                whole = isinstance(raw, (int, float)) and float(raw).is_integer()
                if prev is not None and whole and value < prev:
                    value *= 1000
                    tiers[tier][stat] = value
                    fixes.append(raw)
                    second_pass.append(f"row {row} {tier} {stat}: {raw} -> {value}")
                if prev is not None and value <= prev:
                    warnings.append(f"row {row} {tier} {stat}: {value} does not grow from previous tier ({prev})")
                prev = value
        h = name_hash(raw_name)
        if h in seen:
            warnings.append(f"row {row}: duplicate character name")
        seen.add(h)
        if h not in id_map:
            id_map[h] = next_id(id_map)
            new_ids.append(f"{id_map[h]} (row {row})")
        chars.append({"id": id_map[h], "role": role, "flag": raw_name.count("*"), "tiers": tiers})
        row += 1

    if warnings:
        for w in warnings:
            print("WARNING", w)
        sys.exit(1)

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
        lines.append(f'\t\tflag = {c["flag"]},')
        lines.append("\t\ttiers = {")
        for t in TIERS:
            s = c["tiers"][t]
            lines.append(
                f'\t\t\t{t} = {{ rarity = "{s["rarity"]}", money = {s["money"]}, attack = {s["attack"]}, hp = {s["hp"]} }},'
            )
        lines.append("\t\t},")
        lines.append("\t},")
    lines += ["}", "", "return Characters", ""]
    OUT.parent.mkdir(parents=True, exist_ok=True)
    with open(OUT, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(lines))
    with open(ID_MAP, "w", encoding="utf-8", newline="\n") as f:
        json.dump(dict(sorted(id_map.items(), key=lambda kv: kv[1])), f, indent=1)
        f.write("\n")

    print(f"wrote {len(chars)} characters to {OUT}")
    print(f"fixed {len(fixes)} locale-mangled numbers (e.g. 2.16 -> 2160)")
    print(f"  of which {len(second_pass)} whole numbers fixed by the tier-growth pass (e.g. 21.0 -> 21000):")
    for line in second_pass:
        print("    " + line)
    if new_ids:
        print(f"assigned {len(new_ids)} new ids: " + ", ".join(new_ids))
    orphaned = sorted(v for k, v in id_map.items() if k not in seen)
    if orphaned:
        print("note: ids no longer in the sheet (renamed/removed): " + ", ".join(orphaned))
    for t in TIERS:
        counts = {}
        for c in chars:
            r = c["tiers"][t]["rarity"]
            counts[r] = counts.get(r, 0) + 1
        print(f"  {t:9} " + ", ".join(f"{k} {v}" for k, v in counts.items()))


if __name__ == "__main__":
    main(sys.argv[1])
