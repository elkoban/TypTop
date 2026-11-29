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
# The pictures of the welcome screen (Support/Launch/*.png).
[[ -d Support/Launch ]] && cp -R Support/Launch "$APP/Contents/Resources/Launch"

# The app icon, made in Icon Composer (Support/AppIcon.icon), is compiled into Assets.car (and an .icns for older
# systems). That needs Xcode's first-launch setup to have been done once (`sudo xcodebuild -runFirstLaunch`).
if [[ -d Support/AppIcon.icon ]]; then
  ICON_OUT="$(mktemp -d)"
  if xcrun actool Support/AppIcon.icon --compile "$ICON_OUT" --output-format human-readable-text \
       --output-partial-info-plist "$ICON_OUT/partial.plist" --app-icon AppIcon --include-all-app-icons \
       --enable-on-demand-resources NO --development-region en --target-device mac \
       --minimum-deployment-target 14.0 --platform macosx >/dev/null 2>&1 && [[ -f "$ICON_OUT/Assets.car" ]]; then
    cp "$ICON_OUT/Assets.car" "$APP/Contents/Resources/"
    [[ -f "$ICON_OUT/AppIcon.icns" ]] && cp "$ICON_OUT/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
    echo "App icon compiled from Support/AppIcon.icon"
  else
    echo "warning: could not compile Support/AppIcon.icon (run 'sudo xcodebuild -runFirstLaunch' once); the app has no icon"
  fi
  rm -rf "$ICON_OUT"
fi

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
