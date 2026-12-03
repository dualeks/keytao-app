#!/usr/bin/env bash
set -euo pipefail

IOS_IME_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD_DIR="$(mktemp -d)"
trap 'rm -rf "$BUILD_DIR"' EXIT

PRESS_FX_SOURCE="${KEYTAO_IOS_PRESS_FX_TEST_SOURCE:-$IOS_IME_DIR/Sources/KeyTaoIOSIME/KeyTaoIOSPressFx.swift}"
xcrun swiftc -warnings-as-errors -module-cache-path "$BUILD_DIR/module-cache" \
    -o "$BUILD_DIR/press-fx-tests" \
    "$PRESS_FX_SOURCE" \
    "$IOS_IME_DIR/Tests/PressFxTests/main.swift"
"$BUILD_DIR/press-fx-tests"
