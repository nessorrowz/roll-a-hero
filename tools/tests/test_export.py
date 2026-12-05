"""Unit tests for tools/export_balancing.py and tools/balancing_lib.py.

Run from the repo root:
    uv run --with openpyxl python -m unittest discover -s tools/tests -v

The sheet is not in git. Set BALANCING_XLSX=/path/to/sheet.xlsx to also run the end-to-end checks against it
(reads only, writes nothing).
"""

import os
import sys
import tempfile
import unittest
from pathlib import Path

import openpyxl

TOOLS = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(TOOLS))

import balancing_lib as L  # noqa: E402
import export_balancing as E  # noqa: E402

TIERS = ["Coal", "Bronze", "Silver", "Gold", "Platinum", "Emerald", "Diamond", "Obsidian"]
# SELL_PRICE_REPORT (Dec 5): expected sell seconds at s = 5%
EXPECTED_SELL = {"Coal": 1.4, "Bronze": 2.9, "Silver": 8.0, "Gold": 13.1, "Platinum": 22.7, "Emerald": 30.4,
                 "Diamond": 38.3, "Obsidian": 40.7}  # fmt: skip


class Parsers(unittest.TestCase):
    def test_number(self):
        self.assertEqual(L.number(244000.0, "x"), 244000)
        self.assertIsInstance(L.number(244000.0, "x"), int)
        self.assertEqual(L.number("2.08K", "x"), 2080)
        self.assertEqual(L.number("13.1B", "x"), 13_100_000_000)
        self.assertEqual(L.number("2.71M", "x"), 2_710_000)
        self.assertEqual(L.number("1,000", "x"), 1000)
        self.assertEqual(L.number("1.8", "x"), 1.8)
        self.assertIsNone(L.number("-", "x", dash=True))
        for bad in ("12 coins", "", None, "1.2.3", "K", True, "2,08K"):
            with self.assertRaises(L.ExportError, msg=repr(bad)):
                L.number(bad, "x")

    def test_multiplier(self):
        self.assertEqual(L.multiplier("x1.0", "x"), 1)
        self.assertEqual(L.multiplier("x1.18", "x"), 1.18)
        self.assertEqual(L.multiplier("x10.00", "x"), 10)
        for bad in ("1.2", 1.2, "x", "x1.2s"):
            with self.assertRaises(L.ExportError):
                L.multiplier(bad, "x")

    def test_percent(self):
        self.assertEqual(L.percent("+25%", "x"), 0.25)
        self.assertEqual(L.percent("100%", "x"), 1)
        self.assertEqual(L.percent("0.015%", "x"), 0.00015)
        self.assertIsNone(L.percent("-", "x", dash=True))
        for bad in (0.25, "25", "+25 %x"):
            with self.assertRaises(L.ExportError):
                L.percent(bad, "x")
        self.assertEqual(L.percent_list("0.3% / 0.8%", "x"), [0.003, 0.008])
        self.assertEqual(L.percent_list("0.015% / 0.015% / 0.005%", "x"), [0.00015, 0.00015, 0.00005])

    def test_duration(self):
        self.assertEqual(L.duration("2.9 s", "x"), 2.9)
        self.assertEqual(L.duration("28 min", "x"), 1680)
        self.assertEqual(L.duration("1.8 h", "x"), 6480)
        self.assertEqual(L.duration("2 days", "x"), 172800)
        self.assertEqual(L.duration("5,369 h", "x"), 5369 * 3600)
        self.assertIsNone(L.duration("-", "x", dash=True))
        for bad in ("28", 28, "28 minutes", "about 3 days"):
            with self.assertRaises(L.ExportError):
                L.duration(bad, "x")

    def test_price_and_drops(self):
        self.assertEqual(L.price("Free", "x"), 0)
        self.assertEqual(L.price(1720000.0, "x"), 1720000)
        self.assertEqual(L.grade_drop("1 + G", "x"), {"base": 1})
        self.assertEqual(L.grade_drop("16 + G", "x"), {"base": 16})
        self.assertEqual(L.grade_drop("1 to 8 + G", "x"), {"min": 1, "max": 8})
        with self.assertRaises(L.ExportError):
            L.grade_drop("1 + H", "x")
        self.assertEqual(L.slot("Slot 10", "x"), 10)
        self.assertIsNone(L.slot("-", "x"))

    def test_effects(self):
        self.assertEqual(L.mutation_effect("Money x1.5 ", "x"), {"money": 1.5, "attack": 1, "hp": 1})
        self.assertEqual(L.mutation_effect("ATK 1.75 & HP 0.85", "x"), {"money": 1, "attack": 1.75, "hp": 0.85})
        self.assertEqual(
            L.mutation_effect("Money x1.3, ATK x1.15, HP x1.15", "x"), {"money": 1.3, "attack": 1.15, "hp": 1.15}
        )
        with self.assertRaises(L.ExportError):
            L.mutation_effect("Luck x2", "x")
        self.assertEqual(
            L.relic_stats("ATK +8%, Luck +8%, Walkspeed +2", "x"), {"attack": 0.08, "luck": 0.08, "walkspeed": 2}
        )
        with self.assertRaises(L.ExportError):
            L.relic_stats("ATK 8%", "x")

    def test_ids_and_names(self):
        self.assertEqual(L.stage_id("Sub-fight 2", "x"), "S2")
        self.assertEqual(L.stage_id("Main Boss", "x"), "Boss")
        self.assertEqual(L.tower("Tower 5", "x"), 5)
        self.assertEqual(L.camel("Blood Moon"), "BloodMoon")
        self.assertEqual(L.camel("Raid Fight Speed"), "RaidFightSpeed")


