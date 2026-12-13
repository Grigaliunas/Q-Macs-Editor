#!/usr/bin/env bash
set -euo pipefail

source "$(dirname "${BASH_SOURCE[0]}")/build_common.sh"
cd "$QMACS_ROOT_DIR"

[[ -n "${APP_SIGN_IDENTITY:-}" ]] || qmacs_fail "set APP_SIGN_IDENTITY to the App Store distribution signing identity"
[[ -n "${INSTALLER_SIGN_IDENTITY:-}" ]] || qmacs_fail "set INSTALLER_SIGN_IDENTITY to the Mac App Store installer signing identity"
[[ -n "${PROVISIONING_PROFILE_PATH:-}" && -f "$PROVISIONING_PROFILE_PATH" ]] || qmacs_fail "set PROVISIONING_PROFILE_PATH to the matching distribution profile"
[[ -n "${BUILD_NUMBER:-}" ]] || qmacs_fail "set a unique BUILD_NUMBER for this upload"
[[ -n "${ITS_APP_USES_NON_EXEMPT_ENCRYPTION:-}" ]] || qmacs_fail "set ITS_APP_USES_NON_EXEMPT_ENCRYPTION=true|false from the completed export-compliance assessment or use questionnaire to answer in App Store Connect"

qmacs_preflight
qmacs_require_tools productbuild pkgutil security
# This checks existing files and never redraws submission screenshots.
"$QMACS_ROOT_DIR/script/validate_app_store_assets.sh"
APP_SIGN_IDENTITY="$(python3 "$QMACS_ROOT_DIR/script/check_mac_profile.py" store "$PROVISIONING_PROFILE_PATH" "$APP_SIGN_IDENTITY" "$QMACS_ROOT_DIR/Config/QMacsEditor.entitlements")"
qmacs_build

DIST_DIR="$QMACS_ROOT_DIR/dist"
mkdir -p "$DIST_DIR"
STAGE_DIR="$(mktemp -d /private/tmp/qmacs-appstore.XXXXXX)"
PUBLISH_DIR="$(mktemp -d "$DIST_DIR/.qmacs-publish.XXXXXX")"
QMACS_STAGE_ROOT="$STAGE_DIR"
trap 'rm -rf "$STAGE_DIR" "$PUBLISH_DIR"' EXIT
APP_BUNDLE="$STAGE_DIR/$QMACS_DISPLAY_NAME.app"
PKG_NAME="$QMACS_APP_NAME-$QMACS_APP_VERSION-$QMACS_BUILD_NUMBER-AppStore.pkg"
PKG_PATH="$DIST_DIR/$PKG_NAME"
RELEASE_APP_PATH="$DIST_DIR/$QMACS_DISPLAY_NAME AppStore-$QMACS_APP_VERSION-$QMACS_BUILD_NUMBER.app"
[[ ! -e "$PKG_PATH" && ! -e "$RELEASE_APP_PATH" ]] || qmacs_fail "this version/build already has local release artifacts; choose a new build number"
STAGED_PKG="$STAGE_DIR/$QMACS_APP_NAME-AppStore.pkg"
qmacs_stage_app "$APP_BUNDLE" "$QMACS_ROOT_DIR/Config/QMacsEditor.entitlements" "$APP_SIGN_IDENTITY"

# Packaging is independent of a running app; it never requests quit or sends a signal.
productbuild --component "$APP_BUNDLE" /Applications --sign "$INSTALLER_SIGN_IDENTITY" "$STAGED_PKG"
xattr -c "$STAGED_PKG"
pkgutil --check-signature "$STAGED_PKG"
COPIED_PKG="$PUBLISH_DIR/$PKG_NAME"
cp -X "$STAGED_PKG" "$COPIED_PKG"
pkgutil --check-signature "$COPIED_PKG"
COPIED_APP="$PUBLISH_DIR/$QMACS_DISPLAY_NAME.app"
cp -R -X "$APP_BUNDLE" "$COPIED_APP"
QMACS_STAGE_ROOT="$PUBLISH_DIR"
qmacs_prune_staged_metadata "$COPIED_APP"
qmacs_verify_app "$COPIED_APP"
mv "$COPIED_PKG" "$PKG_PATH"
mv "$COPIED_APP" "$RELEASE_APP_PATH"
qmacs_verify_app "$RELEASE_APP_PATH"
echo "Built App Store candidate package: $PKG_PATH"
echo "Retained signed app for verification: $RELEASE_APP_PATH"
echo "Packaging checks do not establish live App Store approval or screenshot accuracy."
