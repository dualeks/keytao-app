#!/usr/bin/env bash
# Stage and package the Exact Linux release bundle into .deb and .rpm.
# --stage-only supports offline fixture checks on macOS or Linux.
# shellcheck disable=SC2016
set -euo pipefail
export LC_ALL=C

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
EXACT_APP_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
PROJECT_DIR="$(cd "$EXACT_APP_DIR/.." && pwd)"

if [[ $# -lt 6 || $# -gt 7 || (${7:-} != '' && ${7:-} != --stage-only) ]]; then
  echo "Usage: $0 EXACT_BIN IME RUNTIME OUTPUT VERSION {x86_64|aarch64} [--stage-only]" >&2
  exit 2
fi

EXACT_BIN="$1"
IME="$2"
RUNTIME="$(cd "$3" && pwd)"
OUTPUT="$4"
VERSION="$5"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[A-Za-z0-9.]+)?$ ]] || { echo 'Invalid package version' >&2; exit 2; }
case "$6" in
  x86_64) DEB_ARCH=amd64; RPM_ARCH=x86_64; ASSET_ARCH=x64 ;;
  aarch64) DEB_ARCH=arm64; RPM_ARCH=aarch64; ASSET_ARCH=arm64 ;;
  *) echo "Unsupported Linux architecture: $6" >&2; exit 2 ;;
esac

mkdir -p "$OUTPUT"
OUTPUT="$(cd "$OUTPUT" && pwd)"
ROOT="$OUTPUT/root"
mkdir "$ROOT"
APP="$ROOT/usr/lib/KeyTao"
mkdir -p "$APP" "$ROOT/usr/bin" "$ROOT/usr/share/applications" \
  "$ROOT/usr/share/ibus/component" "$ROOT/etc/xdg/autostart"

install -m 755 "$EXACT_BIN" "$APP/keytao-app"
install -m 755 "$IME" "$APP/keytao-ime"
install -m 755 "$EXACT_APP_DIR/packaging/linux/install-update.sh" "$APP/install-update"
cp -a "$RUNTIME" "$APP/runtime"
ln -s runtime/rime-data "$APP/rime-data"
ln -s ../lib/KeyTao/keytao-app "$ROOT/usr/bin/keytao-app"
ln -s ../lib/KeyTao/keytao-ime "$ROOT/usr/bin/keytao-ime"
install -m 644 "$PROJECT_DIR/packaging/linux/KeyTao.desktop" "$ROOT/usr/share/applications/KeyTao.desktop"
install -m 644 "$PROJECT_DIR/packaging/linux/keytao-ime.desktop" "$ROOT/etc/xdg/autostart/keytao-ime.desktop"
install -m 644 "$PROJECT_DIR/crates/keytao-linux-ime/keytao-wayland-launcher.desktop" "$ROOT/usr/share/applications/"
install -m 644 "$PROJECT_DIR/crates/keytao-linux-ime/keytao.xml" "$ROOT/usr/share/ibus/component/"

# Install packaging PNG icons at their real sizes.
python3 - "$PROJECT_DIR" "$ROOT" <<'PY'
import pathlib, shutil, struct, sys
project, root = map(pathlib.Path, sys.argv[1:])
for source in sorted((project / 'packaging/icons').rglob('*.png')):
    header = source.read_bytes()[:24]
    assert header[:8] == b'\x89PNG\r\n\x1a\n', source
    width, height = struct.unpack('>II', header[16:24])
    assert width == height, source
    dest = root / f'usr/share/icons/hicolor/{width}x{height}/apps/keytao-app.png'
    dest.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(source, dest)
PY

if [[ ${7:-} == --stage-only ]]; then
  echo "Staged key-tao-exact $VERSION $DEB_ARCH/$RPM_ARCH at $ROOT"
  exit 0
fi

[[ $(uname -s) == Linux ]] || { echo 'Package builds require Linux' >&2; exit 1; }

patchelf --set-rpath '$ORIGIN/runtime/lib' "$APP/keytao-app"
patchelf --set-rpath '$ORIGIN/runtime/lib' "$APP/keytao-ime"

elf_dependencies=()
while IFS= read -r -d '' binary; do
  file -b "$binary" | grep -q '^ELF ' || continue
  dynamic="$(readelf -d "$binary")"
  [[ "$dynamic" == *'(NEEDED)'* ]] || continue
  linked="$(env -u LD_LIBRARY_PATH ldd "$binary")"
  if [[ "$linked" == *'not found'* ]]; then
    printf 'Unresolved libraries in %s:\n%s\n' "$binary" "$linked" >&2
    exit 1
  fi
  elf_dependencies+=("-e$binary")
done < <(find "$APP" -type f -print0)

mkdir -p "$OUTPUT/bundle/deb" "$OUTPUT/bundle/rpm" "$OUTPUT/rpmbuild"
RPM_VERSION="${VERSION//-/_}"
rpmbuild -bb --target "$RPM_ARCH" \
  --define "_topdir $OUTPUT/rpmbuild" \
  --define "keytao_root $ROOT" --define "keytao_version $RPM_VERSION" \
  "$EXACT_APP_DIR/packaging/linux/key-tao-exact.spec"
cp "$OUTPUT/rpmbuild/RPMS/$RPM_ARCH/key-tao-exact-$RPM_VERSION-1.$RPM_ARCH.rpm" \
  "$OUTPUT/bundle/rpm/keytao-exact-$VERSION-linux-$ASSET_ARCH.rpm"

# Resolve package dependencies from the bundled ELF binaries.
mkdir "$ROOT/DEBIAN" "$OUTPUT/debian"
printf 'Source: key-tao-exact\n' > "$OUTPUT/debian/control"
printf 'librime 1 key-tao-exact\n' > "$OUTPUT/debian/shlibs.local"
shlibdeps="$(cd "$OUTPUT" && dpkg-shlibdeps -O -xkey-tao-exact -l"$APP/runtime/lib" "${elf_dependencies[@]}")"
DEB_DEPENDS="libegl1, libgl1, procps"
if [[ -n "${shlibdeps#shlibs:Depends=}" ]]; then
  DEB_DEPENDS="$DEB_DEPENDS, ${shlibdeps#shlibs:Depends=}"
fi
cat > "$ROOT/DEBIAN/control" <<EOF
Package: key-tao-exact
Version: $VERSION
Architecture: $DEB_ARCH
Maintainer: Rea <hi@rea.ink>
Conflicts: key-tao
Depends: $DEB_DEPENDS
Section: utils
Priority: optional
Installed-Size: $(du -sk "$ROOT/usr" | awk '{print $1}')
Description: KeyTao Exact input method app
 Exact native application and Linux input method daemon with bundled Rime data.
EOF
dpkg-deb --root-owner-group --build "$ROOT" "$OUTPUT/bundle/deb/keytao-exact-$VERSION-linux-$ASSET_ARCH.deb"
