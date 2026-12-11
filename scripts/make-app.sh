#!/bin/bash
# Builds dist/Clamped.app (everything inside it) and dist/Clamped-<version>.dmg.
# Signs ad-hoc by default; set SIGN_ID="Developer ID Application: …" to sign for other Macs.
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION=$(grep -o 'current = "[^"]*"' Sources/ClampedSafety/HelperSafety.swift | cut -d'"' -f2)

echo "Building Clamped $VERSION…"
for p in clamped clamped-helper ClampedMenu; do swift build -c release --product "$p"; done

ICON=.build/AppIcon.icns
if [ ! -f "$ICON" ] || [ scripts/make-icon.swift -nt "$ICON" ]; then
  echo "Drawing icon…"
  rm -rf .build/AppIcon.iconset; mkdir -p .build/AppIcon.iconset
  swift scripts/make-icon.swift .build/icon-1024.png
  for s in 16 32 128 256 512; do
    sips -z $s $s .build/icon-1024.png --out .build/AppIcon.iconset/icon_${s}x${s}.png >/dev/null
    sips -z $((s*2)) $((s*2)) .build/icon-1024.png --out .build/AppIcon.iconset/icon_${s}x${s}@2x.png >/dev/null
  done
  iconutil -c icns .build/AppIcon.iconset -o "$ICON"
fi

APP=dist/Clamped.app
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers" "$APP/Contents/Resources"
cp .build/release/ClampedMenu "$APP/Contents/MacOS/Clamped"
cp .build/release/clamped .build/release/clamped-helper "$APP/Contents/Helpers/"
cp scripts/install-helper.sh scripts/uninstall-helper.sh "$APP/Contents/Resources/"
cp "$ICON" "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>dev.clamped.app</string>
  <key>CFBundleName</key><string>Clamped</string>
  <key>CFBundleDisplayName</key><string>Clamped</string>
  <key>CFBundleExecutable</key><string>Clamped</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>LSUIElement</key><true/>
  <key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
  <key>NSHumanReadableCopyright</key><string>Open source. Not affiliated with Anthropic.</string>
</dict></plist>
PLIST

SIGN="${SIGN_ID:--}"
EXTRA=(); [ "$SIGN" != "-" ] && EXTRA=(--options runtime --timestamp)
codesign --force --sign "$SIGN" ${EXTRA[@]+"${EXTRA[@]}"} "$APP/Contents/Helpers/clamped" "$APP/Contents/Helpers/clamped-helper"
codesign --force --sign "$SIGN" ${EXTRA[@]+"${EXTRA[@]}"} "$APP"
codesign --verify --strict "$APP"

echo "Making disk image…"
STAGE=.build/dmg; rm -rf "$STAGE"; mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"; ln -s /Applications "$STAGE/Applications"
rm -f "dist/Clamped-$VERSION.dmg"
hdiutil create -quiet -volname "Clamped $VERSION" -srcfolder "$STAGE" -ov -format UDZO "dist/Clamped-$VERSION.dmg"
echo "Built $APP and dist/Clamped-$VERSION.dmg"
