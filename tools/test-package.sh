#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${VERSION:-1.2.2}"
ARCH="${ARCH:-$(uname -m)}"
DMG="dist/GameMode-${VERSION}-${ARCH}.dmg"
ZIP="dist/GameMode-${VERSION}-${ARCH}.zip"

[[ -s "$DMG" ]]
[[ -s "$ZIP" ]]
unzip -t "$ZIP" >/dev/null
hdiutil verify "$DMG" >/dev/null

echo "Проверка установочных архивов прошла."
