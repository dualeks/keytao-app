#!/usr/bin/env bash
# Runs inside the Exact Linux builder container: /app is read-only source, /out is package output.
# shellcheck disable=SC2016
set -euo pipefail
export LC_ALL=C
UID_GID="$1:$2"
WORK_DIR="$(mktemp -d /tmp/keytao-exact-linux.XXXXXX)"
trap 'chown -R "$UID_GID" /out/deb /out/rpm 2>/dev/null || true' EXIT

tar -C /app \
  --exclude='target' \
  --exclude='*/target' \
  --exclude='exact-app/build' \
  --exclude='exact-app/.exact' \
  --exclude='third_party/exact/.git' \
  --exclude='third_party/exact/node_modules' \
  --exclude='third_party/exact/target' \
  --exclude='third_party/exact/apps' \
  --exclude='third_party/exact/docs' \
  --exclude='.git' \
  -cf - Cargo.toml Cargo.lock .cargo crates \
  docs/themes/recipes packaging/icons packaging/linux scripts \
  exact-app third_party/exact \
  | tar -C "$WORK_DIR" -xf -

cd "$WORK_DIR"

KEYTAO_RUST_TOOLCHAIN="$(sed -n 's/^channel = "\(.*\)"/\1/p' /app/rust-toolchain.toml)"
EXACT_RUST_TOOLCHAIN="$(sed -n 's/^channel = "\(.*\)"/\1/p' /app/third_party/exact/rust-toolchain.toml)"
printf '[toolchain]\nchannel = "%s"\nprofile = "minimal"\n' "$KEYTAO_RUST_TOOLCHAIN" > rust-toolchain.toml

VERSION="$(python3 -c 'import tomllib; print(tomllib.load(open("exact-app/Cargo.toml", "rb"))["workspace"]["package"]["version"])')"
[[ -n "$VERSION" ]] || { echo 'Missing Exact version in exact-app/Cargo.toml' >&2; exit 1; }

case "$(uname -m)" in
  x86_64) LIBJD_ARCH=x86_64 ;;
  aarch64) LIBJD_ARCH=arm64 ;;
  *) echo 'Only x86_64 and aarch64 are supported' >&2; exit 1 ;;
esac

LINUX_RUNTIME_DIR="$WORK_DIR/target/keytao-linux-runtime"
LINUX_RUNTIME_LIB_DIR="$LINUX_RUNTIME_DIR/lib"
LINUX_RUNTIME_RIME_DATA_DIR="$LINUX_RUNTIME_DIR/rime-data"

copy_runtime_lib() {
  local src="$1" dst_dir="${2:-$LINUX_RUNTIME_LIB_DIR}" dst
  [[ -f "$src" ]] || { echo "Missing runtime library: $src" >&2; return 1; }
  mkdir -p "$dst_dir"
  dst="$dst_dir/$(basename "$src")"
  [[ ! -f "$dst" ]] || return 0
  cp -L "$src" "$dst"
  chmod u+w "$dst"
  printf '%s\n' "$dst"
}

copy_selected_deps() {
  local binary="$1" dep copied linked
  linked="$(ldd "$binary")"
  [[ "$linked" != *'not found'* ]] || { echo "$linked" >&2; return 1; }
  while IFS= read -r dep; do
    case "$(basename "$dep")" in
      librime*.so*|libopencc*.so*|libyaml-cpp*.so*|libglog*.so*|libmarisa*.so*|libleveldb*.so*|liblua*.so*|libboost*.so*|libcapnp*.so*|libkj*.so*|libkyotocabinet*.so*|libdouble-conversion*.so*|libabsl*.so*)
        copied="$(copy_runtime_lib "$dep")"
        if [[ -n "$copied" ]]; then copy_selected_deps "$copied"; fi
        ;;
    esac
  done < <(printf '%s\n' "$linked" | awk '/=> \// {print $3} /^[[:space:]]*\// {print $1}')
}

