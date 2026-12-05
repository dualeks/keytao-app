//! Scheme library, installed packages, bundled/official/recommended catalogs,
//! cloud packages, addons, and grammar/reranker models runtime handlers.

use crate::core_runtime::{
    format_bytes, open_directory_in_os, pick_file_dialog, pick_folder_dialog, save_file_dialog,
    RuntimeState,
};
use crate::images::{
    cached_remote_scheme_logo_uri, logo_file_to_data_uri, package_logo_uri,
};
use crate::shapes::{
    ActionResult, AddonItem, CatalogSchemeItem, CloudPackageItem, GrammarFamilyItem,
    GrammarModelItem, GrammarOverviewModel, GrammarParamItem, LocalImportGroupItem,
    LocalImportInspectionModel, PackageItem, PackageSchemaItem, SchemeLogoItem, UnifiedSchemeItem,
};
use keytao_app_core::grammar_models::{
    self, OCTAGRAM_HANS_ID, OCTAGRAM_HANT_ID, RERANKER_25M_ID, RERANKER_ID, WANXIANG_HANS_ID,
    WANXIANG_HANT_ID,
};
use std::collections::{BTreeMap, HashMap, HashSet};

const T9_SCHEMA_YAML: &str =
    include_str!("../../../flutter_app/assets/keytao_pinyin_t9.schema.yaml");

struct CatalogDef {
    key: &'static str,
    name: &'static str,
    tag: &'static str,
    tag_label: &'static str,
    kind: &'static str,
    description: &'static str,
    repo_url: &'static str,
    bundled_id: &'static str,
}

const CATALOG_DEFS: &[CatalogDef] = &[
    // Official Jiandao schemes
    CatalogDef {
        key: "keytao",
        name: "键道6",
        tag: "jiandao",
        tag_label: "键道",
        kind: "official",
        description: "官方标准键道6音形输入方案（含单字、飞键、语句流与混输子方案）",
        repo_url: "https://github.com/xkinput/KeyTao",
        bundled_id: "",
    },
    CatalogDef {
        key: "xmjd",
        name: "星猫键道 · 顶功",
        tag: "jiandao",
        tag_label: "键道",
        kind: "official",
        description: "星猫键道 6 顶功版，支持声笔简码与高效顶屏节奏",
        repo_url: "https://github.com/hugh7007/xmjd6-rere",
        bundled_id: "",
    },
    CatalogDef {
        key: "xmjd-feiding",
        name: "星猫键道 · 非顶",
        tag: "jiandao",
        tag_label: "键道",
        kind: "official",
        description: "星猫键道 6 非顶功版，保留传统空格上屏习惯",
        repo_url: "https://github.com/hugh7007/xmjd6-rere",
        bundled_id: "",
    },
    CatalogDef {
        key: "txjx",
        name: "天行键",
        tag: "jiandao",
        tag_label: "键道",
        kind: "official",
        description: "天行键音形速录方案，精炼二简三简与低重码词库",
        repo_url: "https://github.com/wzxmer/rime-txjx",
        bundled_id: "",
    },
    CatalogDef {
        key: "keydo",
        name: "键道 · 我流",
        tag: "jiandao",
        tag_label: "键道",
        kind: "official",
        description: "键道·我流社区进阶方案（Nightly 持续更新）",
        repo_url: "https://github.com/pingshunhuangalex/rime-keydo",
        bundled_id: "",
    },
    CatalogDef {
        key: "snow_jiandao",
        name: "冰雪键道",
        tag: "jiandao",
        tag_label: "键道",
        kind: "official",
        description: "冰雪拼音生态下的键道风格方案包",
        repo_url: "https://github.com/rimeinn/rime-snow-pinyin",
        bundled_id: "",
    },
    // Recommended Git schemes
    CatalogDef {
        key: "local-rime-wubi86",
        name: "五笔 86",
        tag: "wubi",
        tag_label: "五笔",
        kind: "recommended",
        description: "Rime 官方 86 版五笔字型方案（含反查支持）",
        repo_url: "https://github.com/rime/rime-wubi",
        bundled_id: "",
    },
    CatalogDef {
        key: "local-rime-wubi98",
        name: "五笔 98",
        tag: "wubi",
        tag_label: "五笔",
        kind: "recommended",
        description: "98 版五笔字型方案，字根更规整",
        repo_url: "https://github.com/lotem/rime-wubi98",
        bundled_id: "",
    },
    CatalogDef {
        key: "local-rime-wubi06",
        name: "新世纪五笔",
        tag: "wubi",
        tag_label: "五笔",
        kind: "recommended",
        description: "新世纪五笔规范字根方案（通用规范汉字表）",
        repo_url: "https://github.com/CNMan/rime-data",
        bundled_id: "",
    },
    CatalogDef {
        key: "local-rime-flypy",
        name: "小鹤双拼",
        tag: "flypy",
        tag_label: "小鹤",
        kind: "recommended",
        description: "Rime 官方小鹤双拼方案，轻松上手双拼节奏",
        repo_url: "https://github.com/rime/rime-double-pinyin",
        bundled_id: "",
    },
    // Bundled Rime schemes
    CatalogDef {
        key: "local-bundled-luna-pinyin",
        name: "朙月拼音",
        tag: "builtin",
        tag_label: "内置",
        kind: "bundled",
        description: "随安装包内置的 Rime 朙月拼音标准方案，离线即装即用",
        repo_url: "",
        bundled_id: "luna_pinyin",
    },
    CatalogDef {
        key: "local-bundled-luna-pinyin-simp",
        name: "朙月拼音 · 简化字",
        tag: "builtin",
        tag_label: "内置",
        kind: "bundled",
        description: "内置朙月拼音简体输出方案，无需联网下载",
        repo_url: "",
        bundled_id: "luna_pinyin_simp",
    },
    CatalogDef {
        key: "local-bundled-keytao-pinyin-t9",
        name: "九键拼音",
        tag: "builtin",
        tag_label: "内置",
        kind: "bundled",
        description: "专为九宫格 T9 键盘优化的内置拼音方案",
        repo_url: "",
        bundled_id: "keytao_pinyin_t9",
    },
    CatalogDef {
        key: "local-bundled-luna-quanpin",
        name: "全拼",
        tag: "builtin",
        tag_label: "内置",
        kind: "bundled",
        description: "Rime 内置标准全拼输入方案",
        repo_url: "",
        bundled_id: "luna_quanpin",
    },
    CatalogDef {
        key: "local-bundled-luna-pinyin-fluency",
        name: "朙月拼音 · 语句流",
        tag: "builtin",
        tag_label: "内置",
        kind: "bundled",
        description: "内置朙月拼音连续整句语句流模式",
        repo_url: "",
        bundled_id: "luna_pinyin_fluency",
    },
    CatalogDef {
        key: "local-bundled-luna-pinyin-tw",
        name: "朙月拼音 · 台湾正体",
        tag: "builtin",
        tag_label: "内置",
        kind: "bundled",
        description: "内置朙月拼音台湾正体词库方案",
        repo_url: "",
        bundled_id: "luna_pinyin_tw",
    },
    CatalogDef {
        key: "local-bundled-stroke",
        name: "五笔画",
        tag: "builtin",
        tag_label: "内置",
        kind: "bundled",
        description: "内置横竖撇捺折五笔画输入方案",
        repo_url: "",
        bundled_id: "stroke",
    },
];

pub(crate) fn scheme_display_name(key: &str) -> String {
    let norm = key.strip_prefix("builtin/").unwrap_or(key);
    match norm {
        "keytao" => "键道6",
        "xmjd" => "星猫键道 · 顶功",
        "xmjd-feiding" => "星猫键道 · 非顶",
        "txjx" => "天行键",
        "keydo" => "键道 · 我流",
        "snow_jiandao" => "冰雪键道",
        "easy_en" => "Easy English",
        "wanxiang" => "万象拼音",
        "rime_ice" => "雾凇拼音",
        "rime_mint" => "薄荷拼音",
        "rime_frost" => "白霜拼音",
        "triple_pinyin_lssp" => "李氏三拼",
        _ => CATALOG_DEFS
            .iter()
            .find(|c| c.key == norm)
            .map(|c| c.name)
            .unwrap_or(norm),
    }
    .to_string()
}

pub(crate) fn scheme_repo_url(key: &str) -> String {
    let norm = key.strip_prefix("builtin/").unwrap_or(key);
    match norm {
        "keytao" => "https://github.com/xkinput/KeyTao",
        "xmjd" | "xmjd-feiding" => "https://github.com/hugh7007/xmjd6-rere",
        "txjx" => "https://github.com/wzxmer/rime-txjx",
        "keydo" => "https://github.com/pingshunhuangalex/rime-keydo",
        "snow_jiandao" => "https://github.com/rimeinn/rime-snow-pinyin",
        "easy_en" => "https://github.com/BlindingDark/rime-easy-en",
        "wanxiang" => "https://github.com/amzxyz/rime-wanxiang",
        "rime_ice" => "https://github.com/iDvel/rime-ice",
        "rime_mint" => "https://github.com/Mintimate/oh-my-rime",
        "rime_frost" => "https://github.com/gaboolic/rime-frost",
        "triple_pinyin_lssp" => "https://github.com/arsenali/rime-triple-pinyin-lssp",
        _ => CATALOG_DEFS
            .iter()
            .find(|c| c.key == norm)
            .map(|c| c.repo_url)
            .unwrap_or(""),
    }
    .to_string()
}

pub(crate) fn load_packages(state: &RuntimeState) -> Vec<PackageItem> {
    let root = &state.host.root;
    let mut packages =
        keytao_app_core::packages::list_installed_packages(&state.core).unwrap_or_default();
    if !keytao_core::RuntimeDirs::needs_migration(root) {
        let active_key = keytao_core::RuntimeDirs::active_package_key(root);
        for pkg in &mut packages {
            pkg.active = active_key.as_deref() == Some(pkg.scheme_key.as_str());
            if keytao_app_core::libjd::imported_package_ready(&state.core, &pkg.scheme_key) {
                pkg.engine = keytao_core::engine_choice::PackageEngine::LibjdEngine
                    .as_str()
                    .into();
            }
        }
    }
    let updates = state
        .scheme_updates
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .clone();
    let dismissed = state.core.state().dismissed_scheme_updates;

    packages
        .into_iter()
        .map(|p| {
            let (cache_label, ime_jd_cache_label) =
                keytao_app_core::package_cache::cache_sizes(&state.core, root, &p.scheme_key)
                    .ok()
                    .map(|sz| {
                        (
                            (sz.build_bytes > 0)
                                .then(|| format_bytes(sz.build_bytes))
                                .unwrap_or_default(),
                            (sz.ime_jd_bytes > 0)
                                .then(|| format_bytes(sz.ime_jd_bytes))
                                .unwrap_or_default(),
                        )
                    })
                    .unwrap_or_default();
            let logo_uri = package_logo_uri(&state.core, p.logo_path.as_deref(), &p.scheme_key);
            let upd = updates.get(&p.scheme_key);
            let latest_version = upd.map(|u| u.1.clone()).unwrap_or_default();
            let norm_key = p.scheme_key.strip_prefix("builtin/").unwrap_or(&p.scheme_key);
            let is_dismissed = !latest_version.is_empty()
                && (dismissed.get(&p.scheme_key).is_some_and(|v| v == &latest_version)
                    || dismissed.get(norm_key).is_some_and(|v| v == &latest_version));
            let has_update = upd.is_some_and(|u| u.0) && !is_dismissed;
            let repo_url = p
                .git
                .as_ref()
                .map(|g| g.repo_url.clone())
                .filter(|s| !s.is_empty())
                .unwrap_or_else(|| scheme_repo_url(&p.scheme_key));
            let is_local = p.scheme_key.starts_with("local-");
            let is_builtin = p.scheme_key.starts_with("builtin/")
                || p.scheme_key.starts_with("local-bundled-");

            PackageItem {
                name: p
                    .display_name
                    .filter(|s| !s.trim().is_empty())
                    .unwrap_or_else(|| scheme_display_name(&p.scheme_key)),
                key: p.scheme_key,
                version: p
                    .version
                    .map(|v| v.trim_start_matches('v').to_string())
                    .unwrap_or_default(),
                logo_uri,
                active: p.active,
                engine: p.engine,
                source: p.source,
                supports_user_words: p.supports_user_words,
                cache_size_label: cache_label,
                ime_jd_cache_label,
                has_update,
                latest_version,
                is_builtin,
                is_local,
                repo_url,
            }
        })
        .collect()
}

