"""Helpers for tools/export_balancing.py: strict text parsers, header-based table lookup, opaque id maps,
console redaction and a small Luau literal writer. No sheet layout knowledge lives here.

Everything that reads a cell takes a `where` string (sheet!cell) so an error points at the cell, never at a
character name. Parsers never guess: anything they do not recognise raises ExportError.
"""

import hashlib
import json
import re
from decimal import Decimal, InvalidOperation

import openpyxl
from openpyxl.utils import get_column_letter


class ExportError(Exception):
    pass


# --------------------------------------------------------------------------------------------------
# Console output. Every line the exporter prints goes through say(), which blanks any working name, so
# a name can never reach a terminal log even if a parser error quotes a cell.
# --------------------------------------------------------------------------------------------------

_REDACT: list = []


def set_redactions(names):
    """names: iterable of normalised (lowercase, single-spaced, no '*') names to blank in console output."""
    _REDACT.clear()
    for n in sorted(set(names), key=len, reverse=True):
        if n:
            _REDACT.append(re.compile(re.escape(n).replace(r"\ ", r"\s+"), re.IGNORECASE))


def redact(text):
    text = str(text)
    for pattern in _REDACT:
        text = pattern.sub("<redacted>", text)
    return text


def say(*parts):
    print(redact(" ".join(str(p) for p in parts)))


# --------------------------------------------------------------------------------------------------
# Strict parsers. Each returns a Python number (int when whole) or raises ExportError naming the cell.
# --------------------------------------------------------------------------------------------------

SUFFIX = {"K": 10**3, "M": 10**6, "B": 10**9, "T": 10**12}
NUM = r"\d+(?:\.\d+)?"


def tidy(d):
    """Decimal -> int when whole, else float (via str so 0.0035 stays 0.0035)."""
    d = Decimal(d)
    if d == d.to_integral_value():
        return int(d)
    return float(str(d.normalize()))


def _dec(text, where):
    try:
        return Decimal(text)
    except InvalidOperation:
        raise ExportError(f"{where}: unreadable number {text!r}") from None


def is_blank(v):
    return v is None or (isinstance(v, str) and v.strip() == "")


def is_dash(v):
    return isinstance(v, str) and v.strip() in ("-", "\u2013", "\u2014")


def number(v, where, dash=False):
    """A plain number: a numeric cell, '1,000', '2.08K', '13.1B'. dash=True turns '-' into None."""
    if dash and is_dash(v):
        return None
    if isinstance(v, bool) or is_blank(v):
        raise ExportError(f"{where}: expected a number, got {'an empty cell' if is_blank(v) else repr(v)}")
    if isinstance(v, (int, float)):
        return tidy(Decimal(str(v)))
    s = v.strip()
    m = re.fullmatch(r"(\d{1,3}(?:,\d{3})+)(\.\d+)?", s)
    if m:
        return tidy(_dec(s.replace(",", ""), where))
    m = re.fullmatch(rf"({NUM})\s*([KMBT])", s)
    if m:
        return tidy(_dec(m.group(1), where) * SUFFIX[m.group(2)])
    if re.fullmatch(rf"-?{NUM}", s):
        return tidy(_dec(s, where))
    raise ExportError(f"{where}: unreadable number {v!r}")


def integer(v, where):
    n = number(v, where)
    if not isinstance(n, int):
        raise ExportError(f"{where}: expected a whole number, got {v!r}")
    return n


def multiplier(v, where):
    """'x1.0', 'x1.18', 'x10.00' -> float/int. A bare number is NOT accepted (the sheet always writes the x)."""
    if isinstance(v, str):
        m = re.fullmatch(rf"x\s*({NUM})", v.strip())
        if m:
            return tidy(_dec(m.group(1), where))
    raise ExportError(f"{where}: expected a multiplier like 'x1.2', got {v!r}")


