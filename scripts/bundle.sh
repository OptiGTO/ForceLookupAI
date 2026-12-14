#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
CONFIG="${1:-release}"
APP_NAME="ForceLookupAI"
DIST_DIR="$ROOT_DIR/dist"
# Keep the intermediate app out of Spotlight when installing to Applications.
# An explicit --no-install build is still delivered at the usual dist path.
if [[ "${2:-}" != "--no-install" ]]; then
  DIST_DIR="$DIST_DIR/Build.noindex"
fi
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"

echo "==> Building $APP_NAME ($CONFIG)..."
cd "$ROOT_DIR"
swift build -c "$CONFIG"

BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"
BIN_PATH="$BIN_DIR/$APP_NAME"

if [[ ! -f "$BIN_PATH" ]]; then
  echo "Error: binary not found at $BIN_PATH" >&2
  exit 1
fi

echo "==> Creating app bundle at $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
cp "$ROOT_DIR/Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
chmod +x "$APP_BUNDLE/Contents/MacOS/$APP_NAME"

# SwiftPM stores SwiftMath's fonts outside the executable. Ship the entire
# resource bundle, including the font licenses, for offline rendering.
ditto "$BIN_DIR/SwiftMath_SwiftMath.bundle" "$APP_BUNDLE/Contents/Resources/SwiftMath_SwiftMath.bundle"
cp "$ROOT_DIR/Resources/SwiftMath-LICENSE.txt" "$APP_BUNDLE/Contents/Resources/"

# Sign with optional local identity (SIGN_IDENTITY env var) or ad-hoc
SIGN_ID="${SIGN_IDENTITY:--}"
echo "==> Codesigning with identity: $SIGN_ID"
codesign --force --deep --sign "$SIGN_ID" "$APP_BUNDLE"

codesign --verify --deep --strict "$APP_BUNDLE"
"$APP_BUNDLE/Contents/MacOS/$APP_NAME" --check-math
if [[ "${2:-}" == "--no-install" ]]; then
  echo "==> Created $APP_BUNDLE"
  exit 0
fi

# Also install to /Applications (or ~/Applications) so System Settings Accessibility picker can see it easily
INSTALL_DIR="/Applications"
if [[ ! -w "$INSTALL_DIR" ]]; then
  INSTALL_DIR="$HOME/Applications"
  mkdir -p "$INSTALL_DIR"
fi
INSTALLED_APP="$INSTALL_DIR/$APP_NAME.app"
rm -rf "$INSTALLED_APP"
cp -R "$APP_BUNDLE" "$INSTALLED_APP"

echo "==> Done! App bundle ready at:"
echo "    $INSTALLED_APP"
echo "    Run with: open \"$INSTALLED_APP\""
echo "    Diagnose: \"$INSTALLED_APP/Contents/MacOS/$APP_NAME\" --diagnose"