pub(crate) fn load_catalog(state: &RuntimeState) -> Vec<CatalogSchemeItem> {
    let installed = load_packages(state);
    let installed_keys: HashSet<String> = installed
        .iter()
        .map(|p| p.key.strip_prefix("builtin/").unwrap_or(&p.key).to_string())
        .collect();
    let active_key = installed
        .iter()
        .find(|p| p.active)
        .map(|p| p.key.strip_prefix("builtin/").unwrap_or(&p.key).to_string())
        .unwrap_or_default();

    let shared_dir = keytao_app_core::deploy::deploy_shared_data_dir(&state.core, &state.host.root);

    CATALOG_DEFS
        .iter()
        .filter(|def| {
            if def.kind != "bundled" {
                return true;
            }
            if def.bundled_id == "keytao_pinyin_t9" {
                shared_dir.join("luna_pinyin.dict.yaml").is_file()
            } else {
                shared_dir
                    .join(format!("{}.schema.yaml", def.bundled_id))
                    .is_file()
            }
        })
        .map(|def| CatalogSchemeItem {
            key: def.key.into(),
            name: def.name.into(),
            tag: def.tag.into(),
            tag_label: def.tag_label.into(),
            kind: def.kind.into(),
            description: def.description.into(),
            repo_url: def.repo_url.into(),
            bundled_id: def.bundled_id.into(),
            installed: installed_keys.contains(def.key),
            active: active_key == def.key,
        })
        .collect()
}

pub(crate) fn load_package_schemas(state: &RuntimeState, scheme_key: &str) -> Vec<PackageSchemaItem> {
    if scheme_key.trim().is_empty() {
        return Vec::new();
    }
    let root = &state.host.root;
    let Ok(list) =
        keytao_app_core::dictionary_editor::package_schemas(&state.core, root, scheme_key)
    else {
        return Vec::new();
    };
    list.into_iter()
        .map(|s| {
            let translators = keytao_app_core::package_schemas::compiled_model_translators(
                root, scheme_key, &s.id,
            )
            .map(|v| v.join(", "))
            .unwrap_or_default();
            PackageSchemaItem {
                id: s.id,
                name: s.name,
                selected: s.selected,
                translators,
            }
        })
        .collect()
}

pub(crate) async fn load_cloud_packages(state: &RuntimeState) -> Vec<CloudPackageItem> {
    if state.core.state().auth_token.is_none() {
        return Vec::new();
    }
    let Ok(list) = keytao_app_core::cloud_packages::list(&state.core).await else {
        return Vec::new();
    };
    list.into_iter()
        .map(|p| CloudPackageItem {
            id: p.id,
            scheme_key: p.scheme_key,
            display_name: p.name,
            version: p.version.unwrap_or_default(),
            size_label: format_bytes(if p.total_size > 0 { p.total_size } else { p.size }),
            updated_at: p.create_at,
        })
        .collect()
}

pub(crate) fn load_addons(state: &RuntimeState) -> Vec<AddonItem> {
    let root = &state.host.root;
    let cached_latest = state
        .addon_latest
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .clone();
    let mut out = Vec::new();

    if let Ok(st) = keytao_app_core::addon::addon_schema_status(
        &state.core,
        || Ok(root.clone()),
        "easy_en".into(),
    ) {
        out.push(addon_from_json(
            "easy_en",
            "Easy English",
            "英文单词联想与拼写辅助（搭配英文方案模式）",
            &st,
            cached_latest.get("easy_en").cloned(),
        ));
    }
    if let Ok(st) = keytao_app_core::wanxiang::wanxiang_status(&state.core, root) {
        out.push(addon_from_json(
            "wanxiang",
            "万象拼音",
            "全拼/双拼/12种辅助码大词库方案",
            &st,
            cached_latest.get("wanxiang").cloned(),
        ));
    }
    if let Ok(st) = keytao_app_core::rime_ice::rime_ice_status(&state.core, root) {
        out.push(addon_from_json(
            "rime_ice",
            "雾凇拼音",
            "长期维护的简体全拼与双拼现代词库",
            &st,
            cached_latest.get("rime_ice").cloned(),
        ));
    }
    if let Ok(st) = keytao_app_core::rime_mint::rime_mint_status(&state.core, root) {
        out.push(addon_from_json(
            "rime_mint",
            "薄荷拼音",
            "轻量现代 Oh-My-Rime 拼音方案",
            &st,
            cached_latest.get("rime_mint").cloned(),
        ));
    }
    if let Ok(st) = keytao_app_core::rime_frost::rime_frost_status(&state.core, root) {
        out.push(addon_from_json(
            "rime_frost",
            "白霜拼音",
            "精简高频词库与整句优化方案",
            &st,
            cached_latest.get("rime_frost").cloned(),
        ));
    }
    if let Ok(st) = keytao_app_core::rime_lssp::rime_lssp_status(&state.core, root) {
        out.push(addon_from_json(
            "triple_pinyin_lssp",
            "李氏三拼",
            "三拼扩展方案（配 3×5 / 4×4 专用键盘）",
            &st,
            cached_latest.get("triple_pinyin_lssp").cloned(),
        ));
    }
    out
}

fn resolve_scheme_logo_uri(
    core: &keytao_app_core::Core,
    pkg: Option<&PackageItem>,
    scheme_key: &str,
) -> String {
    if let Some(uri) = pkg.map(|p| p.logo_uri.as_str()).filter(|s| !s.is_empty()) {
        return uri.to_string();
    }
    cached_remote_scheme_logo_uri(core, scheme_key)
}

const REMOTE_LOGO_FAILURE_COOLDOWN: std::time::Duration = std::time::Duration::from_secs(5 * 60);

pub(crate) async fn load_remote_scheme_logos(state: &RuntimeState) -> Vec<SchemeLogoItem> {
    let installed_pkgs = load_packages(state);
    let mut installed_by_key: HashMap<String, PackageItem> = HashMap::new();
    for pkg in installed_pkgs {
        let norm = pkg
            .key
            .strip_prefix("builtin/")
            .unwrap_or(&pkg.key)
            .to_string();
        installed_by_key.insert(norm, pkg);
    }

    let mut targets: Vec<(String, String)> = Vec::new();
    let mut seen: HashSet<String> = HashSet::new();
    let mut push_target = |key: &str, repo_url: String| {
        let norm = key.strip_prefix("builtin/").unwrap_or(key).trim();
        if norm.is_empty() || repo_url.trim().is_empty() || !seen.insert(norm.to_string()) {
            return;
        }
        // Skip schemes that already have a verified local package logo.
        if installed_by_key
            .get(norm)
            .is_some_and(|p| !p.logo_uri.is_empty())
        {
            return;
        }
        targets.push((norm.to_string(), repo_url));
    };

    for key in [
        "keytao",
        "xmjd",
        "txjx",
        "keydo",
        "snow_jiandao",
        "easy_en",
        "wanxiang",
        "rime_ice",
        "rime_mint",
        "rime_frost",
        "triple_pinyin_lssp",
    ] {
        push_target(key, scheme_repo_url(key));
    }
    for def in CATALOG_DEFS {
        if def.key != "xmjd-feiding" && !def.repo_url.is_empty() {
            push_target(def.key, def.repo_url.to_string());
        }
    }
    for (norm_key, pkg) in &installed_by_key {
        if pkg.logo_uri.is_empty() && !pkg.repo_url.is_empty() {
            push_target(norm_key, pkg.repo_url.clone());
        }
    }

    let now = std::time::Instant::now();
    let cooldowns = state
        .remote_logo_failed_at
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .clone();

    let mut out: Vec<SchemeLogoItem> = Vec::new();
    let semaphore = std::sync::Arc::new(tokio::sync::Semaphore::new(6));
    let mut set = tokio::task::JoinSet::new();

    for (key, repo_url) in targets {
        if cooldowns
            .get(&key)
            .is_some_and(|failed_at| now.saturating_duration_since(*failed_at) < REMOTE_LOGO_FAILURE_COOLDOWN)
        {
            let cached = cached_remote_scheme_logo_uri(&state.core, &key);
            if !cached.is_empty() {
                out.push(SchemeLogoItem {
                    key,
                    logo_uri: cached,
                });
            }
            continue;
        }

        let core = state.core.clone();
        let sem = semaphore.clone();
        set.spawn(async move {
            let _permit = sem.acquire_owned().await.ok();
            let fetched = tokio::time::timeout(
                std::time::Duration::from_secs(12),
                keytao_app_core::packages::package_logos::remote_scheme_logo(
                    &core,
                    &key,
                    &repo_url,
                    None,
                ),
            )
            .await;
            match fetched {
                Ok(Ok(Some(path))) => {
                    let uri = logo_file_to_data_uri(std::path::Path::new(&path));
                    (key, true, uri)
                }
                Ok(Ok(None)) => (key, true, String::new()),
                Ok(Err(_)) | Err(_) => {
                    let fallback = cached_remote_scheme_logo_uri(&core, &key);
                    (key, false, fallback)
                }
            }
        });
    }

    let mut succeeded_keys: Vec<String> = Vec::new();
    let mut failed_keys: Vec<String> = Vec::new();
    while let Some(joined) = set.join_next().await {
        if let Ok((key, ok, uri)) = joined {
            if ok {
                succeeded_keys.push(key.clone());
            } else {
                failed_keys.push(key.clone());
            }
            if !uri.is_empty() {
                out.push(SchemeLogoItem { key, logo_uri: uri });
            }
        }
    }

    if !succeeded_keys.is_empty() || !failed_keys.is_empty() {
        let mut guard = state
            .remote_logo_failed_at
            .lock()
            .unwrap_or_else(|e| e.into_inner());
        let done_at = std::time::Instant::now();
        for k in succeeded_keys {
            guard.remove(&k);
        }
        for k in failed_keys {
            guard.insert(k, done_at);
        }
    }

    out.sort_by(|a, b| a.key.cmp(&b.key));
    out
}

