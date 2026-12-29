#!/bin/bash
# Renders assets/mark.png and assets/menubar.svg into the app icon, asset catalogue and in-app
# images.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
assets="$root/assets"
resources="$root/CleanerKit/Sources/SoapidoApp/Resources"
mark="$assets/mark.png"

command -v magick >/dev/null || { echo "magick missing: brew install imagemagick" >&2; exit 1; }
command -v rsvg-convert >/dev/null || { echo "rsvg-convert missing: brew install librsvg" >&2; exit 1; }
[ -f "$mark" ] || { echo "artwork missing at $mark" >&2; exit 1; }

mkdir -p "$resources"

# macOS does not round a square icon: 824pt of artwork inside a 1024pt canvas, corners drawn
# here.
markWidth=742
iconSource="$(mktemp -d)/appicon.png"
magick -size 1024x1024 xc:none \
    -fill "#FEFEFE" -draw "roundrectangle 100,100 924,924 185,185" \
    \( "$mark" -resize "${markWidth}x" \) -gravity center -composite \
    "$iconSource"

iconset="$(mktemp -d)/Soapido.iconset"
mkdir -p "$iconset"
for size in 16 32 128 256 512; do
    magick "$iconSource" -resize "${size}x${size}" "$iconset/icon_${size}x${size}.png"
    magick "$iconSource" -resize "$((size * 2))x$((size * 2))" "$iconset/icon_${size}x${size}@2x.png"
done
iconutil -c icns "$iconset" -o "$assets/Soapido.icns"

# macOS 26 frames a bare .icns in grey; a compiled asset catalogue with CFBundleIconName avoids
# that.
appiconset="$assets/Soapido.xcassets/AppIcon.appiconset"
rm -rf "$assets/Soapido.xcassets"
mkdir -p "$appiconset"
{
    echo '{ "images": ['
    separator=""
    for size in 16 32 128 256 512; do
        for scale in 1 2; do
            suffix=""; [ "$scale" = 2 ] && suffix="@2x"
            name="icon_${size}x${size}${suffix}.png"
            magick "$iconSource" -resize "$((size * scale))x$((size * scale))" "$appiconset/$name"
            printf '%s{ "size": "%dx%d", "idiom": "mac", "filename": "%s", "scale": "%dx" }' \
                "$separator" "$size" "$size" "$name" "$scale"
            separator=","
        done
    done
    echo '], "info": { "version": 1, "author": "soapido" } }'
} > "$appiconset/Contents.json"

# macOS draws the sidebar selection in the system accent unless the bundle names its own.
accentset="$assets/Soapido.xcassets/AccentColor.colorset"
mkdir -p "$accentset"
cat > "$accentset/Contents.json" <<'JSON'
{
  "colors": [
    {
      "idiom": "universal",
      "color": {
        "color-space": "srgb",
        "components": { "red": "0.953", "green": "0.341", "blue": "0.557", "alpha": "1.000" }
      }
    }
  ],
  "info": { "version": 1, "author": "soapido" }
}
JSON

if command -v xcrun >/dev/null && xcrun --find actool >/dev/null 2>&1; then
    rm -rf "$assets/AppIconAssets"
    mkdir -p "$assets/AppIconAssets"
    xcrun actool --compile "$assets/AppIconAssets" --app-icon AppIcon \
        --accent-color AccentColor --platform macosx \
        --minimum-deployment-target 14.0 \
        --output-partial-info-plist "$assets/AppIconAssets/partial.plist" \
        "$assets/Soapido.xcassets" >/dev/null 2>&1 \
        || echo "actool failed; the app ships the .icns alone" >&2
else
    echo "actool unavailable; the app ships the .icns alone" >&2
fi
rm -rf "$(dirname "$iconset")" "$(dirname "$iconSource")"

magick "$mark" -resize 256x "$resources/Mark.png"
magick "$mark" -resize 512x "$resources/Mark@2x.png"

# The solid mark is unreadable at 16px, so the menu bar uses a stroked outline.
rsvg-convert -w 25 -h 16 "$assets/menubar.svg" -o "$resources/MenuBarIcon.png"
rsvg-convert -w 50 -h 32 "$assets/menubar.svg" -o "$resources/MenuBarIcon@2x.png"

echo "$assets/Soapido.icns"
echo "$resources"
