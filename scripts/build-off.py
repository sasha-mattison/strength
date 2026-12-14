#!/usr/bin/env python3
"""Build the barcode product database (per 100 g) from the Open Food Facts CSV export (ODbL).

Real build (Task 9 hosts the result next to the model):

    curl -LO https://static.openfoodfacts.org/data/en.openfoodfacts.org.products.csv.gz
    python3 -I scripts/build-off.py en.openfoodfacts.org.products.csv.gz products.sqlite

Usage: python3 -I scripts/build-off.py INPUT.csv[.gz] OUTPUT.sqlite [--max-mb N]

Streams the tab-separated export row by row (gzip or plain), so memory stays flat. Keeps
products whose countries_tags include en:united-states and that have energy-kcal_100g, and
writes table product(barcode TEXT PRIMARY KEY, name, brand, kcal, protein, carbs, fat, fiber,
sugar, sodiumMg, servingGrams, servingLabel), then PRAGMA page_size=4096; VACUUM. If the file is
over --max-mb (default 150), products missing protein, carbs or fat are dropped.

Barcodes use the same canonical form as StrengthCore's Barcode.normalized: digits only, a
12-digit UPC-A gets a leading 0 (EAN-13), 14-digit GTINs with a leading 0 lose it; 8 and 13
digits are kept; anything else is skipped.
"""
import csv
import gzip
import math
import os
import sqlite3
import sys

COUNTRY = "en:united-states"
BATCH = 10_000


def normalized(code):
    digits = "".join(c for c in code if c.isdigit())
    if len(digits) == 14 and digits.startswith("0"):
        digits = digits[1:]
    if len(digits) == 12:
        digits = "0" + digits
    return digits if len(digits) in (8, 13) else None


def number(text, lo, hi):
    try:
        v = float(text)
    except (TypeError, ValueError):
        return None
    return v if math.isfinite(v) and lo <= v <= hi else None


def text(value, limit):
    value = (value or "").strip()
    return value[:limit] if value else None


def rows(path):
    if path.endswith(".gz"):
        f = gzip.open(path, "rt", encoding="utf-8", errors="replace", newline="")
    else:
        f = open(path, encoding="utf-8", errors="replace", newline="")
    with f:
        # OFF's export is not CSV-quoted: a stray '"' must not swallow the following lines.
        for r in csv.DictReader(f, delimiter="\t", quoting=csv.QUOTE_NONE):
            yield r


def product(r):
    if COUNTRY not in (r.get("countries_tags") or "").split(","):
        return None
    kcal = number(r.get("energy-kcal_100g"), 0, 1000)
    barcode = normalized(r.get("code") or "")
    name = text(r.get("product_name"), 200)
    if kcal is None or barcode is None or name is None:
        return None
    brand = text((r.get("brands") or "").split(",")[0], 100)
    macro = lambda key: number(r.get(key), 0, 100)
    sodium = number(r.get("sodium_100g"), 0, 100)
    serving = number(r.get("serving_quantity"), 0.1, 5000)
    return (barcode, name, brand, kcal, macro("proteins_100g"), macro("carbohydrates_100g"),
            macro("fat_100g"), macro("fiber_100g"), macro("sugars_100g"),
            None if sodium is None else round(sodium * 1000, 1), serving, text(r.get("serving_size"), 60))


def size_mb(path):
    return os.path.getsize(path) / 1_000_000


def main():
    args = sys.argv[1:]
    max_mb = 150.0
    if "--max-mb" in args:
        i = args.index("--max-mb")
        max_mb = float(args[i + 1])
        del args[i:i + 2]
    if len(args) != 2:
        sys.exit(__doc__)
    src, out = args
    tmp = out + ".tmp"
    if os.path.exists(tmp):
        os.remove(tmp)
    csv.field_size_limit(2**31 - 1)

    db = sqlite3.connect(tmp)
    db.execute("PRAGMA page_size=4096")
    db.execute("""CREATE TABLE product(barcode TEXT PRIMARY KEY, name TEXT NOT NULL, brand TEXT,
        kcal REAL NOT NULL, protein REAL, carbs REAL, fat REAL, fiber REAL, sugar REAL, sodiumMg REAL,
        servingGrams REAL, servingLabel TEXT)""")
    seen = kept = 0
    batch = []
    for r in rows(src):
        seen += 1
        p = product(r)
        if p is None:
            continue
        batch.append(p)
        if len(batch) >= BATCH:
            db.executemany("INSERT OR IGNORE INTO product VALUES (?,?,?,?,?,?,?,?,?,?,?,?)", batch)
            db.commit()
            batch.clear()
    db.executemany("INSERT OR IGNORE INTO product VALUES (?,?,?,?,?,?,?,?,?,?,?,?)", batch)
    db.commit()
    kept = db.execute("SELECT COUNT(*) FROM product").fetchone()[0]
    db.execute("VACUUM")
    print(f"read {seen} rows, kept {kept} products, {size_mb(tmp):.2f} MB")
    if size_mb(tmp) > max_mb:
        db.execute("DELETE FROM product WHERE protein IS NULL OR carbs IS NULL OR fat IS NULL")
        db.commit()
        db.execute("VACUUM")
        kept = db.execute("SELECT COUNT(*) FROM product").fetchone()[0]
        print(f"over {max_mb:g} MB: dropped products missing protein, carbs or fat; "
              f"kept {kept} products, {size_mb(tmp):.2f} MB")
    db.close()
    os.replace(tmp, out)
    if size_mb(out) > max_mb:
        sys.exit(f"still over {max_mb:g} MB")


if __name__ == "__main__":
    main()