pub(crate) async fn load_unified_schemes(state: &RuntimeState) -> Vec<UnifiedSchemeItem> {
    let installed_pkgs = load_packages(state);
    let addons = load_addons(state);
    let cloud_pkgs = load_cloud_packages(state).await;
    let catalog = load_catalog(state);

    let mut installed_by_key: HashMap<String, PackageItem> = HashMap::new();
    for pkg in installed_pkgs {
        let norm = pkg.key.strip_prefix("builtin/").unwrap_or(&pkg.key).to_string();
        installed_by_key.insert(norm, pkg);
    }

    let mut cloud_by_scheme: HashMap<String, CloudPackageItem> = HashMap::new();
    for cp in &cloud_pkgs {
        cloud_by_scheme
            .entry(cp.scheme_key.clone())
            .or_insert_with(|| cp.clone());
    }

    let mut items: Vec<UnifiedSchemeItem> = Vec::new();
    let mut consumed_keys: HashSet<String> = HashSet::new();
    let app_state = state.core.state();
    let synced_schemes = app_state.synced_schemes;
    let dismissed_updates = app_state.dismissed_scheme_updates;
    let is_synced = |k: &str| {
        let norm = k.strip_prefix("builtin/").unwrap_or(k);
        synced_schemes.contains(k) || synced_schemes.contains(norm)
    };

    // 1. Official & merged StarCat (xmjd + xmjd-feiding merged into 1 variant card)
    let official_order = [
        ("keytao", "键道6", "jiandao", "键道", true, "官方标准键道6音形输入方案（含单字、飞键、语句流与混输子方案）"),
        ("xmjd-group", "星猫键道", "jiandao", "键道", true, "星猫键道 6（支持顶功 / 非顶功双变体自由切换）"),
        ("txjx", "天行键", "jiandao", "键道", false, "天行键音形速录方案，精炼二简三简与低重码词库"),
        ("keydo", "键道 · 我流", "jiandao", "键道", false, "键道·我流社区进阶方案（Nightly 持续更新）"),
        ("snow_jiandao", "冰雪键道", "jiandao", "键道", false, "冰雪拼音生态下的键道风格方案包"),
    ];

    for (key, name, tag, tag_label, recommended, desc) in official_order {
        if key == "xmjd-group" {
            let p_ding = installed_by_key.get("xmjd");
            let p_fei = installed_by_key.get("xmjd-feiding");
            consumed_keys.insert("xmjd".into());
            consumed_keys.insert("xmjd-feiding".into());
            let chosen = match (p_ding, p_fei) {
                (Some(d), Some(f)) => {
                    if f.active && !d.active {
                        Some(("xmjd-feiding", f))
                    } else {
                        Some(("xmjd", d))
                    }
                }
                (Some(d), None) => Some(("xmjd", d)),
                (None, Some(f)) => Some(("xmjd-feiding", f)),
                (None, None) => None,
            };
            let action_key = chosen.map(|(k, _)| k).unwrap_or("xmjd");
            let pkg = chosen.map(|(_, p)| p);
            let cloud = cloud_by_scheme.get(action_key);
            items.push(UnifiedSchemeItem {
                key: "xmjd-group".into(),
                action_key: action_key.into(),
                name: name.into(),
                description: desc.into(),
                tag: tag.into(),
                tag_label: tag_label.into(),
                kind: "official".into(),
                installed: pkg.is_some(),
                active: pkg.is_some_and(|p| p.active),
                deployed: pkg.is_some(),
                in_cloud: cloud.is_some(),
                cloud_id: cloud.map(|c| c.id.clone()).unwrap_or_default(),
                cloud_size_label: cloud.map(|c| c.size_label.clone()).unwrap_or_default(),
                version: pkg.map(|p| p.version.clone()).unwrap_or_default(),
                latest_version: pkg.map(|p| p.latest_version.clone()).unwrap_or_default(),
                has_update: pkg.is_some_and(|p| p.has_update),
                engine: pkg.map(|p| p.engine.clone()).unwrap_or_else(|| "rime".into()),
                logo_uri: resolve_scheme_logo_uri(&state.core, pkg, action_key),
                cache_size_label: pkg.map(|p| p.cache_size_label.clone()).unwrap_or_default(),
                ime_jd_cache_label: pkg.map(|p| p.ime_jd_cache_label.clone()).unwrap_or_default(),
                repo_url: scheme_repo_url("xmjd"),
                bundled_id: String::new(),
                variant: action_key.into(),
                has_variants: true,
                can_configure_schemas: pkg.is_some(),
                can_upload_cloud: pkg.is_some(),
                can_delete: pkg.is_some_and(|p| !p.active),
                supports_user_words: pkg.is_some_and(|p| p.supports_user_words),
                recommended,
                sync_enabled: is_synced(action_key),
            });
            continue;
        }
        consumed_keys.insert(key.into());
        let pkg = installed_by_key.get(key);
        let cloud = cloud_by_scheme.get(key);
        items.push(UnifiedSchemeItem {
            key: key.into(),
            action_key: pkg.map(|p| p.key.clone()).unwrap_or_else(|| key.into()),
            name: pkg.map(|p| p.name.clone()).unwrap_or_else(|| name.into()),
            description: desc.into(),
            tag: tag.into(),
            tag_label: tag_label.into(),
            kind: "official".into(),
            installed: pkg.is_some(),
            active: pkg.is_some_and(|p| p.active),
            deployed: pkg.is_some(),
            in_cloud: cloud.is_some(),
            cloud_id: cloud.map(|c| c.id.clone()).unwrap_or_default(),
            cloud_size_label: cloud.map(|c| c.size_label.clone()).unwrap_or_default(),
            version: pkg.map(|p| p.version.clone()).unwrap_or_default(),
            latest_version: pkg.map(|p| p.latest_version.clone()).unwrap_or_default(),
            has_update: pkg.is_some_and(|p| p.has_update),
            engine: pkg.map(|p| p.engine.clone()).unwrap_or_else(|| "rime".into()),
            logo_uri: resolve_scheme_logo_uri(&state.core, pkg, key),
            cache_size_label: pkg.map(|p| p.cache_size_label.clone()).unwrap_or_default(),
            ime_jd_cache_label: pkg.map(|p| p.ime_jd_cache_label.clone()).unwrap_or_default(),
            repo_url: scheme_repo_url(key),
            bundled_id: String::new(),
            variant: String::new(),
            has_variants: false,
            can_configure_schemas: pkg.is_some(),
            can_upload_cloud: pkg.is_some(),
            can_delete: pkg.is_some_and(|p| !p.active),
            supports_user_words: pkg.is_some_and(|p| p.supports_user_words),
            recommended,
            sync_enabled: is_synced(key),
        });
    }

    // 2. All 6 Rime addon schemes merged straight into unified Scheme Library
    for addon in addons {
        consumed_keys.insert(addon.id.clone());
        let pkg = installed_by_key.get(&addon.id);
        let cloud = cloud_by_scheme.get(&addon.id);
        let (tag, tag_label, recommended) = match addon.id.as_str() {
            "easy_en" => ("english", "英文", true),
            "wanxiang" => ("pinyin", "拼音", true),
            "rime_ice" => ("pinyin", "拼音", true),
            "rime_mint" | "rime_frost" | "triple_pinyin_lssp" => ("pinyin", "拼音", false),
            _ => ("pinyin", "拼音", false),
        };
        let is_installed = addon.installed || pkg.is_some();
        let is_active = pkg.is_some_and(|p| p.active);
        items.push(UnifiedSchemeItem {
            key: addon.id.clone(),
            action_key: pkg.map(|p| p.key.clone()).unwrap_or_else(|| addon.id.clone()),
            name: addon.name,
            description: addon.description,
            tag: tag.into(),
            tag_label: tag_label.into(),
            kind: "addon".into(),
            installed: is_installed,
            active: is_active,
            deployed: addon.deployed,
            in_cloud: cloud.is_some(),
            cloud_id: cloud.map(|c| c.id.clone()).unwrap_or_default(),
            cloud_size_label: cloud.map(|c| c.size_label.clone()).unwrap_or_default(),
            version: if !addon.version.is_empty() {
                addon.version.trim_start_matches('v').to_string()
            } else {
                pkg.map(|p| p.version.clone()).unwrap_or_default()
            },
            latest_version: addon.latest_version.clone(),
            has_update: addon.has_update
                && !dismissed_updates
                    .get(&addon.id)
                    .is_some_and(|v| v == &addon.latest_version),
            engine: pkg.map(|p| p.engine.clone()).unwrap_or_else(|| "rime".into()),
            logo_uri: resolve_scheme_logo_uri(&state.core, pkg, &addon.id),
            cache_size_label: pkg.map(|p| p.cache_size_label.clone()).unwrap_or_default(),
            ime_jd_cache_label: pkg.map(|p| p.ime_jd_cache_label.clone()).unwrap_or_default(),
            repo_url: addon.repo_url,
            bundled_id: String::new(),
            variant: if addon.id == "wanxiang" {
                if addon.variant.is_empty() {
                    "base".into()
                } else {
                    addon.variant
                }
            } else {
                addon.variant
            },
            has_variants: addon.id == "wanxiang",
            can_configure_schemas: is_installed && addon.id != "easy_en",
            can_upload_cloud: is_installed && pkg.is_some(),
            can_delete: is_installed && !is_active,
            supports_user_words: pkg.is_some_and(|p| p.supports_user_words),
            recommended,
            sync_enabled: is_synced(&addon.id),
        });
    }

    // 3. Recommended Git + Bundled offline schemes
    for cat in catalog {
        if cat.kind == "official" || consumed_keys.contains(&cat.key) {
            continue;
        }
        consumed_keys.insert(cat.key.clone());
        let pkg = installed_by_key.get(&cat.key);
        let cloud = cloud_by_scheme.get(&cat.key);
        let is_installed = cat.installed || pkg.is_some();
        let is_active = cat.active || pkg.is_some_and(|p| p.active);
        items.push(UnifiedSchemeItem {
            key: cat.key.clone(),
            action_key: pkg.map(|p| p.key.clone()).unwrap_or_else(|| cat.key.clone()),
            name: pkg.map(|p| p.name.clone()).unwrap_or(cat.name),
            description: cat.description,
            tag: cat.tag,
            tag_label: cat.tag_label,
            kind: cat.kind.clone(),
            installed: is_installed,
            active: is_active,
            deployed: is_installed,
            in_cloud: cloud.is_some(),
            cloud_id: cloud.map(|c| c.id.clone()).unwrap_or_default(),
            cloud_size_label: cloud.map(|c| c.size_label.clone()).unwrap_or_default(),
            version: pkg.map(|p| p.version.clone()).unwrap_or_default(),
            latest_version: pkg.map(|p| p.latest_version.clone()).unwrap_or_default(),
            has_update: pkg.is_some_and(|p| p.has_update),
            engine: pkg.map(|p| p.engine.clone()).unwrap_or_else(|| "rime".into()),
            logo_uri: resolve_scheme_logo_uri(&state.core, pkg, &cat.key),
            cache_size_label: pkg.map(|p| p.cache_size_label.clone()).unwrap_or_default(),
            ime_jd_cache_label: pkg.map(|p| p.ime_jd_cache_label.clone()).unwrap_or_default(),
            repo_url: cat.repo_url,
            bundled_id: cat.bundled_id,
            variant: String::new(),
            has_variants: false,
            can_configure_schemas: is_installed,
            can_upload_cloud: is_installed,
            can_delete: is_installed && !is_active,
            supports_user_words: pkg.is_some_and(|p| p.supports_user_words),
            recommended: cat.kind == "recommended",
            sync_enabled: is_synced(&cat.key),
        });
    }

    // 4. Any remaining user-imported local / Git / custom installed packages
    for (norm_key, pkg) in &installed_by_key {
        if consumed_keys.contains(norm_key) {
            continue;
        }
        consumed_keys.insert(norm_key.clone());
        let cloud = cloud_by_scheme.get(&pkg.key).or_else(|| cloud_by_scheme.get(norm_key));
        items.push(UnifiedSchemeItem {
            key: pkg.key.clone(),
            action_key: pkg.key.clone(),
            name: pkg.name.clone(),
            description: if pkg.repo_url.is_empty() {
                "本地导入或自定义 Rime 输入方案".into()
            } else {
                format!("Git 仓库方案：{}", pkg.repo_url)
            },
            tag: "mine".into(),
            tag_label: "我的".into(),
            kind: "local".into(),
            installed: true,
            active: pkg.active,
            deployed: true,
            in_cloud: cloud.is_some(),
            cloud_id: cloud.map(|c| c.id.clone()).unwrap_or_default(),
            cloud_size_label: cloud.map(|c| c.size_label.clone()).unwrap_or_default(),
            version: pkg.version.clone(),
            latest_version: pkg.latest_version.clone(),
            has_update: pkg.has_update,
            engine: pkg.engine.clone(),
            logo_uri: pkg.logo_uri.clone(),
            cache_size_label: pkg.cache_size_label.clone(),
            ime_jd_cache_label: pkg.ime_jd_cache_label.clone(),
            repo_url: pkg.repo_url.clone(),
            bundled_id: String::new(),
            variant: String::new(),
            has_variants: false,
            can_configure_schemas: true,
            can_upload_cloud: true,
            can_delete: !pkg.active,
            supports_user_words: pkg.supports_user_words,
            recommended: false,
            sync_enabled: is_synced(&pkg.key),
        });
    }

    // 5. Cloud-only backed-up packages not currently installed on this machine
    for cp in cloud_pkgs {
        let norm = cp.scheme_key.strip_prefix("builtin/").unwrap_or(&cp.scheme_key);
        if consumed_keys.contains(norm) {
            continue;
        }
        consumed_keys.insert(norm.to_string());
        items.push(UnifiedSchemeItem {
            key: format!("cloud:{}", cp.id),
            action_key: cp.scheme_key.clone(),
            name: if cp.display_name.trim().is_empty() {
                scheme_display_name(&cp.scheme_key)
            } else {
                cp.display_name
            },
            description: format!("云端账号方案备份（更新于 {}）", cp.updated_at),
            tag: "mine".into(),
            tag_label: "云端".into(),
            kind: "cloud".into(),
            installed: false,
            active: false,
            deployed: false,
            in_cloud: true,
            cloud_id: cp.id,
            cloud_size_label: cp.size_label,
            version: cp.version,
            latest_version: String::new(),
            has_update: false,
            engine: "rime".into(),
            logo_uri: cached_remote_scheme_logo_uri(&state.core, norm),
            cache_size_label: String::new(),
            ime_jd_cache_label: String::new(),
            repo_url: String::new(),
            bundled_id: String::new(),
            variant: String::new(),
            has_variants: false,
            can_configure_schemas: false,
            can_upload_cloud: false,
            can_delete: false,
            supports_user_words: false,
            recommended: false,
            sync_enabled: false,
        });
    }

    // Deterministic sort matching Flutter: Active -> Installed -> Cloud-only -> Recommended -> Official -> Bundled
    items.sort_by_key(|it| {
        let rank = if it.active {
            0
        } else if it.installed {
            1
        } else if it.in_cloud {
            2
        } else if it.recommended {
            3
        } else if it.kind == "official" || it.kind == "addon" {
            4
        } else {
            5
        };
        (rank, it.name.clone())
    });

    items
}

