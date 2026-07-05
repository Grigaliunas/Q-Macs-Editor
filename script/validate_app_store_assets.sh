#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_STORE_DIR="$ROOT_DIR/AppStore"
SCREENSHOT_DIR="$APP_STORE_DIR/Screenshots/en-US"
ICON_PNG="$APP_STORE_DIR/Icons/AppIcon-1024.png"
ICON_ICNS="$ROOT_DIR/Sources/QMacsEditor/Resources/AppIcon.icns"
PRIVACY="$ROOT_DIR/Sources/QMacsEditor/Resources/PrivacyInfo.xcprivacy"
ENTITLEMENTS="$ROOT_DIR/Config/QMacsEditor.entitlements"

fail() {
  echo "error: $*" >&2
  exit 1
}

read_dimension() {
  local file="$1"
  local key="$2"
  /usr/bin/sips -g "$key" "$file" 2>/dev/null | awk -v key="$key" '$0 ~ key { print $2 }'
}

require_png_size() {
  local file="$1"
  local width="$2"
  local height="$3"

  [[ -f "$file" ]] || fail "missing $file"

  local actual_width
  actual_width="$(read_dimension "$file" pixelWidth)"
  local actual_height
  actual_height="$(read_dimension "$file" pixelHeight)"

  [[ "$actual_width" == "$width" ]] || fail "$file width is $actual_width, expected $width"
  [[ "$actual_height" == "$height" ]] || fail "$file height is $actual_height, expected $height"
}

require_no_alpha() {
  local file="$1"
  local alpha
  alpha="$(/usr/bin/sips -g hasAlpha "$file" 2>/dev/null | awk '/hasAlpha/ { print $2 }')"
  [[ "$alpha" != "yes" ]] || fail "$file has an alpha channel"
}

require_png_size "$ICON_PNG" 1024 1024
require_no_alpha "$ICON_PNG"
[[ -f "$ICON_ICNS" ]] || fail "missing $ICON_ICNS"
/usr/bin/plutil -lint "$PRIVACY" >/dev/null
/usr/bin/plutil -lint "$ENTITLEMENTS" >/dev/null

count=0
for screenshot in "$SCREENSHOT_DIR"/*.png; do
  [[ -e "$screenshot" ]] || fail "missing screenshots in $SCREENSHOT_DIR"
  require_png_size "$screenshot" 2880 1800
  count=$((count + 1))
done

if (( count < 1 || count > 10 )); then
  fail "App Store Connect requires 1-10 Mac screenshots, found $count"
fi

echo "App Store assets validated: $count screenshots, app icon, privacy manifest, entitlements"
