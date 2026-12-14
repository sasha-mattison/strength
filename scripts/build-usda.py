#!/usr/bin/env python3
"""Build the bundled USDA food list (per 100 g) from FoodData Central bulk JSON (public domain).

Usage: python3 -I scripts/build-usda.py OUTPUT.json [DOWNLOAD_DIR]

Downloads the Foundation Foods and SR Legacy JSON zips into DOWNLOAD_DIR (a fresh temp dir by
default; zips already there are reused), then writes a compact JSON array of
{name, kcal, protein, carbs, fat, fiber, sugar, sodiumMg, servingGrams, servingLabel}.
Foods without energy are dropped; null fields are omitted.
"""
import json
import os
import sys
import tempfile
import urllib.request
import zipfile

BASE = "https://fdc.nal.usda.gov/fdc-datasets/"
SOURCES = [  # Foundation first so it wins name collisions with SR Legacy.
    ("FoodData_Central_foundation_food_json_2026-10-29.zip", "FoundationFoods"),
    ("FoodData_Central_sr_legacy_food_json_2018-04.zip", "SRLegacyFoods"),
]
MAX_JSON_BYTES = 1 << 30


def load(zip_path, key):
    with zipfile.ZipFile(zip_path) as z:
        members = [i for i in z.infolist() if i.filename.endswith(".json")]
        if len(members) != 1 or members[0].file_size > MAX_JSON_BYTES:
            sys.exit(f"unexpected contents in {zip_path}")
        with z.open(members[0]) as f:
            return json.load(f)[key]


def nutrients(food):
    out = {}
    for n in food.get("foodNutrients", []):
        nid, amount = n.get("nutrient", {}).get("id"), n.get("amount")
        if nid is not None and amount is not None:
            out[nid] = amount
    return out


def serving(food):
    portions = [p for p in food.get("foodPortions", []) if (p.get("gramWeight") or 0) > 0
                and (p.get("measureUnit") or {}).get("name") != "RACC"]  # RACC is a regulatory label, not a unit
    if not portions:
        return None, None
    p = portions[0]
    unit = (p.get("measureUnit") or {}).get("name", "")
    if unit in ("", "undetermined"):
        unit = ""
    desc = " ".join(s for s in (unit, (p.get("modifier") or "").strip()) if s)
    amount = p.get("amount") or p.get("value") or 1
    amount = int(amount) if float(amount).is_integer() else round(amount, 2)
    label = f"{amount} {desc}".strip() if desc else f"{amount} serving"
    return round(p["gramWeight"], 1), label


def nonneg(x):
    return None if x is None else max(x, 0)


def convert(food):
    n = nutrients(food)
    kcal = n.get(1008, n.get(2047, n.get(2048)))
    if kcal is None:
        return None
    row = {
        "name": food["description"].strip(),
        "kcal": round(max(kcal, 0), 1),
        "protein": round(max(n.get(1003, 0), 0), 2),
        "carbs": round(max(n.get(1005, 0), 0), 2),
        "fat": round(max(n.get(1004, 0), 0), 2),
        "fiber": nonneg(n.get(1079)),
        "sugar": nonneg(n.get(2000)),
        "sodiumMg": nonneg(n.get(1093)),
    }
    for k in ("fiber", "sugar", "sodiumMg"):
        if row[k] is not None:
            row[k] = round(row[k], 2)
    row["servingGrams"], row["servingLabel"] = serving(food)
    return {k: v for k, v in row.items() if v is not None}


def main():
    if len(sys.argv) not in (2, 3):
        sys.exit(__doc__)
    out_path = sys.argv[1]
    dl = sys.argv[2] if len(sys.argv) == 3 else tempfile.mkdtemp(prefix="usda-")
    os.makedirs(dl, exist_ok=True)
    seen, rows = set(), []
    for fname, key in SOURCES:
        path = os.path.join(dl, fname)
        if not os.path.exists(path):
            print("downloading", fname, file=sys.stderr)
            urllib.request.urlretrieve(BASE + fname, path)
        for food in load(path, key):
            row = convert(food)
            if row is None or row["name"].lower() in seen:
                continue
            seen.add(row["name"].lower())
            rows.append(row)
    with open(out_path, "w", encoding="utf-8") as f:
        json.dump(rows, f, ensure_ascii=False, separators=(",", ":"))
    print(f"{len(rows)} foods, {os.path.getsize(out_path) / 1e6:.2f} MB -> {out_path}")


if __name__ == "__main__":
    main()