fn addon_from_json(
    id: &str,
    name: &str,
    description: &str,
    value: &impl serde::Serialize,
    latest_cached: Option<String>,
) -> AddonItem {
    let json = serde_json::to_value(value).unwrap_or_default();
    let version = json
        .get("version")
        .and_then(|v| v.as_str())
        .unwrap_or_default()
        .to_string();
    let latest_version = latest_cached
        .or_else(|| {
            json.get("latest_version")
                .and_then(|v| v.as_str())
                .map(String::from)
        })
        .unwrap_or_default();
    let has_update = !version.is_empty()
        && !latest_version.is_empty()
        && version.trim_start_matches('v') != latest_version.trim_start_matches('v');
    AddonItem {
        id: id.into(),
        name: name.into(),
        description: description.into(),
        installed: json
            .get("installed")
            .and_then(|v| v.as_bool())
            .unwrap_or(false),
        deployed: json
            .get("deployed")
            .and_then(|v| v.as_bool())
            .unwrap_or(false),
        version,
        latest_version,
        has_update,
        variant: json
            .get("variant")
            .and_then(|v| v.as_str())
            .unwrap_or_default()
            .into(),
        repo_url: scheme_repo_url(id),
    }
}

pub(crate) fn load_grammar_overview(
    state: &RuntimeState,
    target_package: &str,
    target_schema: &str,
    param_model_id: &str,
) -> GrammarOverviewModel {
    let root = &state.host.root;
    let Ok(overview) = grammar_models::status(&state.core, root) else {
        return GrammarOverviewModel::default();
    };

    let current_active_pkg = keytao_core::RuntimeDirs::active_package_key(root)
        .or_else(|| state.core.state().active_scheme.clone())
        .unwrap_or_default();

    let active_pkg = if target_package.trim().is_empty() {
        current_active_pkg.clone()
    } else {
        target_package.trim().to_string()
    };

    let target_schemas = load_package_schemas(state, &active_pkg);
    let active_schema = if !target_schema.trim().is_empty()
        && (target_schemas.is_empty() || target_schemas.iter().any(|s| s.id == target_schema.trim()))
    {
        target_schema.trim().to_string()
    } else if active_pkg == current_active_pkg {
        let cur = keytao_core::current_schema_id_from_dir(root).unwrap_or_default();
        if !cur.is_empty() && (target_schemas.is_empty() || target_schemas.iter().any(|s| s.id == cur)) {
            cur
        } else {
            target_schemas
                .iter()
                .find(|s| s.selected)
                .or_else(|| target_schemas.first())
                .map(|s| s.id.clone())
                .unwrap_or(cur)
        }
    } else {
        target_schemas
            .iter()
            .find(|s| s.selected)
            .or_else(|| target_schemas.first())
            .map(|s| s.id.clone())
            .unwrap_or_default()
    };

    let target_package_name = load_packages(state)
        .into_iter()
        .find(|p| p.key == active_pkg)
        .map(|p| p.name)
        .unwrap_or_else(|| scheme_display_name(&active_pkg));

    let chosen_schema_item = target_schemas.iter().find(|s| s.id == active_schema);
    let target_schema_name = chosen_schema_item
        .map(|s| if s.name.is_empty() { s.id.clone() } else { s.name.clone() })
        .unwrap_or_else(|| active_schema.clone());
    let target_schema_translators = chosen_schema_item
        .map(|s| s.translators.clone())
        .unwrap_or_default();
    let has_script_tr = target_schema_translators.is_empty()
        || target_schema_translators.contains("script_translator");
    let has_table_tr = target_schema_translators.is_empty()
        || target_schema_translators.contains("table_translator");
    let supports_grammar = has_script_tr || has_table_tr;
    let supports_reranker = has_script_tr || has_table_tr;

    let active_grammar_id = overview
        .schema_models
        .get(&active_pkg)
        .and_then(|m| m.get(&active_schema))
        .or_else(|| overview.package_models.get(&active_pkg))
        .cloned()
        .unwrap_or_default();

    let active_reranker_id = overview
        .reranker_models
        .get(&active_pkg)
        .and_then(|m| m.get(&active_schema))
        .cloned()
        .or_else(|| {
            if overview
                .reranker_schemas
                .get(&active_pkg)
                .is_some_and(|s| s.contains(&active_schema))
                || overview.reranker_packages.contains(&active_pkg)
            {
                Some(RERANKER_ID.to_string())
            } else {
                None
            }
        })
        .unwrap_or_default();

    let saved_params_for = |model_id: &str| -> BTreeMap<String, i32> {
        overview
            .schema_model_parameters
            .get(&active_pkg)
            .and_then(|by_schema| by_schema.get(&active_schema))
            .and_then(|by_model| by_model.get(model_id))
            .cloned()
            .unwrap_or_default()
    };

    let models: Vec<GrammarModelItem> = overview
        .models
        .into_iter()
        .map(|m| {
            let is_reranker = m.id == RERANKER_ID || m.id == RERANKER_25M_ID;
            let saved = saved_params_for(&m.id);
            let params: Vec<GrammarParamItem> = m
                .parameters
                .into_iter()
                .map(|p| {
                    let current = saved.get(p.key).copied().unwrap_or(p.default_value);
                    let unit = if p.key.contains("percent") { "%" } else { "" };
                    let supported = match p.key {
                        "max_sentences" | "sentence_cutoff_percent" | "max_homophones" => has_script_tr,
                        "max_homographs" => has_table_tr,
                        "contextual_suggestions" => has_script_tr || has_table_tr,
                        _ => true,
                    };
                    let description = if supported {
                        p.description.to_string()
                    } else {
                        format!("{}（当前子方案未启用对应翻译器，修改不生效）", p.description)
                    };
                    GrammarParamItem {
                        key: p.key.to_string(),
                        label: p.label.to_string(),
                        description,
                        unit: unit.to_string(),
                        min: p.min as f64,
                        max: p.max as f64,
                        default_value: p.default_value as f64,
                        current_value: current as f64,
                        is_bool: p.key == "contextual_suggestions",
                        supported,
                    }
                })
                .collect();
            let short_ver = match m.version.split_once('@') {
                Some((tag, ts)) => {
                    let date = ts.split('T').next().unwrap_or(ts);
                    format!("{tag}@{date}")
                }
                None => m.version.clone(),
            };
            GrammarModelItem {
                id: m.id,
                name: m.name,
                short_name: m.short_name,
                description: m.description,
                repo_url: m.repo_url,
                is_reranker,
                installed: m.installed,
                version: short_ver,
                size_label: format_bytes(m.size),
                parameters: params,
            }
        })
        .collect();

    let model_map: HashMap<&str, &GrammarModelItem> =
        models.iter().map(|m| (m.id.as_str(), m)).collect();

    let build_family = |family_id: &str,
                        name: &str,
                        desc: &str,
                        is_reranker: bool,
                        id_a: &str,
                        label_a: &str,
                        id_b: &str,
                        label_b: &str|
     -> Option<GrammarFamilyItem> {
        let ma = model_map.get(id_a).copied();
        let mb = model_map.get(id_b).copied();
        if ma.is_none() && mb.is_none() {
            return None;
        }
        let active_id = if is_reranker {
            active_reranker_id.as_str()
        } else {
            active_grammar_id.as_str()
        };
        let selected_id = if active_id == id_b {
            id_b
        } else if active_id == id_a {
            id_a
        } else if mb.is_some_and(|m| m.installed) && !ma.is_some_and(|m| m.installed) {
            id_b
        } else {
            id_a
        };
        let selected_model = if selected_id == id_b { mb } else { ma };
        let compatible = if is_reranker {
            supports_reranker
        } else {
            supports_grammar
        };
        let incompat_reason = if compatible {
            String::new()
        } else {
            "当前子方案未配置脚本或码表翻译器".into()
        };
        Some(GrammarFamilyItem {
            family_id: family_id.into(),
            name: name.into(),
            description: desc.into(),
            repo_url: ma
                .or(mb)
                .map(|m| m.repo_url.clone())
                .unwrap_or_default(),
            is_reranker,
            variant_a_id: id_a.into(),
            variant_a_label: label_a.into(),
            variant_a_installed: ma.is_some_and(|m| m.installed),
            variant_a_size: ma.map(|m| m.size_label.clone()).unwrap_or_default(),
            variant_a_version: ma.map(|m| m.version.clone()).unwrap_or_default(),
            variant_b_id: id_b.into(),
            variant_b_label: label_b.into(),
            variant_b_installed: mb.is_some_and(|m| m.installed),
            variant_b_size: mb.map(|m| m.size_label.clone()).unwrap_or_default(),
            variant_b_version: mb.map(|m| m.version.clone()).unwrap_or_default(),
            selected_variant_id: selected_id.into(),
            selected_installed: selected_model.is_some_and(|m| m.installed),
            selected_bound: active_id == selected_id,
            selected_size: selected_model.map(|m| m.size_label.clone()).unwrap_or_default(),
            selected_version: selected_model
                .map(|m| m.version.clone())
                .unwrap_or_default(),
            compatible,
            incompat_reason,
        })
    };

    let mut families = Vec::new();
    if let Some(f) = build_family(
        "wanxiang",
        "万象语法",
        "通用现代中文 N-gram 语法模型，显著提升整句组词与长句准确率",
        false,
        WANXIANG_HANS_ID,
        "简体",
        WANXIANG_HANT_ID,
        "繁体",
    ) {
        families.push(f);
    }
    if let Some(f) = build_family(
        "shuishan",
        "水杉重排",
        "端侧神经网络候选重排模型（可与语法模型叠加），增强上下文整句首选命中率",
        true,
        RERANKER_25M_ID,
        "25M 进阶",
        RERANKER_ID,
        "4M 轻量",
    ) {
        families.push(f);
    }
    if let Some(f) = build_family(
        "baguwen",
        "八股文",
        "经典 Rime Octagram 语法模型，轻巧稳定、兼容性广泛",
        false,
        OCTAGRAM_HANS_ID,
        "简体",
        OCTAGRAM_HANT_ID,
        "繁体",
    ) {
        families.push(f);
    }

    let chosen_param_model = if !param_model_id.trim().is_empty() {
        models.iter().find(|m| m.id == param_model_id)
    } else if !active_reranker_id.is_empty() {
        models.iter().find(|m| m.id == active_reranker_id)
    } else if !active_grammar_id.is_empty() && active_grammar_id != "@off" {
        models.iter().find(|m| m.id == active_grammar_id)
    } else {
        models.iter().find(|m| m.installed && !m.parameters.is_empty())
    };

    let (active_param_model_id, active_param_model_name, active_params) = match chosen_param_model {
        Some(m) => (m.id.clone(), m.short_name.clone(), m.parameters.clone()),
        None => (String::new(), String::new(), Vec::new()),
    };

    GrammarOverviewModel {
        available: overview.available,
        target_package: active_pkg,
        target_package_name,
        target_schema: active_schema,
        target_schema_name,
        target_schema_translators,
        supports_grammar,
        supports_reranker,
        target_schemas,
        active_grammar_id,
        active_reranker_id,
        models,
        families,
        active_params,
        active_param_model_id,
        active_param_model_name,
    }
}

