#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
EXACT_APP_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
REPO_ROOT="$(cd "$EXACT_APP_DIR/.." && pwd)"
EXACT_APPLE_PKG="$REPO_ROOT/third_party/exact/host/apple"
VENDOR_RIME="$REPO_ROOT/vendor/librime/macos-universal"
if [[ ! -f "$VENDOR_RIME/env.sh" ]]; then
  GIT_COMMON_DIR="$(git -C "$REPO_ROOT" rev-parse --git-common-dir 2>/dev/null || true)"
  if [[ -n "$GIT_COMMON_DIR" ]]; then
    MAIN_REPO="$(cd "$REPO_ROOT" && cd "$GIT_COMMON_DIR/.." && pwd)"
    if [[ -f "$MAIN_REPO/vendor/librime/macos-universal/env.sh" ]]; then
      VENDOR_RIME="$MAIN_REPO/vendor/librime/macos-universal"
    fi
  fi
fi
OUT_APP="$EXACT_APP_DIR/build/KeyTao.app"

HOST_ARCH="$(uname -m)"
case "$HOST_ARCH" in
  arm64|aarch64) HOST_ARCH="arm64" ;;
  x86_64) HOST_ARCH="x86_64" ;;
  *)
    echo "error: unsupported macOS host architecture: $HOST_ARCH" >&2
    exit 1
    ;;
esac

TARGET_ARCH="$HOST_ARCH"
MODE="dev"
EXTRA_EMBED_ARGS=()
SWIFT_CONFIG="debug"
SKIP_RUST=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --release)
      MODE="release"
      EXTRA_EMBED_ARGS+=(--release)
      SWIFT_CONFIG="release"
      shift
      ;;
    --skip-rust)
      SKIP_RUST=1
      shift
      ;;
    --arch)
      if [[ $# -lt 2 ]]; then
        echo "Usage: $0 [--release] [--skip-rust] [--arch arm64|x86_64|universal]" >&2
        exit 2
      fi
      case "$2" in
        arm64|x86_64|universal) TARGET_ARCH="$2" ;;
        *)
          echo "error: unsupported macOS architecture: $2 (expected arm64, x86_64, or universal)" >&2
          exit 2
          ;;
      esac
      shift 2
      ;;
    *)
      echo "Unknown argument: $1" >&2
      echo "Usage: $0 [--release] [--skip-rust] [--arch arm64|x86_64|universal]" >&2
      exit 2
      ;;
  esac
done

if [[ "$TARGET_ARCH" == "universal" ]]; then
  ARCH_LIST=(arm64 x86_64)
else
  ARCH_LIST=("$TARGET_ARCH")
fi