class Tables(unittest.TestCase):
    def sheet(self):
        wb = openpyxl.Workbook()
        ws = wb.active
        ws.title = "T"
        ws["A1"] = "TITLE"
        ws["A3"], ws["B3"], ws["C3"] = "Roll", "Luck power", "Notes "
        ws["A4"], ws["B4"] = "Coal Roll", "x1.0"
        ws["A5"], ws["C5"] = "Bronze Roll", "note"
        ws["A7"] = "after the blank row"
        ws["A9"] = "OTHER TABLE"
        ws["A10"], ws["B10"] = "Item", "Value"
        ws["A11"], ws["B11"] = "Luck", "+80%"
        return ws

    def test_find_by_header_until_blank(self):
        t = L.find_table(self.sheet(), ["luck  POWER", "Roll"])
        self.assertEqual(t.header_row, 3)
        self.assertEqual(t.rows, [4, 5])
        self.assertEqual(t.value(4, "Luck power"), "x1.0")
        self.assertEqual(t.value(5, "Notes"), "note")  # unrequested header in the span is addressable
        self.assertEqual(t.ref(4, "Luck power"), "T!B4")

    def test_missing_and_ambiguous(self):
        ws = self.sheet()
        with self.assertRaisesRegex(L.ExportError, "missing: 'Shop price'"):
            L.find_table(ws, ["Roll", "Shop price"])
        ws["A13"], ws["B13"] = "Item", "Value"
        ws["A14"], ws["B14"] = "x", "y"
        with self.assertRaisesRegex(L.ExportError, "ambiguous"):
            L.find_table(ws, ["Item", "Value"])
        t = L.find_table(ws, ["Item", "Value"], after="OTHER TABLE")
        self.assertEqual(t.header_row, 10)


class Ids(unittest.TestCase):
    def test_never_reused(self):
        with tempfile.TemporaryDirectory() as d:
            path = Path(d) / "ids.json"
            m = L.IdMap(path)
            self.assertEqual(m.get("Alpha *", "h", "r1"), "h001")
            self.assertEqual(m.get("Beta", "h", "r2"), "h002")
            path.write_text(m.text(), encoding="utf-8")
            self.assertNotIn("Alpha", path.read_text(encoding="utf-8"))
            m2 = L.IdMap(path)
            self.assertEqual(m2.get("alpha", "h", "r1"), "h001")  # '*' and case do not change the id
            self.assertEqual(m2.get("Gamma", "h", "r2"), "h003")  # Beta's id is never reused
            self.assertEqual(m2.orphaned("h"), ["h002"])
            with self.assertRaises(L.ExportError):
                m2.get("Gamma", "h", "r3")  # duplicate name

    def test_redaction_and_guard(self):
        L.set_redactions(["secret name"])
        self.assertEqual(L.redact("row 3: Secret  Name!"), "row 3: <redacted>!")
        L.set_redactions([])
        with tempfile.TemporaryDirectory() as d:
            p = Path(d) / "x.luau"
            p.write_text('local x = "SECRET\tname"\n', encoding="utf-8")
            hits = E.name_guard([p], [("STATS row 12", "Secret Name **")])
            self.assertEqual([h[1] for h in hits], ["STATS row 12"])
            p.write_text('local x = "nothing here"\n', encoding="utf-8")
            self.assertEqual(E.name_guard([p], [("STATS row 12", "Secret Name **")]), [])


class Luau(unittest.TestCase):
    def test_writer(self):
        self.assertEqual(L.luau({"a": 1, "b": None, "c": [1.5, "x"]}), '{ a = 1, c = { 1.5, "x" } }')
        self.assertEqual(L.luau({1: 2, 15: 10}), "{ [1] = 2, [15] = 10 }")
        self.assertEqual(L.luau(0.00005), "5e-05")
        self.assertEqual(L.luau(34_400_000_000), "34400000000")
        with self.assertRaises(L.ExportError):
            L.luau(float("nan"))


class SellSeconds(unittest.TestCase):
    def test_report_inputs(self):
        """The report's own inputs (pacing income/s, stage interval, avg money per roll) give its table."""
        income = [151, 796, 6370, 25600, 148000, 490000, 2270000, 6320000]
        interval = [2.9, 2.6, 2.4, 2.1, 1.8, 1.6, 1.3, 1.1]
        avg_money = [16.43, 37.18, 100.91, 216.41, 619, 1359, 4054, 9001]
        for tier, inc, iv, m in zip(TIERS, income, interval, avg_money):
            self.assertAlmostEqual(E.sell_seconds(0.05, inc, iv, m), EXPECTED_SELL[tier], delta=0.1, msg=tier)


@unittest.skipUnless(os.environ.get("BALANCING_XLSX"), "set BALANCING_XLSX to run against the sheet")
class AgainstSheet(unittest.TestCase):
    def test_sell_seconds_from_sheet(self):
        wb = L.load(os.environ["BALANCING_XLSX"])
        tiers, odds_rows, pacing, exponent, split, has_assumed = E.read_roll_shop(wb)
        ids = [t["id"] for t in tiers]
        with tempfile.TemporaryDirectory() as d:
            idmap = L.IdMap(Path(d) / "ids.json")
            chars, _, _, _ = E.export_characters(wb, ids, {t: odds_rows[t][0] for t in ids}, idmap)
        shop = E.build_roll_shop(tiers, odds_rows, pacing, exponent, split, has_assumed, chars, 0.05)
        for t in shop["tiers"]:
            self.assertAlmostEqual(t["sellSeconds"], EXPECTED_SELL[t["id"]], delta=0.1, msg=t["id"])


if __name__ == "__main__":
    unittest.main()