// ---------------------------------------------------------------------------
// Mutations
// ---------------------------------------------------------------------------

pub(crate) async fn switch_package(state: &RuntimeState, key: &str) -> ActionResult {
    let _guard = state.install_lock.lock().await;
    let root = &state.host.root;
    if keytao_app_core::libjd::input_engine(root)
        == keytao_core::engine_choice::PackageEngine::LibjdEngine
    {
        if key == "easy_en" {
            return ActionResult {
                ok: false,
                message: "Easy English 仅支持 Rime 引擎".into(),
            };
        }
        #[cfg(target_os = "windows")]
        if !state.host.uses_default_root() {
            return ActionResult {
                ok: false,
                message: "Windows 仅支持在默认用户目录使用 ime-jd 引擎".into(),
            };
        }
        if !keytao_app_core::libjd::imported_package_ready(&state.core, key) {
            state
                .events
                .begin_for("libjd", key, &format!("正在转换 {key} 为 ime-jd 词库…"));
            return match keytao_app_core::libjd::import_package(&state.core, root, key, None).await
            {
                Ok(skipped) => {
                    let msg = if skipped > 0 {
                        format!(
                            "已切换并转换 {key} 为 ime-jd 词库（跳过 {skipped} 条不兼容词条）"
                        )
                    } else {
                        format!("已切换并转换 {key} 为 ime-jd 词库")
                    };
                    state.events.finish(true, &msg);
                    ActionResult {
                        ok: true,
                        message: msg,
                    }
                }
                Err(err) => {
                    let msg = format!("转换 ime-jd 词库失败：{err}");
                    state.events.finish(false, &msg);
                    ActionResult {
                        ok: false,
                        message: msg,
                    }
                }
            };
        }
    }

    state
        .events
        .begin_for("switch_package", key, &format!("正在切换至方案包 {key}…"));
    match keytao_app_core::deploy::switch_package(&state.core, root, key).await {
        Ok(()) => {
            let msg = if keytao_app_core::libjd::input_engine(root)
                == keytao_core::engine_choice::PackageEngine::LibjdEngine
            {
                format!("已切换至 ime-jd 方案包 {key}")
            } else {
                format!("已切换并部署方案包 {key}")
            };
            state.events.finish(true, &msg);
            ActionResult {
                ok: true,
                message: msg,
            }
        }
        Err(err) => {
            state.events.finish(false, &err);
            ActionResult {
                ok: false,
                message: format!("切换方案失败：{err}"),
            }
        }
    }
}

pub(crate) async fn set_package_schemas(
    state: &RuntimeState,
    scheme_key: &str,
    ids_csv: &str,
) -> ActionResult {
    let _guard = state.install_lock.lock().await;
    let ids: Vec<String> = ids_csv
        .split(',')
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty())
        .collect();
    if ids.is_empty() {
        return ActionResult {
            ok: false,
            message: "至少需要保留一个子方案".into(),
        };
    }
    match keytao_app_core::package_schemas::set_package_schemas(&state.core, scheme_key, &ids) {
        Ok(()) => {
            let root = &state.host.root;
            let is_addon = keytao_app_core::package_schemas::is_addon_package_key(scheme_key);
            let is_active =
                keytao_core::RuntimeDirs::active_package_key(root).as_deref() == Some(scheme_key);
            let prefers_libjd = keytao_app_core::libjd::input_engine(root)
                == keytao_core::engine_choice::PackageEngine::LibjdEngine;
            if prefers_libjd && is_active && scheme_key != "easy_en" {
                state
                    .events
                    .begin_for("libjd", scheme_key, "正在重新转换 ime-jd 子方案词库…");
                match keytao_app_core::libjd::import_package(
                    &state.core,
                    root,
                    scheme_key,
                    ids.first().map(String::as_str),
                )
                .await
                {
                    Ok(skipped) => {
                        let msg = if skipped > 0 {
                            format!(
                                "已保存 {scheme_key} 的 {} 个子方案并完成 ime-jd 转换（跳过 {skipped} 条不兼容词条）",
                                ids.len()
                            )
                        } else {
                            format!("已保存 {scheme_key} 的 {} 个子方案并完成 ime-jd 转换", ids.len())
                        };
                        state.events.finish(true, &msg);
                        ActionResult {
                            ok: true,
                            message: msg,
                        }
                    }
                    Err(err) => {
                        let msg = format!("子方案已保存但 ime-jd 转换失败：{err}");
                        state.events.finish(false, &msg);
                        ActionResult {
                            ok: false,
                            message: msg,
                        }
                    }
                }
            } else if !prefers_libjd && (is_addon || is_active) {
                state.events.begin("deploy", "正在重新部署子方案变更…");
                match keytao_app_core::deploy::deploy_package(&state.core, root, scheme_key).await {
                    Ok(()) => {
                        let msg = format!("已保存 {scheme_key} 的 {} 个子方案并完成部署", ids.len());
                        state.events.finish(true, &msg);
                        ActionResult {
                            ok: true,
                            message: msg,
                        }
                    }
                    Err(err) => {
                        state.events.finish(false, &err);
                        ActionResult {
                            ok: false,
                            message: format!("子方案已保存但部署失败：{err}"),
                        }
                    }
                }
            } else {
                ActionResult {
                    ok: true,
                    message: format!("已保存 {scheme_key} 的 {} 个子方案", ids.len()),
                }
            }
        }
        Err(err) => ActionResult {
            ok: false,
            message: format!("保存子方案失败：{err}"),
        },
    }
}

pub(crate) async fn check_scheme_updates(state: &RuntimeState) -> ActionResult {
    state.events.begin("check_updates", "正在检查所有已安装方案更新…");
    match keytao_app_core::packages::check_scheme_updates(&state.core, None).await {
        Ok(list) => {
            let mut map = state
                .scheme_updates
                .lock()
                .unwrap_or_else(|e| e.into_inner());
            let mut update_count = 0usize;
            for item in &list {
                if item.has_update {
                    update_count += 1;
                }
                map.insert(
                    item.scheme_key.clone(),
                    (item.has_update, item.latest_version.clone()),
                );
            }
            let msg = if update_count > 0 {
                format!("检测到 {update_count} 个方案有新版本可用")
            } else {
                format!("已检查 {} 个方案，全部为最新版本", list.len())
            };
            state.events.finish(true, &msg);
            ActionResult {
                ok: true,
                message: msg,
            }
        }
        Err(err) => {
            let msg = format!("检查方案更新失败：{err}");
            state.events.finish(false, &msg);
            ActionResult {
                ok: false,
                message: msg,
            }
        }
    }
}

pub(crate) async fn download_scheme_package(
    state: &RuntimeState,
    scheme_key: &str,
    source: &str,
) -> ActionResult {
    let _guard = state.install_lock.lock().await;
    let src = if source.trim().is_empty() {
        "gitee"
    } else {
        source.trim()
    };
    state
        .events
        .begin_for("download", scheme_key, &format!("正在从 {src} 下载方案 {scheme_key}…"));
    match keytao_app_core::packages::download_scheme_package(
        &state.core,
        scheme_key,
        src,
        &state.host.root,
    )
    .await
    {
        Ok(()) => {
            let root = &state.host.root;
            let prefers_libjd = keytao_app_core::libjd::input_engine(root)
                == keytao_core::engine_choice::PackageEngine::LibjdEngine;
            if prefers_libjd && scheme_key != "easy_en" {
                let is_active =
                    keytao_core::engine_choice::active_package(root).as_deref() == Some(scheme_key);
                let already_converted =
                    keytao_app_core::libjd::imported_package_ready(&state.core, scheme_key);
                if is_active || already_converted {
                    state.events.begin_for(
                        "libjd",
                        scheme_key,
                        &format!("正在更新 {scheme_key} 的 ime-jd 词库…"),
                    );
                    let convert_res = if is_active {
                        keytao_app_core::libjd::import_package(&state.core, root, scheme_key, None)
                            .await
                            .map(Some)
                    } else {
                        keytao_app_core::libjd::refresh_package(&state.core, root, scheme_key, None)
                            .await
                    };
                    return match convert_res {
                        Ok(skipped) => {
                            let msg = match skipped {
                                Some(n) if n > 0 => format!(
                                    "方案 {scheme_key} 已更新并完成 ime-jd 词库转换（跳过 {n} 条不兼容词条）"
                                ),
                                _ => format!("方案 {scheme_key} 已更新并完成 ime-jd 词库转换"),
                            };
                            state.events.finish(true, &msg);
                            ActionResult {
                                ok: true,
                                message: msg,
                            }
                        }
                        Err(err) => {
                            let msg = format!("方案已下载，但 ime-jd 词库转换失败：{err}");
                            state.events.finish(false, &msg);
                            ActionResult {
                                ok: false,
                                message: msg,
                            }
                        }
                    };
                }
                let msg = format!("方案 {scheme_key} 下载完成，点击「使用」即可自动转换 ime-jd 词库");
                state.events.finish(true, &msg);
                return ActionResult {
                    ok: true,
                    message: msg,
                };
            }
            let msg = format!("方案 {scheme_key} 下载完成，点击「使用」即可部署");
            state.events.finish(true, &msg);
            ActionResult {
                ok: true,
                message: msg,
            }
        }
        Err(err) => {
            let msg = format!("下载方案失败：{err}");
            state.events.finish(false, &msg);
            ActionResult {
                ok: false,
                message: msg,
            }
        }
    }
}

