#!/usr/bin/env bash
set -euo pipefail

# Builds a Release Universal (arm64 + x86_64) CreditBar.app and packages it into a compressed macOS .dmg.
# Usage:
#   ./scripts/package_dmg.sh                 # production build (no Demo Mode)
#   ./scripts/package_dmg.sh 0.1.0           # explicit SemVer release version
#   ENABLE_DEMO=1 ./scripts/package_dmg.sh   # internal demo-enabled build (-D CREDITBAR_DEMO)
#
# Optional signing/notarization environment variables (for Apple Developer ID builds):
#   CODESIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)"
#   DEVELOPMENT_TEAM="TEAMID"
#   NOTARY_KEYCHAIN_PROFILE="CreditBarNotary"

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

read_build_setting() {
  local key="$1"
  local fallback="$2"
  local val
  val="$(xcodebuild -project "$ROOT_DIR/CreditBar.xcodeproj" -target CreditBar -configuration Release -showBuildSettings 2>/dev/null \
    | awk -v k="$key" '$1 == k && $2 == "=" { print $3; exit }')"
  if [[ -n "$val" ]]; then
    printf '%s' "$val"
  else
    printf '%s' "$fallback"
  fi
}

RAW_VERSION="${1:-$(read_build_setting CREDITBAR_SEMVER 0.1.0)}"
VERSION="${RAW_VERSION#[vV]}"
BUILD_NUMBER="${BUILD_NUMBER:-$(read_build_setting CURRENT_PROJECT_VERSION 1)}"

# Strict SemVer 2.0 validation (3-part core X.Y.Z without leading zeros, optional strict prerelease/build).
SEMVER_RE='^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(-((0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*)(\.(0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*))*))?(\+[0-9A-Za-z-]+(\.[0-9A-Za-z-]+)*)?$'
if [[ ! "$VERSION" =~ $SEMVER_RE ]]; then
  echo "Error: Version must be strict 3-part SemVer 2.0 (e.g. 0.1.0 or 0.2.0-beta.1), got: ${RAW_VERSION}" >&2
  exit 1
fi

# Apple CFBundleShortVersionString requires numeric X.Y.Z; full SemVer (including prerelease) goes in CreditBarSemVer.
BUNDLE_VERSION_CORE="${VERSION%%[-+]*}"

SIGN_IDENTITY="${CODESIGN_IDENTITY:--}"
DEVELOPMENT_TEAM="${DEVELOPMENT_TEAM:-}"
ARCH_LIST="${BUILD_ARCHS:-arm64 x86_64}"
EXTRA_SWIFT_FLAGS="${EXTRA_SWIFT_FLAGS:-}"
ENABLE_DEMO="${ENABLE_DEMO:-0}"
DSSTORE_PYTHON="${DSSTORE_PYTHON:-python3}"
REQUIRE_DMG_DSSTORE="${REQUIRE_DMG_DSSTORE:-0}"

if [[ -n "${NOTARY_KEYCHAIN_PROFILE:-}" && "$SIGN_IDENTITY" == "-" ]]; then
  echo "Error: NOTARY_KEYCHAIN_PROFILE requires CODESIGN_IDENTITY to be set to a Developer ID Application certificate." >&2
  exit 1
fi

if [[ "$ENABLE_DEMO" == "1" || "$ENABLE_DEMO" == "true" ]]; then
  DEMO_SUFFIX="-demo"
  EXTRA_SWIFT_FLAGS="${EXTRA_SWIFT_FLAGS:+$EXTRA_SWIFT_FLAGS }-D CREDITBAR_DEMO"
else
  DEMO_SUFFIX=""
fi

DIST_DIR="$ROOT_DIR/dist"
DERIVED_DIR="$ROOT_DIR/build/ReleaseDerivedData"
STAGE_DIR="$ROOT_DIR/build/dmg-stage"
BG_WORK_DIR="$ROOT_DIR/build/dmg-bg"
RW_DMG="$ROOT_DIR/build/CreditBar-rw.dmg"
VERIFY_MNT=""
APP_NAME="CreditBar.app"
MOUNT_DEV=""
MOUNT_POINT=""

