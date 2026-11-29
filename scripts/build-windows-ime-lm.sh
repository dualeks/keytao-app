#!/usr/bin/env bash
set -euo pipefail

scripts_dir="$(cd "$(dirname "$0")" && pwd)"
source "$scripts_dir/librime-versions.env"
source "$scripts_dir/prepare-ime-lm.sh"
checkout="$(cygpath -u "$1")"
prepare_ime_lm "$checkout" ""