def percent(v, where, dash=False, signed=None):
    """'+25%', '20%', '0.015%' -> fraction (0.25). A numeric cell is NOT accepted (ambiguous 0.25 vs 25).
    signed=True requires a leading '+', signed=None allows either."""
    if dash and is_dash(v):
        return None
    if isinstance(v, str):
        m = re.fullmatch(rf"([+-]?)({NUM})\s*%", v.strip())
        if m and not (signed and m.group(1) != "+"):
            value = _dec(m.group(2), where) / 100
            return tidy(-value if m.group(1) == "-" else value)
    raise ExportError(f"{where}: expected a percentage like '+25%', got {v!r}")


def fraction(v, where, dash=False):
    """A probability stored as a numeric cell (0.005) or written as text ('0.5%')."""
    if dash and is_dash(v):
        return None
    if isinstance(v, (int, float)) and not isinstance(v, bool):
        f = number(v, where)
        if not 0 <= f <= 1:
            raise ExportError(f"{where}: probability {v!r} is outside 0..1")
        return f
    return percent(v, where)


def percent_list(v, where):
    """'0.3% / 0.8%' -> [0.003, 0.008]."""
    if not isinstance(v, str):
        raise ExportError(f"{where}: expected 'a% / b%', got {v!r}")
    return [percent(part, where) for part in v.split("/")]


UNITS = {"s": 1, "sec": 1, "min": 60, "h": 3600, "day": 86400, "days": 86400}


def duration(v, where, dash=False):
    """'2.9 s', '28 min', '1.8 h', '2 days', '5,369 h' -> seconds (int when whole)."""
    if dash and is_dash(v):
        return None
    if isinstance(v, str):
        m = re.fullmatch(r"([\d,]+(?:\.\d+)?)\s*(s|sec|min|h|days?)", v.strip())
        if m:
            amount = number(m.group(1), where)
            return tidy(Decimal(str(amount)) * UNITS[m.group(2)])
    raise ExportError(f"{where}: expected a duration like '28 min' or '1.8 h', got {v!r}")


def price(v, where):
    """'Free' -> 0, else a number."""
    if isinstance(v, str) and v.strip().lower() == "free":
        return 0
    return number(v, where)


def grade_drop(v, where):
    """'1 + G' -> {base = 1}; '1 to 8 + G' -> {min = 1, max = 8}. G = Grade Obtainment level, always added."""
    if isinstance(v, str):
        s = v.strip()
        m = re.fullmatch(r"(\d+)\s*\+\s*G", s)
        if m:
            return {"base": int(m.group(1))}
        m = re.fullmatch(r"(\d+)\s*to\s*(\d+)\s*\+\s*G", s)
        if m:
            return {"min": int(m.group(1)), "max": int(m.group(2))}
    raise ExportError(f"{where}: expected a grade drop like '1 + G' or '1 to 8 + G', got {v!r}")


def slot(v, where):
    """'Slot 2' -> 2, '-' -> None."""
    if is_dash(v):
        return None
    if isinstance(v, str):
        m = re.fullmatch(r"Slot\s+(\d+)", v.strip(), re.IGNORECASE)
        if m:
            return int(m.group(1))
    raise ExportError(f"{where}: expected 'Slot N' or '-', got {v!r}")


STAT_KEYS = {"money": "money", "atk": "attack", "hp": "hp"}


def mutation_effect(v, where):
    """'Money x1.3, ATK x1.15, HP x1.15' / 'ATK 1.4 & HP x1.4' -> {money, attack, hp} (missing stats = 1)."""
    if not isinstance(v, str) or not v.strip():
        raise ExportError(f"{where}: expected a mutation effect, got {v!r}")
    out = {"money": 1, "attack": 1, "hp": 1}
    seen = set()
    for part in re.split(r"\s*[,&]\s*", v.strip()):
        m = re.fullmatch(rf"(Money|ATK|HP)\s*x?\s*({NUM})", part, re.IGNORECASE)
        if not m:
            raise ExportError(f"{where}: unreadable mutation effect part {part!r} in {v!r}")
        key = STAT_KEYS[m.group(1).lower()]
        if key in seen:
            raise ExportError(f"{where}: {key} listed twice in {v!r}")
        seen.add(key)
        out[key] = tidy(_dec(m.group(2), where))
    return out


