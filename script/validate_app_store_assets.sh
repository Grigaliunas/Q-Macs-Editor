#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_STORE_DIR="$ROOT_DIR/AppStore"
SCREENSHOT_DIR="${APP_STORE_SCREENSHOT_DIR:-$APP_STORE_DIR/Screenshots/en-US}"
ICON_PNG="$APP_STORE_DIR/Icons/AppIcon-1024.png"
ICON_ICNS="$ROOT_DIR/Sources/QMacsEditor/Resources/AppIcon.icns"
PRIVACY="$ROOT_DIR/Sources/QMacsEditor/Resources/PrivacyInfo.xcprivacy"
ENTITLEMENTS="$ROOT_DIR/Config/QMacsEditor.entitlements"

for tool in /usr/bin/sips /usr/bin/plutil /usr/libexec/PlistBuddy; do
  [[ -x "$tool" ]] || { echo "error: required macOS tool is missing: $tool" >&2; exit 1; }
done

fail() {
  echo "error: $*" >&2
  exit 1
}

read_image_property() {
  local file="$1"
  local key="$2"
  /usr/bin/sips -g "$key" "$file" 2>/dev/null | awk -v key="$key" '$1 == key ":" { print $2 }'
}

require_png_size() {
  local file="$1"
  local width="$2"
  local height="$3"

  [[ -f "$file" ]] || fail "missing $file"

  local actual_width
  actual_width="$(read_image_property "$file" pixelWidth)"
  local actual_height
  actual_height="$(read_image_property "$file" pixelHeight)"

  [[ "$actual_width" == "$width" ]] || fail "$file width is $actual_width, expected $width"
  [[ "$actual_height" == "$height" ]] || fail "$file height is $actual_height, expected $height"
}

require_no_alpha() {
  local file="$1"
  local alpha
  alpha="$(/usr/bin/sips -g hasAlpha "$file" 2>/dev/null | awk '/hasAlpha/ { print $2 }')"
  [[ "$alpha" == "no" ]] || fail "$file must be an opaque image (hasAlpha=$alpha)"
}

require_png_size "$ICON_PNG" 1024 1024
require_no_alpha "$ICON_PNG"
[[ -f "$ICON_ICNS" ]] || fail "missing $ICON_ICNS"
/usr/bin/plutil -lint "$PRIVACY" >/dev/null
/usr/bin/plutil -lint "$ENTITLEMENTS" >/dev/null
[[ "$(/usr/libexec/PlistBuddy -c 'Print :com.apple.security.app-sandbox' "$ENTITLEMENTS")" == "true" ]] || fail "App Store entitlements must enable App Sandbox"
[[ "$(/usr/libexec/PlistBuddy -c 'Print :com.apple.security.files.user-selected.read-write' "$ENTITLEMENTS")" == "true" ]] || fail "App Store entitlements must enable user-selected read/write access"

[[ -d "$SCREENSHOT_DIR" ]] || fail "screenshot directory does not exist: $SCREENSHOT_DIR"
shopt -s nullglob
screenshots=("$SCREENSHOT_DIR"/*.png "$SCREENSHOT_DIR"/*.jpg "$SCREENSHOT_DIR"/*.jpeg)
count="${#screenshots[@]}"
if (( count < 1 || count > 10 )); then
  fail "App Store Connect requires 1-10 Mac screenshots, found $count in $SCREENSHOT_DIR"
fi

for screenshot in "${screenshots[@]}"; do
  [[ -f "$screenshot" ]] || fail "screenshot is not a regular file: $screenshot"
  format="$(read_image_property "$screenshot" format)"
  case "$format" in
    png|jpeg) ;;
    *) fail "$screenshot format $format is not PNG or JPEG" ;;
  esac
  width="$(read_image_property "$screenshot" pixelWidth)"
  height="$(read_image_property "$screenshot" pixelHeight)"
  case "${width}x${height}" in
    1280x800|1440x900|2560x1600|2880x1800) ;;
    *) fail "$screenshot size ${width}x${height} is not a supported Mac App Store screenshot size" ;;
  esac
  require_no_alpha "$screenshot"
done

echo "App Store technical asset checks passed: $count images, app icon, privacy manifest, sandbox entitlements"
echo "Screenshot origin and correspondence to the release UI require separate review; this script never generates screenshots."
