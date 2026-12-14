#!/usr/bin/env bash
# Build the Open Food Facts product database and copy it into the Strength app on a USB-connected
# iPhone. The app reads it from Application Support/FoodData/products.sqlite (FoodDataLocation).
#
#   scripts/install-food-data.sh            download (if missing), build (if stale), push
#   scripts/install-food-data.sh --no-push  download and build only
#
# Needs: curl, python3, afcclient (libimobiledevice). The phone must be unlocked and trusted.
# The app must already be installed (the push writes into its container; it never installs,
# uninstalls or replaces the app, and only ever touches files inside FoodData/).
set -euo pipefail

APP_ID="${STRENGTH_APP_ID:-XTL-5S7UXA9GH7.com.sasha.strength}"
CSV_URL="https://static.openfoodfacts.org/data/en.openfoodfacts.org.products.csv.gz"
CACHE="${STRENGTH_FOOD_CACHE:-$HOME/.cache/strength-food-data}"
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CSV="$CACHE/en.openfoodfacts.org.products.csv.gz"
DB="$CACHE/products.sqlite"
REMOTE_DIR="Library/Application Support/FoodData"
PUSH=1
[[ "${1:-}" == "--no-push" ]] && PUSH=0

mkdir -p "$CACHE/download"

# 1. Download (about 1.5 GB). Untrusted data: it stays in the cache dir and is only ever passed
#    as a path argument. `.part` + rename, so an interrupted download is resumed, never mistaken
#    for a complete one.
if [[ ! -f "$CSV" ]]; then
    echo "Downloading $CSV_URL"
    curl -fL --retry 5 -C - -o "$CACHE/download/products.csv.gz.part" "$CSV_URL"
    if ! gzip -t "$CACHE/download/products.csv.gz.part"; then
        rm -f "$CACHE/download/products.csv.gz.part"
        echo "Download was corrupt, run again" >&2
        exit 1
    fi
    mv "$CACHE/download/products.csv.gz.part" "$CSV"
fi

# 2. Build (rebuilt only when the export is newer than the database).
if [[ ! -f "$DB" || "$CSV" -nt "$DB" ]]; then
    echo "Building $DB"
    python3 -I "$REPO/scripts/build-off.py" "$CSV" "$DB"
fi
size=$(stat -c%s "$DB")
echo "Built: $DB ($size bytes, $(awk "BEGIN{printf \"%.1f\", $size/1000000}") MB)"
[[ $PUSH == 1 ]] || exit 0

# 3. Push. afcclient exits 0 even on failure, so every step's output is checked for "Error".
afc() {
    local out
    out=$(afcclient --container "$APP_ID" -- "$@" 2>&1) || { echo "$out" >&2; return 1; }
    if grep -qiE 'error|could not|failed|lockdown|mux' <<<"$out"; then
        echo "$out" >&2
        return 1
    fi
    printf '%s' "$out"
}

if ! afc ls Library >/dev/null; then
    echo "Phone not reachable (unlock it, trust this computer, check the cable), then rerun:" >&2
    echo "  $REPO/scripts/install-food-data.sh" >&2
    exit 2
fi

afc mkdir "Library/Application Support" >/dev/null
afc mkdir "$REMOTE_DIR" >/dev/null
# A stale partial upload from an earlier run; the only file this script ever deletes.
afcclient --container "$APP_ID" -- rm "$REMOTE_DIR/products.sqlite.part" >/dev/null 2>&1 || true
echo "Uploading to $REMOTE_DIR/products.sqlite.part"
afc put "$DB" "$REMOTE_DIR/products.sqlite.part" >/dev/null

remote_size() { afc info "$1" | sed -n 's/.*"st_size": *\([0-9]*\).*/\1/p'; }
uploaded=$(remote_size "$REMOTE_DIR/products.sqlite.part")
if [[ "$uploaded" != "$size" ]]; then
    echo "Upload incomplete: phone has ${uploaded:-nothing} of $size bytes; rerun the script." >&2
    exit 1
fi
# AFC rename replaces the old file in one step, so the app never sees a half-written database.
afc mv "$REMOTE_DIR/products.sqlite.part" "$REMOTE_DIR/products.sqlite" >/dev/null
final=$(remote_size "$REMOTE_DIR/products.sqlite")
[[ "$final" == "$size" ]] || { echo "Rename failed: products.sqlite is ${final:-missing}" >&2; exit 1; }

echo "Installed on phone: $REMOTE_DIR/products.sqlite ($final bytes, $(awk "BEGIN{printf \"%.1f\", $final/1000000}") MB)"
echo "Open the app (or bring it to the front) to pick it up."