cleanup_dmg_mount() {
  if [[ -n "${MOUNT_DEV:-}" && -n "${MOUNT_POINT:-}" ]] && mount | grep -Fq " on ${MOUNT_POINT} ("; then
    hdiutil detach "$MOUNT_DEV" -quiet 2>/dev/null || hdiutil detach "$MOUNT_DEV" -force -quiet 2>/dev/null || true
  fi
  if [[ -n "${VERIFY_MNT:-}" ]]; then
    if mount | grep -Fq " on ${VERIFY_MNT} ("; then
      hdiutil detach "$VERIFY_MNT" -quiet 2>/dev/null || hdiutil detach "$VERIFY_MNT" -force -quiet 2>/dev/null || true
    fi
    rmdir "$VERIFY_MNT" 2>/dev/null || true
  fi
  rm -rf "$STAGE_DIR" "$BG_WORK_DIR" "$RW_DMG"
}
trap cleanup_dmg_mount EXIT

if [[ "$ARCH_LIST" == *"arm64"* && "$ARCH_LIST" == *"x86_64"* ]]; then
  ARCH_SUFFIX="universal"
else
  ARCH_SUFFIX="$(echo "$ARCH_LIST" | tr ' ' '-')"
fi

DMG_NAME="CreditBar-${VERSION}${DEMO_SUFFIX}-${ARCH_SUFFIX}.dmg"
DMG_PATH="$DIST_DIR/$DMG_NAME"
SHA_PATH="$DMG_PATH.sha256"

echo "==> Building CreditBar v${VERSION} (bundle ${BUNDLE_VERSION_CORE}, build ${BUILD_NUMBER}, ${ARCH_LIST}, sign: ${SIGN_IDENTITY}, demo: ${ENABLE_DEMO})"
rm -rf "$DERIVED_DIR" "$STAGE_DIR" "$BG_WORK_DIR" "$RW_DMG"
mkdir -p "$DIST_DIR" "$STAGE_DIR" "$BG_WORK_DIR"

BUILD_ARGS=(
  -project "$ROOT_DIR/CreditBar.xcodeproj"
  -scheme CreditBar
  -configuration Release
  -derivedDataPath "$DERIVED_DIR"
  ARCHS="$ARCH_LIST"
  ONLY_ACTIVE_ARCH=NO
  CODE_SIGN_IDENTITY="$SIGN_IDENTITY"
  CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO
  MARKETING_VERSION="$BUNDLE_VERSION_CORE"
  CREDITBAR_SEMVER="$VERSION"
  CURRENT_PROJECT_VERSION="$BUILD_NUMBER"
)

if [[ "$SIGN_IDENTITY" != "-" ]]; then
  BUILD_ARGS+=(
    ENABLE_HARDENED_RUNTIME=YES
    CODE_SIGN_STYLE=Manual
    OTHER_CODE_SIGN_FLAGS="--timestamp"
  )
  if [[ -n "$DEVELOPMENT_TEAM" ]]; then
    BUILD_ARGS+=(DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM")
  fi
fi

if [[ -n "$EXTRA_SWIFT_FLAGS" ]]; then
  BUILD_ARGS+=(OTHER_SWIFT_FLAGS="$EXTRA_SWIFT_FLAGS")
fi

xcodebuild "${BUILD_ARGS[@]}" build

APP_PATH="$DERIVED_DIR/Build/Products/Release/$APP_NAME"
WIDGET_PATH="$APP_PATH/Contents/PlugIns/CreditBarWidgetExtension.appex"
if [[ ! -d "$APP_PATH" ]]; then
  echo "Error: Built app not found at $APP_PATH" >&2
  exit 1
fi
if [[ ! -d "$WIDGET_PATH" ]]; then
  echo "Error: Embedded WidgetKit extension not found at $WIDGET_PATH" >&2
  exit 1
fi

echo "==> Verifying app bundle, embedded WidgetKit extension, versions, and architectures"
for arch in $ARCH_LIST; do
  lipo "$APP_PATH/Contents/MacOS/CreditBar" -verify_arch "$arch"
  lipo "$WIDGET_PATH/Contents/MacOS/CreditBarWidgetExtension" -verify_arch "$arch"
done
lipo -info "$APP_PATH/Contents/MacOS/CreditBar"
lipo -info "$WIDGET_PATH/Contents/MacOS/CreditBarWidgetExtension"

verify_plist_version() {
  local plist_path="$1"
  local label="$2"
  local check_semver="$3"
  local actual_ver actual_build actual_semver
  actual_ver="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$plist_path")"
  actual_build="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$plist_path")"
  if [[ "$actual_ver" != "$BUNDLE_VERSION_CORE" || "$actual_build" != "$BUILD_NUMBER" ]]; then
    echo "Error: ${label} Info.plist version mismatch (expected ${BUNDLE_VERSION_CORE} / ${BUILD_NUMBER}, got ${actual_ver} / ${actual_build})" >&2
    exit 1
  fi
  if [[ "$check_semver" == "1" ]]; then
    actual_semver="$(/usr/libexec/PlistBuddy -c 'Print :CreditBarSemVer' "$plist_path")"
    if [[ "$actual_semver" != "$VERSION" ]]; then
      echo "Error: ${label} CreditBarSemVer mismatch (expected ${VERSION}, got ${actual_semver})" >&2
      exit 1
    fi
  fi
}

