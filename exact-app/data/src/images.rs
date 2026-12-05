//! Real local image / logo / theme background loader for Exact (`data:image/png;base64,...`).
//!
//! Exact's `ExactImages` host decoder accepts `data:` URIs up to 1 MiB (`RasterInput.dataLimit`).
//! We cache encoded URIs by `(path, mtime, max_dim)` and automatically downscale large custom
//! theme backgrounds (which can reach 3–4 MiB on disk) to stay safely under 620 KiB raw PNG
//! (~830 KiB base64) while preserving crisp retina visuals.

use base64::{engine::general_purpose::STANDARD as BASE64, Engine};
use image::ImageFormat;
use std::{
    collections::HashMap,
    fs,
    io::Cursor,
    path::{Path, PathBuf},
    sync::{Mutex, OnceLock},
    time::UNIX_EPOCH,
};

const MAX_RAW_PNG_BYTES: usize = 600_000;
const APP_ICON_PNG: &[u8] = include_bytes!("../../../packaging/icons/128x128@2x.png");

type CacheKey = (PathBuf, u64, u32);

static IMAGE_CACHE: OnceLock<Mutex<HashMap<CacheKey, String>>> = OnceLock::new();
static APP_LOGO_URI: OnceLock<String> = OnceLock::new();

fn cache() -> &'static Mutex<HashMap<CacheKey, String>> {
    IMAGE_CACHE.get_or_init(|| Mutex::new(HashMap::new()))
}

/// Official KeyTao retina app icon (`packaging/icons/128x128@2x.png`).
pub(crate) fn app_logo_uri() -> String {
    APP_LOGO_URI
        .get_or_init(|| encode_png_data_uri(APP_ICON_PNG))
        .clone()
}

fn encode_png_data_uri(bytes: &[u8]) -> String {
    let mut out = String::with_capacity(22 + (bytes.len() * 4) / 3 + 4);
    out.push_str("data:image/png;base64,");
    BASE64.encode_string(bytes, &mut out);
    out
}

fn file_mtime_secs(path: &Path) -> u64 {
    fs::metadata(path)
        .and_then(|m| m.modified())
        .ok()
        .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
        .map(|d| d.as_secs())
        .unwrap_or(0)
}

/// Loads any PNG/ICO/BMP file from disk, optionally downscaling to fit `max_dim`,
/// and guarantees the encoded PNG stays below Exact's 1 MiB `data:` URI limit.
pub(crate) fn file_to_data_uri(path: &Path, max_dim: u32) -> String {
    if !path.is_file() {
        return String::new();
    }
    let mtime = file_mtime_secs(path);
    let key = (path.to_path_buf(), mtime, max_dim);
    if let Some(hit) = cache()
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .get(&key)
        .cloned()
    {
        return hit;
    }

    let uri = load_and_encode(path, max_dim).unwrap_or_default();
    if !uri.is_empty() {
        let mut guard = cache().lock().unwrap_or_else(|e| e.into_inner());
        if guard.len() > 256 {
            guard.clear();
        }
        guard.insert(key, uri.clone());
    }
    uri
}

fn load_and_encode(path: &Path, max_dim: u32) -> Option<String> {
    let bytes = fs::read(path).ok()?;
    let is_png = bytes.starts_with(b"\x89PNG\r\n\x1a\n");

    // Fast path: already a compact PNG and no explicit thumbnail resize required.
    if is_png && max_dim == 0 && bytes.len() <= MAX_RAW_PNG_BYTES {
        return Some(encode_png_data_uri(&bytes));
    }
    // Even with a max_dim hint, very small PNG icons (< 96 KB) can be returned verbatim.
    if is_png && bytes.len() <= 96_000 {
        return Some(encode_png_data_uri(&bytes));
    }

    let img = image::load_from_memory(&bytes).ok()?;
    let mut dim = if max_dim > 0 {
        max_dim
    } else {
        img.width().max(img.height()).min(960)
    };

    for _ in 0..5 {
        let resized = if img.width() > dim || img.height() > dim {
            img.thumbnail(dim, dim)
        } else {
            img.clone()
        };
        let mut buf = Cursor::new(Vec::new());
        resized.write_to(&mut buf, ImageFormat::Png).ok()?;
        let encoded = buf.into_inner();
        if encoded.len() <= MAX_RAW_PNG_BYTES || dim <= 160 {
            return Some(encode_png_data_uri(&encoded));
        }
        dim = (dim * 3) / 4;
    }
    None
}

/// Real active schema logo from `~/Library/keytao/.keytao-logo/<schema>.png`.
pub(crate) fn active_schema_logo_uri(root: &Path) -> String {
    let Some(path) = keytao_app_core::deploy::active_schema_logo_path(root) else {
        return String::new();
    };
    file_to_data_uri(&path, 192)
}

/// Real package logo from `InstalledPackageInfo.logo_path` (with `package_logos` fallback).
pub(crate) fn package_logo_uri(
    core: &keytao_app_core::Core,
    logo_path: Option<&str>,
    scheme_key: &str,
) -> String {
    if let Some(raw) = logo_path {
        let p = Path::new(raw);
        let uri = file_to_data_uri(p, 128);
        if !uri.is_empty() {
            return uri;
        }
    }
    if let Some(p) = keytao_app_core::packages::package_logos::package_logo_path(core, scheme_key) {
        return file_to_data_uri(&p, 128);
    }
    String::new()
}

/// Encodes a scheme logo PNG/ICO file from disk to a compact `data:image/png;base64,...` URI.
pub(crate) fn logo_file_to_data_uri(path: &Path) -> String {
    file_to_data_uri(path, 128)
}

/// Synchronously reads an already-cached remote scheme logo PNG from
/// `{cache_dir}/remote-scheme-logos-v1/{scheme_key}/logo.png` (if present).
pub(crate) fn cached_remote_scheme_logo_uri(
    core: &keytao_app_core::Core,
    scheme_key: &str,
) -> String {
    let trimmed = scheme_key.trim();
    if trimmed.is_empty()
        || trimmed.contains('/')
        || trimmed.contains('\\')
        || trimmed.contains("..")
    {
        return String::new();
    }
    let path = core
        .env()
        .cache_dir
        .join("remote-scheme-logos-v1")
        .join(trimmed)
        .join("logo.png");
    file_to_data_uri(&path, 128)
}

/// Real theme background image resolved from `<root>/theme-backgrounds/<id>.png`.
pub(crate) fn theme_background_uri(root: &Path, bg_id: &str, max_dim: u32) -> String {
    let trimmed = bg_id.trim();
    if trimmed.is_empty()
        || trimmed.contains('/')
        || trimmed.contains('\\')
        || trimmed.contains("..")
    {
        return String::new();
    }
    let path = root.join("theme-backgrounds").join(format!("{trimmed}.png"));
    file_to_data_uri(&path, max_dim)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn cached_remote_logo_reads_png_from_remote_cache_namespace() {
        let dir = std::env::temp_dir().join(format!(
            "keytao-exact-remote-logo-test-{}",
            std::process::id()
        ));
        let _ = fs::remove_dir_all(&dir);
        let logo_dir = dir.join("remote-scheme-logos-v1").join("xmjd");
        fs::create_dir_all(&logo_dir).unwrap();
        let logo_path = logo_dir.join("logo.png");
        fs::write(&logo_path, APP_ICON_PNG).unwrap();

        let uri = file_to_data_uri(&logo_path, 128);
        assert!(
            uri.starts_with("data:image/png;base64,"),
            "expected png data uri, got: {uri}"
        );

        let _ = fs::remove_dir_all(&dir);
    }
}
