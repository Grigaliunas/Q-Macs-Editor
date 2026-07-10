#!/usr/bin/env bash
set -euo pipefail

APP_SIGN_IDENTITY="${APP_SIGN_IDENTITY:-}"
INSTALLER_SIGN_IDENTITY="${INSTALLER_SIGN_IDENTITY:-}"
PROVISIONING_PROFILE_PATH="${PROVISIONING_PROFILE_PATH:-}"
# Build number must be unique per version. Bump this for each new upload of 0.1.0.
BUILD_NUMBER="${BUILD_NUMBER:-2}"

if [[ -z "$APP_SIGN_IDENTITY" || -z "$INSTALLER_SIGN_IDENTITY" ]]; then
  cat >&2 <<USAGE
usage:
  APP_SIGN_IDENTITY="Apple Distribution: Example, Inc. (TEAMID)" \\
  INSTALLER_SIGN_IDENTITY="3rd Party Mac Developer Installer: Example, Inc. (TEAMID)" \\
  PROVISIONING_PROFILE_PATH="/path/to/profile.provisionprofile" \\
  ./script/build_app_store_candidate.sh
USAGE
  exit 2
fi

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="QMacsEditor"
DISPLAY_NAME="Qmacs Editor"
BUNDLE_ID="org.qgpl.qmacs.editor"
MIN_SYSTEM_VERSION="14.0"
DIST_DIR="$ROOT_DIR/dist"
STAGE_DIR="${TMPDIR:-/tmp}/qmacs-editor-appstore"
APP_BUNDLE="$STAGE_DIR/$DISPLAY_NAME.app"
PKG_PATH="$DIST_DIR/$APP_NAME-AppStore.pkg"
APP_CONTENTS="$APP_BUNDLE/Contents"
APP_MACOS="$APP_CONTENTS/MacOS"
APP_FRAMEWORKS="$APP_CONTENTS/Frameworks"
APP_RESOURCES="$APP_CONTENTS/Resources"
APP_BINARY="$APP_MACOS/$APP_NAME"
INFO_PLIST="$APP_CONTENTS/Info.plist"
RUST_DYLIB="$ROOT_DIR/CoreRust/target/release/libqmacs_core.dylib"
ENTITLEMENTS="$ROOT_DIR/Config/QMacsEditor.entitlements"

"$ROOT_DIR/script/generate_app_store_assets.swift"
"$ROOT_DIR/script/validate_app_store_assets.sh"

pkill -x "$APP_NAME" >/dev/null 2>&1 || true

export MACOSX_DEPLOYMENT_TARGET="$MIN_SYSTEM_VERSION"
export RUSTFLAGS="${RUSTFLAGS:-} -C link-arg=-Wl,-install_name,@rpath/libqmacs_core.dylib"
cargo build --manifest-path "$ROOT_DIR/CoreRust/Cargo.toml" --release
swift build -c release --product "$APP_NAME"
BUILD_BINARY="$(swift build -c release --show-bin-path)/$APP_NAME"

rm -rf "$STAGE_DIR" "$PKG_PATH"
mkdir -p "$APP_MACOS" "$APP_FRAMEWORKS" "$APP_RESOURCES"
cp "$BUILD_BINARY" "$APP_BINARY"
cp "$RUST_DYLIB" "$APP_FRAMEWORKS/libqmacs_core.dylib"
cp "$ROOT_DIR/Sources/QMacsEditor/Resources/AppIcon.icns" "$APP_RESOURCES/AppIcon.icns"
cp "$ROOT_DIR/Sources/QMacsEditor/Resources/PrivacyInfo.xcprivacy" "$APP_RESOURCES/PrivacyInfo.xcprivacy"
chmod +x "$APP_BINARY"
xattr -cr "$APP_BUNDLE" >/dev/null 2>&1 || true

if [[ -n "$PROVISIONING_PROFILE_PATH" ]]; then
  cp "$PROVISIONING_PROFILE_PATH" "$APP_CONTENTS/embedded.provisionprofile"
fi

cat >"$INFO_PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key>
  <string>$APP_NAME</string>
  <key>CFBundleIdentifier</key>
  <string>$BUNDLE_ID</string>
  <key>CFBundleName</key>
  <string>$DISPLAY_NAME</string>
  <key>CFBundleDisplayName</key>
  <string>$DISPLAY_NAME</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>0.1.0</string>
  <key>CFBundleVersion</key>
  <string>$BUILD_NUMBER</string>
  <key>ITSAppUsesNonExemptEncryption</key>
  <false/>
  <key>LSApplicationCategoryType</key>
  <string>public.app-category.productivity</string>
  <key>LSMinimumSystemVersion</key>
  <string>$MIN_SYSTEM_VERSION</string>
  <key>NSAppTransportSecurity</key>
  <dict>
    <key>NSAllowsArbitraryLoads</key>
    <false/>
  </dict>
  <key>NSHumanReadableCopyright</key>
  <string>Copyright 2026 Qmacs Editor contributors.</string>
  <key>NSPrincipalClass</key>
  <string>NSApplication</string>
  <key>NSSupportsAutomaticTermination</key>
  <true/>
  <key>NSSupportsSuddenTermination</key>
  <true/>
</dict>
</plist>
PLIST

# Normalize permissions so every staged file is world-readable. This source tree
# is mode 0600/0700 under a restrictive umask, which productbuild would otherwise
# package as root-only-readable, causing App Store upload to fail with error 90255.
chmod -R a+rX "$APP_BUNDLE"

codesign --force --options runtime --timestamp --sign "$APP_SIGN_IDENTITY" "$APP_FRAMEWORKS/libqmacs_core.dylib"
codesign --force --options runtime --timestamp --entitlements "$ENTITLEMENTS" --sign "$APP_SIGN_IDENTITY" "$APP_BUNDLE"
codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE"

mkdir -p "$DIST_DIR"
productbuild --component "$APP_BUNDLE" /Applications --sign "$INSTALLER_SIGN_IDENTITY" "$PKG_PATH"
xattr -c "$PKG_PATH" >/dev/null 2>&1 || true
pkgutil --check-signature "$PKG_PATH"

echo "Built App Store candidate package: $PKG_PATH"
