# Shared by the native librime builds. CHINESE_IME_LM_REF is pinned in librime-versions.env.
prepare_ime_lm() {
    local source="$1" rime="$2"
    if [[ "$(git -C "$source" rev-parse --verify HEAD 2>/dev/null || true)" != "$CHINESE_IME_LM_REF" ]]; then
        # Start clean: a restored CI cache can leave a broken checkout that the fetch rejects.
        rm -rf "$source"
        git init -q "$source"
        git -C "$source" remote add origin https://github.com/metasequoiaime/chinese-ime-lm.git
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
