#!/bin/zsh
# Compila Clony in release e crea build/Clony.app.
# Firma con il certificato Developer ID se c'è (o con CODESIGN_IDENTITY), altrimenti ad-hoc.
set -euo pipefail
cd "$(dirname "$0")/.."

# Con i soli Command Line Tools l'SDK predefinito può essere più nuovo del compilatore
# (es. SDK 27 con Swift 6.4) e allora le macro di SwiftUI come @State non si trovano.
# In quel caso si usa l'SDK di macOS 26.
CLT_SDK=/Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk
if [[ -z "${SDKROOT:-}" && "$(xcode-select -p)" == /Library/Developer/CommandLineTools && -d $CLT_SDK ]]; then
    export SDKROOT=$CLT_SDK
fi

swift build -c release --product Clony

# Versione da VERSION; numero di build = numero di commit (2 se non è un repository git).
VERSION=$(<VERSION)
BUILD=$(git rev-list --count HEAD 2>/dev/null || echo 2)

APP=build/Clony.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Clony "$APP/Contents/MacOS/Clony"
# Icona compilata da Resources/AppIcon.icon con scripts/build-icon.sh.
cp Resources/Assets.car Resources/AppIcon.icns "$APP/Contents/Resources/"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Clony</string>
    <key>CFBundleDisplayName</key><string>Clony</string>
    <key>CFBundleIdentifier</key><string>dev.marcosalvatore.Clony</string>
    <key>CFBundleExecutable</key><string>Clony</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$BUILD</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleIconName</key><string>AppIcon</string>
    <key>CFBundleDevelopmentRegion</key><string>it</string>
    <key>LSMinimumSystemVersion</key><string>15.0</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

IDENTITY=${CODESIGN_IDENTITY:-$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: .*\)"/\1/p' | head -1)}
if [[ -n "$IDENTITY" && "$IDENTITY" != "-" ]]; then
    # Hardened runtime e timestamp sicuro sono obbligatori per la notarizzazione.
    codesign --force --options runtime --timestamp --sign "$IDENTITY" "$APP"
else
    codesign --force --sign - "$APP"
fi
echo "Creata $APP"
