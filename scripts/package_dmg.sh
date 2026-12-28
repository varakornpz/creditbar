#!/usr/bin/env bash
set -euo pipefail

# Builds a Release Universal (arm64 + x86_64) CreditBar.app and packages it into a compressed macOS .dmg.
# Usage:
#   ./scripts/package_dmg.sh                 # production build (no Demo Mode)
#   ./scripts/package_dmg.sh 0.1.0           # explicit version tag
#   ENABLE_DEMO=1 ./scripts/package_dmg.sh   # internal demo-enabled build (-D CREDITBAR_DEMO)
#
# Optional signing/notarization environment variables (for future Apple Developer ID builds):
#   CODESIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)"
#   NOTARY_KEYCHAIN_PROFILE="CreditBarNotary"

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

VERSION="${1:-$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Sources/CreditBarApp/Resources/Info.plist)}"
VERSION="${VERSION#v}"
BUILD_NUMBER="${BUILD_NUMBER:-$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' Sources/CreditBarApp/Resources/Info.plist)}"

SIGN_IDENTITY="${CODESIGN_IDENTITY:--}"
ARCH_LIST="${BUILD_ARCHS:-arm64 x86_64}"
EXTRA_SWIFT_FLAGS="${EXTRA_SWIFT_FLAGS:-}"
ENABLE_DEMO="${ENABLE_DEMO:-0}"

if [[ "$ENABLE_DEMO" == "1" || "$ENABLE_DEMO" == "true" ]]; then
  DEMO_SUFFIX="-demo"
  EXTRA_SWIFT_FLAGS="${EXTRA_SWIFT_FLAGS:+$EXTRA_SWIFT_FLAGS }-D CREDITBAR_DEMO"
else
  DEMO_SUFFIX=""
fi

DIST_DIR="$ROOT_DIR/dist"
DERIVED_DIR="$ROOT_DIR/build/ReleaseDerivedData"
STAGE_DIR="$ROOT_DIR/build/dmg-stage"
APP_NAME="CreditBar.app"

if [[ "$ARCH_LIST" == *"arm64"* && "$ARCH_LIST" == *"x86_64"* ]]; then
  ARCH_SUFFIX="universal"
else
  ARCH_SUFFIX="$(echo "$ARCH_LIST" | tr ' ' '-')"
fi

DMG_NAME="CreditBar-${VERSION}${DEMO_SUFFIX}-${ARCH_SUFFIX}.dmg"
DMG_PATH="$DIST_DIR/$DMG_NAME"
SHA_PATH="$DMG_PATH.sha256"

echo "==> Building CreditBar v${VERSION} (build ${BUILD_NUMBER}, ${ARCH_LIST}, sign: ${SIGN_IDENTITY}, demo: ${ENABLE_DEMO})"
rm -rf "$DERIVED_DIR" "$STAGE_DIR"
mkdir -p "$DIST_DIR" "$STAGE_DIR"

BUILD_ARGS=(
  -project "$ROOT_DIR/CreditBar.xcodeproj"
  -scheme CreditBar
  -configuration Release
  -derivedDataPath "$DERIVED_DIR"
  ARCHS="$ARCH_LIST"
  ONLY_ACTIVE_ARCH=NO
  CODE_SIGN_IDENTITY="$SIGN_IDENTITY"
  MARKETING_VERSION="$VERSION"
  CURRENT_PROJECT_VERSION="$BUILD_NUMBER"
)

if [[ "$SIGN_IDENTITY" != "-" ]]; then
  BUILD_ARGS+=(ENABLE_HARDENED_RUNTIME=YES CODE_SIGN_STYLE=Manual)
fi

if [[ -n "$EXTRA_SWIFT_FLAGS" ]]; then
  BUILD_ARGS+=(OTHER_SWIFT_FLAGS="$EXTRA_SWIFT_FLAGS")
fi

xcodebuild "${BUILD_ARGS[@]}" build

