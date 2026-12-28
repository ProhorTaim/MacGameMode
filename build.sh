#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

APP="dist/GameMode.app"
HUB="$APP/Contents/Helpers/GameModeHub.app"
ARCH="${ARCH:-$(uname -m)}"
TARGET="${ARCH}-apple-macos13.0"
VERSION="${VERSION:-1.2.1}"
BUILD_NUMBER="${BUILD_NUMBER:-3}"

if [[ ! "$VERSION" =~ ^[0-9]+(\.[0-9]+){1,2}$ ]]; then
	echo "VERSION должен иметь формат вроде 1.2 или 1.2.3." >&2
	exit 1
fi
if [[ ! "$BUILD_NUMBER" =~ ^[0-9]+$ ]]; then
	echo "BUILD_NUMBER должен быть целым неотрицательным числом." >&2
	exit 1
fi
if [[ "$ARCH" != arm64 && "$ARCH" != x86_64 ]]; then
	echo "ARCH должен быть arm64 или x86_64." >&2
	exit 1
fi

rm -rf dist
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$HUB/Contents/MacOS" "$HUB/Contents/Resources" dist/bin

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key><string>ru</string>
	<key>CFBundleDisplayName</key><string>Игровой режим</string>
	<key>CFBundleName</key><string>GameMode</string>
	<key>CFBundleExecutable</key><string>GameMode</string>
	<key>CFBundleIdentifier</key><string>local.gamemode.agent</string>
	<key>CFBundleIconFile</key><string>AppIcon</string>
	<key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
	<key>CFBundlePackageType</key><string>APPL</string>
	<key>CFBundleShortVersionString</key><string>$VERSION</string>
	<key>CFBundleVersion</key><string>$BUILD_NUMBER</string>
	<key>LSMinimumSystemVersion</key><string>13.0</string>
	<key>LSUIElement</key><true/>
	<key>NSHighResolutionCapable</key><true/>
	<key>NSSupportsAutomaticTermination</key><false/>
	<key>NSSupportsSuddenTermination</key><false/>
	<key>NSBluetoothAlwaysUsageDescription</key><string>MacGameMode управляет адаптером Bluetooth в пункте управления игрового хаба (включение и выключение).</string>
</dict>
</plist>
PLIST

cat > "$HUB/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key><string>ru</string>
	<key>CFBundleDisplayName</key><string>MacGameMode Хаб</string>
	<key>CFBundleName</key><string>GameModeHub</string>
	<key>CFBundleExecutable</key><string>GameModeHub</string>
	<key>CFBundleIdentifier</key><string>local.gamemode.hub</string>
	<key>CFBundleIconFile</key><string>AppIcon</string>
	<key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
	<key>CFBundlePackageType</key><string>APPL</string>
	<key>CFBundleShortVersionString</key><string>$VERSION</string>
	<key>CFBundleVersion</key><string>$BUILD_NUMBER</string>
	<key>LSMinimumSystemVersion</key><string>13.0</string>
	<key>LSUIElement</key><true/>
	<key>NSHighResolutionCapable</key><true/>
	<key>NSSupportsAutomaticTermination</key><false/>
	<key>NSSupportsSuddenTermination</key><false/>
	<key>NSBluetoothAlwaysUsageDescription</key><string>MacGameMode управляет адаптером Bluetooth в пункте управления игрового хаба (включение и выключение).</string>
</dict>
</plist>
PLIST

cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp Resources/AppIcon.icns "$HUB/Contents/Resources/AppIcon.icns"

COMMON=(-O -swift-version 5 -target "$TARGET")
APP_SRC=(
	Sources/EngineModels.swift
	Sources/EngineSys.swift
	Sources/Engine.swift
	Sources/EngineRestore.swift
	Sources/EngineDisplay.swift
	Sources/EngineHogs.swift
	Sources/GameLibrary.swift
	Sources/GameWindow.swift
	Sources/SystemControls.swift
	Sources/OSD.swift
	Sources/MediaKeys.swift
	Sources/HUD.swift
	Sources/Launcher.swift
	Sources/HubProtocol.swift
	Sources/AppDelegate.swift
	Sources/main.swift
)
CLI_SRC=(
	Sources/EngineModels.swift
	Sources/EngineSys.swift
	Sources/Engine.swift
	Sources/EngineRestore.swift
	Sources/EngineDisplay.swift
	Sources/EngineHogs.swift
	Sources/GameLibrary.swift
	Sources/CLI/main.swift
)
HUB_SRC=(
	Sources/EngineModels.swift
	Sources/EngineSys.swift
	Sources/Engine.swift
	Sources/EngineRestore.swift
	Sources/EngineDisplay.swift
	Sources/EngineHogs.swift
	Sources/GameLibrary.swift
	Sources/SystemControls.swift
	Sources/HubProtocol.swift
	Sources/Hub/HubTheme.swift
	Sources/Hub/HubWidgets.swift
	Sources/Hub/HubTopBar.swift
	Sources/Hub/HubSidebar.swift
	Sources/Hub/HubLibraryView.swift
	Sources/Hub/HubLibraryStyles.swift
	Sources/Hub/HubControlCenter.swift
	Sources/Hub/HubSettingsView.swift
	Sources/Hub/HubLoadingView.swift
	Sources/Hub/HubRootView.swift
	Sources/Hub/HubApp.swift
	Sources/Hub/main.swift
)

echo "→ Сборка игрового хаба GameModeHub.app…"
swiftc "${COMMON[@]}" "${HUB_SRC[@]}" -framework AppKit -framework QuartzCore -framework GameController -framework IOKit -framework CoreWLAN -framework CoreBluetooth -framework CoreAudio -framework AudioToolbox -o "$HUB/Contents/MacOS/GameModeHub"

echo "→ Сборка GameMode.app…"
swiftc "${COMMON[@]}" "${APP_SRC[@]}" -framework AppKit -framework Carbon -framework IOKit -framework CoreAudio -framework AudioToolbox -o "$APP/Contents/MacOS/GameMode"

echo "→ Сборка CLI gamemode…"
swiftc "${COMMON[@]}" "${CLI_SRC[@]}" -framework AppKit -o "$APP/Contents/MacOS/gamemode-cli"

chmod +x "$HUB/Contents/MacOS/GameModeHub" "$APP/Contents/MacOS/GameMode" "$APP/Contents/MacOS/gamemode-cli"
cp "$APP/Contents/MacOS/gamemode-cli" "dist/bin/gamemode"

# Сначала подписываем вложенный helper, затем основной бандл.
codesign --force --sign - "$HUB/Contents/MacOS/GameModeHub" >/dev/null 2>&1 || true
codesign --force --sign - "$HUB" >/dev/null 2>&1 || true
codesign --force --sign - "$APP/Contents/MacOS/gamemode-cli" >/dev/null 2>&1 || true
codesign --force --sign - "$APP/Contents/MacOS/GameMode" >/dev/null 2>&1 || true
codesign --force --sign - "$APP" >/dev/null 2>&1 || true

echo "Готово:"
echo "  $PWD/$APP"
echo "  $PWD/dist/bin/gamemode"
