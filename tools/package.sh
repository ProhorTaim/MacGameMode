#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

APP="dist/GameMode.app"
VERSION="${VERSION:-1.2.2}"
ARCH="${ARCH:-$(uname -m)}"
STAGING="$(mktemp -d)"
DMG="dist/GameMode-${VERSION}-${ARCH}.dmg"
ZIP="dist/GameMode-${VERSION}-${ARCH}.zip"
trap 'rm -rf "$STAGING"' EXIT

if [[ ! -d "$APP" ]]; then
	echo "Сначала соберите приложение командой ./build.sh." >&2
	exit 1
fi

cp -R "$APP" "$STAGING/GameMode.app"
ln -s /Applications "$STAGING/Applications"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"
hdiutil create -volname "MacGameMode" -srcfolder "$STAGING" -ov -format UDZO "$DMG"

echo "Готовы установочные файлы:"
echo "  $PWD/$DMG"
echo "  $PWD/$ZIP"
