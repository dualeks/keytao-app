#!/usr/bin/env bash
# Verify the Exact macOS release pkg without installing it.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
EXACT_APP_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
PROJECT_DIR="$(cd "$EXACT_APP_DIR/.." && pwd)"
EXACT_VERSION="$(awk '
    /^\[workspace\.package\]/ { section = 1; next }
    /^\[/ { section = 0 }
    section && /^version[[:space:]]*=/ { gsub(/["]/, "", $3); print $3; exit }
' "$EXACT_APP_DIR/Cargo.toml")"
PKG_PATH="${1:-$PROJECT_DIR/target/keytao-exact-macos-pkg/keytao-exact-${EXACT_VERSION}-macos.pkg}"
PACKAGE_ARCH="${2:-universal}"
case "$PACKAGE_ARCH" in
    universal|arm64|x86_64) ;;
    *) echo "ERROR: unknown Exact macOS package architecture: $PACKAGE_ARCH" >&2; exit 2 ;;
esac

require_file() {
    [[ -f "$1" ]] || { echo "ERROR: missing file: $1" >&2; exit 1; }
}

require_dir() {
    [[ -d "$1" ]] || { echo "ERROR: missing directory: $1" >&2; exit 1; }
}

require_glob() {
    compgen -G "$1" >/dev/null || { echo "ERROR: missing match: $1" >&2; exit 1; }
}

plist_value() {
    plutil -extract "$2" raw -o - "$1"
}

require_architectures() {
    local binary="$1" architectures
    require_file "$binary"
    architectures="$(lipo -archs "$binary")"
    echo "Architectures ($binary): $architectures"
    case "$PACKAGE_ARCH:$architectures" in
        'universal:x86_64 arm64'|'universal:arm64 x86_64'|arm64:arm64|x86_64:x86_64) ;;
        *)
            echo "ERROR: expected $PACKAGE_ARCH architecture(s): $binary" >&2
            exit 1
            ;;
    esac
}

check_external_links() {
    local bundle="$1" label="$2" log="$3"
    : > "$log"
    while IFS= read -r file; do
        if file "$file" | grep -q 'Mach-O'; then
            echo "==> otool -L $file" >> "$log"
            otool -L "$file" >> "$log"
        fi
    done < <(find "$bundle/Contents/MacOS" "$bundle/Contents/Frameworks" -type f -print)

    if grep -E '/opt/homebrew|/usr/local|/nix/store' "$log"; then
        echo "ERROR: $label references package-manager libraries" >&2
        exit 1
    fi
}

require_file "$PKG_PATH"
PKG_PATH="$(cd "$(dirname "$PKG_PATH")" && pwd)/$(basename "$PKG_PATH")"
echo "==> Verifying Exact macOS pkg ($PACKAGE_ARCH): $PKG_PATH"
ls -lh "$PKG_PATH"

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT
EXPANDED="$TMP_DIR/pkg"
ROOT="$TMP_DIR/root"
pkgutil --expand "$PKG_PATH" "$EXPANDED"
mkdir -p "$ROOT"
(cd "$ROOT" && gzip -dc "$EXPANDED/Payload" | cpio -idm --quiet)

MAIN_APP="$ROOT/Applications/KeyTao.app"
IME_APP="$ROOT/Library/Input Methods/KeyTao.app"
POSTINSTALL="$EXPANDED/Scripts/postinstall"
PREINSTALL="$EXPANDED/Scripts/preinstall"
PACKAGE_INFO="$EXPANDED/PackageInfo"

require_dir "$MAIN_APP"
require_dir "$IME_APP"
require_file "$POSTINSTALL"
if [[ "$PACKAGE_ARCH" == arm64 ]]; then
    require_file "$PREINSTALL"
elif [[ -e "$PREINSTALL" ]]; then
    echo "ERROR: unexpected preinstall script for $PACKAGE_ARCH package." >&2
    exit 1
fi
require_file "$PACKAGE_INFO"
require_file "$MAIN_APP/Contents/MacOS/KeyTao"
require_file "$MAIN_APP/Contents/MacOS/libexact_modules.dylib"
require_file "$MAIN_APP/Contents/Info.plist"
require_file "$MAIN_APP/Contents/Resources/rime-data/default.yaml"
require_glob "$MAIN_APP/Contents/Frameworks/librime*.dylib"
require_file "$MAIN_APP/Contents/Frameworks/rime-plugins/librime-lua.dylib"
require_file "$MAIN_APP/Contents/Frameworks/rime-plugins/librime-ime-lm.dylib"
require_file "$IME_APP/Contents/MacOS/KeyTaoIME"
require_file "$IME_APP/Contents/Info.plist"
require_file "$IME_APP/Contents/Resources/default-theme.yaml"
require_glob "$IME_APP/Contents/Frameworks/librime*.dylib"
require_file "$IME_APP/Contents/Frameworks/libkeytao_core_ffi.dylib"
require_file "$IME_APP/Contents/Frameworks/rime-plugins/librime-lua.dylib"
require_file "$IME_APP/Contents/Frameworks/rime-plugins/librime-ime-lm.dylib"

