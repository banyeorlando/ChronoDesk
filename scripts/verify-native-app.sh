#!/bin/zsh
set -euo pipefail

SCRIPT_DIR=${0:A:h}
PROJECT_ROOT=${SCRIPT_DIR:h}
APP_BUNDLE=${1:-$PROJECT_ROOT/release-native/ChronoDesk.app}
VERSION=$(<"$PROJECT_ROOT/VERSION")
PLIST="$APP_BUNDLE/Contents/Info.plist"

if (( $# > 1 )); then
  print -u2 "Usage: $0 [app-bundle]"
  exit 1
fi

plutil -lint "$PLIST"
for key in CFBundleShortVersionString CFBundleVersion; do
  if [[ "$(/usr/libexec/PlistBuddy -c "Print :$key" "$PLIST")" != "$VERSION" ]]; then
    print -u2 "$key must match VERSION ($VERSION)"
    exit 1
  fi
done

EXECUTABLE=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$PLIST")
if ! lipo "$APP_BUNDLE/Contents/MacOS/$EXECUTABLE" -verify_arch arm64 x86_64; then
  print -u2 "App must include both arm64 and x86_64 architectures"
  exit 1
fi
ICON=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIconFile' "$PLIST")
cmp "$PROJECT_ROOT/build/icon.icns" "$APP_BUNDLE/Contents/Resources/$ICON"
cmp "$PROJECT_ROOT/Resources/menu-bar-hourglass.svg" "$APP_BUNDLE/Contents/Resources/menu-bar-hourglass.svg"
cmp "$PROJECT_ROOT/CHANGELOG.md" "$APP_BUNDLE/Contents/Resources/CHANGELOG.md"
if ! /usr/bin/grep -Fq "## $VERSION — " "$APP_BUNDLE/Contents/Resources/CHANGELOG.md"; then
  print -u2 "Missing changelog entry for $VERSION"
  exit 1
fi
codesign --verify --deep --strict --all-architectures "$APP_BUNDLE"

print "Verified $APP_BUNDLE: version $VERSION, arm64 + x86_64, current icon and changelog"