PACKAGE_VERSION="$(awk '
  /^\[workspace\.package\]/ { section = 1; next }
  /^\[/ { section = 0 }
  section && /^version[[:space:]]*=/ { gsub(/["]/, "", $3); print $3; exit }
' "$EXACT_APP_DIR/Cargo.toml")"
if [[ -z "$PACKAGE_VERSION" ]]; then
  echo "error: exact-app/Cargo.toml is missing [workspace.package].version" >&2
  exit 1
fi
BUNDLE_VERSION="$(printf '%s' "$PACKAGE_VERSION" | sed -E 's/[^0-9.]+/./g; s/\.+/./g; s/^\.//; s/\.$//')"
LIBRIME_VERSION="${LIBRIME_VERSION:-$(source "$REPO_ROOT/scripts/librime-versions.env"; printf '%s' "$LIBRIME_VERSION")}"

if [[ ! -f "$VENDOR_RIME/env.sh" ]]; then
  "$REPO_ROOT/scripts/fetch-librime.sh" \
    --platform macos \
    --version "$LIBRIME_VERSION" \
    --destination "$REPO_ROOT/vendor/librime/macos-universal"
  VENDOR_RIME="$REPO_ROOT/vendor/librime/macos-universal"
fi

if [[ ! -f "$VENDOR_RIME/env.sh" ]]; then
  echo "error: vendored librime not found at $VENDOR_RIME" >&2
  exit 1
fi

# shellcheck disable=SC1091
source "$VENDOR_RIME/env.sh"

if [[ ! -d "$REPO_ROOT/third_party/exact/node_modules" ]]; then
  echo "==> Installing Exact JS tooling dependencies..."
  bun install --frozen-lockfile --cwd "$REPO_ROOT/third_party/exact"
fi

SDK_PATH="$(xcrun --sdk macosx --show-sdk-path)"
MOD_GEN_DIR="$EXACT_APP_DIR/build/module-gen"
APP_APPLE_MODS=("$EXACT_APP_DIR"/modules/apple/*.swift)
MOD_SWIFT_FILES=()
if [[ -e "${APP_APPLE_MODS[0]}" ]]; then
  mkdir -p "$MOD_GEN_DIR"
  MOD_SOURCES_FILE="$MOD_GEN_DIR/sources.txt"
  EXACT_ROOT="$REPO_ROOT/third_party/exact" \
  EXACT_APP_DIR="$EXACT_APP_DIR" \
  MOD_GEN_DIR="$MOD_GEN_DIR" \
  bun -e '
    import { readFileSync, writeFileSync } from "node:fs";
    import { resolve } from "node:path";
    const root = process.env.EXACT_ROOT;
    const appDir = process.env.EXACT_APP_DIR;
    const genDir = process.env.MOD_GEN_DIR;
    const { moduleSeam, composedModule } = await import(resolve(root, "host/apple/compose.mjs"));
    const { writeDataKeys } = await import(resolve(root, "host/apple/data-keys.mjs"));
    const manifest = JSON.parse(readFileSync(resolve(appDir, "app.json"), "utf8"));
    const app = { id: manifest.id, dir: appDir, manifest };
    const dataKeysPath = resolve(genDir, "ExactDataKeys.swift");
    const composedPath = resolve(genDir, "ExactComposed.swift");
    writeDataKeys(app, dataKeysPath, "macos");
    writeFileSync(composedPath, composedModule([], true, new Map()));
    const files = [...moduleSeam(resolve, root), composedPath, dataKeysPath];
    writeFileSync(resolve(genDir, "sources.txt"), files.join("\n") + "\n");
  '
  while IFS= read -r line; do
    [[ -n "$line" ]] && MOD_SWIFT_FILES+=("$line")
  done < "$MOD_SOURCES_FILE"
  MOD_SWIFT_FILES+=("${APP_APPLE_MODS[@]}")
fi

SWIFT_OPT="-Onone"
if [[ "$MODE" == "release" ]]; then
  SWIFT_OPT="-O"
fi

rust_target_for_arch() {
  case "$1" in
    arm64) echo "aarch64-apple-darwin" ;;
    x86_64) echo "x86_64-apple-darwin" ;;
    *) echo "error: unknown arch $1" >&2; exit 2 ;;
  esac
}

BIN_PATHS=()
MOD_PATHS=()
PRIVACY_MANIFEST=""

for arch in "${ARCH_LIST[@]}"; do
  rust_target="$(rust_target_for_arch "$arch")"
  swift_triple="${arch}-apple-macosx14.0"
  swift_scratch="$EXACT_APP_DIR/build/swift-scratch-${arch}"

  echo "==> [1/4] Building Exact Rust static archive ($MODE, $arch / $rust_target)..."
  if [[ "$SKIP_RUST" == "1" ]]; then
    EMBED_DIR="$EXACT_APP_DIR/build/embed/$rust_target/$([[ "$MODE" == "release" ]] && echo release || echo host-dev)"
    if [[ ! -f "$EMBED_DIR/libexact_app_apple.a" && "$arch" == "$HOST_ARCH" ]]; then
      EMBED_DIR="$(find "$EXACT_APP_DIR/target/clients" -type d -name embed -print | head -n 1 || true)"
    fi
    if [[ -z "$EMBED_DIR" || ! -f "$EMBED_DIR/libexact_app_apple.a" ]]; then
      echo "error: --skip-rust requested but no existing embed archive found for $arch" >&2
      exit 1
    fi
  elif [[ "$arch" == "$HOST_ARCH" ]]; then
    EMBED_JSON="$(cd "$EXACT_APP_DIR" && CARGO_INCREMENTAL=0 bun exact.mjs mac --embed "${EXTRA_EMBED_ARGS[@]}" --json)"
    EMBED_DIR="$(printf '%s\n' "$EMBED_JSON" | tail -n 1 | bun -e 'const d = JSON.parse(await Bun.stdin.text()); console.log(d.path);')"
  else
    EMBED_JSON="$(bun "$SCRIPT_DIR/bake-macos-target.mjs" --target "$rust_target" "${EXTRA_EMBED_ARGS[@]}")"
    EMBED_DIR="$(printf '%s\n' "$EMBED_JSON" | tail -n 1 | bun -e 'const d = JSON.parse(await Bun.stdin.text()); console.log(d.path);')"
  fi

  echo "    embed dir ($arch): $EMBED_DIR"
  if [[ ! -f "$EMBED_DIR/libexact_app_apple.a" ]]; then
    echo "error: missing $EMBED_DIR/libexact_app_apple.a" >&2
    exit 1
  fi
  if [[ -z "$PRIVACY_MANIFEST" && -f "$EMBED_DIR/PrivacyInfo.xcprivacy" ]]; then
    PRIVACY_MANIFEST="$EMBED_DIR/PrivacyInfo.xcprivacy"
  fi

  APPLE_LINK="$(
    EXACT_ROOT="$REPO_ROOT/third_party/exact" \
    EXACT_APP_DIR="$EXACT_APP_DIR" \
    EMBED_DIR="$EMBED_DIR" \
    EXACT_MODE="$MODE" \
    bun -e '
      import { existsSync, readFileSync } from "node:fs";
      import { resolve } from "node:path";
      const { appleComposition } = await import(resolve(process.env.EXACT_ROOT, "host/apple/link.mjs"));
      const manifest = JSON.parse(readFileSync(resolve(process.env.EXACT_APP_DIR, "app.json"), "utf8"));
      const compatPath = resolve(process.env.EMBED_DIR, "compat.json");
      const compat = existsSync(compatPath) ? JSON.parse(readFileSync(compatPath, "utf8")) : null;
      const production = process.env.EXACT_MODE === "release";
      const { link } = appleComposition(undefined, production, manifest.link ?? [], compat);
      console.log(link);
    '
  )"

  echo "==> [2/4] Linking native macOS $arch host (ExactMac + librime, link=$APPLE_LINK)..."
  SWIFT_ENV=(
    env -u SDKROOT
    EXACT_LIB_DIR="$EMBED_DIR"
    EXACT_LIB="exact_app_apple"
    EXACT_APP_COMPOSITION="embedded"
    EXACT_APPLE_LINK="$APPLE_LINK"
  )
  if [[ "$MODE" == "release" ]]; then
    SWIFT_ENV+=(EXACT_UPDATE_TRUST="production")
  fi

  SWIFT_ARGS=(
    build
    --package-path "$EXACT_APPLE_PKG"
    --scratch-path "$swift_scratch"
    -c "$SWIFT_CONFIG"
    --product ExactMac
    --triple "$swift_triple"
    -Xswiftc -Xclang-linker -Xswiftc -isysroot -Xswiftc -Xclang-linker -Xswiftc "$SDK_PATH"
    -Xlinker -L"$RIME_LIB_DIR"
    -Xlinker -lrime
    -Xlinker -framework -Xlinker SystemConfiguration
    -Xlinker -framework -Xlinker Security
    -Xlinker -rpath -Xlinker @executable_path/../Frameworks
  )

  "${SWIFT_ENV[@]}" swift "${SWIFT_ARGS[@]}"
  BIN_PATH="$("${SWIFT_ENV[@]}" swift "${SWIFT_ARGS[@]}" --show-bin-path)/ExactMac"
  if [[ ! -x "$BIN_PATH" ]]; then
    echo "error: ExactMac executable not found at $BIN_PATH" >&2
    exit 1
  fi
  BIN_PATHS+=("$BIN_PATH")

  if [[ ${#MOD_SWIFT_FILES[@]} -gt 0 ]]; then
    echo "    compiling libexact_modules.dylib ($arch)..."
    MOD_OUT="$MOD_GEN_DIR/libexact_modules-${arch}.dylib"
    xcrun --sdk macosx swiftc \
      -parse-as-library \
      -emit-library \
      "$SWIFT_OPT" \
      -swift-version 5 \
      -module-name ExactAppModules \
      -target "$swift_triple" \
      -Xlinker -rpath -Xlinker @loader_path \
      -Xlinker -install_name -Xlinker @rpath/libexact_modules.dylib \
      "${MOD_SWIFT_FILES[@]}" \
      -o "$MOD_OUT"
    MOD_PATHS+=("$MOD_OUT")
  fi
done

echo "==> [3/4] Assembling $OUT_APP ($TARGET_ARCH)..."
rm -rf "$OUT_APP"
mkdir -p \
  "$OUT_APP/Contents/MacOS" \
  "$OUT_APP/Contents/Frameworks" \
  "$OUT_APP/Contents/Resources"

if [[ ${#BIN_PATHS[@]} -eq 1 ]]; then
  cp "${BIN_PATHS[0]}" "$OUT_APP/Contents/MacOS/KeyTao"
else
  lipo -create "${BIN_PATHS[@]}" -output "$OUT_APP/Contents/MacOS/KeyTao"
fi
chmod +x "$OUT_APP/Contents/MacOS/KeyTao"

if [[ ${#MOD_PATHS[@]} -eq 1 ]]; then
  cp "${MOD_PATHS[0]}" "$OUT_APP/Contents/MacOS/libexact_modules.dylib"
elif [[ ${#MOD_PATHS[@]} -gt 1 ]]; then
  lipo -create "${MOD_PATHS[@]}" -output "$OUT_APP/Contents/MacOS/libexact_modules.dylib"
fi

# Bundle librime + rime-plugins
cp -a "$RIME_LIB_DIR"/librime*.dylib "$OUT_APP/Contents/Frameworks/"
if [[ -d "$RIME_LIB_DIR/rime-plugins" ]]; then
  cp -a "$RIME_LIB_DIR/rime-plugins" "$OUT_APP/Contents/Frameworks/"
fi

# Bundle libjd-engine (ime-jd) runtime + license/source notices when available
if [[ -f "$REPO_ROOT/scripts/bundle-libjd-engine.py" ]]; then
  LIBJD_TMP_DIR="$(mktemp -d)"
  if python3 "$REPO_ROOT/scripts/bundle-libjd-engine.py" macos-universal "$LIBJD_TMP_DIR" "$LIBJD_TMP_DIR"; then
    cp "$LIBJD_TMP_DIR/libjd-engine.dylib" "$OUT_APP/Contents/Frameworks/"
    cp "$LIBJD_TMP_DIR/libjd-engine-LICENSE.txt" "$LIBJD_TMP_DIR/libjd-engine-SOURCE.txt" "$OUT_APP/Contents/Resources/"
  else
    echo "warning: skipped bundling libjd-engine.dylib in local dev build" >&2
  fi
  rm -rf "$LIBJD_TMP_DIR"
fi

# Bundle rime-data + PrivacyInfo
if [[ -d "$VENDOR_RIME/rime-data" ]]; then
  cp -a "$VENDOR_RIME/rime-data" "$OUT_APP/Contents/Resources/rime-data"
fi
if [[ -n "$PRIVACY_MANIFEST" && -f "$PRIVACY_MANIFEST" ]]; then
  cp "$PRIVACY_MANIFEST" "$OUT_APP/Contents/Resources/"
fi

# Generate AppIcon.icns from repository iconset
ICONSET_SRC="$REPO_ROOT/flutter_app/macos/Runner/Assets.xcassets/AppIcon.appiconset"
if [[ -f "$ICONSET_SRC/app_icon_1024.png" ]]; then
  TMP_ICONSET="$EXACT_APP_DIR/build/AppIcon.iconset"
  rm -rf "$TMP_ICONSET"
  mkdir -p "$TMP_ICONSET"
  cp "$ICONSET_SRC/app_icon_16.png"   "$TMP_ICONSET/icon_16x16.png"
  cp "$ICONSET_SRC/app_icon_32.png"   "$TMP_ICONSET/icon_16x16@2x.png"
  cp "$ICONSET_SRC/app_icon_32.png"   "$TMP_ICONSET/icon_32x32.png"
  cp "$ICONSET_SRC/app_icon_64.png"   "$TMP_ICONSET/icon_32x32@2x.png"
  cp "$ICONSET_SRC/app_icon_128.png"  "$TMP_ICONSET/icon_128x128.png"
  cp "$ICONSET_SRC/app_icon_256.png"  "$TMP_ICONSET/icon_128x128@2x.png"
  cp "$ICONSET_SRC/app_icon_256.png"  "$TMP_ICONSET/icon_256x256.png"
  cp "$ICONSET_SRC/app_icon_512.png"  "$TMP_ICONSET/icon_256x256@2x.png"
  cp "$ICONSET_SRC/app_icon_512.png"  "$TMP_ICONSET/icon_512x512.png"
  cp "$ICONSET_SRC/app_icon_1024.png" "$TMP_ICONSET/icon_512x512@2x.png"
  iconutil -c icns "$TMP_ICONSET" -o "$OUT_APP/Contents/Resources/AppIcon.icns"
  rm -rf "$TMP_ICONSET"
fi

cat > "$OUT_APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>zh_CN</string>
  <key>CFBundleExecutable</key>
  <string>KeyTao</string>
  <key>CFBundleIdentifier</key>
  <string>ink.rea.keytao-app</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>KeyTao</string>
  <key>CFBundleDisplayName</key>
  <string>KeyTao</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>${PACKAGE_VERSION}</string>
  <key>CFBundleVersion</key>
  <string>${BUNDLE_VERSION}</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSSupportsAutomaticGraphicsSwitching</key>
  <true/>
  <key>ExactLaunchMode</key>
  <string>navigate-existing</string>
  <key>ExactUpdateStore</key>
  <string>0</string>
  <key>ExactWindow</key>
  <dict>
    <key>width</key>
    <integer>1060</integer>
    <key>height</key>
    <integer>740</integer>
    <key>minWidth</key>
    <integer>820</integer>
    <key>minHeight</key>
    <integer>560</integer>
  </dict>
</dict>
</plist>
PLIST

echo "==> [4/4] Ad-hoc signing and verifying $OUT_APP..."
codesign --force --deep --sign - "$OUT_APP"

echo "Architectures: $(lipo -archs "$OUT_APP/Contents/MacOS/KeyTao")"
if [[ -f "$OUT_APP/Contents/MacOS/libexact_modules.dylib" ]]; then
  echo "Module architectures: $(lipo -archs "$OUT_APP/Contents/MacOS/libexact_modules.dylib")"
fi
echo "Linked librime:"
otool -L "$OUT_APP/Contents/MacOS/KeyTao" | grep -E "librime|rpath" || true
echo ""
echo "Built successfully: $OUT_APP"
echo "Run with: open \"$OUT_APP\""