pub(crate) async fn add_bundled_scheme(
    state: &RuntimeState,
    bundled_id: &str,
    display_name: &str,
) -> ActionResult {
    let _guard = state.install_lock.lock().await;
    let root = state.host.root.clone();
    if let Err(err) = keytao_app_core::package_migration::ensure_before_write(&state.core, &root).await {
        return ActionResult {
            ok: false,
            message: format!("准备隔离目录失败：{err}"),
        };
    }
    let shared_dir = keytao_app_core::deploy::deploy_shared_data_dir(&state.core, &root);
    let core = state.core.clone();
    let bundled_id = bundled_id.to_string();
    let display_name = display_name.to_string();
    let scheme_key = format!("local-bundled-{}", bundled_id.replace('_', "-"));

    state
        .events
        .begin("bundled", &format!("正在导入内置方案 {display_name}…"));

    let display_name_for_task = display_name.clone();
    let res = tokio::task::spawn_blocking(move || -> Result<String, String> {
        struct TempDirGuard(std::path::PathBuf);
        impl Drop for TempDirGuard {
            fn drop(&mut self) {
                let _ = std::fs::remove_dir_all(&self.0);
            }
        }
        let cache_dir = &core.env().cache_dir;
        std::fs::create_dir_all(cache_dir).map_err(|e| format!("创建缓存目录失败：{e}"))?;
        let tmp_guard = TempDirGuard(cache_dir.join(format!(
            ".keytao-exact-bundled-{}-{}",
            std::process::id(),
            bundled_id
        )));
        let tmp = &tmp_guard.0;
        let _ = std::fs::remove_dir_all(tmp);
        std::fs::create_dir_all(tmp).map_err(|e| format!("创建临时目录失败：{e}"))?;

        let schema_file = format!("{bundled_id}.schema.yaml");
        if bundled_id == "keytao_pinyin_t9" {
            std::fs::write(tmp.join(&schema_file), T9_SCHEMA_YAML)
                .map_err(|e| format!("写入九键方案失败：{e}"))?;
        } else {
            let src = shared_dir.join(&schema_file);
            std::fs::copy(&src, tmp.join(&schema_file))
                .map_err(|e| format!("读取内置方案 {schema_file} 失败：{e}"))?;
        }
        for dict in ["luna_pinyin.dict.yaml", "stroke.dict.yaml"] {
            if bundled_id == "keytao_pinyin_t9" && dict == "stroke.dict.yaml" {
                continue;
            }
            let src = shared_dir.join(dict);
            if src.is_file() {
                std::fs::copy(&src, tmp.join(dict))
                    .map_err(|e| format!("复制内置词典 {dict} 失败：{e}"))?;
            }
        }

        keytao_app_core::packages::import_local_scheme_selected(
            &core,
            tmp,
            &display_name_for_task,
            Some(&scheme_key),
            Some(&[bundled_id.clone()]),
        )
        .map_err(|e| e.to_string())
    })
    .await
    .map_err(|e| e.to_string())
    .and_then(|r| r);

    match res {
        Ok(key) => {
            let msg = format!("已添加内置方案 {display_name} ({key})");
            state.events.finish(true, &msg);
            ActionResult {
                ok: true,
                message: msg,
            }
        }
        Err(err) => {
            let msg = format!("添加内置方案失败：{err}");
            state.events.finish(false, &msg);
            ActionResult {
                ok: false,
                message: msg,
            }
        }
    }
}

pub(crate) async fn import_git_scheme(
    state: &RuntimeState,
    repo_url: &str,
    mode: &str,
    branch: &str,
    asset_name: &str,
    display_name: &str,
) -> ActionResult {
    let _guard = state.install_lock.lock().await;
    let parsed_mode = match keytao_app_core::packages::GitSchemeMode::parse(mode) {
        Ok(m) => m,
        Err(err) => {
            return ActionResult {
                ok: false,
                message: err.to_string(),
            }
        }
    };
    state
        .events
        .begin("git_import", &format!("正在从 Git 导入方案：{repo_url}…"));
    let cfg = keytao_app_core::packages::GitSchemeConfig {
        repo_url: repo_url.trim().to_string(),
        mode: parsed_mode,
        branch: (!branch.trim().is_empty()).then(|| branch.trim().to_string()),
        asset_name: (!asset_name.trim().is_empty()).then(|| asset_name.trim().to_string()),
        schema_id: None,
    };
    match keytao_app_core::packages::import_git_scheme(
        &state.core,
        &state.host.root,
        cfg,
        display_name.trim(),
        None,
    )
    .await
    {
        Ok(key) => {
            let msg = format!("已从 Git 导入方案包 {key}");
            state.events.finish(true, &msg);
            ActionResult {
                ok: true,
                message: msg,
            }
        }
        Err(err) => {
            let msg = format!("Git 导入失败：{err}");
            state.events.finish(false, &msg);
            ActionResult {
                ok: false,
                message: msg,
            }
        }
    }
}

pub(crate) async fn repair_scheme_package(state: &RuntimeState, package_key: &str) -> ActionResult {
    let _guard = state.install_lock.lock().await;
    let root = &state.host.root;
    state
        .events
        .begin("repair", &format!("正在修复并重新部署 {package_key}…"));
    let was_active = keytao_core::RuntimeDirs::active_package_key(root).is_some_and(|active| {
        active == package_key || active.strip_prefix("builtin/") == Some(package_key)
    });
    let backup = match keytao_app_core::packages::repair_package_for_redeploy(
        &state.core,
        root,
        package_key,
    )
    .await
    {
        Ok(b) => b,
        Err(err) => {
            let msg = format!("修复准备失败：{err}");
            state.events.finish(false, &msg);
            return ActionResult {
                ok: false,
                message: msg,
            };
        }
    };
    let normalized = package_key.strip_prefix("builtin/").unwrap_or(package_key);
    let prefers_libjd = keytao_app_core::libjd::input_engine(root)
        == keytao_core::engine_choice::PackageEngine::LibjdEngine;
    let res = if prefers_libjd && normalized != "easy_en" {
        if was_active {
            keytao_app_core::libjd::import_package(&state.core, root, normalized, None)
                .await
                .map(|_| ())
                .map_err(|e| e.to_string())
        } else {
            keytao_app_core::libjd::refresh_package(&state.core, root, normalized, None)
                .await
                .map(|_| ())
                .map_err(|e| e.to_string())
        }
    } else if was_active {
        keytao_app_core::deploy::switch_package_with_schema(&state.core, root, normalized, None)
            .await
    } else {
        keytao_app_core::deploy::deploy_package(&state.core, root, normalized).await
    };
    match res {
        Ok(()) => {
            let msg = match backup {
                Some(b) => format!("修复完成（旧文件已备份至 {b}）"),
                None => format!("已修复并重新部署 {normalized}"),
            };
            state.events.finish(true, &msg);
            ActionResult {
                ok: true,
                message: msg,
            }
        }
        Err(err) => {
            let msg = format!("修复部署失败：{err}");
            state.events.finish(false, &msg);
            ActionResult {
                ok: false,
                message: msg,
            }
        }
    }
}

pub(crate) async fn release_package_cache(
    state: &RuntimeState,
    scheme_key: &str,
    ime_jd: bool,
) -> ActionResult {
    let _guard = state.install_lock.lock().await;
    let core = state.core.clone();
    let root = state.host.root.clone();
    let key = scheme_key.to_string();
    match tokio::task::spawn_blocking(move || {
        keytao_app_core::package_cache::release(&core, &root, &key, ime_jd)
            .map_err(|e| e.to_string())
    })
    .await
    .map_err(|e| e.to_string())
    .and_then(|r| r)
    {
        Ok(()) => ActionResult {
            ok: true,
            message: if ime_jd {
                format!("已释放 {scheme_key} 的 ime-jd 词典缓存")
            } else {
                format!("已释放 {scheme_key} 的编译缓存")
            },
        },
        Err(err) => ActionResult {
            ok: false,
            message: format!("释放缓存失败：{err}"),
        },
    }
}

pub(crate) async fn remove_scheme_package(state: &RuntimeState, scheme_key: &str) -> ActionResult {
    let _guard = state.install_lock.lock().await;
    state
        .events
        .begin("remove", &format!("正在卸载方案包 {scheme_key}…"));
    match keytao_app_core::packages::remove_scheme_package(&state.core, scheme_key, &state.host)
        .await
    {
        Ok(_) => {
            let msg = format!("已卸载方案包 {scheme_key}");
            state.events.finish(true, &msg);
            ActionResult {
                ok: true,
                message: msg,
            }
        }
        Err(err) => {
            let msg = format!("卸载方案包失败：{err}");
            state.events.finish(false, &msg);
            ActionResult {
                ok: false,
                message: msg,
            }
        }
    }
}

pub(crate) async fn import_libjd_package(state: &RuntimeState, key: &str) -> ActionResult {
    let _guard = state.install_lock.lock().await;
    let root = &state.host.root;
    if key == "easy_en" {
        return ActionResult {
            ok: false,
            message: "Easy English 仅支持 Rime 引擎".into(),
        };
    }
    #[cfg(target_os = "windows")]
    if !state.host.uses_default_root() {
        return ActionResult {
            ok: false,
            message: "Windows 仅支持在默认用户目录使用 ime-jd 引擎".into(),
        };
    }
    if let Err(err) =
        keytao_app_core::package_migration::ensure_before_write(&state.core, root).await
    {
        return ActionResult {
            ok: false,
            message: format!("准备转换失败：{err}"),
        };
    }
    if keytao_app_core::libjd::input_engine(root)
        != keytao_core::engine_choice::PackageEngine::LibjdEngine
    {
        if let Err(err) = keytao_app_core::libjd::set_input_engine(&state.core, root, "libjd_engine")
        {
            return ActionResult {
                ok: false,
                message: format!("切换至 ime-jd 引擎失败：{err}"),
            };
        }
    }
    state
        .events
        .begin_for("libjd", key, &format!("正在转换 {key} 为 ime-jd 词库…"));
    match keytao_app_core::libjd::import_package(&state.core, root, key, None).await {
        Ok(skipped) => {
            let msg = if skipped > 0 {
                format!("已转换 {key} 为 ime-jd 词库（跳过 {skipped} 条不兼容词条）")
            } else {
                format!("已成功转换 {key} 为 ime-jd 词库")
            };
            state.events.finish(true, &msg);
            ActionResult {
                ok: true,
                message: msg,
            }
        }
        Err(err) => {
            let msg = format!("ime-jd 转换失败：{err}");
            state.events.finish(false, &msg);
            ActionResult {
                ok: false,
                message: msg,
            }
        }
    }
}

pub(crate) fn cancel_download(state: &RuntimeState) -> ActionResult {
    state.core.cancel_download();
    state.events.finish(true, "已请求取消当前下载任务");
    ActionResult {
        ok: true,
        message: "已取消下载".into(),
    }
}

pub(crate) async fn upload_cloud_package(state: &RuntimeState, scheme_key: &str) -> ActionResult {
    let _guard = state.install_lock.lock().await;
    state
        .events
        .begin("cloud_upload", &format!("正在上传云端方案 {scheme_key}…"));
    match keytao_app_core::cloud_packages::upload(&state.core, scheme_key, &state.host.root, None)
        .await
    {
        Ok(pkg) => {
            let msg = format!("已上传云端方案 {} ({})", pkg.name, format_bytes(pkg.size));
            state.events.finish(true, &msg);
            ActionResult {
                ok: true,
                message: msg,
            }
        }
        Err(err) => {
            let msg = format!("上传云端方案失败：{err}");
            state.events.finish(false, &msg);
            ActionResult {
                ok: false,
                message: msg,
            }
        }
    }
}

pub(crate) async fn download_cloud_package(state: &RuntimeState, id: &str) -> ActionResult {
    let _guard = state.install_lock.lock().await;
    state.events.begin("cloud_download", "正在下载云端方案…");
    match keytao_app_core::cloud_packages::download(&state.core, id, &state.host.root).await {
        Ok(()) => {
            let msg = "云端方案下载完成，可在已安装方案中启用".to_string();
            state.events.finish(true, &msg);
            ActionResult {
                ok: true,
                message: msg,
            }
        }
        Err(err) => {
            let msg = format!("下载云端方案失败：{err}");
            state.events.finish(false, &msg);
            ActionResult {
                ok: false,
                message: msg,
            }
        }
    }
}

pub(crate) async fn delete_cloud_package(state: &RuntimeState, id: &str) -> ActionResult {
    let _guard = state.install_lock.lock().await;
    match keytao_app_core::cloud_packages::delete(&state.core, id).await {
        Ok(()) => ActionResult {
            ok: true,
            message: "已删除云端方案".into(),
        },
        Err(err) => ActionResult {
            ok: false,
            message: format!("删除云端方案失败：{err}"),
        },
    }
}