RELIC_STAT_KEYS = {"atk": "attack", "luck": "luck", "walkspeed": "walkspeed", "hp": "hp"}


def relic_stats(v, where):
    """'ATK +8%, Luck +5%, Walkspeed +2' -> {attack = 0.08, luck = 0.05, walkspeed = 2} (percent -> fraction,
    flat numbers stay flat)."""
    if not isinstance(v, str):
        raise ExportError(f"{where}: expected relic stats, got {v!r}")
    out = {}
    for part in v.split(","):
        m = re.fullmatch(rf"\s*(ATK|Luck|Walkspeed|HP)\s*\+({NUM})(%?)\s*", part, re.IGNORECASE)
        if not m:
            raise ExportError(f"{where}: unreadable relic stat {part!r} in {v!r}")
        amount = _dec(m.group(2), where)
        out[RELIC_STAT_KEYS[m.group(1).lower()]] = tidy(amount / 100 if m.group(3) else amount)
    return out


def tier_rarity(v, where, tiers, rarities):
    """'Bronze Epic' -> ('Bronze', 'Epic'), both validated."""
    if isinstance(v, str):
        parts = v.split()
        if len(parts) == 2 and parts[0] in tiers and parts[1] in rarities:
            return parts[0], parts[1]
    raise ExportError(f"{where}: expected '<Tier> <Rarity>', got {v!r}")


def tower(v, where):
    """'Tower 3' -> 3."""
    if isinstance(v, str):
        m = re.fullmatch(r"Tower\s+(\d+)", v.strip())
        if m:
            return int(m.group(1))
    raise ExportError(f"{where}: expected 'Tower N', got {v!r}")


def stage_id(v, where):
    """'Sub-fight 2' -> 'S2', 'Main Boss' -> 'Boss'."""
    if isinstance(v, str):
        s = v.strip()
        m = re.fullmatch(r"Sub-fight\s+(\d+)", s, re.IGNORECASE)
        if m:
            return f"S{m.group(1)}"
        if s.lower() == "main boss":
            return "Boss"
    raise ExportError(f"{where}: expected 'Sub-fight N' or 'Main Boss', got {v!r}")


def search(pattern, text, where, what, flags=0):
    """Regex search on a note; fail loudly if the note no longer says what the export relies on."""
    m = re.search(pattern, text or "", flags)
    if not m:
        raise ExportError(f"{where}: could not find {what} in the note (pattern {pattern!r})")
    return m


def camel(name):
    """'Luck Power' -> 'LuckPower', 'Blood Moon' -> 'BloodMoon'."""
    return "".join(w[:1].upper() + w[1:] for w in re.split(r"[^A-Za-z0-9]+", name) if w)


# --------------------------------------------------------------------------------------------------
# Header-based table lookup.
# --------------------------------------------------------------------------------------------------


def norm(v):
    return " ".join(str(v).split()).lower() if v is not None else ""


class Table:
    """A table found by its header row. rows = sheet row numbers from the row below the header down to (not
    including) the first fully blank row."""

    def __init__(self, ws, header_row, cols, span, rows, label):
        self.ws, self.header_row, self.cols, self.span, self.rows, self.label = ws, header_row, cols, span, rows, label

    def col(self, header):
        return self.cols[norm(header)]

    def value(self, row, header):
        return self.ws.cell(row, self.col(header)).value

    def ref(self, row, header):
        return f"{self.ws.title}!{get_column_letter(self.col(header))}{row}"

    def cell(self, row, header):
        """(value, where) for a parser call."""
        return self.value(row, header), self.ref(row, header)

    def headers(self):
        """All non-empty header cells in the span, left to right: [(col, text)]."""
        out = []
        for c in range(self.span[0], self.span[1] + 1):
            v = self.ws.cell(self.header_row, c).value
            if not is_blank(v):
                out.append((c, str(v).strip()))
        return out


