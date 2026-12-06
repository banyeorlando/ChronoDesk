#!/bin/zsh
set -euo pipefail

SCRIPT_DIR=${0:A:h}
PROJECT_ROOT=${SCRIPT_DIR:h}
OUTPUT_DIR="$PROJECT_ROOT/release-native"
APP_BUNDLE="$OUTPUT_DIR/ChronoDesk.app"
EXPECTED_BUNDLE="$PROJECT_ROOT/release-native/ChronoDesk.app"
VERSION=$(<"$PROJECT_ROOT/VERSION")

if [[ ! "$VERSION" =~ '^[0-9]+\.[0-9]+\.[0-9]+$' ]]; then
  print -u2 "Invalid version in VERSION: $VERSION"
  exit 1
fi

if (( $# > 1 )) || [[ -n "${1:-}" && "${1:-}" != "--dmg" ]]; then
  print -u2 "Usage: $0 [--dmg]"
  exit 1
fi

if [[ "$APP_BUNDLE" != "$EXPECTED_BUNDLE" ]]; then
  print -u2 "Refusing to replace unexpected app path: $APP_BUNDLE"
  exit 1
fi

cd "$PROJECT_ROOT"
RELEASE_BINARIES=()
for ARCHITECTURE in arm64 x86_64; do
  swift build -c release --product ChronoDeskApp --triple "$ARCHITECTURE-apple-macosx"
  BIN_DIR=$(swift build -c release --triple "$ARCHITECTURE-apple-macosx" --show-bin-path)
  RELEASE_BINARIES+=("$BIN_DIR/ChronoDeskApp")
done

mkdir -p "$OUTPUT_DIR"
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"
lipo -create "${RELEASE_BINARIES[@]}" -output "$APP_BUNDLE/Contents/MacOS/ChronoDesk"
cp "$PROJECT_ROOT/Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$APP_BUNDLE/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $VERSION" "$APP_BUNDLE/Contents/Info.plist"
plutil -lint "$APP_BUNDLE/Contents/Info.plist"
cp "$PROJECT_ROOT/build/icon.icns" "$APP_BUNDLE/Contents/Resources/icon.icns"
cp "$PROJECT_ROOT/Resources/menu-bar-hourglass.svg" "$APP_BUNDLE/Contents/Resources/"
cp "$PROJECT_ROOT/CHANGELOG.md" "$APP_BUNDLE/Contents/Resources/CHANGELOG.md"
if ! /usr/bin/grep -Fq "## $VERSION — " "$APP_BUNDLE/Contents/Resources/CHANGELOG.md"; then
  print -u2 "Missing changelog entry for $VERSION"
  exit 1
fi
chmod 755 "$APP_BUNDLE/Contents/MacOS/ChronoDesk"
codesign --force --deep --sign - "$APP_BUNDLE"
"$SCRIPT_DIR/verify-native-app.sh" "$APP_BUNDLE"

print "Built $APP_BUNDLE"

if [[ "${1:-}" == "--dmg" ]]; then
  STAGING_DIR=$(mktemp -d /tmp/chronodesk-dmg.XXXXXX)
  trap 'rm -rf "$STAGING_DIR"' EXIT
  ditto "$APP_BUNDLE" "$STAGING_DIR/ChronoDesk.app"
  ln -s /Applications "$STAGING_DIR/Applications"
  hdiutil create \
    -volname "ChronoDesk" \
    -srcfolder "$STAGING_DIR" \
    -ov \
    -format UDZO \
    "$OUTPUT_DIR/ChronoDesk-$VERSION.dmg"
  hdiutil verify "$OUTPUT_DIR/ChronoDesk-$VERSION.dmg"
  print "Built $OUTPUT_DIR/ChronoDesk-$VERSION.dmg"
fi
