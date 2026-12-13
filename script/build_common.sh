#!/usr/bin/env bash
# Shared by the local and App Store build entrypoints. This file is sourced.

QMACS_ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
QMACS_APP_NAME="QMacsEditor"
QMACS_DISPLAY_NAME="Qmacs Editor"
QMACS_BUNDLE_ID="org.qgpl.qmacs.editor"
QMACS_MIN_SYSTEM_VERSION="14.0"
QMACS_APP_VERSION="${APP_VERSION:-0.4.0}"
QMACS_BUILD_NUMBER="${BUILD_NUMBER:-7}"

qmacs_fail() {
  echo "error: $*" >&2
  exit 1
}

qmacs_require_tools() {
  local tool
  for tool in "$@"; do
    command -v "$tool" >/dev/null 2>&1 || qmacs_fail "required tool not found: $tool"
  done
}

qmacs_preflight() {
  [[ "$(uname -s)" == "Darwin" ]] || qmacs_fail "native app packaging requires macOS"
  qmacs_require_tools cargo swift xcrun codesign install_name_tool otool plutil xattr
  cargo --version >/dev/null || qmacs_fail "Rust toolchain is unavailable"
  swift --version >/dev/null || qmacs_fail "Swift toolchain is unavailable"
  xcrun --find clang >/dev/null || qmacs_fail "active developer tools do not include clang"
  xcrun --show-sdk-path >/dev/null || qmacs_fail "active developer tools do not include a macOS SDK"
  [[ "$QMACS_APP_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || qmacs_fail "APP_VERSION must use major.minor.patch"
  [[ "$QMACS_BUILD_NUMBER" =~ ^[1-9][0-9]*$ ]] || qmacs_fail "BUILD_NUMBER must be a positive integer"
  case "${ITS_APP_USES_NON_EXEMPT_ENCRYPTION:-}" in
    ""|true|false|questionnaire) ;;
    *) qmacs_fail "ITS_APP_USES_NON_EXEMPT_ENCRYPTION must be true, false, or questionnaire when supplied" ;;
  esac
  case "${SWIFT_BUILD_SYSTEM:-}" in
    ""|native|swiftbuild) ;;
    *) qmacs_fail "SWIFT_BUILD_SYSTEM must be native or swiftbuild when supplied" ;;
  esac
  case "${SWIFT_DISABLE_SANDBOX:-}" in
    ""|0|1) ;;
    *) qmacs_fail "SWIFT_DISABLE_SANDBOX must be 0 or 1 when supplied" ;;
  esac
  [[ -f "$QMACS_ROOT_DIR/Sources/QMacsEditor/Resources/AppIcon.icns" ]] || qmacs_fail "app icon is missing"
  plutil -lint "$QMACS_ROOT_DIR/Sources/QMacsEditor/Resources/PrivacyInfo.xcprivacy" >/dev/null
}

qmacs_swift_arguments() {
  QMACS_SWIFT_ARGUMENTS=(--package-path "$QMACS_ROOT_DIR" -c release)
  if [[ -n "${SWIFT_BUILD_SYSTEM:-}" ]]; then
    QMACS_SWIFT_ARGUMENTS+=(--build-system "$SWIFT_BUILD_SYSTEM")
  fi
  if [[ -n "${SWIFT_SCRATCH_PATH:-}" ]]; then
    QMACS_SWIFT_ARGUMENTS+=(--scratch-path "$SWIFT_SCRATCH_PATH")
  fi
  if [[ "${SWIFT_DISABLE_SANDBOX:-0}" == "1" ]]; then
    # Build-process sandbox only; the app keeps its App Sandbox entitlements.
    QMACS_SWIFT_ARGUMENTS+=(--disable-sandbox)
  fi
}

qmacs_build() {
  export MACOSX_DEPLOYMENT_TARGET="$QMACS_MIN_SYSTEM_VERSION"
  export RUSTFLAGS="${RUSTFLAGS:-} -C link-arg=-Wl,-install_name,@rpath/libqmacs_core.dylib"
  cargo build --locked --manifest-path "$QMACS_ROOT_DIR/CoreRust/Cargo.toml" --release
  qmacs_swift_arguments
  swift build "${QMACS_SWIFT_ARGUMENTS[@]}" --product "$QMACS_APP_NAME"
  QMACS_BUILD_DIRECTORY="$(swift build "${QMACS_SWIFT_ARGUMENTS[@]}" --show-bin-path)"
  QMACS_BUILD_BINARY="$QMACS_BUILD_DIRECTORY/$QMACS_APP_NAME"
  QMACS_RUST_DYLIB="$QMACS_ROOT_DIR/CoreRust/target/release/libqmacs_core.dylib"
}

