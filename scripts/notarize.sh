#!/bin/zsh
# Notarizza build/Clony.app e crea build/Clony-<versione>.zip con il ticket pinzato.
# Richiede la firma Developer ID (build-app.sh) e il profilo del portachiavi creato con
#   xcrun notarytool store-credentials clony --key <AuthKey.p8> --key-id <ID> --issuer <UUID>
set -euo pipefail
cd "$(dirname "$0")/.."

APP=build/Clony.app
PROFILE=${NOTARY_PROFILE:-clony}
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")
ZIP=build/Clony-$VERSION.zip

if [[ "$(codesign -dv --verbose=2 "$APP" 2>&1)" != *"Authority=Developer ID Application"* ]]; then
    echo "$APP non è firmata con un certificato Developer ID" >&2
    exit 1
fi

# notarytool accetta uno zip; dopo la pinzatura lo zip va ricreato.
rm -f "$ZIP"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"
xcrun notarytool submit "$ZIP" --keychain-profile "$PROFILE" --wait
xcrun stapler staple "$APP"
rm -f "$ZIP"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"

spctl --assess --type execute --verbose=2 "$APP"
echo "Creato $ZIP (notarizzato)"
