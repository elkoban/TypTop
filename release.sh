#!/bin/zsh
# Builds a release of TypTop, ready to upload to GitHub Releases.
#   ./release.sh 0.2.0   -> sets the version, builds, and zips to build/TypTop-0.2.0.zip
# Afterwards: commit Support/Info.plist, tag v0.2.0, and upload the zip (the commands are printed at the end).
set -euo pipefail
cd "$(dirname "$0")"

VERSION="${1:-}"
if [[ ! "$VERSION" =~ '^[0-9]+\.[0-9]+\.[0-9]+$' ]]; then
  echo "usage: ./release.sh <version>   e.g. ./release.sh 0.2.0" >&2
  exit 1
fi
# A release is built from committed code, so the tag matches what's in the zip.
if [[ -n "$(git status --porcelain)" ]]; then
  echo "error: there are uncommitted changes; commit or stash them first" >&2
  exit 1
fi

PLIST="Support/Info.plist"
BUILD=$(( $(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$PLIST") + 1 ))
# Only the two values change (PlistBuddy's Set rewrites the whole file: it reorders keys and drops comments).
perl -0pi -e "s|(<key>CFBundleShortVersionString</key>\\s*<string>)[^<]*|\${1}$VERSION|; s|(<key>CFBundleVersion</key>\\s*<string>)[^<]*|\${1}$BUILD|" "$PLIST"

./build.sh

ZIP="build/TypTop-$VERSION.zip"
rm -f "$ZIP"
# ditto keeps the bundle's symlinks, permissions and signature intact (plain `zip` can break them).
ditto -c -k --keepParent build/TypTop.app "$ZIP"

echo
echo "Release $VERSION (build $BUILD): $ZIP"
echo "SHA-256: $(shasum -a 256 "$ZIP" | cut -d' ' -f1)"
echo
echo "Next:"
echo "  git commit -am 'Version $VERSION' && git tag v$VERSION && git push --follow-tags"
echo "  gh release create v$VERSION $ZIP --title 'TypTop $VERSION' --generate-notes"
