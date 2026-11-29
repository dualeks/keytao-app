# Shared by the native librime builds. CHINESE_IME_LM_REF is pinned in librime-versions.env.
prepare_ime_lm() {
    local source="$1" rime="$2"
    if [[ ! -d "$source/.git" ]]; then
        git init -q "$source"
        git -C "$source" remote add origin https://github.com/metasequoiaime/chinese-ime-lm.git
    fi
    if [[ "$(git -C "$source" rev-parse --verify HEAD 2>/dev/null || true)" != "$CHINESE_IME_LM_REF" ]]; then
        git -C "$source" fetch --depth 1 origin "$CHINESE_IME_LM_REF" >&2
        git -C "$source" checkout --detach "$CHINESE_IME_LM_REF" >&2
    fi
    if [[ -n "$rime" && ! -e "$rime/plugins/ime-lm" ]]; then
        ln -s "$source/integrations/rime" "$rime/plugins/ime-lm"
    fi
}

build_ime_lm_ffi() {
    local source="$1" target="$2" output="$3"
    cargo rustc --release --locked --lib --crate-type staticlib --target "$target" \
        --manifest-path "$source/reference/ffi/Cargo.toml" --target-dir "$output"
}
