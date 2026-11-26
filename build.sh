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

# SwiftPM's default build system (swiftbuild) records the deployment target (14.0) as the SDK version
# in the binary, even though it compiles against the current SDK. macOS uses that number to decide
# which look to give the app, so it would get the old (pre-Liquid Glass) toolbar. Record the real SDK.
MINOS="$(vtool -show-build "$APP/Contents/MacOS/$APP_NAME" | awk '/minos/ {print $2; exit}')"
SDK="$(xcrun --show-sdk-version)"
vtool -set-build-version macos "$MINOS" "$SDK" -replace -output "$APP/Contents/MacOS/$APP_NAME" "$APP/Contents/MacOS/$APP_NAME"
cp Support/Info.plist "$APP/Contents/Info.plist"
# Fonts shipped with the app (e.g. Atkinson Hyperlegible Next): Support/Fonts/*.otf|ttf
[[ -d Support/Fonts ]] && cp -R Support/Fonts "$APP/Contents/Resources/Fonts"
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
