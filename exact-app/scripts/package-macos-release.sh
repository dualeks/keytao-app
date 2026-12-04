#!/usr/bin/env bash
# Build macOS release installers (.pkg + .dmg) containing the Exact
# KeyTao app bundle and the system IMKit input method bundle.
set -euo pipefail
export COPYFILE_DISABLE=1

PACKAGE_ARCHS=(universal)
case "${1:-}" in
    --all-archs) PACKAGE_ARCHS+=(arm64 x86_64); shift ;;
    --arch)
        if (( $# < 2 )); then
            echo "Usage: $0 [--all-archs | --arch universal|arm64|x86_64]" >&2
            exit 2
        fi
        case "$2" in
            universal|arm64|x86_64) PACKAGE_ARCHS=("$2"); shift 2 ;;
            *) echo "Unsupported macOS package architecture: $2" >&2; exit 2 ;;
        esac
        ;;
esac
if (( $# != 0 )); then
    echo "Usage: $0 [--all-archs | --arch universal|arm64|x86_64]" >&2
    exit 2
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
EXACT_APP_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
PROJECT_DIR="$(cd "$EXACT_APP_DIR/.." && pwd)"
LIBRIME_VERSION="${LIBRIME_VERSION:-$(source "$PROJECT_DIR/scripts/librime-versions.env"; printf '%s' "$LIBRIME_VERSION")}"
IME_BUILD_DIR="$PROJECT_DIR/target/keytao-exact-macos-ime"
MAIN_APP="$EXACT_APP_DIR/build/KeyTao.app"
PKG_BUILD_DIR="$PROJECT_DIR/target/keytao-exact-macos-pkg-build"
PKG_OUTPUT_DIR="$PROJECT_DIR/target/keytao-exact-macos-pkg"
VENDOR_DIR="$PROJECT_DIR/vendor/librime/macos-universal"
if [[ ! -f "$VENDOR_DIR/env.sh" ]]; then
    GIT_COMMON_DIR="$(git -C "$PROJECT_DIR" rev-parse --git-common-dir 2>/dev/null || true)"
    if [[ -n "$GIT_COMMON_DIR" ]]; then
        MAIN_REPO="$(cd "$PROJECT_DIR" && cd "$GIT_COMMON_DIR/.." && pwd)"
        if [[ -f "$MAIN_REPO/vendor/librime/macos-universal/env.sh" ]]; then
            VENDOR_DIR="$MAIN_REPO/vendor/librime/macos-universal"
        fi
    fi
fi
VENDOR_ENV="$VENDOR_DIR/env.sh"

PACKAGE_VERSION="$(awk '
    /^\[workspace\.package\]/ { section = 1; next }
    /^\[/ { section = 0 }
    section && /^version[[:space:]]*=/ { gsub(/["]/, "", $3); print $3; exit }
' "$EXACT_APP_DIR/Cargo.toml")"
if [[ -z "$PACKAGE_VERSION" ]]; then
    echo "ERROR: exact-app/Cargo.toml is missing [workspace.package].version" >&2
    exit 1
fi
BUNDLE_VERSION="$(printf '%s' "$PACKAGE_VERSION" | sed -E 's/[^0-9.]+/./g; s/\.+/./g; s/^\.//; s/\.$//')"

if { [[ -z "${RIME_INCLUDE_DIR:-}" ]] || [[ -z "${RIME_LIB_DIR:-}" ]]; } &&
    { [[ ! -f "$VENDOR_ENV" ]] ||
        [[ ! -f "$VENDOR_DIR/include/rime_api.h" ]] ||
        [[ ! -e "$VENDOR_DIR/lib/librime.1.dylib" ]] ||
        [[ ! -f "$VENDOR_DIR/rime-data/default.yaml" ]] ||
        [[ "$LIBRIME_VERSION" = latest ]] ||
        ! grep -Fqx "version=$LIBRIME_VERSION" "$VENDOR_DIR/librime-release.txt" 2>/dev/null; }; then
    VENDOR_DIR="$PROJECT_DIR/vendor/librime/macos-universal"
    VENDOR_ENV="$VENDOR_DIR/env.sh"
    "$PROJECT_DIR/scripts/fetch-librime.sh" \
        --platform macos \
        --version "$LIBRIME_VERSION" \
        --destination "$VENDOR_DIR"
fi

if [[ -f "$VENDOR_ENV" ]]; then
    # shellcheck disable=SC1090
    source "$VENDOR_ENV"
fi

export RIME_INCLUDE_DIR="${RIME_INCLUDE_DIR:-$VENDOR_DIR/include}"
export RIME_LIB_DIR="${RIME_LIB_DIR:-$VENDOR_DIR/lib}"
export BINDGEN_EXTRA_CLANG_ARGS="${BINDGEN_EXTRA_CLANG_ARGS:-} -I$RIME_INCLUDE_DIR"
export KEYTAO_RIME_SHARED_DATA_DIR="${KEYTAO_RIME_SHARED_DATA_DIR:-$VENDOR_DIR/rime-data}"

LIBJD_ENGINE_DIR="$(mktemp -d)"
trap 'rm -rf "$LIBJD_ENGINE_DIR"' EXIT
python3 "$PROJECT_DIR/scripts/bundle-libjd-engine.py" macos-universal "$LIBJD_ENGINE_DIR" "$LIBJD_ENGINE_DIR"

echo "==> Building macOS IME runtime..."
KEYTAO_MACOS_BUILD_DIR="$IME_BUILD_DIR" \
    KEYTAO_BUNDLED_LIBJD_DIR="$LIBJD_ENGINE_DIR" \
    "$PROJECT_DIR/crates/keytao-macos-ime/build.sh" --release --skip-pkg --use-app-rime-data

BUILD_APP_ARCH="universal"
if [[ ${#PACKAGE_ARCHS[@]} -eq 1 ]]; then
    BUILD_APP_ARCH="${PACKAGE_ARCHS[0]}"
fi

echo "==> Building KeyTao Exact macOS app bundle ($PACKAGE_VERSION, $BUILD_APP_ARCH)..."
EXACT_FEEDBACK=0 "$EXACT_APP_DIR/scripts/build-macos.sh" --release --arch "$BUILD_APP_ARCH"

IME_APP="$IME_BUILD_DIR/KeyTao.app"
if [[ ! -d "$MAIN_APP" ]]; then
    echo "ERROR: Exact main app bundle was not produced." >&2
    exit 1
fi
if [[ ! -d "$IME_APP" ]]; then
    echo "ERROR: macOS IME bundle was not produced." >&2
    exit 1
fi

/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $PACKAGE_VERSION" "$MAIN_APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUNDLE_VERSION" "$MAIN_APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $PACKAGE_VERSION" "$IME_APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUNDLE_VERSION" "$IME_APP/Contents/Info.plist"

MAIN_BUNDLE_ID="$(plutil -extract CFBundleIdentifier raw -o - "$MAIN_APP/Contents/Info.plist" 2>/dev/null || true)"
IME_BUNDLE_ID="$(plutil -extract CFBundleIdentifier raw -o - "$IME_APP/Contents/Info.plist" 2>/dev/null || true)"
if [[ "$MAIN_BUNDLE_ID" != "ink.rea.keytao-app" ]]; then
    echo "ERROR: unexpected main app bundle identifier: ${MAIN_BUNDLE_ID:-<empty>}" >&2
    exit 1
fi
if [[ "$IME_BUNDLE_ID" != "ink.rea.inputmethod.keytao" ]]; then
    echo "ERROR: unexpected IME bundle identifier: ${IME_BUNDLE_ID:-<empty>}" >&2
    exit 1
fi

MAIN_FRAMEWORKS_DIR="$MAIN_APP/Contents/Frameworks"
mkdir -p "$MAIN_FRAMEWORKS_DIR/rime-plugins"
bash "$PROJECT_DIR/scripts/build-macos-ime-lm.sh" "$LIBRIME_VERSION" "$RIME_LIB_DIR" \
    "$MAIN_FRAMEWORKS_DIR/rime-plugins/librime-ime-lm.dylib"
cp "$MAIN_FRAMEWORKS_DIR/rime-plugins/librime-ime-lm.dylib" "$IME_APP/Contents/Frameworks/rime-plugins/"
ime_plugin_dir="$IME_APP/Contents/Frameworks/rime-plugins"
ime_rime_name="$(otool -L "$ime_plugin_dir/librime-lua.dylib" |
    awk '/^[[:space:]]+@rpath\/librime\./ {print $1; exit}')"
[[ -f "$IME_APP/Contents/Frameworks/${ime_rime_name#@rpath/}" ]] || {
    echo "Missing system IME librime dependency: $ime_rime_name" >&2
    exit 1
}
if [[ "$ime_rime_name" != @rpath/librime.1.dylib ]]; then
    install_name_tool -change @rpath/librime.1.dylib "$ime_rime_name" "$ime_plugin_dir/librime-ime-lm.dylib"
fi
for bundle in "$MAIN_APP" "$IME_APP"; do
    cp "$PROJECT_DIR/flutter_app/assets/licenses/chinese-ime-lm-"{LICENSE,NOTICE}.txt "$bundle/Contents/Resources/"
done
if [[ ! -f "$MAIN_FRAMEWORKS_DIR/rime-plugins/librime-lua.dylib" ]]; then
    echo "ERROR: macOS Exact app bundle is missing rime-plugins/librime-lua.dylib" >&2
    exit 1
fi
cp "$LIBJD_ENGINE_DIR/libjd-engine.dylib" "$MAIN_FRAMEWORKS_DIR/"
cp "$LIBJD_ENGINE_DIR/libjd-engine-LICENSE.txt" "$LIBJD_ENGINE_DIR/libjd-engine-SOURCE.txt" "$MAIN_APP/Contents/Resources/"

echo "==> Re-signing KeyTao Exact macOS bundles..."
ENTITLEMENTS="$PKG_BUILD_DIR/app.entitlements.plist"
rm -rf "$PKG_BUILD_DIR"
mkdir -p "$PKG_BUILD_DIR"
cat > "$ENTITLEMENTS" << 'ENTEOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>com.apple.security.app-sandbox</key><false/>
<key>com.apple.security.cs.disable-library-validation</key><true/>
</dict></plist>
ENTEOF

APPLE_DEV_CERT=""
if [[ "${CI:-}" != "true" ]]; then
    APPLE_DEV_CERT="$(security find-identity -v -p codesigning 2>/dev/null \
        | grep "Apple Development" | head -1 | sed 's/.*"\(.*\)"/\1/' || true)"
fi
if [[ -n "${KEYTAO_CODESIGN_IDENTITY:-}" ]]; then
    SIGN_ID="$KEYTAO_CODESIGN_IDENTITY"
elif [[ -n "$APPLE_DEV_CERT" ]]; then
    SIGN_ID="$APPLE_DEV_CERT"
else
    SIGN_ID="-"
fi
echo "    Using signing identity: $SIGN_ID"

sign_bundle() {
    local bundle="$1" entitlements="$2" code
    while IFS= read -r -d '' code; do
        codesign --force --sign "$SIGN_ID" --options runtime \
            --entitlements "$entitlements" "$code"
    done < <(find "$bundle/Contents/Frameworks" "$bundle/Contents/MacOS" -depth \( -type f -name '*.dylib' -o -type d -name '*.framework' \) -print0)
    codesign --force --sign "$SIGN_ID" --options runtime \
        --entitlements "$entitlements" "$bundle"
    codesign --verify --deep --strict --verbose=2 "$bundle"
}

sign_bundle "$MAIN_APP" "$ENTITLEMENTS"
sign_bundle "$IME_APP" "$PROJECT_DIR/crates/keytao-macos-ime/dev.entitlements.plist"

thin_bundle() {
    local bundle="$1" target_arch="$2" binary archs perms tmp
    while IFS= read -r -d '' binary; do
        case "$(file -b "$binary")" in
            *Mach-O*)
                archs="$(lipo -archs "$binary" 2>/dev/null || true)"
                if [[ "$archs" == *" "* ]]; then
                    tmp="${binary}.thin.${target_arch}"
                    lipo -thin "$target_arch" "$binary" -output "$tmp"
                    perms="$(/usr/bin/stat -f '%Lp' "$binary")"
                    chmod "$perms" "$tmp"
                    mv -f "$tmp" "$binary"
                fi
                ;;
        esac
    done < <(find "$bundle" -type f -print0)
}

PKG_PAYLOAD="$PKG_BUILD_DIR/payload"
PKG_SCRIPTS="$PKG_BUILD_DIR/scripts"
PKG_COMPONENTS="$PKG_BUILD_DIR/KeyTao-components.plist"
mkdir -p "$PKG_SCRIPTS" "$PKG_OUTPUT_DIR"

cat > "$PKG_COMPONENTS" << 'PLISTEOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<array>
  <dict>
    <key>BundleHasStrictIdentifier</key>
    <false/>
    <key>BundleIsRelocatable</key>
    <false/>
    <key>BundleIsVersionChecked</key>
    <true/>
    <key>BundleOverwriteAction</key>
    <string>upgrade</string>
    <key>RootRelativeBundlePath</key>
    <string>Applications/KeyTao.app</string>
  </dict>
  <dict>
    <key>BundleHasStrictIdentifier</key>
    <false/>
    <key>BundleIsRelocatable</key>
    <false/>
    <key>BundleIsVersionChecked</key>
    <true/>
    <key>BundleOverwriteAction</key>
    <string>upgrade</string>
    <key>RootRelativeBundlePath</key>
    <string>Library/Input Methods/KeyTao.app</string>
  </dict>
</array>
</plist>
PLISTEOF

cat > "$PKG_SCRIPTS/postinstall" << 'SCRIPTEOF'
#!/bin/bash
killall KeyTaoIME 2>/dev/null || true
killall imklaunchagent 2>/dev/null || true
killall TextInputMenuAgent 2>/dev/null || true
sleep 2
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister \
    -f "/Applications/KeyTao.app"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister \
    -f "/Library/Input Methods/KeyTao.app"
xattr -dr com.apple.quarantine "/Applications/KeyTao.app" 2>/dev/null || true
xattr -dr com.apple.provenance "/Applications/KeyTao.app" 2>/dev/null || true
xattr -dr com.apple.quarantine "/Library/Input Methods/KeyTao.app" 2>/dev/null || true
xattr -dr com.apple.provenance "/Library/Input Methods/KeyTao.app" 2>/dev/null || true
"/Library/Input Methods/KeyTao.app/Contents/MacOS/KeyTaoIME" --register-input-source || true
"/Library/Input Methods/KeyTao.app/Contents/MacOS/KeyTaoIME" --disable-legacy-input-sources || true
"/Library/Input Methods/KeyTao.app/Contents/MacOS/KeyTaoIME" --enable-input-source || true
"/Library/Input Methods/KeyTao.app/Contents/MacOS/KeyTaoIME" --select-input-source || true
"/Library/Input Methods/KeyTao.app/Contents/MacOS/KeyTaoIME" --list-input-sources || true
if [[ -z "${CI:-}" && "${3:-/}" == "/" ]]; then
    console_uid="$(/usr/bin/stat -f %u /dev/console 2>/dev/null || true)"
    if [[ "$console_uid" =~ ^[0-9]+$ && "$console_uid" -ne 0 ]]; then
        console_user="$(/usr/bin/id -nu "$console_uid" 2>/dev/null || true)"
        case "$console_user" in
            ''|root|loginwindow|_mbsetupuser) ;;
            *)
                as_console_user=(/bin/launchctl asuser "$console_uid" /usr/bin/sudo -u "$console_user")
                "${as_console_user[@]}" \
                    "/Library/Input Methods/KeyTao.app/Contents/MacOS/KeyTaoIME" \
                    --register-input-source || true
                if [[ -z "${COMMAND_LINE_INSTALL:-}" ]]; then
                    "${as_console_user[@]}" /usr/bin/open -a "/Applications/KeyTao.app" || true
                fi
                ;;
        esac
    fi
fi
exit 0
SCRIPTEOF
chmod +x "$PKG_SCRIPTS/postinstall"

PKG_REPACK_DIR="$PKG_BUILD_DIR/repack"
PKG_EXPANDED_DIR="$PKG_REPACK_DIR/expanded"
PKG_FLAT_DIR="$PKG_REPACK_DIR/flat"
PKG_CLEAN_OUTPUT="$PKG_REPACK_DIR/KeyTao.clean.pkg"

for arch in "${PACKAGE_ARCHS[@]}"; do
    echo "==> Building KeyTao Exact installer pkg ($arch)..."
    rm -rf "$PKG_PAYLOAD"
    mkdir -p "$PKG_PAYLOAD/Applications" "$PKG_PAYLOAD/Library/Input Methods"
    payload_main_app="$PKG_PAYLOAD/Applications/KeyTao.app"
    payload_ime_app="$PKG_PAYLOAD/Library/Input Methods/KeyTao.app"
    output="$PKG_BUILD_DIR/keytao-exact-${PACKAGE_VERSION}-macos"
    if [[ "$arch" == universal ]]; then
        ditto --noextattr --norsrc "$MAIN_APP" "$payload_main_app"
        ditto --noextattr --norsrc "$IME_APP" "$payload_ime_app"
    else
        output+="-$arch"
        ditto --noextattr --norsrc "$MAIN_APP" "$payload_main_app"
        ditto --noextattr --norsrc "$IME_APP" "$payload_ime_app"
        thin_bundle "$payload_main_app" "$arch"
        thin_bundle "$payload_ime_app" "$arch"
    fi
    final_output="$PKG_OUTPUT_DIR/$(basename "$output")"
    find "$PKG_PAYLOAD" "$PKG_SCRIPTS" \( -name '._*' -o -name '.DS_Store' \) -delete
    xattr -cr "$PKG_PAYLOAD" "$PKG_SCRIPTS" 2>/dev/null || true
    find "$PKG_PAYLOAD" "$PKG_SCRIPTS" -exec xattr -d com.apple.provenance {} \; 2>/dev/null || true

    if [[ "$arch" != universal ]]; then
        sign_bundle "$payload_main_app" "$ENTITLEMENTS"
        sign_bundle "$payload_ime_app" "$PROJECT_DIR/crates/keytao-macos-ime/dev.entitlements.plist"
    fi

    if [[ "$arch" == arm64 ]]; then
        cat > "$PKG_SCRIPTS/preinstall" << 'SCRIPTEOF'
#!/bin/bash
if [[ "$(/usr/bin/uname -m)" != arm64 && "$(/usr/sbin/sysctl -n hw.optional.arm64 2>/dev/null)" != 1 ]]; then
    echo "ERROR: This KeyTao Exact installer requires an Apple silicon Mac." >&2
    exit 1
fi
SCRIPTEOF
        chmod +x "$PKG_SCRIPTS/preinstall"
    else
        rm -f "$PKG_SCRIPTS/preinstall"
    fi

    pkgbuild \
        --root "$PKG_PAYLOAD" \
        --component-plist "$PKG_COMPONENTS" \
        --scripts "$PKG_SCRIPTS" \
        --identifier "ink.rea.keytao-app.exact.pkg" \
        --version "$PACKAGE_VERSION" \
        --install-location "/" \
        "$output.pkg"

    echo "==> Removing AppleDouble metadata from installer pkg..."
    rm -rf "$PKG_REPACK_DIR"
    mkdir -p "$PKG_FLAT_DIR"
    pkgutil --expand "$output.pkg" "$PKG_EXPANDED_DIR"
    cp "$PKG_EXPANDED_DIR/PackageInfo" "$PKG_FLAT_DIR/PackageInfo"
    mkbom -s "$PKG_PAYLOAD" "$PKG_FLAT_DIR/Bom"
    (
        cd "$PKG_PAYLOAD"
        find . -print | LC_ALL=C sort | COPYFILE_DISABLE=1 cpio -o --format odc 2>/dev/null | gzip -c
    ) > "$PKG_FLAT_DIR/Payload"
    (
        cd "$PKG_SCRIPTS"
        find . -print | LC_ALL=C sort | COPYFILE_DISABLE=1 cpio -o --format odc 2>/dev/null | gzip -c
    ) > "$PKG_FLAT_DIR/Scripts"
    (
        cd "$PKG_FLAT_DIR"
        xar --compression gzip \
            --no-compress='Payload' \
            --no-compress='Scripts' \
            --prop-exclude='.*' \
            -cf "$PKG_CLEAN_OUTPUT" \
            Bom Payload Scripts PackageInfo
    )
    mv "$PKG_CLEAN_OUTPUT" "$output.pkg"
    rm -rf "$PKG_REPACK_DIR"

    "$PROJECT_DIR/scripts/package-macos-dmg.sh" "$output.pkg" "$output.dmg"
    case "$SIGN_ID" in
        -) ;;
        *) codesign --force --sign "$SIGN_ID" "$output.dmg" ;;
    esac
    mv -f "$output.pkg" "$final_output.pkg"
    mv -f "$output.dmg" "$final_output.dmg"
    echo "==> Exact macOS release artifacts complete:"
    echo "    $final_output.pkg"
    echo "    $final_output.dmg"
done
