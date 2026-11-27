#!/bin/zsh
# Builds ClipWhippet.app into ./build.
#   scripts/build-app.sh            release build
#   scripts/build-app.sh debug      debug build
# Signing: SIGN_IDENTITY from the environment, else from scripts/local.env (not committed),
# else ad hoc. Use a stable identity so macOS keeps Screen Recording and Accessibility
# permissions across rebuilds; ad-hoc signatures change every build.
set -euo pipefail

ROOT="${0:A:h:h}"
[[ -z "${SIGN_IDENTITY:-}" && -f "$ROOT/scripts/local.env" ]] && source "$ROOT/scripts/local.env"

CONFIG="${1:-release}"
BUNDLE_ID="${BUNDLE_ID:-com.clipwhippet.ClipWhippet}"
VERSION="${VERSION:-0.1.0}"
BUILD="${BUILD:-1}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
FEED_URL="${FEED_URL:-https://paviem.github.io/ClipWhippet/appcast.xml}"

cd "$ROOT"

swift build -c "$CONFIG" --product ClipWhippet
BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"

APP="$ROOT/build/ClipWhippet.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"

cp "$BIN_DIR/ClipWhippet" "$APP/Contents/MacOS/ClipWhippet"
# SwiftPM resource bundles (KeyboardShortcuts' localizations) go in Resources,
# where the generated Bundle.module accessor looks for them.
for bundle in "$BIN_DIR"/*.bundle(N); do
    cp -R "$bundle" "$APP/Contents/Resources/"
done

[[ -f App/AppIcon.icns ]] && cp App/AppIcon.icns "$APP/Contents/Resources/"

# Sparkle ships as a framework; the executable finds it through an rpath.
ditto "$BIN_DIR/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"
if ! otool -l "$APP/Contents/MacOS/ClipWhippet" | grep -q "@executable_path/../Frameworks"; then
    install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP/Contents/MacOS/ClipWhippet"
fi

sed -e "s/\$(BUNDLE_ID)/$BUNDLE_ID/" \
    -e "s/\$(VERSION)/$VERSION/" \
    -e "s/\$(BUILD)/$BUILD/" \
    -e "s|\$(FEED_URL)|$FEED_URL|" \
    App/Info.plist > "$APP/Contents/Info.plist"
plutil -lint "$APP/Contents/Info.plist" >/dev/null

# Sign inside-out, as notarization requires (no --deep). Secure timestamps only for
# Developer ID builds, since notarization needs them and they need the network.
TIMESTAMP="--timestamp=none"
[[ "$SIGN_IDENTITY" == *"Developer ID"* ]] && TIMESTAMP="--timestamp"
sign() { codesign --force --options runtime $TIMESTAMP --sign "$SIGN_IDENTITY" "$@"; }
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework/Versions/B"
sign "$SPARKLE/XPCServices/Installer.xpc"
sign --preserve-metadata=entitlements "$SPARKLE/XPCServices/Downloader.xpc"
sign "$SPARKLE/Autoupdate"
sign "$SPARKLE/Updater.app"
sign "$APP/Contents/Frameworks/Sparkle.framework"
sign "$APP"
codesign --verify --deep --strict "$APP"

echo "Built $APP ($CONFIG, $BUNDLE_ID $VERSION)"