qmacs_test() {
  export MACOSX_DEPLOYMENT_TARGET="$QMACS_MIN_SYSTEM_VERSION"
  qmacs_swift_arguments
  swift test "${QMACS_SWIFT_ARGUMENTS[@]}"
}

qmacs_strip_build_rpaths() {
  local binary="$1"
  local rpath
  local rpaths
  rpaths="$(otool -l "$binary" | awk '/cmd LC_RPATH/{next_path=1;next} next_path && /path /{sub(/^[ \t]*path /, ""); sub(/ \(offset.*$/, ""); print; next_path=0}')"
  while IFS= read -r rpath; do
    case "$rpath" in
      ""|/usr/lib/swift|'@executable_path/../Frameworks') ;; # Bundle or system runtime only.
      *) install_name_tool -delete_rpath "$rpath" "$binary" ;;
    esac
  done <<<"$rpaths"

  if ! otool -l "$binary" | awk '/cmd LC_RPATH/{next_path=1;next} next_path && /path /{print $2;next_path=0}' | grep -Fx '@executable_path/../Frameworks' >/dev/null; then
    install_name_tool -add_rpath '@executable_path/../Frameworks' "$binary"
  fi
  local core_dependency
  core_dependency="$(otool -L "$binary" | awk 'NR>1 && /libqmacs_core\.dylib/ {sub(/^[ \t]*/, ""); sub(/ \(compatibility version.*$/, ""); print}')"
  [[ -n "$core_dependency" ]] || qmacs_fail "native executable does not link the Rust core"
  if [[ "$core_dependency" != '@rpath/libqmacs_core.dylib' ]]; then
    install_name_tool -change "$core_dependency" '@rpath/libqmacs_core.dylib' "$binary"
  fi
}

qmacs_write_plist() {
  local plist="$1"
  cat >"$plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>$QMACS_APP_NAME</string>
  <key>CFBundleIdentifier</key><string>$QMACS_BUNDLE_ID</string>
  <key>CFBundleName</key><string>$QMACS_DISPLAY_NAME</string>
  <key>CFBundleDisplayName</key><string>$QMACS_DISPLAY_NAME</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleShortVersionString</key><string>$QMACS_APP_VERSION</string>
  <key>CFBundleVersion</key><string>$QMACS_BUILD_NUMBER</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
  <key>LSMinimumSystemVersion</key><string>$QMACS_MIN_SYSTEM_VERSION</string>
  <key>NSUbiquitousContainers</key>
  <dict>
    <key>iCloud.$QMACS_BUNDLE_ID</key>
    <dict>
      <key>NSUbiquitousContainerName</key><string>$QMACS_DISPLAY_NAME</string>
      <key>NSUbiquitousContainerIsDocumentScopePublic</key><true/>
      <key>NSUbiquitousContainerSupportedFolderLevels</key><string>Any</string>
    </dict>
  </dict>
  <key>NSAppTransportSecurity</key><dict><key>NSAllowsArbitraryLoads</key><false/></dict>
  <key>NSHumanReadableCopyright</key><string>Copyright 2026 Qmacs Editor contributors.</string>
  <key>NSPrincipalClass</key><string>NSApplication</string>
PLIST
  if [[ "${ITS_APP_USES_NON_EXEMPT_ENCRYPTION:-}" == true || "${ITS_APP_USES_NON_EXEMPT_ENCRYPTION:-}" == false ]]; then
    printf '  <key>ITSAppUsesNonExemptEncryption</key><%s/>\n' "$ITS_APP_USES_NON_EXEMPT_ENCRYPTION" >>"$plist"
  fi
  printf '</dict>\n</plist>\n' >>"$plist"
  plutil -lint "$plist" >/dev/null
}