verify_plist_version "$APP_PATH/Contents/Info.plist" "CreditBar.app" 1
verify_plist_version "$WIDGET_PATH/Contents/Info.plist" "CreditBarWidgetExtension.appex" 0

echo "==> Verifying Release entitlements (no get-task-allow) and production binary hygiene"
for bundle in "$APP_PATH" "$WIDGET_PATH"; do
  entitlements_out="$(codesign -d --entitlements :- "$bundle" 2>/dev/null || true)"
  if echo "$entitlements_out" | grep -q "com.apple.security.get-task-allow"; then
    echo "Error: Release bundle unexpectedly contains get-task-allow entitlement: $bundle" >&2
    exit 1
  fi
done

if [[ "$ENABLE_DEMO" != "1" ]]; then
  if nm -gU "$APP_PATH/Contents/MacOS/CreditBar" 2>/dev/null | grep -qiE "DemoFixtures|DemoBalanceFetcher"; then
    echo "Error: Production Release binary unexpectedly contains Demo symbols" >&2
    exit 1
  fi
fi

if [[ "$SIGN_IDENTITY" != "-" ]]; then
  echo "==> Verifying Developer ID code signature"
  codesign --verify --deep --strict --verbose=2 "$APP_PATH"
fi

echo "==> Staging DMG contents"
cp -R "$APP_PATH" "$STAGE_DIR/$APP_NAME"
ln -s /Applications "$STAGE_DIR/Applications"
mkdir -p "$STAGE_DIR/.background"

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

rm -f "$DMG_PATH" "$SHA_PATH" "$RW_DMG"

echo "==> Creating temporary read-write disk image for Finder styling"
hdiutil create \
  -volname "CreditBar" \
  -srcfolder "$STAGE_DIR" \
  -fs HFS+ \
  -fsargs "-c c=64,a=16,e=16" \
  -format UDRW \
  -ov \
  "$RW_DMG" >/dev/null

# Ensure ample free space for Finder .DS_Store metadata and volume icon before attaching
STAGE_MB="$(du -sm "$STAGE_DIR" | awk '{print $1}')"
TARGET_MB=$((STAGE_MB + 64))
if (( TARGET_MB < 120 )); then
  TARGET_MB=120
fi
hdiutil resize -size "${TARGET_MB}m" "$RW_DMG" >/dev/null || true

# Attach natively under /Volumes/ so Finder exposes the mounted volume cleanly
ATTACH_OUTPUT="$(hdiutil attach -readwrite -noverify -noautoopen "$RW_DMG")"
MOUNT_DEV="$(echo "$ATTACH_OUTPUT" | awk '/\/dev\/disk/ {print $1; exit}')"
MOUNT_POINT="$(echo "$ATTACH_OUTPUT" | awk -F'\t' '/\/Volumes\// {print $NF; exit}')"

if [[ -z "$MOUNT_DEV" || -z "$MOUNT_POINT" || ! -d "$MOUNT_POINT" ]]; then
  echo "Error: Failed to parse mounted DMG volume from hdiutil attach output:" >&2
  echo "$ATTACH_OUTPUT" >&2
  exit 1
fi

# Hide .background directory cleanly on HFS+
SETFILE_BIN="$(xcrun -find SetFile 2>/dev/null || command -v SetFile || true)"
if [[ -n "$SETFILE_BIN" && -d "$MOUNT_POINT/.background" ]]; then
  "$SETFILE_BIN" -a V "$MOUNT_POINT/.background" || true
fi

