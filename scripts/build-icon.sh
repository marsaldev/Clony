#!/bin/zsh
# Compila Resources/AppIcon.icon (Icon Composer) in Resources/Assets.car e Resources/AppIcon.icns.
# Serve Xcode 26 o successivo; i file compilati sono nel repository, quindi build-app.sh
# funziona anche con i soli Command Line Tools.
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app ]]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
if ! xcrun --find actool >/dev/null 2>&1; then
    echo "actool non trovato: serve Xcode 26 o successivo" >&2
    exit 1
fi

OUT=$(mktemp -d)
trap 'rm -rf "$OUT"' EXIT
xcrun actool "$PWD/Resources/AppIcon.icon" --compile "$OUT" \
    --platform macosx --minimum-deployment-target 15.0 \
    --app-icon AppIcon --output-partial-info-plist "$OUT/partial.plist" \
    --errors --warnings --output-format human-readable-text >/dev/null
cp "$OUT/Assets.car" "$OUT/AppIcon.icns" Resources/
echo "Aggiornati Resources/Assets.car e Resources/AppIcon.icns"
