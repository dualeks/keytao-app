fn main() {
    println!("cargo:rustc-check-cfg=cfg(keytao_ios_ime_lm)");
    println!("cargo:rustc-check-cfg=cfg(keytao_ios_octagram)");
    println!("cargo:rerun-if-env-changed=RIME_LIB_DIR");
    if std::env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("ios") {
        if let Some(dir) = std::env::var_os("RIME_LIB_DIR") {
            let dir = std::path::Path::new(&dir);
            let rime = dir.join("librime.a");
            println!("cargo:rerun-if-changed={}", rime.display());
            if rime.is_file() {
                let symbols = std::process::Command::new("xcrun")
                    .args(["nm", "-jU"])
                    .arg(&rime)
                    .output()
                    .expect("Unable to inspect iOS librime");
                assert!(
                    symbols.status.success(),
                    "Unable to inspect {}",
                    rime.display()
                );
                if String::from_utf8_lossy(&symbols.stdout)
                    .lines()
                    .any(|name| name == "__Z28rime_require_module_octagramv")
                {
                    println!("cargo:rustc-cfg=keytao_ios_octagram");
                }
            }
            let marker = dir.join("libchinese_ime_lm_ffi.a");
            println!("cargo:rerun-if-changed={}", marker.display());
            if marker.is_file() {
                println!("cargo:rustc-cfg=keytao_ios_ime_lm");
                println!("cargo:rustc-link-search=native={}", dir.display());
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