require_architectures "$MAIN_APP/Contents/MacOS/KeyTao"
require_architectures "$MAIN_APP/Contents/MacOS/libexact_modules.dylib"
IME_BINARY="$IME_APP/Contents/MacOS/KeyTaoIME"
require_architectures "$IME_BINARY"
for arch in $(lipo -archs "$IME_BINARY"); do
    if ! xcrun nm -arch "$arch" -ju "$IME_BINARY" | grep -Fx '_OBJC_CLASS_$_NSGlassEffectView' >/dev/null; then
        echo "ERROR: KeyTaoIME ($arch) is missing native Liquid Glass." >&2
        exit 1
    fi
done

for bundle in "$MAIN_APP" "$IME_APP"; do
    require_file "$bundle/Contents/Frameworks/rime-plugins/librime-octagram.dylib"
    require_file "$bundle/Contents/Resources/chinese-ime-lm-LICENSE.txt"
    require_file "$bundle/Contents/Resources/chinese-ime-lm-NOTICE.txt"
    require_architectures "$bundle/Contents/Frameworks/libjd-engine.dylib"
    require_file "$bundle/Contents/Resources/libjd-engine-LICENSE.txt"
    require_file "$bundle/Contents/Resources/libjd-engine-SOURCE.txt"
    while IFS= read -r -d '' binary; do
        case "$(file -b "$binary")" in
            Mach-O*) require_architectures "$binary" ;;
        esac
    done < <(find "$bundle" -type f -print0)
done

MAIN_BUNDLE_ID="$(plist_value "$MAIN_APP/Contents/Info.plist" CFBundleIdentifier)"
IME_BUNDLE_ID="$(plist_value "$IME_APP/Contents/Info.plist" CFBundleIdentifier)"
[[ "$MAIN_BUNDLE_ID" == "ink.rea.keytao-app" ]] || { echo "ERROR: unexpected main app bundle id: $MAIN_BUNDLE_ID" >&2; exit 1; }
[[ "$IME_BUNDLE_ID" == "ink.rea.inputmethod.keytao" ]] || { echo "ERROR: unexpected IME bundle id: $IME_BUNDLE_ID" >&2; exit 1; }

PKG_VERSION="$(sed -n 's/.*<pkg-info[^>]*[[:space:]]version="\([^"]*\)".*/\1/p' "$PACKAGE_INFO" | head -1)"
EXPECTED_BUNDLE_VERSION="$(printf '%s' "$PKG_VERSION" | sed -E 's/[^0-9.]+/./g; s/\.+/./g; s/^\.//; s/\.$//')"
for bundle in "$MAIN_APP" "$IME_APP"; do
    APP_VERSION="$(plist_value "$bundle/Contents/Info.plist" CFBundleShortVersionString)"
    BUNDLE_VERSION="$(plist_value "$bundle/Contents/Info.plist" CFBundleVersion)"
    if [[ "$APP_VERSION" != "$PKG_VERSION" || "$BUNDLE_VERSION" != "$EXPECTED_BUNDLE_VERSION" ]]; then
        echo "ERROR: bundle version ($APP_VERSION / $BUNDLE_VERSION) does not match pkg version $PKG_VERSION: $bundle" >&2
        exit 1
    fi
done

if grep -Fq 'killall cfprefsd' "$POSTINSTALL"; then
    echo "ERROR: postinstall must not kill cfprefsd" >&2
    exit 1
fi
grep -Fq '"/Library/Input Methods/KeyTao.app/Contents/MacOS/KeyTaoIME" --register-input-source' "$POSTINSTALL"
grep -Fq '"/Library/Input Methods/KeyTao.app/Contents/MacOS/KeyTaoIME" --enable-input-source' "$POSTINSTALL"

check_external_links "$MAIN_APP" "Exact main app" "$TMP_DIR/main-otool.txt"
check_external_links "$IME_APP" "IME app" "$TMP_DIR/ime-otool.txt"

codesign --verify --deep --strict --verbose=2 "$MAIN_APP"
codesign --verify --deep --strict --verbose=2 "$IME_APP"
echo "==> Exact macOS pkg verification passed ($PACKAGE_ARCH)"
