#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
export IPHONEOS_DEPLOYMENT_TARGET=17.0
export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$root/CoreRust/target}"
stage="$(mktemp -d "${TMPDIR:-/tmp}/qmacs-ios-core.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
mkdir -p "$stage/headers" "$stage/simulator"
cp -X "$root/Sources/CQMacsCore/include/qmacs_core.h" "$root/Sources/CQMacsCore/include/module.modulemap" "$stage/headers/"

for target in aarch64-apple-ios aarch64-apple-ios-sim x86_64-apple-ios; do
    cargo rustc --manifest-path "$root/CoreRust/Cargo.toml" --locked --release --lib --crate-type staticlib --target "$target"
done
xcrun lipo -create "$CARGO_TARGET_DIR/aarch64-apple-ios-sim/release/libqmacs_core.a" \
    "$CARGO_TARGET_DIR/x86_64-apple-ios/release/libqmacs_core.a" -output "$stage/simulator/libqmacs_core.a"
xcodebuild -create-xcframework \
    -library "$CARGO_TARGET_DIR/aarch64-apple-ios/release/libqmacs_core.a" -headers "$stage/headers" \
    -library "$stage/simulator/libqmacs_core.a" -headers "$stage/headers" \
    -output "$stage/CQMacsCore.xcframework"
mkdir -p "$root/iOS/Frameworks"
ditto --norsrc --noextattr "$stage/CQMacsCore.xcframework" "$root/iOS/Frameworks/CQMacsCore.xcframework"
