#!/usr/bin/env bash
set -euo pipefail

scripts_dir="$(cd "$(dirname "$0")" && pwd)"
source "$scripts_dir/librime-versions.env"
source "$scripts_dir/prepare-ime-lm.sh"
checkout="$(cygpath -u "$1")"
target="$2"
output="$(cygpath -u "$3")"
prepare_ime_lm "$checkout" ""
export RUSTFLAGS="${RUSTFLAGS:+$RUSTFLAGS }-Ctarget-feature=+crt-static"
build_ime_lm_ffi "$checkout" "$target" "$output"
