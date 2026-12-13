#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-run}"
case "$MODE" in
  run|--debug|debug|--logs|logs|--telemetry|telemetry|--verify|verify|--build-only|build-only) ;;
  *) echo "usage: $0 [run|--build-only|--debug|--logs|--telemetry|--verify]" >&2; exit 2 ;;
esac

source "$(dirname "${BASH_SOURCE[0]}")/build_common.sh"
cd "$QMACS_ROOT_DIR"
qmacs_preflight
LOCAL_SIGN_IDENTITY=-
LOCAL_ENTITLEMENTS="$QMACS_ROOT_DIR/Config/QMacsEditor.local.entitlements"
if [[ -n "${APP_SIGN_IDENTITY:-}" || -n "${PROVISIONING_PROFILE_PATH:-}" ]]; then
  [[ -n "${APP_SIGN_IDENTITY:-}" && -f "${PROVISIONING_PROFILE_PATH:-}" ]] || qmacs_fail "supply both APP_SIGN_IDENTITY and a matching macOS PROVISIONING_PROFILE_PATH for iCloud"
  LOCAL_ENTITLEMENTS="$QMACS_ROOT_DIR/Config/QMacsEditor.entitlements"
  LOCAL_SIGN_IDENTITY="$(python3 "$QMACS_ROOT_DIR/script/check_mac_profile.py" local "$PROVISIONING_PROFILE_PATH" "$APP_SIGN_IDENTITY" "$LOCAL_ENTITLEMENTS")"
fi
case "$MODE" in
  --build-only|build-only) ;;
  *) qmacs_require_tools pgrep osascript open ;;
esac
case "$MODE" in --debug|debug) qmacs_require_tools lldb ;; esac
qmacs_build

DIST_DIR="$QMACS_ROOT_DIR/dist"
mkdir -p "$DIST_DIR"
# Sign on the native temporary filesystem. External filesystems may create
# AppleDouble sidecars during codesign itself, before verification can run.
STAGE_DIR="$(mktemp -d /private/tmp/qmacs-local.XXXXXX)"
PUBLISH_DIR="$(mktemp -d "$DIST_DIR/.qmacs-publish.XXXXXX")"
QMACS_STAGE_ROOT="$STAGE_DIR"
trap 'rm -rf "$STAGE_DIR" "$PUBLISH_DIR"' EXIT
STAGED_BUNDLE="$STAGE_DIR/$QMACS_DISPLAY_NAME.app"
qmacs_stage_app "$STAGED_BUNDLE" "$LOCAL_ENTITLEMENTS" "$LOCAL_SIGN_IDENTITY"
COPIED_BUNDLE="$PUBLISH_DIR/$QMACS_DISPLAY_NAME.app"
cp -R -X "$STAGED_BUNDLE" "$COPIED_BUNDLE"
QMACS_STAGE_ROOT="$PUBLISH_DIR"
qmacs_prune_staged_metadata "$COPIED_BUNDLE"
qmacs_verify_app "$COPIED_BUNDLE"

APP_BUNDLE="$DIST_DIR/$QMACS_DISPLAY_NAME.app"
case "$MODE" in
  --build-only|build-only)
    # Always unique: restricted executors may not be able to inspect processes.
    BUILD_TAG="${STAGE_DIR##*/}"
    APP_BUNDLE="$DIST_DIR/$QMACS_DISPLAY_NAME Build-$$-${BUILD_TAG#qmacs-local.}.app"
    ;;
  *) qmacs_gracefully_quit ;;
esac

if [[ -e "$APP_BUNDLE" ]]; then
  mv "$APP_BUNDLE" "$PUBLISH_DIR/previous.app"
fi
if ! mv "$COPIED_BUNDLE" "$APP_BUNDLE"; then
  [[ ! -e "$PUBLISH_DIR/previous.app" ]] || mv "$PUBLISH_DIR/previous.app" "$APP_BUNDLE"
  qmacs_fail "could not publish the staged app bundle"
fi
if ! qmacs_verify_app "$APP_BUNDLE"; then
  mv "$APP_BUNDLE" "$PUBLISH_DIR/failed.app"
  [[ ! -e "$PUBLISH_DIR/previous.app" ]] || mv "$PUBLISH_DIR/previous.app" "$APP_BUNDLE"
  qmacs_fail "published app failed signature verification; previous bundle restored"
fi
echo "Built local app: $APP_BUNDLE"

open_app() { /usr/bin/open -n "$APP_BUNDLE"; }
case "$MODE" in
  --build-only|build-only) ;;
  run) open_app ;;
  --debug|debug) lldb -- "$APP_BUNDLE/Contents/MacOS/$QMACS_APP_NAME" ;;
  --logs|logs)
    open_app
    /usr/bin/log stream --info --style compact --predicate "process == \"$QMACS_APP_NAME\""
    ;;
  --telemetry|telemetry)
    open_app
    /usr/bin/log stream --info --style compact --predicate "subsystem == \"$QMACS_BUNDLE_ID\""
    ;;
  --verify|verify)
    open_app
    for attempt in {1..40}; do
      if qmacs_app_running; then
        sleep 1
        qmacs_app_running || qmacs_fail "app exited shortly after launch"
        echo "App process verified: $QMACS_APP_NAME"
        exit 0
      fi
      sleep 0.25
    done
    qmacs_fail "app process did not appear after launch"
    ;;
esac