prepare_linux_runtime() {
  local candidate rime_data_src='' rime_lib copied lib
  mkdir -p "$LINUX_RUNTIME_LIB_DIR" "$LINUX_RUNTIME_RIME_DATA_DIR"
  cp crates/keytao-theme/default-theme.yaml "$LINUX_RUNTIME_DIR/default-theme.yaml"
  for candidate in "${KEYTAO_RIME_SHARED_DATA_DIR:-}" "${RIME_SHARED_DATA_DIR:-}" \
    "${RIME_DATA_DIR:-}" /usr/share/rime-data /usr/local/share/rime-data; do
    if [[ -f "$candidate/default.yaml" ]]; then rime_data_src="$candidate"; break; fi
  done
  if [[ -z "$rime_data_src" ]]; then
    bash scripts/fetch-librime.sh --platform linux --destination "$WORK_DIR/target/keytao-linux-rime"
    rime_data_src="$WORK_DIR/target/keytao-linux-rime/rime-data"
  fi
  cp -aL "$rime_data_src/." "$LINUX_RUNTIME_RIME_DATA_DIR/"
  if [[ ! -d "$LINUX_RUNTIME_RIME_DATA_DIR/opencc" ]]; then
    cp -aL /usr/share/opencc "$LINUX_RUNTIME_RIME_DATA_DIR/opencc"
  fi
  rime_lib="$(ldconfig -p | awk '$1 == "librime.so.1" {print $NF; exit}')"
  [[ -n "$rime_lib" ]] || { echo 'Missing librime.so.1 in builder' >&2; return 1; }
  copied="$(copy_runtime_lib "$rime_lib")"
  copy_selected_deps "$copied"
  while IFS= read -r -d '' lib; do
    patchelf --set-rpath '$ORIGIN' "$lib"
  done < <(find "$LINUX_RUNTIME_LIB_DIR" -type f -name '*.so*' -print0)
}

echo "==> [1/4] Building keytao-ime daemon ($KEYTAO_RUST_TOOLCHAIN)..."
RUSTUP_TOOLCHAIN="$KEYTAO_RUST_TOOLCHAIN" cargo build --locked -p keytao-linux-ime --bin keytao-ime --release

echo "==> [2/4] Preparing Linux Rime & libjd runtime..."
prepare_linux_runtime
python3 scripts/bundle-libjd-engine.py "linux-$LIBJD_ARCH" "$LINUX_RUNTIME_LIB_DIR" "$LINUX_RUNTIME_DIR"

echo "==> [3/4] Building Exact Linux host binary ($VERSION, ${EXACT_RUST_TOOLCHAIN:-$KEYTAO_RUST_TOOLCHAIN})..."
bun third_party/exact/scripts/exact.mjs contract build exact-app/app.contract --json
EXACT_TC="${EXACT_RUST_TOOLCHAIN:-$KEYTAO_RUST_TOOLCHAIN}"
RUSTUP_TOOLCHAIN="$EXACT_TC" cargo fetch --manifest-path exact-app/Cargo.toml
RUSTUP_TOOLCHAIN="$EXACT_TC" \
  EXACT_UPDATE_TRUST=production \
  EXACT_FEEDBACK=0 \
  cargo build --manifest-path exact-app/Cargo.toml --locked -p exact-app-linux --bin exact-app-linux --release

echo "==> [4/4] Packaging and verifying Exact Linux deb & rpm..."
bash exact-app/scripts/package-linux.sh \
  exact-app/target/release/exact-app-linux \
  target/release/keytao-ime \
  "$LINUX_RUNTIME_DIR" \
  "$WORK_DIR/packages" \
  "$VERSION" \
  "$(uname -m)"
bash exact-app/scripts/verify-linux-bundles.sh "$WORK_DIR/packages/bundle" "$VERSION" --inside-container

mkdir -p /out/deb /out/rpm
find /out/deb /out/rpm -maxdepth 1 -type f \( -name '*.deb' -o -name '*.rpm' \) -delete
cp "$WORK_DIR/packages/bundle/deb/"*.deb /out/deb/
cp "$WORK_DIR/packages/bundle/rpm/"*.rpm /out/rpm/
