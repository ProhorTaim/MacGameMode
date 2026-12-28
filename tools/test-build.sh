#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

APP="dist/GameMode.app"
HUB="$APP/Contents/Helpers/GameModeHub.app"
VERSION="${VERSION:-1.2.1}"
BUILD_NUMBER="${BUILD_NUMBER:-3}"
ARCH="${ARCH:-$(uname -m)}"

require_executable() {
	if [[ ! -x "$1" ]]; then
		echo "Не найден исполняемый файл: $1" >&2
		exit 1
	fi
}

check_plist() {
	local plist="$1"
	local expected_executable="$2"
	plutil -lint "$plist" >/dev/null
	[[ "$(plutil -extract CFBundleExecutable raw -o - "$plist")" == "$expected_executable" ]]
	[[ "$(plutil -extract CFBundleShortVersionString raw -o - "$plist")" == "$VERSION" ]]
	[[ "$(plutil -extract CFBundleVersion raw -o - "$plist")" == "$BUILD_NUMBER" ]]
}

check_plist "$APP/Contents/Info.plist" GameMode
check_plist "$HUB/Contents/Info.plist" GameModeHub
require_executable "$APP/Contents/MacOS/GameMode"
require_executable "$APP/Contents/MacOS/gamemode-cli"
require_executable "$HUB/Contents/MacOS/GameModeHub"
require_executable dist/bin/gamemode
lipo "$APP/Contents/MacOS/GameMode" -verify_arch "$ARCH"
lipo "$APP/Contents/MacOS/gamemode-cli" -verify_arch "$ARCH"
lipo "$HUB/Contents/MacOS/GameModeHub" -verify_arch "$ARCH"
[[ -s "$APP/Contents/Resources/AppIcon.icns" ]]
[[ -s "$HUB/Contents/Resources/AppIcon.icns" ]]

echo "Проверка собранных приложений прошла."