qmacs_prune_staged_metadata() {
  local bundle="$1"
  [[ -n "${QMACS_STAGE_ROOT:-}" && -d "$QMACS_STAGE_ROOT" ]] || qmacs_fail "metadata cleanup requires an owned staging directory"
  local dist_root stage_root bundle_root
  dist_root="$(cd "$QMACS_ROOT_DIR/dist" && pwd -P)"
  stage_root="$(cd "$QMACS_STAGE_ROOT" && pwd -P)"
  bundle_root="$(cd "$bundle" && pwd -P)"
  case "$stage_root" in
    "$dist_root"/.qmacs-local.*|"$dist_root"/.qmacs-appstore.*|"$dist_root"/.qmacs-publish.*|/private/tmp/qmacs-local.*|/private/tmp/qmacs-appstore.*) ;;
    *) qmacs_fail "metadata cleanup refused outside a generated project staging directory" ;;
  esac
  [[ "$bundle_root" == "$stage_root/"* ]] || qmacs_fail "metadata cleanup refused outside the owned staging directory"
  # Do not follow symlinks; metadata in the source checkout or outside staging stays untouched.
  find "$bundle_root" -type f -name '._*' -delete
}

qmacs_stage_app() {
  local bundle="$1"
  local entitlements="$2"
  local identity="$3"
  local contents="$bundle/Contents"
  local binary="$contents/MacOS/$QMACS_APP_NAME"
  local library="$contents/Frameworks/libqmacs_core.dylib"

  plutil -lint "$entitlements" >/dev/null
  mkdir -p "$contents/MacOS" "$contents/Frameworks" "$contents/Resources"
  cp -X "$QMACS_BUILD_BINARY" "$binary"
  cp -X "$QMACS_RUST_DYLIB" "$library"
  cp -X "$QMACS_ROOT_DIR/Sources/QMacsEditor/Resources/AppIcon.icns" "$contents/Resources/AppIcon.icns"
  cp -X "$QMACS_ROOT_DIR/Sources/QMacsEditor/Resources/PrivacyInfo.xcprivacy" "$contents/Resources/PrivacyInfo.xcprivacy"
  local resource_bundle="$QMACS_BUILD_DIRECTORY/${QMACS_APP_NAME}_${QMACS_APP_NAME}.bundle"
  [[ -d "$resource_bundle" ]] || qmacs_fail "SwiftPM resource bundle is missing: $resource_bundle"
  cp -R -X "$resource_bundle" "$contents/Resources/"
  if [[ "$identity" != "-" && -n "${PROVISIONING_PROFILE_PATH:-}" ]]; then
    cp -X "$PROVISIONING_PROFILE_PATH" "$contents/embedded.provisionprofile"
  fi
  chmod +x "$binary"
  qmacs_strip_build_rpaths "$binary"
  install_name_tool -id '@rpath/libqmacs_core.dylib' "$library"
  qmacs_write_plist "$contents/Info.plist"
  chmod -R a+rX "$bundle"
  qmacs_prune_staged_metadata "$bundle"
  xattr -cr "$bundle"

  local signing_arguments=(--force --options runtime --sign "$identity")
  if [[ "$identity" != "-" ]]; then
    signing_arguments+=(--timestamp)
  fi
  codesign "${signing_arguments[@]}" "$library"
  qmacs_prune_staged_metadata "$bundle"
  codesign "${signing_arguments[@]}" --entitlements "$entitlements" "$bundle"
  qmacs_prune_staged_metadata "$bundle"
  qmacs_verify_app "$bundle"
}

qmacs_verify_app() {
  local bundle="$1"
  codesign --verify --strict --verbose=2 "$bundle/Contents/Frameworks/libqmacs_core.dylib" &&
    codesign --verify --deep --strict --verbose=2 "$bundle"
}

qmacs_app_running() {
  local status=0
  pgrep -x "$QMACS_APP_NAME" >/dev/null 2>&1 || status=$?
  case "$status" in
    0) return 0 ;;
    1) return 1 ;;
    *) qmacs_fail "cannot query the app process list (pgrep exit $status); stopping safely" ;;
  esac
}

qmacs_gracefully_quit() {
  qmacs_app_running || return 0
  echo "Requesting normal app quit. Save or cancel in the app if prompted."
  if ! osascript - "$QMACS_BUNDLE_ID" <<'APPLESCRIPT'
on run arguments
  with timeout of 30 seconds
    tell application id (item 1 of arguments) to quit
  end timeout
end run
APPLESCRIPT
  then
    qmacs_fail "app quit was cancelled or could not complete; the running app and previous bundle were preserved"
  fi
  local attempt
  for attempt in {1..20}; do
    qmacs_app_running || return 0
    sleep 0.25
  done
  qmacs_fail "app is still running; close it normally before relaunching. No process was killed"
}
