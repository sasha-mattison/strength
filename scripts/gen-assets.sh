#!/usr/bin/env bash
# Rasterizes Design/ exports into app resources. Re-run after updating Design/.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT=Sources/Strength/Resources
mkdir -p "$OUT/Icons" "$OUT/Illustrations" AppIconFiles

# 24pt icons and set-type badges at @3x
for f in Design/icons/*.svg; do
  n=$(basename "$f" .svg)
  rsvg-convert -w 72 -h 72 "$f" -o "$OUT/Icons/$n@3x.png"
done

# Empty-state illustrations (240×160 pt) at @3x
for f in Design/illustrations/*.svg; do
  n=$(basename "$f" .svg)
  rsvg-convert -w 720 -h 480 "$f" -o "$OUT/Illustrations/$n@3x.png"
done

# Home-screen icons: 60pt @2x/@3x for the primary and every alternate in Design/AppIcons.
resize() { # src.png size dst.png
  local b64; b64=$(base64 -w0 "$1")
  printf '<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="%s" height="%s"><image width="%s" height="%s" xlink:href="data:image/png;base64,%s"/></svg>' "$2" "$2" "$2" "$2" "$b64" \
    | rsvg-convert -b white -o "$3"
}
rm -f AppIconFiles/*.png
resize Design/AppIcon.png 120 AppIconFiles/AppIcon60x60@2x.png
resize Design/AppIcon.png 180 AppIconFiles/AppIcon60x60@3x.png
if [ -d Design/AppIcons ]; then
  for f in Design/AppIcons/AppIcon-*.png; do
    [ -e "$f" ] || continue
    n=$(basename "$f" .png)
    resize "$f" 120 "AppIconFiles/${n}60x60@2x.png"
    resize "$f" 180 "AppIconFiles/${n}60x60@3x.png"
  done
fi
echo "Generated: $(ls "$OUT/Icons" | wc -l) icons, $(ls "$OUT/Illustrations" | wc -l) illustrations, $(ls AppIconFiles | wc -l) app icon files"

# Info.plist (CFBundleIcons) + xtool.yml resources for every icon present.
python3 -I - <<'PY'
import os, plistlib
meta = {  # file suffix -> (display name, subtitle, order)
    "Dark": ("Plate S Dark", "Orange on black", 1),
    "Tinted": ("Graphite", "Grey on graphite", 2),
    "Chalk": ("Chalk", "Green on off-white", 3),
    "Iron": ("Iron", "Orange on slate", 4),
    "Barbell": ("Loaded Bar", "Plated barbell", 5),
    "Grid": ("Heat Grid", "Rising heatmap", 6),
}
alts = {}
for f in sorted(os.listdir("AppIconFiles")):
    if f.startswith("AppIcon-") and f.endswith("60x60@3x.png"):
        key = f[len("AppIcon-"):-len("60x60@3x.png")]
        name, sub, order = meta.get(key, (key, "", 99))
        alts[key] = {"CFBundleIconFiles": [f"AppIcon-{key}60x60"], "UIPrerenderedIcon": False,
                     "StrengthDisplayName": name, "StrengthSubtitle": sub, "StrengthOrder": order}
info = {"CFBundleIcons": {
    "CFBundlePrimaryIcon": {"CFBundleIconFiles": ["AppIcon60x60"], "UIPrerenderedIcon": False,
                            "StrengthDisplayName": "Plate S", "StrengthSubtitle": "Default"},
    "CFBundleAlternateIcons": alts},
    "NSCameraUsageDescription": "Scan barcodes, nutrition labels and meals.",
    "NSPhotoLibraryUsageDescription": "Pick a meal photo to estimate its nutrition."}
with open("Info.plist", "wb") as fh:
    plistlib.dump(info, fh)
lines = ["version: 1", "bundleID: com.sasha.strength", "product: Strength",
         "iconPath: Design/AppIcon.png", "infoPath: Info.plist", "resources:"]
lines += [f"  - AppIconFiles/{f}" for f in sorted(os.listdir("AppIconFiles"))]
open("xtool.yml", "w").write("\n".join(lines) + "\n")
print("Alternate icons:", ", ".join(alts) or "none")
PY
