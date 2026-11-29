fn main() {
    println!("cargo:rustc-check-cfg=cfg(keytao_ios_ime_lm)");
    println!("cargo:rerun-if-env-changed=RIME_LIB_DIR");
    if std::env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("ios") {
        if let Some(dir) = std::env::var_os("RIME_LIB_DIR") {
            let marker = std::path::Path::new(&dir).join("libchinese_ime_lm_ffi.a");
            println!("cargo:rerun-if-changed={}", marker.display());
            if marker.is_file() {
                println!("cargo:rustc-cfg=keytao_ios_ime_lm");
                println!(
                    "cargo:rustc-link-search=native={}",
                    std::path::Path::new(&dir).display()
                );
                println!("cargo:rustc-link-lib=static=chinese_ime_lm_ffi");
            }
        }
    }
    println!("cargo:rustc-check-cfg=cfg(keytao_ios_libjd)");
    println!("cargo:rerun-if-env-changed=KEYTAO_IOS_LIBJD_DIR");
    if std::env::var("TARGET").as_deref() != Ok("aarch64-apple-ios") {
        return;
    }
    let Some(directory) = std::env::var_os("KEYTAO_IOS_LIBJD_DIR") else {
        return;
    };
    let directory = std::path::PathBuf::from(directory);
    let archive = directory.join("libjd-engine.a");
    assert!(archive.is_file(), "missing {}", archive.display());
    println!("cargo:rerun-if-changed={}", archive.display());
    println!("cargo:rustc-link-search=native={}", directory.display());
    println!("cargo:rustc-link-lib=static=jd-engine");
    println!("cargo:rustc-cfg=keytao_ios_libjd");
}