APP_PATH="$DERIVED_DIR/Build/Products/Release/$APP_NAME"
if [[ ! -d "$APP_PATH" ]]; then
  echo "Error: Built app not found at $APP_PATH" >&2
  exit 1
fi

echo "==> Verifying app bundle & embedded WidgetKit extension"
ls -la "$APP_PATH/Contents/PlugIns/CreditBarWidgetExtension.appex" >/dev/null
lipo -info "$APP_PATH/Contents/MacOS/CreditBar"

echo "==> Staging DMG contents"
cp -R "$APP_PATH" "$STAGE_DIR/$APP_NAME"
ln -s /Applications "$STAGE_DIR/Applications"

rm -f "$DMG_PATH" "$SHA_PATH"

echo "==> Creating compressed UDZO disk image: $DMG_NAME"
hdiutil create \
  -volname "CreditBar" \
  -srcfolder "$STAGE_DIR" \
  -ov \
  -format UDZO \
  -imagekey zlib-level=9 \
  "$DMG_PATH"

if [[ "$SIGN_IDENTITY" != "-" ]]; then
  echo "==> Signing DMG with Developer ID"
  codesign --force --sign "$SIGN_IDENTITY" --timestamp "$DMG_PATH"
fi

if [[ -n "${NOTARY_KEYCHAIN_PROFILE:-}" ]]; then
  echo "==> Submitting DMG for Apple notarization"
  xcrun notarytool submit "$DMG_PATH" --keychain-profile "$NOTARY_KEYCHAIN_PROFILE" --wait
  xcrun stapler staple "$DMG_PATH"
fi

echo "==> Computing SHA-256 checksum"
(cd "$DIST_DIR" && shasum -a 256 "$DMG_NAME" > "$(basename "$SHA_PATH")")
SHA_HEX="$(awk '{print $1}' "$SHA_PATH")"

MANIFEST_PATH="$DIST_DIR/latest.json"
if [[ -z "$DEMO_SUFFIX" ]]; then
  echo "==> Writing update manifest: latest.json"
  GITHUB_REPO="${GITHUB_REPOSITORY:-varakornpz/creditbar}"
  DEFAULT_DOWNLOAD_URL="https://github.com/${GITHUB_REPO}/releases/download/v${VERSION}/${DMG_NAME}"
  DEFAULT_PAGE_URL="https://github.com/${GITHUB_REPO}/releases/tag/v${VERSION}"
  DOWNLOAD_URL="${RELEASE_DOWNLOAD_URL:-$DEFAULT_DOWNLOAD_URL}"
  PAGE_URL="${RELEASE_PAGE_URL:-$DEFAULT_PAGE_URL}"
  PUBLISHED_AT="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"
  IS_PRERELEASE="false"
  if [[ "$VERSION" == *"-"* ]]; then
    IS_PRERELEASE="true"
  fi
  python3 - "$MANIFEST_PATH" "$VERSION" "$BUILD_NUMBER" "$DOWNLOAD_URL" "$PAGE_URL" "$SHA_HEX" "$PUBLISHED_AT" "$IS_PRERELEASE" "${RELEASE_NOTES_FILE:-}" <<'PY'
import json, sys
from pathlib import Path

out_path, version, build, download_url, page_url, sha256, published_at, prerelease_str, notes_file = sys.argv[1:10]
notes = ""
if notes_file and Path(notes_file).is_file():
    notes = Path(notes_file).read_text(encoding="utf-8").strip()

manifest = {
    "version": version,
    "build": build,
    "min_macos": "14.0",
    "download_url": download_url,
    "release_page_url": page_url,
    "sha256": sha256,
    "release_notes": notes,
    "published_at": published_at,
    "prerelease": prerelease_str.lower() == "true",
}
Path(out_path).write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
PY
fi

rm -rf "$STAGE_DIR"

echo ""
echo "Done:"
echo "  DMG:      $DMG_PATH"
echo "  SHA256:   $(cat "$SHA_PATH")"
if [[ -z "$DEMO_SUFFIX" ]]; then
  echo "  Manifest: $MANIFEST_PATH"
fi