# Style the Finder DMG window (600x380 canvas, Hairline Drop-Zone background, centered 116px icons).
# Uses `make new Finder window to targetFolder` with POSIX alias addressing so pre-existing
# /Volumes/CreditBar mounts never collide with the temporary RW volume.
FINDER_STYLED=0
if [[ "${SKIP_DMG_FINDER_STYLE:-0}" != "1" ]] && command -v osascript >/dev/null 2>&1; then
  echo "==> Configuring Finder DMG window layout (mount: $MOUNT_POINT)"
  if osascript - "$MOUNT_POINT" "$BG_FILE_NAME" "$APP_NAME" <<'APPLESCRIPT'
on run argv
  set mountPoint to item 1 of argv
  set bgFileName to item 2 of argv
  set appName to item 3 of argv
  set targetFolder to (POSIX file mountPoint) as alias
  set bgAlias to (POSIX file (mountPoint & "/.background/" & bgFileName)) as alias
  with timeout of 30 seconds
    tell application "Finder"
      set win to make new Finder window to targetFolder
      delay 1
      set current view of win to icon view
      set toolbar visible of win to false
      set statusbar visible of win to false
      try
        set pathbar visible of win to false
      end try
      try
        set sidebar width of win to 0
      end try
      set the bounds of win to {160, 140, 760, 548}
      set viewOptions to the icon view options of win
      set arrangement of viewOptions to not arranged
      set icon size of viewOptions to 116
      set text size of viewOptions to 12
      set label position of viewOptions to bottom
      set background picture of viewOptions to bgAlias
      set position of item appName of win to {168, 184}
      set position of item "Applications" of win to {432, 184}
      update targetFolder without registering applications
      delay 1.5
      close win
      set verifyWin to make new Finder window to targetFolder
      delay 1
      close verifyWin
    end tell
  end timeout
end run
APPLESCRIPT
  then
    if [[ -f "$MOUNT_POINT/.DS_Store" ]]; then
      FINDER_STYLED=1
    fi
  else
    echo "Warning: Finder AppleScript styling failed or timed out; trying headless .DS_Store generator." >&2
  fi
fi

# Headless fallback (e.g. GitHub Actions macos-15 where Finder Automation is denied)
if [[ "$FINDER_STYLED" != "1" ]]; then
  rm -f "$MOUNT_POINT/.DS_Store"
  echo "==> Generating .DS_Store via scripts/generate_dmg_dsstore.py"
  if ! "$DSSTORE_PYTHON" "$ROOT_DIR/scripts/generate_dmg_dsstore.py" "$MOUNT_POINT" "$APP_NAME" "$BG_FILE_NAME"; then
    if [[ "$REQUIRE_DMG_DSSTORE" == "1" ]]; then
      echo "Error: Failed to generate .DS_Store for DMG installer (REQUIRE_DMG_DSSTORE=1)." >&2
      exit 1
    fi
    echo "Warning: Proceeding without .DS_Store (install ds-store + mac-alias for headless styling)." >&2
  fi
fi

if [[ "$REQUIRE_DMG_DSSTORE" == "1" && ! -f "$MOUNT_POINT/.DS_Store" ]]; then
  echo "Error: Expected .DS_Store inside mounted DMG but none was written." >&2
  exit 1
fi

# Bind custom A9 volume icon after Finder / .DS_Store finishes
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
MOUNT_POINT=""

hdiutil convert "$RW_DMG" \
  -format UDZO \
  -imagekey zlib-level=9 \
  -ov \
  -o "$DMG_PATH" >/dev/null

echo "==> Verifying compressed DMG integrity and .DS_Store layout"
hdiutil verify "$DMG_PATH" >/dev/null
VERIFY_MNT="$(mktemp -d /tmp/creditbar-dmg-verify.XXXXXX)"
hdiutil attach -readonly -nobrowse -mountpoint "$VERIFY_MNT" "$DMG_PATH" >/dev/null
if [[ "$REQUIRE_DMG_DSSTORE" == "1" || -f "$VERIFY_MNT/.DS_Store" ]]; then
  "$DSSTORE_PYTHON" "$ROOT_DIR/scripts/generate_dmg_dsstore.py" --verify "$VERIFY_MNT" "$APP_NAME" "$BG_FILE_NAME"
fi
hdiutil detach "$VERIFY_MNT" -quiet
rmdir "$VERIFY_MNT"
VERIFY_MNT=""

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
  if [[ "${VERSION%%+*}" == *"-"* ]]; then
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

echo ""
echo "Done:"
echo "  DMG:      $DMG_PATH"
echo "  SHA256:   $(cat "$SHA_PATH")"
if [[ -z "$DEMO_SUFFIX" ]]; then
  echo "  Manifest: $MANIFEST_PATH"
fi
