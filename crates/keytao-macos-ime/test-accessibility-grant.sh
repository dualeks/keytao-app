#!/usr/bin/env bash
set -euo pipefail

IME_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD_DIR="$(mktemp -d)"
trap 'rm -rf "$BUILD_DIR"' EXIT

xcrun swiftc \
    -o "$BUILD_DIR/accessibility-grant-tests" \
    "$IME_DIR/Sources/KeyTaoIME/AccessibilityGrantDecision.swift" \
    "$IME_DIR/Tests/AccessibilityGrantTests/main.swift"

"$BUILD_DIR/accessibility-grant-tests"
