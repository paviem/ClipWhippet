#!/bin/zsh
# Builds a release DMG and adds it to the Sparkle appcast.
#   scripts/release.sh 0.2.0                      build, sign, write docs/appcast.xml (local only)
#   scripts/release.sh 0.2.0 --notes notes.md     same, with release notes ("- " lines become a list).
#                                                 Text after a "<!-- github-only -->" line appears on the
#                                                 GitHub release but not in the app's update window.
#   scripts/release.sh 0.2.0 --publish            also create the GitHub release and push the appcast
#
# Signing: SIGN_IDENTITY (or scripts/local.env) as for build-app.sh. For public releases use a
# "Developer ID Application" identity and set NOTARY_PROFILE to a notarytool keychain profile:
#   xcrun notarytool store-credentials ClipWhippetNotary --apple-id … --team-id …
# The DMG is then notarized and stapled. Updates are signed with the Sparkle EdDSA key in the
# login keychain (account "ClipWhippet", made with Sparkle's generate_keys).
set -euo pipefail

ROOT="${0:A:h:h}"
cd "$ROOT"
[[ -z "${SIGN_IDENTITY:-}" && -f scripts/local.env ]] && source scripts/local.env

REPO="${REPO:-paviem/ClipWhippet}"
KEY_ACCOUNT="${SPARKLE_KEY_ACCOUNT:-ClipWhippet}"
SPARKLE_BIN="$ROOT/.build/artifacts/sparkle/Sparkle/bin"

VERSION=""; PUBLISH=0; NOTES=""
while (( $# )); do
    case "$1" in
        --publish) PUBLISH=1 ;;
        --notes) NOTES="$2"; shift ;;
        -*) echo "Unknown option $1" >&2; exit 2 ;;
        *) VERSION="$1" ;;
    esac
    shift
done
[[ "$VERSION" =~ '^[0-9]+\.[0-9]+(\.[0-9]+)?$' ]] || { echo "Usage: scripts/release.sh <version> [--notes file] [--publish]" >&2; exit 2; }
[[ -z "$NOTES" || -f "$NOTES" ]] || { echo "Notes file not found: $NOTES" >&2; exit 2; }

# Sparkle compares CFBundleVersion, so it must always go up: use the commit count.
BUILD="$(git rev-list --count HEAD 2>/dev/null || echo 1)"
TAG="v$VERSION"
DMG_NAME="ClipWhippet-$VERSION.dmg"
DMG="$ROOT/build/$DMG_NAME"
URL="https://github.com/$REPO/releases/download/$TAG/$DMG_NAME"

if (( PUBLISH )); then
    [[ -z "$(git status --porcelain)" ]] || { echo "Commit or stash your changes before publishing." >&2; exit 1; }
    gh release view "$TAG" --repo "$REPO" >/dev/null 2>&1 && { echo "Release $TAG already exists." >&2; exit 1; }
fi

IDENTITY="${SIGN_IDENTITY:--}"
if [[ "$IDENTITY" == "-" ]]; then
    (( PUBLISH )) && { echo "Refusing to publish an ad-hoc signed build. Set SIGN_IDENTITY." >&2; exit 1; }
    echo "warning: signing ad hoc; this DMG is for local testing only." >&2
elif ! security find-identity -v -p codesigning | grep -F "$IDENTITY" | grep -q "Developer ID Application"; then
    echo "warning: '$IDENTITY' is not a Developer ID identity. Gatekeeper will block this build" >&2
    echo "         on other Macs until it is signed with Developer ID and notarized." >&2
fi

echo "==> Building ClipWhippet $VERSION ($BUILD)"
VERSION="$VERSION" BUILD="$BUILD" scripts/build-app.sh release

echo "==> Making $DMG_NAME"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
ditto build/ClipWhippet.app "$STAGE/ClipWhippet.app"
ln -s /Applications "$STAGE/Applications"
rm -f "$DMG"
hdiutil create -quiet -volname "ClipWhippet" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG"
if [[ "$IDENTITY" != "-" ]]; then
    TIMESTAMP="--timestamp=none"
    [[ "$IDENTITY" == *"Developer ID"* || -n "${NOTARY_PROFILE:-}" ]] && TIMESTAMP="--timestamp"
    codesign --force $TIMESTAMP --sign "$IDENTITY" "$DMG"
fi

if [[ -n "${NOTARY_PROFILE:-}" ]]; then
    echo "==> Notarizing (this can take a few minutes)"
    xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$DMG"
    spctl --assess --type open --context context:primary-signature -v "$DMG"
else
    echo "note: NOTARY_PROFILE not set; skipping notarization." >&2
fi

echo "==> Signing the update"
SIGNATURE="$("$SPARKLE_BIN/sign_update" --account "$KEY_ACCOUNT" "$DMG")"
ED_SIG="$(sed -E 's/.*sparkle:edSignature="([^"]+)".*/\1/' <<< "$SIGNATURE")"
LENGTH="$(sed -E 's/.*length="([0-9]+)".*/\1/' <<< "$SIGNATURE")"

echo "==> Updating docs/appcast.xml"
/usr/bin/python3 scripts/appcast.py docs/appcast.xml \
    --version "$VERSION" --build "$BUILD" --url "$URL" \
    --length "$LENGTH" --signature "$ED_SIG" --notes "$NOTES" \
    --release-page "https://github.com/$REPO/releases/tag/$TAG"

if (( PUBLISH )); then
    echo "==> Publishing $TAG"
    NOTES_ARGS=(--generate-notes)
    [[ -n "$NOTES" ]] && NOTES_ARGS=(--notes-file "$NOTES")
    gh release create "$TAG" "$DMG" --repo "$REPO" --title "ClipWhippet $VERSION" "${NOTES_ARGS[@]}"
    # The appcast goes live last, so clients never see an update whose DMG isn't uploaded yet.
    git add docs/appcast.xml
    git commit -m "Release $VERSION" -m "Add $VERSION ($BUILD) to the update feed."
    git push
    echo "Published $TAG. The feed updates when GitHub Pages redeploys (about a minute)."
else
    echo "Built $DMG ($(du -h "$DMG" | cut -f1)). Appcast updated locally; run with --publish to release."
fi
