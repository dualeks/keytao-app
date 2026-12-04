use semver::Version;
use std::path::PathBuf;

#[derive(Clone, Debug)]
pub struct AppEnv {
    pub data_dir: PathBuf,
    pub cache_dir: PathBuf,
    pub resource_dir: PathBuf,
    pub app_version: String,
    pub platform: Platform,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Platform {
    Windows,
    MacOs,
    Linux,
    Android,
    Ios,
}

/// Distinguishes the Flutter desktop/mobile build from the Exact cross-platform build
/// so both tracks can coexist in one GitHub repository without cross-updating.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum AppRuntime {
    #[default]
    Flutter,
    Exact,
}

impl AppRuntime {
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Flutter => "flutter",
            Self::Exact => "exact",
        }
    }

    pub fn from_str_opt(value: &str) -> Option<Self> {
        match value.trim().to_ascii_lowercase().as_str() {
            "flutter" => Some(Self::Flutter),
            "exact" => Some(Self::Exact),
            _ => None,
        }
    }

    /// Release tag prefix:
    /// - Flutter keeps `v<semver>` (compatible with all existing 2.x clients).
    /// - Exact uses `exact-v<semver>` so legacy 2.x Flutter clients never parse Exact releases.
    pub const fn tag_prefix(self) -> &'static str {
        match self {
            Self::Flutter => "v",
            Self::Exact => "exact-v",
        }
    }

    pub const fn asset_prefix(self) -> &'static str {
        match self {
            Self::Flutter => "keytao-app-",
            Self::Exact => "keytao-exact-",
        }
    }

    pub fn parse_tag(self, tag: &str) -> Option<Version> {
        let stripped = match self {
            Self::Flutter => {
                if tag.starts_with("exact-") {
                    return None;
                }
                tag.strip_prefix('v').unwrap_or(tag)
            }
            Self::Exact => tag.strip_prefix("exact-v")?,
        };
        Version::parse(stripped).ok()
    }

    pub fn format_tag(self, version: &Version) -> String {
        format!("{}{version}", self.tag_prefix())
    }
}
