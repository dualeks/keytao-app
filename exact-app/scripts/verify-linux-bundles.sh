#!/usr/bin/env bash
# Inspect extracted Exact Linux packages; ELF resolution runs in the Linux builder.
# shellcheck disable=SC2016
set -euo pipefail
export LC_ALL=C

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
EXACT_APP_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
PROJECT_DIR="$(cd "$EXACT_APP_DIR/.." && pwd)"
# shellcheck source=../../scripts/librime-versions.env
source "$PROJECT_DIR/scripts/librime-versions.env"

EXACT_VERSION="$(awk '
  /^\[workspace\.package\]/ { section = 1; next }
  /^\[/ { section = 0 }
  section && /^version[[:space:]]*=/ { gsub(/["]/, "", $3); print $3; exit }
' "$EXACT_APP_DIR/Cargo.toml")"
BUNDLE_DIR="${1:-$PROJECT_DIR/target/keytao-exact-linux/bundle}"
VERSION="${2:-$EXACT_VERSION}"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[A-Za-z0-9.]+)?$ ]] || { echo 'Invalid expected version' >&2; exit 2; }
BUNDLE_DIR="$(cd "$BUNDLE_DIR" && pwd)"

if [[ ${3:-} != --inside-container ]]; then
  command -v docker >/dev/null || { echo 'Verification requires the existing Linux builder image' >&2; exit 1; }
  exec docker run --rm --pull=never --network=none \
    -v "$PROJECT_DIR":/app:ro -v "$BUNDLE_DIR":/bundles:ro \
    keytao-exact-builder bash /app/exact-app/scripts/verify-linux-bundles.sh /bundles "$VERSION" --inside-container
fi

[[ $(uname -s) == Linux ]] || { echo 'ELF checks require Linux' >&2; exit 1; }
for command_name in dpkg dpkg-deb rpm rpm2cpio cpio patchelf readelf strings ldd python3; do
  command -v "$command_name" >/dev/null || { echo "Missing $command_name" >&2; exit 1; }
done

case "$(uname -m)" in
  x86_64) DEB_ARCH=amd64; RPM_ARCH=x86_64; ASSET_ARCH=x64; ELF_MACHINE='Advanced Micro Devices X86-64' ;;
  aarch64) DEB_ARCH=arm64; RPM_ARCH=aarch64; ASSET_ARCH=arm64; ELF_MACHINE=AArch64 ;;
  *) echo 'Unsupported verification architecture' >&2; exit 1 ;;
esac

fail() { echo "ERROR: $*" >&2; exit 1; }

DEB="$BUNDLE_DIR/deb/keytao-exact-$VERSION-linux-$ASSET_ARCH.deb"
RPM="$BUNDLE_DIR/rpm/keytao-exact-$VERSION-linux-$ASSET_ARCH.rpm"
[[ -f "$DEB" && -f "$RPM" ]] || fail "Missing Exact deb/rpm pair for $VERSION $ASSET_ARCH"
[[ -z $(find "$BUNDLE_DIR" -type f \( -iname '*.appimage' -o -name '*.tar.gz' \) -print) ]] || fail 'Unexpected AppImage/tarball'
[[ $(dpkg-deb -f "$DEB" Package) == key-tao-exact ]] || fail 'Wrong deb package name'
[[ $(dpkg-deb -f "$DEB" Version) == "$VERSION" ]] || fail 'Wrong deb version'
[[ $(dpkg-deb -f "$DEB" Architecture) == "$DEB_ARCH" ]] || fail 'Wrong deb architecture'
[[ $(dpkg-deb -f "$DEB" Maintainer) == 'Rea <hi@rea.ink>' ]] || fail 'Wrong deb maintainer'
[[ $(dpkg-deb -f "$DEB" Conflicts) == *key-tao* ]] || fail 'Exact deb must declare Conflicts: key-tao'
depends="$(dpkg-deb -f "$DEB" Depends)"
[[ "$depends" != *libwebkit* && "$depends" != *librime* ]] || fail "Wrong deb dependencies: $depends"

RPM_VERSION="${VERSION//-/_}"
[[ $(rpm -qp --qf '%{NAME} %{VERSION} %{RELEASE} %{ARCH}' "$RPM") == "key-tao-exact $RPM_VERSION 1 $RPM_ARCH" ]] || fail 'Wrong rpm identity'
conflicts="$(rpm -qp --conflicts "$RPM")"
[[ "$conflicts" == *key-tao* ]] || fail "Exact rpm must declare Conflicts: key-tao (got: $conflicts)"
requires="$(rpm -qp --requires "$RPM")"
[[ "$requires" != *libwebkit* ]] || fail "Wrong rpm dependencies: $requires"
[[ -z $(rpm -qp --scripts "$RPM") ]] || fail 'Unexpected rpm scriptlets'

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT
mkdir "$WORK_DIR/deb" "$WORK_DIR/rpm"
dpkg-deb -R "$DEB" "$WORK_DIR/deb"
(cd "$WORK_DIR/rpm" && rpm2cpio "$RPM" | cpio --quiet -idm --no-absolute-filenames)

python3 - "$PROJECT_DIR" "$WORK_DIR/deb" "$WORK_DIR/rpm" <<'PY'
import configparser, hashlib, os, struct, sys
from pathlib import Path
import xml.etree.ElementTree as ET

project = Path(sys.argv[1])
roots = [Path(arg) for arg in sys.argv[2:]]

def desktop(path):
    cfg = configparser.ConfigParser(interpolation=None)
    cfg.optionxform = str
    cfg.read(path)
    return cfg['Desktop Entry']

