#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
EXACT_APP_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
PROJECT_DIR="$(cd "$EXACT_APP_DIR/.." && pwd)"
IMAGE="keytao-exact-builder"

command -v docker >/dev/null || { echo 'docker is required' >&2; exit 1; }
VERSION="$(awk '
  /^\[workspace\.package\]/ { section = 1; next }
  /^\[/ { section = 0 }
  section && /^version[[:space:]]*=/ { gsub(/["]/, "", $3); print $3; exit }
' "$EXACT_APP_DIR/Cargo.toml")"
[[ -n "$VERSION" ]] || { echo 'Missing Exact version in exact-app/Cargo.toml' >&2; exit 1; }

BUNDLE_DIR="$PROJECT_DIR/target/keytao-exact-linux/bundle"
mkdir -p "$BUNDLE_DIR" "$PROJECT_DIR/dist"

echo '==> Building Exact Linux builder image'
tar -C "$PROJECT_DIR" -cf - \
  exact-app/scripts/Dockerfile.linux-builder \
  scripts/build-linux-librime.sh \
  scripts/librime-versions.env \
  scripts/prepare-ime-lm.sh \
  rust-toolchain.toml \
  third_party/exact/rust-toolchain.toml \
  | docker build --network=host -f exact-app/scripts/Dockerfile.linux-builder -t "$IMAGE" -

echo '==> Building Exact Linux host, daemon, deb and rpm'
docker run --rm --pull=never --network=host \
  -v "$PROJECT_DIR":/app:ro -v "$BUNDLE_DIR":/out \
  -v keytao-exact-cargo:/root/.cargo/registry \
  -v keytao-exact-cargo-git:/root/.cargo/git \
  "$IMAGE" bash /app/exact-app/scripts/container-build-linux.sh "$(id -u)" "$(id -g)"

case "$(docker image inspect "$IMAGE" --format '{{.Architecture}}')" in
  amd64) ASSET_ARCH=x64 ;;
  arm64) ASSET_ARCH=arm64 ;;
  *) echo 'Unsupported builder architecture' >&2; exit 1 ;;
esac

find "$PROJECT_DIR/dist" -maxdepth 1 -type f \
  \( -name 'keytao-exact-*.deb' -o -name 'keytao-exact-*.rpm' \) -delete
for format in deb rpm; do
  artifact="keytao-exact-$VERSION-linux-$ASSET_ARCH.$format"
  cp "$BUNDLE_DIR/$format/$artifact" "$PROJECT_DIR/dist/$artifact"
  ls -lh "$PROJECT_DIR/dist/$artifact"
done
