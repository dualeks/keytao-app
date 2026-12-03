#!/usr/bin/env bash
set -euo pipefail

IOS_IME_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD_DIR="$(mktemp -d)"
trap 'rm -rf "$BUILD_DIR"' EXIT

TEXTURE_SOURCE="${KEYTAO_IOS_TEXTURE_TEST_SOURCE:-$IOS_IME_DIR/Sources/KeyTaoIOSIME/KeyTaoIOSTexture.swift}"
xcrun swiftc -warnings-as-errors -module-cache-path "$BUILD_DIR/module-cache" \
    -o "$BUILD_DIR/texture-tests" \
    "$TEXTURE_SOURCE" \
    "$IOS_IME_DIR/Tests/TextureTests/main.swift"
"$BUILD_DIR/texture-tests"