def check_layout(root):
    app = root / 'usr/lib/KeyTao'
    updater = app / 'install-update'
    assert updater.stat().st_mode & 0o777 == 0o755, updater
    assert updater.read_bytes() == (project / 'exact-app/packaging/linux/install-update.sh').read_bytes()
    for name in ('keytao-app', 'keytao-ime'):
        entry = root / 'usr/bin' / name
        assert entry.is_symlink() and os.readlink(entry) == f'../lib/KeyTao/{name}', entry
        assert os.access(entry, os.X_OK), entry
    for name in ('keytao-app', 'keytao-ime',
                 'runtime/default-theme.yaml', 'runtime/rime-data/default.yaml',
                 'runtime/rime-data/key_bindings.yaml', 'runtime/rime-data/punctuation.yaml',
                 'runtime/rime-data/symbols.yaml', 'runtime/rime-data/essay.txt',
                 'runtime/lib/librime.so.1', 'runtime/lib/libjd-engine.so',
                 'runtime/libjd-engine-LICENSE.txt', 'runtime/libjd-engine-SOURCE.txt'):
        assert (app / name).is_file(), name
    assert not (app / 'lib/libflutter_linux_gtk.so').exists(), 'Unexpected Flutter runtime in Exact package'
    assert any((app / 'runtime/rime-data/opencc').iterdir()), 'OpenCC data'
    assert (app / 'rime-data').is_symlink() and os.readlink(app / 'rime-data') == 'runtime/rime-data'
    assert not (root / 'DEBIAN/postinst').exists(), 'Unexpected postinst'
    entry = desktop(root / 'usr/share/applications/KeyTao.desktop')
    assert entry['Exec'] == 'keytao-app' and entry['Name'] == 'KeyTao'
    autostart = desktop(root / 'etc/xdg/autostart/keytao-ime.desktop')
    assert autostart['Exec'] == 'keytao-ime'
    component = root / 'usr/share/ibus/component/keytao.xml'
    assert ET.parse(component).findtext('exec') == 'keytao-ime --ibus-engine'
    icons = sorted((project / 'packaging/icons').rglob('*.png'))
    assert icons, 'Missing packaging icons'
    for source in icons:
        width, height = struct.unpack('>II', source.read_bytes()[16:24])
        installed = root / f'usr/share/icons/hicolor/{width}x{height}/apps/keytao-app.png'
        assert installed.is_file(), installed
    for path in root.rglob('*'):
        if path.is_symlink():
            assert path.resolve().is_relative_to(root.resolve()) and path.exists(), path

def inventory(root):
    return {
        str(path.relative_to(root)): ('link', os.readlink(path)) if path.is_symlink()
        else ('file', hashlib.sha256(path.read_bytes()).hexdigest(), path.stat().st_mode & 0o777)
        for directory in ('usr', 'etc') for path in (root / directory).rglob('*')
        if path.is_symlink() or path.is_file()
    }

for root in roots:
    check_layout(root)
assert inventory(roots[0]) == inventory(roots[1]), 'Exact deb/rpm contents differ'
print('PASS: extracted Exact Linux package layout and file inventory')
PY

for format in deb rpm; do
  app="$WORK_DIR/$format/usr/lib/KeyTao"
  rime_lib="$app/runtime/lib/librime.so.1"
  rime_strings="$(strings "$rime_lib")"
  grep -Fxq -- "$LIBRIME_VERSION" <<< "$rime_strings" || fail "$format: wrong librime version (expected $LIBRIME_VERSION)"
  rime_symbols="$(readelf --dyn-syms --wide "$rime_lib")"
  awk '$7 != "UND" && ($8 == "rime_require_module_lua" || $8 == "_Z23rime_require_module_luav") { found = 1 } END { exit !found }' \
    <<< "$rime_symbols" || fail "$format: missing merged Lua module"
  rime_dynamic="$(readelf -d "$rime_lib")"
  grep -Eq '\(NEEDED\).*\[libsnappy\.so\.1\]' <<< "$rime_dynamic" || fail "$format: missing Snappy dependency"
  [[ $(patchelf --print-rpath "$app/keytao-app") == '$ORIGIN/runtime/lib' ]] || fail 'Wrong Exact app RPATH'
  [[ $(patchelf --print-rpath "$app/keytao-ime") == '$ORIGIN/runtime/lib' ]] || fail 'Wrong daemon RPATH'
  while IFS= read -r -d '' binary; do
    case "$binary" in
      "$app/keytao-app"|"$app/keytao-ime"|*.so|*.so.*) ;;
      *) continue ;;
    esac
    header="$(readelf -h "$binary")" || fail "Invalid ELF: $binary"
    [[ "$header" == *"$ELF_MACHINE"* ]] || fail "Wrong ELF architecture: $binary"
    dynamic="$(readelf -d "$binary")"
    [[ "$dynamic" == *'(NEEDED)'* ]] || continue
    linked="$(env -u LD_LIBRARY_PATH ldd "$binary")" || fail "ldd failed: $binary"
    [[ "$linked" != *'not found'* ]] || fail "$binary: $linked"
    while IFS= read -r library; do
      [[ "$library" == "$app/"* ]] || fail "System Rime dependency leaked: $library"
    done < <(printf '%s\n' "$linked" | awk '/^[[:space:]]*lib(rime|opencc|yaml-cpp|glog|marisa|leveldb|lua)[^ ]* =>/ {print $3}')
  done < <(find "$app" -type f -print0)
  echo "PASS: $format key-tao-exact $VERSION $RPM_ARCH; all ELF dependencies resolve"
done
echo '==> Exact Linux bundle verification passed'