def find_cell(ws, startswith, case=False):
    """The one cell whose text starts with `startswith` (spacing ignored; case too unless case=True). Error if
    none or several."""
    fold = (lambda v: " ".join(str(v).split())) if case else norm
    want = fold(startswith)
    hits = [c for row in ws.iter_rows() for c in row if isinstance(c.value, str) and fold(c.value).startswith(want)]
    if not hits:
        raise ExportError(f"{ws.title}: no cell starting with {startswith!r} (title or note missing or renamed)")
    if len(hits) > 1:
        refs = ", ".join(c.coordinate for c in hits)
        raise ExportError(f"{ws.title}: {startswith!r} is ambiguous (cells {refs})")
    return hits[0]


def find_table(ws, headers, after=None, label=None):
    """Find the row holding every header in `headers` (exact text, case and spacing ignored). With `after`, the
    first such row below the title cell starting with that text (case-sensitive: titles are upper case);
    otherwise the row must be unique in the tab."""
    want = [norm(h) for h in headers]
    label = label or f"{ws.title} table [{' | '.join(headers)}]"
    start = find_cell(ws, after, case=True).row + 1 if after else 1
    candidates = []
    for r in range(start, ws.max_row + 1):
        texts = {}
        for c in range(1, ws.max_column + 1):
            v = ws.cell(r, c).value
            if isinstance(v, str):
                texts.setdefault(norm(v), c)
        if all(w in texts for w in want):
            candidates.append((r, {w: texts[w] for w in want}))
            if after:
                break
    if not candidates:
        missing = []
        for w, h in zip(want, headers):
            if not any(norm(c.value) == w for row in ws.iter_rows(min_row=start) for c in row):
                missing.append(h)
        detail = f" (missing: {', '.join(repr(m) for m in missing)})" if missing else " (headers not on one row)"
        raise ExportError(f"{label}: header row not found{detail}")
    if len(candidates) > 1:
        raise ExportError(f"{label}: header row is ambiguous (rows {', '.join(str(c[0]) for c in candidates)})")
    header_row, cols = candidates[0]
    first = min(cols.values())
    last = max(cols.values())
    # extend the span over neighbouring non-empty header cells so blank-row detection sees the whole table
    while first > 1 and not is_blank(ws.cell(header_row, first - 1).value):
        first -= 1
    while last < ws.max_column and not is_blank(ws.cell(header_row, last + 1).value):
        last += 1
    for c in range(first, last + 1):  # every header in the span is addressable, requested ones win on clashes
        v = ws.cell(header_row, c).value
        if isinstance(v, str):
            cols.setdefault(norm(v), c)
    rows = []
    r = header_row + 1
    while r <= ws.max_row and any(not is_blank(ws.cell(r, c).value) for c in range(first, last + 1)):
        rows.append(r)
        r += 1
    if not rows:
        raise ExportError(f"{label}: header found on row {header_row} but no rows under it")
    return Table(ws, header_row, cols, (first, last), rows, label)


# --------------------------------------------------------------------------------------------------
# Opaque ids. A map file stores sha256(normalised name) -> id, so git holds hashes, never names. Ids are
# never reused: an id leaves the sheet but stays in the map, and new ids continue after the highest ever used.
# --------------------------------------------------------------------------------------------------


def normalise_name(name):
    return " ".join(str(name).replace("*", "").split()).lower()


def name_hash(name):
    return hashlib.sha256(normalise_name(name).encode("utf-8")).hexdigest()


