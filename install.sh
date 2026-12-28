#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

./build.sh

DEST="${1:-$HOME/Applications}"
mkdir -p "$DEST" "$HOME/.local/bin"
rm -rf "$DEST/GameMode.app"
cp -R dist/GameMode.app "$DEST/GameMode.app"
xattr -dr com.apple.quarantine "$DEST/GameMode.app" 2>/dev/null || true

ln -sfn "$DEST/GameMode.app/Contents/MacOS/gamemode-cli" "$HOME/.local/bin/gamemode"
touch "$HOME/.zprofile"
if ! grep -q '\.local/bin' "$HOME/.zprofile"; then
	printf '\n# GameMode CLI\nexport PATH="$HOME/.local/bin:$PATH"\n' >> "$HOME/.zprofile"
fi

echo
echo "Установлено:"
echo "  приложение: $DEST/GameMode.app"
echo "  CLI:        $HOME/.local/bin/gamemode"
echo
echo "Откройте новый терминал (или выполните: export PATH=\"$HOME/.local/bin:\$PATH\") и запускайте:"
echo "  gamemode on"
echo "Либо просто откройте $DEST/GameMode.app — в строке меню появится значок джойстика."
