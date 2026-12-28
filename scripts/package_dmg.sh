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

BG_WORK_DIR="$ROOT_DIR/build/dmg-bg"
rm -rf "$BG_WORK_DIR"
mkdir -p "$STAGE_DIR/.background" "$BG_WORK_DIR"

echo "==> Generating Retina DMG background (Hairline Drop-Zone)"
swift "$ROOT_DIR/scripts/generate_dmg_background.swift" "$BG_WORK_DIR"
BG_FILE_NAME="background.tiff"
if command -v tiffutil >/dev/null 2>&1; then
  tiffutil -cathidpicheck \
    "$BG_WORK_DIR/background@1x.png" \
    "$BG_WORK_DIR/background@2x.png" \
    -out "$STAGE_DIR/.background/$BG_FILE_NAME" >/dev/null
else
  BG_FILE_NAME="background.png"
  cp "$BG_WORK_DIR/background@2x.png" "$STAGE_DIR/.background/$BG_FILE_NAME"
fi

APP_ICON_SRC="$ROOT_DIR/Sources/CreditBarApp/Resources/AppIcon.icns"

rm -f "$DMG_PATH" "$SHA_PATH"
RW_DMG="$ROOT_DIR/build/CreditBar-rw.dmg"
rm -f "$RW_DMG"

echo "==> Creating temporary read-write disk image for Finder styling"
hdiutil create \
  -volname "CreditBar" \
  -srcfolder "$STAGE_DIR" \
  -fs HFS+ \
  -fsargs "-c c=64,a=16,e=16" \
  -format UDRW \
  -ov \
  "$RW_DMG" >/dev/null

# Ensure ample free space for Finder .DS_Store metadata before attaching
hdiutil resize -size 120m "$RW_DMG" >/dev/null || true

# Attach natively under /Volumes/ so Finder exposes `disk "<volname>"` cleanly for AppleScript
ATTACH_OUTPUT="$(hdiutil attach -readwrite -noverify -noautoopen "$RW_DMG")"
MOUNT_DEV="$(echo "$ATTACH_OUTPUT" | awk '/\/dev\/disk/ {print $1; exit}')"
MOUNT_POINT="$(echo "$ATTACH_OUTPUT" | awk -F'\t' '/\/Volumes\// {print $NF; exit}')"
VOL_NAME="$(basename "$MOUNT_POINT")"

# Cleanup trap so interrupted builds never leave a stale mounted volume behind
cleanup_dmg_mount() {
  if [[ -n "${MOUNT_DEV:-}" ]] && [[ -n "${MOUNT_POINT:-}" ]] && mount | grep -q "$MOUNT_POINT"; then
    hdiutil detach "$MOUNT_DEV" -quiet 2>/dev/null || hdiutil detach "$MOUNT_DEV" -force -quiet 2>/dev/null || true
  fi
  rm -rf "$BG_WORK_DIR" "$RW_DMG"
}
trap cleanup_dmg_mount EXIT

# Hide .background directory cleanly on HFS+
SETFILE_BIN="$(xcrun -find SetFile 2>/dev/null || command -v SetFile || true)"
if [[ -n "$SETFILE_BIN" && -d "$MOUNT_POINT/.background" ]]; then
  "$SETFILE_BIN" -a V "$MOUNT_POINT/.background" || true
fi

# Style the Finder DMG window (600x380 canvas, Hairline Drop-Zone background, centered 116px icons)
if [[ "${SKIP_DMG_FINDER_STYLE:-0}" != "1" ]] && command -v osascript >/dev/null 2>&1; then
  echo "==> Configuring Finder DMG window layout (volume: $VOL_NAME)"
  if ! osascript <<APPLESCRIPT
with timeout of 30 seconds
tell application "Finder"
  tell disk "$VOL_NAME"
    open
    delay 1
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    try
      set pathbar visible of container window to false
    end try
    try
      set sidebar width of container window to 0
    end try
    set the bounds of container window to {160, 140, 760, 548}
    set viewOptions to the icon view options of container window
    set arrangement of viewOptions to not arranged
    set icon size of viewOptions to 116
    set text size of viewOptions to 12
    set label position of viewOptions to bottom
    set background picture of viewOptions to file ".background:$BG_FILE_NAME"
    set position of item "$APP_NAME" of container window to {168, 184}
    set position of item "Applications" of container window to {432, 184}
    update without registering applications
    delay 1.5
    close
    open
    delay 1
    close
  end tell
end tell
end timeout
APPLESCRIPT
  then
    echo "Warning: Finder AppleScript styling skipped (headless environment or Automation permission not granted)." >&2
  fi
fi

# Bind custom A9 volume icon after Finder finishes closing the window
if [[ -f "$APP_ICON_SRC" ]]; then
  cp "$APP_ICON_SRC" "$MOUNT_POINT/.VolumeIcon.icns"
  if [[ -n "$SETFILE_BIN" ]]; then
    "$SETFILE_BIN" -a C "$MOUNT_POINT" || true
  fi
fi

# Flush .DS_Store before detaching
chmod -Rf go-w "$MOUNT_POINT" 2>/dev/null || true
sync
sleep 1

echo "==> Detaching temporary volume and compressing UDZO disk image: $DMG_NAME"
hdiutil detach "$MOUNT_DEV" -quiet || { sleep 2; hdiutil detach "$MOUNT_DEV" -force -quiet; }
MOUNT_DEV=""

hdiutil convert "$RW_DMG" \
  -format UDZO \
  -imagekey zlib-level=9 \
  -ov \
  -o "$DMG_PATH" >/dev/null

rm -f "$RW_DMG"
rm -rf "$BG_WORK_DIR"
trap - EXIT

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