class IdMap:
    def __init__(self, path):
        self.path = path
        self.map = json.loads(path.read_text(encoding="utf-8")) if path.exists() else {}
        self.new = []
        self.seen = set()

    def get(self, name, prefix, where):
        h = name_hash(name)
        if h in self.seen:
            raise ExportError(f"{where}: duplicate name (same normalised name as an earlier row)")
        self.seen.add(h)
        if h not in self.map:
            used = [int(v[len(prefix) :]) for v in self.map.values() if re.fullmatch(rf"{prefix}\d+", v)]
            self.map[h] = f"{prefix}{(max(used) + 1) if used else 1:03d}"
            self.new.append(f"{self.map[h]} ({where})")
        elif not self.map[h].startswith(prefix):
            raise ExportError(f"{where}: name already mapped to {self.map[h]}, not a {prefix} id")
        return self.map[h]

    def orphaned(self, prefix):
        return sorted(v for k, v in self.map.items() if k not in self.seen and v.startswith(prefix))

    def text(self):
        ordered = dict(sorted(self.map.items(), key=lambda kv: (re.sub(r"\d", "", kv[1]), kv[1])))
        return json.dumps(ordered, indent=1) + "\n"


# --------------------------------------------------------------------------------------------------
# Luau literal writer. Values: dict (ordered, identifier keys or [n] for int keys), list, str, bool, int,
# float, None (omitted from dicts). stylua reformats the result afterwards.
# --------------------------------------------------------------------------------------------------

IDENT = re.compile(r"[A-Za-z_][A-Za-z0-9_]*\Z")
LUAU_KEYWORDS = {
    "and", "break", "do", "else", "elseif", "end", "false", "for", "function", "if", "in", "local", "nil", "not",
    "or", "repeat", "return", "then", "true", "until", "while", "continue", "type", "export",
}  # fmt: skip


def luau_number(v):
    if isinstance(v, bool):
        raise TypeError("bool is not a number")
    if isinstance(v, int):
        return str(v)
    if v != v or v in (float("inf"), float("-inf")):
        raise ExportError(f"refusing to write non-finite number {v!r}")
    text = repr(float(v))
    return text[:-2] if text.endswith(".0") else text


def luau_string(s):
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n") + '"'


def luau(v, indent=0):
    pad = "\t" * (indent + 1)
    end = "\t" * indent
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, (int, float)):
        return luau_number(v)
    if isinstance(v, str):
        return luau_string(v)
    if isinstance(v, list):
        if not v:
            return "{}"
        if all(isinstance(x, (int, float, str, bool)) for x in v):
            return "{ " + ", ".join(luau(x) for x in v) + " }"
        return "{\n" + "".join(f"{pad}{luau(x, indent + 1)},\n" for x in v) + end + "}"
    if isinstance(v, dict):
        items = [(k, x) for k, x in v.items() if x is not None]
        if not items:
            return "{}"
        parts = []
        for k, x in items:
            if isinstance(k, int):
                key = f"[{k}]"
            elif IDENT.match(k) and k not in LUAU_KEYWORDS:
                key = k
            else:
                key = f"[{luau_string(k)}]"
            parts.append(f"{key} = {luau(x, indent + 1)}")
        flat = "{ " + ", ".join(parts) + " }"
        if "\n" not in flat and len(flat) + indent * 4 < 100:
            return flat
        return "{\n" + "".join(f"{pad}{p},\n" for p in parts) + end + "}"
    raise TypeError(f"cannot write {type(v).__name__} to Luau")


DEEP_FREEZE = """local function deepFreeze<T>(value: T): T
	local t = value :: any
	if type(t) == "table" and not table.isfrozen(t) then
		for _, child in t do
			deepFreeze(child)
		end
		table.freeze(t)
	end
	return value
end"""


def generated_file(tab_label, description, types, type_name, data):
    """A complete generated module: header, types, frozen data table, return."""
    head = [
        "--!strict",
        f"-- GENERATED by tools/export_balancing.py from the balancing sheet ({tab_label}).",
        "-- Do not edit by hand: change the sheet and re-run the script.",
    ]
    head += [f"-- {line}" if line else "--" for line in description]
    return (
        "\n".join(head)
        + "\n\n"
        + types.strip("\n")
        + "\n\n"
        + DEEP_FREEZE
        + "\n\n"
        + f"local data: {type_name} = {luau(data)}\n\nreturn deepFreeze(data)\n"
    )


def load(path):
    return openpyxl.load_workbook(path)