pub(crate) async fn manage_addon(
    state: &RuntimeState,
    id: &str,
    install: bool,
    variant: &str,
) -> ActionResult {
    let _guard = state.install_lock.lock().await;
    let action_label = if install { "安装/更新" } else { "卸载" };
    state
        .events
        .begin_for("addon", id, &format!("正在{action_label}方案 {id}…"));
    let res: Result<(), String> = match id {
        "easy_en" => {
            if install {
                keytao_app_core::addon::addon_schema_install(&state.core, id.into(), &state.host)
                    .await
                    .map(|_| ())
                    .map_err(|e| e.to_string())
            } else {
                keytao_app_core::addon::addon_schema_uninstall(&state.core, id.into(), &state.host)
                    .await
                    .map(|_| ())
                    .map_err(|e| e.to_string())
            }
        }
        "wanxiang" => {
            let v = if variant.trim().is_empty() {
                "base"
            } else {
                variant.trim()
            };
            keytao_app_core::wanxiang::manage_wanxiang(&state.core, install, v.into(), &state.host)
                .await
                .map(|_| ())
                .map_err(|e| e.to_string())
        }
        "rime_ice" => keytao_app_core::rime_ice::manage_rime_ice(&state.core, install, &state.host)
            .await
            .map(|_| ())
            .map_err(|e| e.to_string()),
        "rime_mint" => {
            keytao_app_core::rime_mint::manage_rime_mint(&state.core, install, &state.host)
                .await
                .map(|_| ())
                .map_err(|e| e.to_string())
        }
        "rime_frost" => {
            keytao_app_core::rime_frost::manage_rime_frost(&state.core, install, &state.host)
                .await
                .map(|_| ())
                .map_err(|e| e.to_string())
        }
        "triple_pinyin_lssp" => {
            keytao_app_core::rime_lssp::manage_rime_lssp(&state.core, install, &state.host)
                .await
                .map(|_| ())
                .map_err(|e| e.to_string())
        }
        other => Err(format!("不支持的扩展方案：{other}")),
    };
    match res {
        Ok(()) => {
            let msg = format!("扩展方案 {id} 已{action_label}完成");
            state.events.finish(true, &msg);
            ActionResult {
                ok: true,
                message: msg,
            }
        }
        Err(err) => {
            let msg = format!("{action_label}扩展方案 {id} 失败：{err}");
            state.events.finish(false, &msg);
            ActionResult {
                ok: false,
                message: msg,
            }
        }
    }
}

pub(crate) async fn check_addon_update(state: &RuntimeState, id: &str) -> ActionResult {
    let latest = match id {
        "easy_en" => keytao_app_core::addon::latest_version().await.ok(),
        "wanxiang" => keytao_app_core::wanxiang::latest_version().await.ok(),
        "rime_ice" => keytao_app_core::rime_ice::latest_version().await.ok(),
        "rime_mint" => keytao_app_core::rime_mint::latest_version().await.ok(),
        "rime_frost" => keytao_app_core::rime_frost::latest_version().await.ok(),
        "triple_pinyin_lssp" => keytao_app_core::rime_lssp::latest_version().await.ok(),
        _ => None,
    };
    match latest {
        Some(ver) => {
            state
                .addon_latest
                .lock()
                .unwrap_or_else(|e| e.into_inner())
                .insert(id.to_string(), ver.clone());
            ActionResult {
                ok: true,
                message: format!("{id} 最新版本：{ver}"),
            }
        }
        None => ActionResult {
            ok: false,
            message: format!("无法获取 {id} 最新版本信息"),
        },
    }
}

pub(crate) async fn manage_grammar_model(
    state: &RuntimeState,
    model_id: &str,
    install: bool,
) -> ActionResult {
    let _guard = state.install_lock.lock().await;
    let label = if install { "下载安装" } else { "卸载" };
    state
        .events
        .begin_for("grammar_model", model_id, &format!("正在{label}模型 {model_id}…"));
    match grammar_models::manage_model(&state.core, model_id, install, &state.host).await {
        Ok(_) => {
            let msg = format!("模型 {model_id} 已{label}完成");
            state.events.finish(true, &msg);
            ActionResult {
                ok: true,
                message: msg,
            }
        }
        Err(err) => {
            let msg = format!("{label}模型失败：{err}");
            state.events.finish(false, &msg);
            ActionResult {
                ok: false,
                message: msg,
            }
        }
    }
}

pub(crate) async fn set_package_grammar_model(
    state: &RuntimeState,
    package_key: &str,
    schema_id: &str,
    model_id: &str,
) -> ActionResult {
    let _guard = state.install_lock.lock().await;
    let trimmed = model_id.trim();
    let opt_model = if trimmed.is_empty() || trimmed == "off" || trimmed == "@off" {
        None
    } else {
        Some(trimmed)
    };
    state
        .events
        .begin("grammar_model", "正在绑定语法模型并重新部署…");
    let res = if schema_id.trim().is_empty() {
        grammar_models::set_package_model(&state.core, package_key, opt_model, &state.host).await
    } else {
        grammar_models::set_schema_model(
            &state.core,
            package_key,
            schema_id,
            opt_model,
            &state.host,
        )
        .await
    };
    match res {
        Ok(_) => {
            let msg = match opt_model {
                Some("@default") => format!("已为 {package_key}/{schema_id} 恢复方案默认语法模型"),
                Some(m) => format!("已为 {package_key}/{schema_id} 启用语法模型 {m}"),
                None => format!("已为 {package_key}/{schema_id} 关闭语法模型"),
            };
            state.events.finish(true, &msg);
            ActionResult {
                ok: true,
                message: msg,
            }
        }
        Err(err) => {
            let msg = format!("设置语法模型失败：{err}");
            state.events.finish(false, &msg);
            ActionResult {
                ok: false,
                message: msg,
            }
        }
    }
}

pub(crate) async fn set_package_reranker(
    state: &RuntimeState,
    package_key: &str,
    schema_id: &str,
    model_id: &str,
    enabled: bool,
) -> ActionResult {
    let _guard = state.install_lock.lock().await;
    let schema = (!schema_id.trim().is_empty()).then_some(schema_id.trim());
    let model = if model_id.trim().is_empty() {
        RERANKER_ID
    } else {
        model_id.trim()
    };
    state
        .events
        .begin("reranker", "正在更新候选重排模型并重新部署…");
    match grammar_models::set_reranker_model(
        &state.core,
        package_key,
        schema,
        model,
        enabled,
        &state.host,
    )
    .await
    {
        Ok(_) => {
            let msg = if enabled {
                format!("已为 {package_key} 启用候选重排模型 {model}")
            } else {
                format!("已为 {package_key} 关闭候选重排模型")
            };
            state.events.finish(true, &msg);
            ActionResult {
                ok: true,
                message: msg,
            }
        }
        Err(err) => {
            let msg = format!("更新重排模型失败：{err}");
            state.events.finish(false, &msg);
            ActionResult {
                ok: false,
                message: msg,
            }
        }
    }
}

pub(crate) async fn set_schema_model_parameter(
    state: &RuntimeState,
    package_key: &str,
    schema_id: &str,
    model_id: &str,
    param_key: &str,
    param_value: i32,
    reset_all: bool,
) -> ActionResult {
    let _guard = state.install_lock.lock().await;
    let mut params = if reset_all {
        BTreeMap::new()
    } else {
        grammar_models::status(&state.core, &state.host.root)
            .ok()
            .and_then(|ov| {
                ov.schema_model_parameters
                    .get(package_key)
                    .and_then(|s| s.get(schema_id))
                    .and_then(|m| m.get(model_id))
                    .cloned()
            })
            .unwrap_or_default()
    };
    if !reset_all && !param_key.trim().is_empty() {
        params.insert(param_key.trim().to_string(), param_value);
    }
    state
        .events
        .begin("grammar_params", "正在保存语法模型参数并重新部署…");
    match grammar_models::set_schema_model_parameters(
        &state.core,
        package_key,
        schema_id,
        model_id,
        params,
        &state.host,
    )
    .await
    {
        Ok(_) => {
            let msg = if reset_all {
                format!("已恢复 {model_id} 默认参数")
            } else {
                format!("已更新 {model_id} 参数 {param_key} = {param_value}")
            };
            state.events.finish(true, &msg);
            ActionResult {
                ok: true,
                message: msg,
            }
        }
        Err(err) => {
            let msg = format!("保存模型参数失败：{err}");
            state.events.finish(false, &msg);
            ActionResult {
                ok: false,
                message: msg,
            }
        }
    }
}

pub(crate) async fn save_grammar_params_batch(
    state: &RuntimeState,
    package_key: &str,
    schema_id: &str,
    model_id: &str,
    params_json: &str,
) -> ActionResult {
    let _guard = state.install_lock.lock().await;
    let parsed: BTreeMap<String, i32> = if params_json.trim().is_empty() {
        BTreeMap::new()
    } else {
        match serde_json::from_str::<BTreeMap<String, i32>>(params_json) {
            Ok(map) => map,
            Err(err) => {
                return ActionResult {
                    ok: false,
                    message: format!("解析模型参数失败：{err}"),
                };
            }
        }
    };
    state
        .events
        .begin_for("grammar_params", model_id, "正在批量保存语法模型参数并重新部署…");
    match grammar_models::set_schema_model_parameters(
        &state.core,
        package_key,
        schema_id,
        model_id,
        parsed,
        &state.host,
    )
    .await
    {
        Ok(_) => {
            let msg = format!("已保存 {model_id} 参数并完成部署");
            state.events.finish(true, &msg);
            ActionResult {
                ok: true,
                message: msg,
            }
        }
        Err(err) => {
            let msg = format!("批量保存模型参数失败：{err}");
            state.events.finish(false, &msg);
            ActionResult {
                ok: false,
                message: msg,
            }
        }
    }
}

pub(crate) fn load_local_import(state: &RuntimeState) -> LocalImportInspectionModel {
    state
        .pending_local_import
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .clone()
        .unwrap_or_default()
}

pub(crate) fn clear_local_import(state: &RuntimeState) -> ActionResult {
    *state
        .pending_local_import
        .lock()
        .unwrap_or_else(|e| e.into_inner()) = None;
    ActionResult {
        ok: true,
        message: "已取消本地方案分组导入".into(),
    }
}

pub(crate) async fn inspect_local_scheme_source(
    state: &RuntimeState,
    source_path: &str,
    pick_folder: bool,
) -> ActionResult {
    let resolved_path = if !source_path.trim().is_empty() {
        source_path.trim().to_string()
    } else if pick_folder {
        match pick_folder_dialog("选择本地 Rime 输入方案文件夹").await {
            Ok(p) => p,
            Err(msg) => return ActionResult { ok: false, message: msg },
        }
    } else {
        match pick_file_dialog("选择本地 Rime 方案压缩包 (.zip / .7z)", &["zip", "7z"]).await {
            Ok(p) => p,
            Err(msg) => return ActionResult { ok: false, message: msg },
        }
    };

    let core = state.core.clone();
    let path_buf = std::path::PathBuf::from(&resolved_path);
    state
        .events
        .begin("local_import", &format!("正在扫描本地方案包：{resolved_path}…"));
    let inspected = tokio::task::spawn_blocking(move || {
        keytao_app_core::packages::inspect_local_scheme(&core, &path_buf)
            .map_err(|e| e.to_string())
    })
    .await
    .map_err(|e| e.to_string())
    .and_then(|r| r);

    match inspected {
        Ok(info) if info.groups.is_empty() => {
            let msg = "未在该路径中检测到可用的 .schema.yaml 方案文件".to_string();
            state.events.finish(false, &msg);
            ActionResult {
                ok: false,
                message: msg,
            }
        }
        Ok(info) if info.groups.len() == 1 => {
            import_local_scheme(state, &resolved_path, pick_folder, "").await
        }
        Ok(info) => {
            let groups: Vec<LocalImportGroupItem> = info
                .groups
                .iter()
                .enumerate()
                .map(|(idx, g)| {
                    let ids: Vec<String> = g.schemas.iter().map(|s| s.id.clone()).collect();
                    let names: Vec<String> = g
                        .schemas
                        .iter()
                        .take(4)
                        .map(|s| s.name.clone())
                        .collect();
                    let mut summary = names.join("、");
                    if g.schemas.len() > 4 {
                        summary.push_str(&format!(" 等 {} 个子方案", g.schemas.len()));
                    }
                    LocalImportGroupItem {
                        index: idx as f64,
                        display_name: g.display_name.clone(),
                        schema_ids_csv: ids.join(","),
                        schema_names_summary: summary,
                        schema_count: g.schemas.len() as f64,
                    }
                })
                .collect();
            let count = groups.len();
            *state
                .pending_local_import
                .lock()
                .unwrap_or_else(|e| e.into_inner()) = Some(LocalImportInspectionModel {
                ready: true,
                source_path: resolved_path,
                groups,
            });
            let msg = format!("检测到 {count} 个方案分组，请勾选需要导入的方案");
            state.events.finish(true, &msg);
            ActionResult {
                ok: true,
                message: msg,
            }
        }
        Err(err) => {
            let msg = format!("扫描本地方案失败：{err}");
            state.events.finish(false, &msg);
            ActionResult {
                ok: false,
                message: msg,
            }
        }
    }
}

