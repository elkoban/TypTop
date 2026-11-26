#!/bin/zsh
# Builds TypTop.app from the Swift package.
#   ./build.sh            -> release build into ./build/TypTop.app
#   ./build.sh install    -> also copies it to ~/Applications and registers it with Launch Services
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="TypTop"
BUILD_DIR="build"
APP="$BUILD_DIR/$APP_NAME.app"

swift build -c release
BIN="$(swift build -c release --show-bin-path)/$APP_NAME"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/$APP_NAME"
cp Support/Info.plist "$APP/Contents/Info.plist"
[[ -f Support/AppIcon.icns ]] && cp Support/AppIcon.icns "$APP/Contents/Resources/"

# Ad-hoc sign so macOS treats it as a proper app bundle.
codesign --force --deep --sign - "$APP" >/dev/null

echo "Built $APP"

if [[ "${1:-}" == "install" ]]; then
  DEST="$HOME/Applications"
  mkdir -p "$DEST"
  rm -rf "$DEST/$APP_NAME.app"
  cp -R "$APP" "$DEST/"
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$DEST/$APP_NAME.app"
  echo "Installed to $DEST/$APP_NAME.app"
fi