pub(crate) async fn import_local_scheme_groups(
    state: &RuntimeState,
    selected_groups_csv: &str,
    display_name: &str,
) -> ActionResult {
    let pending = state
        .pending_local_import
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .clone();
    let Some(inspection) = pending else {
        return ActionResult {
            ok: false,
            message: "没有待确认的本地方案分组".into(),
        };
    };
    let selected_indices: HashSet<usize> = selected_groups_csv
        .split(',')
        .filter_map(|s| s.trim().parse::<usize>().ok())
        .collect();
    if selected_indices.is_empty() {
        return ActionResult {
            ok: false,
            message: "请至少勾选一个要导入的方案分组".into(),
        };
    }

    let _guard = state.install_lock.lock().await;
    let root = state.host.root.clone();
    if let Err(err) =
        keytao_app_core::package_migration::ensure_before_write(&state.core, &root).await
    {
        return ActionResult {
            ok: false,
            message: format!("准备隔离目录失败：{err}"),
        };
    }

    let core = state.core.clone();
    let path_buf = std::path::PathBuf::from(&inspection.source_path);
    let custom_name = display_name.trim().to_string();
    let chosen_groups: Vec<LocalImportGroupItem> = inspection
        .groups
        .into_iter()
        .filter(|g| selected_indices.contains(&(g.index as usize)))
        .collect();

    state
        .events
        .begin("local_import", &format!("正在导入选中的 {} 个方案分组…", chosen_groups.len()));

    let res = tokio::task::spawn_blocking(move || -> Result<Vec<String>, String> {
        let mut imported = Vec::new();
        for (i, group) in chosen_groups.iter().enumerate() {
            let ids: Vec<String> = group
                .schema_ids_csv
                .split(',')
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .map(ToString::to_string)
                .collect();
            if ids.is_empty() {
                continue;
            }
            let name = if i == 0 && !custom_name.is_empty() {
                custom_name.clone()
            } else {
                group.display_name.clone()
            };
            let key = keytao_app_core::packages::import_local_scheme_selected(
                &core,
                &path_buf,
                &name,
                None,
                Some(&ids),
            )
            .map_err(|e| e.to_string())?;
            imported.push(format!("{name} ({key})"));
        }
        if imported.is_empty() {
            return Err("未导入任何方案".into());
        }
        Ok(imported)
    })
    .await
    .map_err(|e| e.to_string())
    .and_then(|r| r);

    match res {
        Ok(list) => {
            *state
                .pending_local_import
                .lock()
                .unwrap_or_else(|e| e.into_inner()) = None;
            let msg = format!("已导入 {} 个本地方案：{}", list.len(), list.join("、"));
            state.events.finish(true, &msg);
            ActionResult {
                ok: true,
                message: msg,
            }
        }
        Err(err) => {
            let msg = format!("导入选中的方案分组失败：{err}");
            state.events.finish(false, &msg);
            ActionResult {
                ok: false,
                message: msg,
            }
        }
    }
}

pub(crate) async fn migrate_to_isolated(state: &RuntimeState) -> ActionResult {
    let _guard = state.install_lock.lock().await;
    let core = state.core.clone();
    let root = state.host.root.clone();
    state
        .events
        .begin("migrate", "正在迁移旧版共享 Rime 目录到隔离方案包结构…");
    let migrated = tokio::task::spawn_blocking(move || {
        keytao_app_core::package_migration::start_app(&core, &root).map_err(|e| e.to_string())
    })
    .await
    .map_err(|e| e.to_string())
    .and_then(|r| r);
    match migrated {
        Ok(()) => {
            let warning = keytao_app_core::addon::ensure_easy_english_deployed(
                &state.core,
                &state.host,
            )
            .await
            .err()
            .map(|e| format!("（Easy English 自动部署提醒：{e}）"))
            .unwrap_or_default();
            let msg = format!("隔离目录迁移完成{warning}");
            state.events.finish(true, &msg);
            ActionResult {
                ok: true,
                message: msg,
            }
        }
        Err(err) => {
            let msg = format!("隔离目录迁移失败：{err}");
            state.events.finish(false, &msg);
            ActionResult {
                ok: false,
                message: msg,
            }
        }
    }
}

pub(crate) fn dismiss_scheme_update(
    state: &RuntimeState,
    scheme_key: &str,
    version: &str,
) -> ActionResult {
    let key = scheme_key.trim();
    let ver = version.trim();
    if key.is_empty() || ver.is_empty() {
        return ActionResult {
            ok: false,
            message: "缺少方案标识或版本号".into(),
        };
    }
    match state.core.update_state(|s| {
        s.dismissed_scheme_updates
            .insert(key.to_string(), ver.to_string());
    }) {
        Ok(()) => ActionResult {
            ok: true,
            message: format!("已忽略 {key} v{ver} 的更新提醒"),
        },
        Err(err) => ActionResult {
            ok: false,
            message: format!("保存忽略状态失败：{err}"),
        },
    }
}

pub(crate) fn set_scheme_sync_enabled(
    state: &RuntimeState,
    scheme_key: &str,
    enabled: bool,
) -> ActionResult {
    let key = scheme_key.trim();
    if key.is_empty() {
        return ActionResult {
            ok: false,
            message: "缺少方案标识".into(),
        };
    }
    match keytao_app_core::scheme_sync::set_preferences(
        &state.core,
        None,
        Some(key),
        Some(enabled),
        None,
    ) {
        Ok(_) => ActionResult {
            ok: true,
            message: if enabled {
                format!("已将方案 {key} 加入账号自动同步")
            } else {
                format!("已关闭方案 {key} 的账号自动同步")
            },
        },
        Err(err) => ActionResult {
            ok: false,
            message: format!("更新方案同步偏好失败：{err}"),
        },
    }
}

pub(crate) async fn import_local_scheme(
    state: &RuntimeState,
    source_path: &str,
    pick_folder: bool,
    display_name: &str,
) -> ActionResult {
    let resolved_path = if !source_path.trim().is_empty() {
        source_path.trim().to_string()
    } else if pick_folder {
        match pick_folder_dialog("选择本地 Rime 输入方案文件夹").await {
            Ok(p) => p,
            Err(msg) => return ActionResult { ok: false, message: msg },
        }
    } else {
        match pick_file_dialog(
            "选择本地 Rime 方案压缩包 (.zip / .7z)",
            &["zip", "7z"],
        )
        .await
        {
            Ok(p) => p,
            Err(msg) => return ActionResult { ok: false, message: msg },
        }
    };

    let _guard = state.install_lock.lock().await;
    let root = state.host.root.clone();
    if let Err(err) = keytao_app_core::package_migration::ensure_before_write(&state.core, &root).await {
        return ActionResult {
            ok: false,
            message: format!("准备隔离目录失败：{err}"),
        };
    }

    let core = state.core.clone();
    let path_buf = std::path::PathBuf::from(&resolved_path);
    let custom_name = display_name.trim().to_string();
    state
        .events
        .begin("local_import", &format!("正在检测并导入本地方案：{resolved_path}…"));

    let res = tokio::task::spawn_blocking(move || -> Result<Vec<String>, String> {
        let inspection = keytao_app_core::packages::inspect_local_scheme(&core, &path_buf)
            .map_err(|e| e.to_string())?;
        if inspection.groups.is_empty() {
            return Err("未在该路径中检测到可用的 .schema.yaml 方案文件".into());
        }
        let mut imported = Vec::new();
        for (idx, group) in inspection.groups.iter().enumerate() {
            let ids: Vec<String> = group.schemas.iter().map(|s| s.id.clone()).collect();
            if ids.is_empty() {
                continue;
            }
            let name = if idx == 0 && !custom_name.is_empty() {
                custom_name.clone()
            } else {
                group.display_name.clone()
            };
            let key = keytao_app_core::packages::import_local_scheme_selected(
                &core,
                &path_buf,
                &name,
                None,
                Some(&ids),
            )
            .map_err(|e| e.to_string())?;
            imported.push(format!("{name} ({key})"));
        }
        if imported.is_empty() {
            return Err("未导入任何方案".into());
        }
        Ok(imported)
    })
    .await
    .map_err(|e| e.to_string())
    .and_then(|r| r);

    match res {
        Ok(list) => {
            let msg = format!("已导入 {} 个本地方案：{}", list.len(), list.join("、"));
            state.events.finish(true, &msg);
            ActionResult {
                ok: true,
                message: msg,
            }
        }
        Err(err) => {
            let msg = format!("导入本地方案失败：{err}");
            state.events.finish(false, &msg);
            ActionResult {
                ok: false,
                message: msg,
            }
        }
    }
}

pub(crate) async fn export_scheme_zip(state: &RuntimeState, scheme_key: &str) -> ActionResult {
    let safe_name = scheme_key
        .chars()
        .map(|c| if c.is_ascii_alphanumeric() || c == '-' || c == '_' { c } else { '-' })
        .collect::<String>();
    let default_name = format!("{}.zip", if safe_name.is_empty() { "keytao-scheme" } else { &safe_name });
    let dest = match save_file_dialog("导出 Rime 方案包 (.zip)", &default_name).await {
        Ok(p) => p,
        Err(msg) => return ActionResult { ok: false, message: msg },
    };
    let dest_path = if dest.to_ascii_lowercase().ends_with(".zip") {
        std::path::PathBuf::from(dest)
    } else {
        std::path::PathBuf::from(format!("{dest}.zip"))
    };
    let core = state.core.clone();
    let key = scheme_key.to_string();
    let dest_for_msg = dest_path.to_string_lossy().into_owned();
    state
        .events
        .begin_for("export_scheme", scheme_key, &format!("正在导出方案包 {scheme_key}…"));
    match tokio::task::spawn_blocking(move || {
        keytao_app_core::packages::export_scheme_package_zip(&core, &key, &dest_path)
            .map_err(|e| e.to_string())
    })
    .await
    .map_err(|e| e.to_string())
    .and_then(|r| r)
    {
        Ok(()) => {
            let msg = format!("已导出方案包至 {dest_for_msg}");
            state.events.finish(true, &msg);
            ActionResult {
                ok: true,
                message: msg,
            }
        }
        Err(err) => {
            let msg = format!("导出方案包失败：{err}");
            state.events.finish(false, &msg);
            ActionResult {
                ok: false,
                message: msg,
            }
        }
    }
}

pub(crate) fn open_scheme_dir(state: &RuntimeState, scheme_key: &str) -> ActionResult {
    let root = &state.host.root;
    let target = if scheme_key.trim().is_empty() {
        root.clone()
    } else {
        let norm = scheme_key.trim().strip_prefix("builtin/").unwrap_or(scheme_key.trim());
        keytao_core::RuntimeDirs::isolated_user_data_dir(root, norm)
            .filter(|p| p.is_dir())
            .or_else(|| {
                let data_dir = &state.core.env().data_dir;
                ["official", "local", "cloud", "addons"]
                    .iter()
                    .map(|ns| data_dir.join("scheme-packages").join(ns).join(norm))
                    .find(|p| p.is_dir())
            })
            .unwrap_or_else(|| root.clone())
    };
    open_directory_in_os(&target)
}
