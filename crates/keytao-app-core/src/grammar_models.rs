//! Shared Rime `.gram` language model catalog and per-package selection.

use std::{
    collections::BTreeMap,
    fs,
    io,
    path::{Path, PathBuf},
    sync::Arc,
    time::Duration,
};

use keytao_core::runtime_log::AppOperation;
use serde::Serialize;

use crate::{
    Core, CoreError, CoreEvent,
    events::InstallProgress,
    scheme_host::SchemeHost,
    wanxiang::{self, GrammarModel, InstallReceipt, RemotePackage},
};

pub const WANXIANG_HANS_ID: &str = "wanxiang-lts-zh-hans";
pub const WANXIANG_HANT_ID: &str = "wanxiang-lts-zh-hant";
pub const OCTAGRAM_HANS_ID: &str = "zh-hans-t-essay-bgw";
pub const OCTAGRAM_HANT_ID: &str = "zh-hant-t-essay-bgw";
pub const MODELS_DIR: &str = "models";
pub use keytao_core::library_usage::RERANKER_ID;
// Native ime_lm filters default to sentence-model.safetensors. Only schemas
// selected in KeyTao should resolve the downloaded weights.
pub(crate) const RERANKER_RUNTIME_FILE: &str = keytao_core::MANAGED_SENTENCE_MODEL_FILE;
const RERANKER_SHA256: &str = "86ac529510cb3b4968a5e6ade83ec8080f5b34a0a681e75c362accbbd387d1c1";

pub(crate) fn store_relative_path(file_name: &str) -> String {
    format!("{MODELS_DIR}/{file_name}")
}

/// Migrates a legacy managed `.gram` placed directly under `root/` into `root/models/`
/// so Rime never sees unrequested `.gram` files at the control root.
pub(crate) fn migrate_legacy_root_model(root: &Path, file_name: &str, manifest_file: &str) {
    let Ok(legacy) = wanxiang::safe_target(root, file_name) else {
        return;
    };
    let Ok(manifest) = wanxiang::safe_target(root, manifest_file) else {
        return;
    };
    let Ok(stored) = wanxiang::safe_target(root, &store_relative_path(file_name)) else {
        return;
    };
    if !legacy.is_file() {
        return;
    }
    let Some(owner) = fs::read(manifest).ok()
        .and_then(|bytes| serde_json::from_slice::<GrammarModel>(&bytes).ok())
    else { return };
    let matches_owner = |path: &Path| {
        fs::metadata(path).is_ok_and(|meta| meta.len() == owner.size)
            && wanxiang::fingerprint(path).is_ok_and(|(sha, _)| sha == owner.sha256)
    };
    if matches_owner(&legacy)
        && wanxiang::link_or_copy_grammar(&legacy, &stored).is_ok()
        && (wanxiang::same_file_identity(&legacy, &stored) || matches_owner(&stored))
    {
        let _ = fs::remove_file(&legacy);
    }
}

const WANXIANG_RELEASE_API: &str =
    "https://api.github.com/repos/amzxyz/rime-wanxiang-data/releases/tags/LTS";

#[derive(Clone, Copy, Debug)]
pub struct GrammarModelSpec {
    pub id: &'static str,
    pub file_name: &'static str,
    pub manifest_file: &'static str,
    pub name: &'static str,
    pub short_name: &'static str,
    pub description: &'static str,
    pub repo_url: &'static str,
    pub release_api: Option<&'static str>,
    pub download_url: &'static str,
    pub default_size: u64,
    pub default_version: &'static str,
    pub wanxiang_tuned: bool,
}

pub const CATALOG: &[GrammarModelSpec] = &[
    GrammarModelSpec {
        id: WANXIANG_HANS_ID,
        file_name: "wanxiang-lts-zh-hans.gram",
        manifest_file: ".keytao-wanxiang-grammar.json",
        name: "万象语法模型（简体）",
        short_name: "万象·简体",
        description: "简体大语料模型，整句与长句准确率高，适合万象、雾凇、白霜及各类双拼主力使用。",
        repo_url: "https://github.com/amzxyz/rime-wanxiang-data",
        release_api: Some(WANXIANG_RELEASE_API),
        download_url: "https://github.com/amzxyz/rime-wanxiang-data/releases/download/LTS/wanxiang-lts-zh-hans.gram",
        default_size: 390_786_092,
        default_version: "LTS",
        wanxiang_tuned: true,
    },
    GrammarModelSpec {
        id: WANXIANG_HANT_ID,
        file_name: "wanxiang-lts-zh-hant.gram",
        manifest_file: ".keytao-grammar-wanxiang-lts-zh-hant.json",
        name: "万象语法模型（繁体）",
        short_name: "万象·繁体",
        description: "万象同源繁体大语料模型，适合繁体拼音、注音、仓颉等繁体整句输入场景。",
        repo_url: "https://github.com/amzxyz/rime-wanxiang-data",
        release_api: Some(WANXIANG_RELEASE_API),
        download_url: "https://github.com/amzxyz/rime-wanxiang-data/releases/download/LTS/wanxiang-lts-zh-hant.gram",
        default_size: 409_859_116,
        default_version: "LTS",
        wanxiang_tuned: true,
    },
    GrammarModelSpec {
        id: OCTAGRAM_HANS_ID,
        file_name: "zh-hans-t-essay-bgw.gram",
        manifest_file: ".keytao-grammar-zh-hans-t-essay-bgw.json",
        name: "八股文·简体词级（Rime 官方）",
        short_name: "八股文·简体",
        description: "Rime 官方轻量简体词级模型，体积小、内存与流量占用低，适合移动端或轻量整句纠错。",
        repo_url: "https://github.com/lotem/rime-octagram-data",
        release_api: None,
        download_url: "https://raw.githubusercontent.com/lotem/rime-octagram-data/hans/zh-hans-t-essay-bgw.gram",
        default_size: 40_925_228,
        default_version: "hans",
        wanxiang_tuned: false,
    },
    GrammarModelSpec {
        id: OCTAGRAM_HANT_ID,
        file_name: "zh-hant-t-essay-bgw.gram",
        manifest_file: ".keytao-grammar-zh-hant-t-essay-bgw.json",
        name: "八股文·繁体词级（Rime 官方）",
        short_name: "八股文·繁体",
        description: "Rime 官方轻量繁体词级模型，搭配朙月、地球拼音等繁体方案开箱即用。",
        repo_url: "https://github.com/lotem/rime-octagram-data",
        release_api: None,
        download_url: "https://raw.githubusercontent.com/lotem/rime-octagram-data/hant/zh-hant-t-essay-bgw.gram",
        default_size: 41_415_724,
        default_version: "hant",
        wanxiang_tuned: false,
    },
];

pub const RERANKER: GrammarModelSpec = GrammarModelSpec {
    id: RERANKER_ID,
    file_name: "sentence-model.safetensors",
    manifest_file: "models/.keytao-metasequoia-4m.json",
    name: "水杉候选重排",
    short_name: "水杉候选重排",
    description: "适合简体全拼、双拼整句。首选为自动组句时，根据上文在多个完整候选中择优。精确命中的词条保留原序。可与语法模型同时开启。",
    repo_url: "https://github.com/metasequoiaime/chinese-ime-lm",
    release_api: None,
    download_url: "https://github.com/metasequoiaime/chinese-ime-lm/releases/download/model-v1/sentence-model.safetensors",
    default_size: 4_486_280,
    default_version: "model-v1",
    wanxiang_tuned: false,
};

pub fn find_spec(id: &str) -> Option<&'static GrammarModelSpec> {
    CATALOG.iter().find(|spec| spec.id == id)
}

pub(crate) fn managed_patch_for(id: &str) -> Option<String> {
    let spec = find_spec(id)?;
    if spec.wanxiang_tuned {
        Some(format!(
            "{{grammar/language: {}, grammar/collocation_max_length: 6, grammar/collocation_min_length: 2, grammar/collocation_penalty: -14, grammar/non_collocation_penalty: -6, grammar/weak_collocation_penalty: -100, grammar/rear_penalty: -18, translator/contextual_suggestions: true, translator/max_homophones: 8, translator/max_homographs: 7}}",
            spec.id
        ))
    } else {
        Some(format!(
            "{{grammar/language: {}, grammar/collocation_max_length: 5, grammar/collocation_min_length: 2, translator/contextual_suggestions: true, translator/max_homophones: 7, translator/max_homographs: 7}}",
            spec.id
        ))
    }
}

#[derive(Debug, Serialize)]
pub struct GrammarModelItem {
    pub id: String,
    pub name: String,
    pub short_name: String,
    pub description: String,
    pub repo_url: String,
    pub installed: bool,
    pub version: String,
    pub size: u64,
}

#[derive(Debug, Serialize)]
pub struct GrammarModelsOverview {
    pub available: bool,
    pub models: Vec<GrammarModelItem>,
    pub package_models: BTreeMap<String, String>,
    pub reranker_packages: std::collections::BTreeSet<String>,
    pub schema_models: BTreeMap<String, BTreeMap<String, String>>,
    pub reranker_schemas: BTreeMap<String, std::collections::BTreeSet<String>>,
    pub migration_errors: Vec<String>,
}

pub(crate) fn downloadable_spec(id: &str) -> Option<&'static GrammarModelSpec> {
    if id == RERANKER_ID { Some(&RERANKER) } else { find_spec(id) }
}

pub(crate) fn model_path(root: &Path, id: &str) -> Option<PathBuf> {
    let spec = downloadable_spec(id)?;
    if id == RERANKER_ID {
        let path = wanxiang::safe_target(root, &store_relative_path(spec.file_name)).ok()?;
        return verified_reranker(&path).then_some(path);
    }
    if spec.id == WANXIANG_HANS_ID {
        return wanxiang::shared_grammar_model_path(root);
    }
    migrate_legacy_root_model(root, spec.file_name, spec.manifest_file);
    let stored = wanxiang::safe_target(root, &store_relative_path(spec.file_name)).ok()?;
    if fs::metadata(&stored).is_ok_and(|meta| meta.is_file() && meta.len() > 0) {
        return Some(stored);
    }
    None
}

pub(crate) fn verified_reranker(path: &Path) -> bool {
    fs::symlink_metadata(path).is_ok_and(|m| m.is_file() && m.len() == RERANKER.default_size)
        && wanxiang::fingerprint(path).is_ok_and(|(hash, _)| hash == RERANKER_SHA256)
}

fn read_model_manifest(root: &Path, spec: &GrammarModelSpec) -> Result<Option<GrammarModel>, String> {
    let path = wanxiang::safe_target(root, spec.manifest_file)?;
    let bytes = match fs::read(&path) {
        Ok(bytes) => bytes,
        Err(error) if error.kind() == io::ErrorKind::NotFound => return Ok(None),
        Err(error) => return Err(format!("读取语法模型记录失败：{error}")),
    };
    let model: GrammarModel =
        serde_json::from_slice(&bytes).map_err(|error| format!("语法模型记录损坏：{error}"))?;
    if model.size == 0 || model.size > wanxiang::MAX_GRAMMAR_BYTES || !wanxiang::valid_hash(&model.sha256) {
        return Err("语法模型安装记录无效".into());
    }
    Ok(Some(model))
}

fn write_model_manifest(
    root: &Path,
    spec: &GrammarModelSpec,
    model: Option<&GrammarModel>,
) -> Result<(), String> {
    let path = wanxiang::safe_target(root, spec.manifest_file)?;
    if let Some(model) = model {
        let bytes = serde_json::to_vec_pretty(model).map_err(|error| error.to_string())?;
        crate::scheme_files::write_file_atomic(&path, &bytes)
            .map_err(|error| format!("保存语法模型记录失败：{error}"))?;
    } else {
        match fs::remove_file(&path) {
            Ok(()) => {}
            Err(error) if error.kind() == io::ErrorKind::NotFound => {}
            Err(error) => return Err(format!("删除语法模型记录失败：{error}")),
        }
    }
    Ok(())
}

fn remove_owned_model_file(target: &Path, shared_path: Option<&Path>, shared_model: Option<&GrammarModel>) {
    if !fs::symlink_metadata(&target).is_ok_and(|meta| meta.is_file()) {
        return;
    }
    let matches_shared = shared_path.is_some_and(|shared| wanxiang::same_file_identity(shared, &target))
        || shared_model.is_some_and(|model| {
            wanxiang::fingerprint(&target)
                .ok()
                .is_some_and(|(sha, size)| sha == model.sha256 && size == model.size)
        });
    if matches_shared {
        let _ = fs::remove_file(&target);
    }
}

pub(crate) fn prune_runtime_link(root: &Path, runtime: &Path, spec: &GrammarModelSpec, file_name: &str) {
    let target = runtime.join(file_name);
    if target.is_file() {
        remove_owned_model_file(&target, model_path(root, spec.id).as_deref(),
            read_model_manifest(root, spec).ok().flatten().as_ref());
    }
}

pub fn status(core: &Core, root: &Path) -> Result<GrammarModelsOverview, CoreError> {
    let result = || -> Result<_, String> {
        let available = wanxiang::grammar_supported();
        let (schema_models, reranker_schemas, migration_errors) = crate::runtime_materialize::resolve_model_settings(core, root)
            .map_err(|error| error.to_string())?;
        let package_models = crate::runtime_materialize::all_package_grammar_models(root)
            .map_err(|error| error.to_string())?;
        let mut models = Vec::with_capacity(CATALOG.len());
        let reranker_packages = crate::runtime_materialize::reranker_packages(root)
            .map_err(|error| error.to_string())?;
        for spec in CATALOG.iter().chain(keytao_core::ime_lm_available().then_some(&RERANKER)) {
            if spec.id == WANXIANG_HANS_ID {
                let wx = wanxiang::grammar_status_for(core, root)
                    .map_err(|error| error.to_string())?;
                models.push(GrammarModelItem {
                    id: spec.id.into(),
                    name: spec.name.into(),
                    short_name: spec.short_name.into(),
                    description: spec.description.into(),
                    repo_url: spec.repo_url.into(),
                    installed: wx.installed,
                    version: wx.version,
                    size: if wx.installed { wx.size } else { spec.default_size },
                });
                continue;
            }
            if spec.id != RERANKER_ID {
                migrate_legacy_root_model(root, spec.file_name, spec.manifest_file);
            }
            let path = wanxiang::safe_target(root, &store_relative_path(spec.file_name))?;
            let size = match fs::metadata(&path) {
                Ok(meta) if meta.is_file() => meta.len(),
                Ok(_) => return Err(format!("语法模型路径不是文件：{}", spec.file_name)),
                Err(error) if error.kind() == io::ErrorKind::NotFound => 0,
                Err(error) => return Err(format!("读取语法模型失败：{error}")),
            };
            let manifest = read_model_manifest(root, spec)?;
            let installed = size > 0 && (spec.id != RERANKER_ID || verified_reranker(&path));
            models.push(GrammarModelItem {
                id: spec.id.into(),
                name: spec.name.into(),
                short_name: spec.short_name.into(),
                description: spec.description.into(),
                repo_url: spec.repo_url.into(),
                installed,
                version: manifest.map_or_else(String::new, |m| m.version),
                size: if installed { size } else { spec.default_size },
            });
        }
        Ok(GrammarModelsOverview {
            available,
            models,
            package_models,
            reranker_packages,
            schema_models,
            reranker_schemas,
            migration_errors,
        })
    };
    result().map_err(CoreError::Other)
}

pub(crate) fn release_asset_package(json: &str, spec: &GrammarModelSpec) -> Result<RemotePackage, String> {
    let release: serde_json::Value =
        serde_json::from_str(json).map_err(|error| error.to_string())?;
    let asset = release["assets"]
        .as_array()
        .into_iter()
        .flatten()
        .find(|asset| asset["name"].as_str() == Some(spec.file_name))
        .ok_or_else(|| format!("语法模型发布包不存在：{}", spec.file_name))?;
    let size = asset["size"]
        .as_u64()
        .filter(|size| *size > 0 && *size <= wanxiang::MAX_GRAMMAR_BYTES)
        .ok_or("语法模型发布大小无效")?;
    Ok(RemotePackage {
        version: format!(
            "{}@{}",
            spec.default_version,
            asset["updated_at"].as_str().unwrap_or("unknown")
        ),
        source: spec.release_api.unwrap_or(spec.download_url).into(),
        download_url: spec.download_url.into(),
        download_bytes: Some(size),
    })
}

async fn download_spec_model(
    core: &Core,
    root: &Path,
    spec: &GrammarModelSpec,
    cancel: &mut tokio::sync::watch::Receiver<u64>,
) -> Result<(tempfile::TempPath, RemotePackage), String> {
    let _operation = AppOperation::start("download_grammar_model");
    wanxiang::verify_disk_space(wanxiang::available_disk_space(root)?, spec.default_size)?;
    let mut package = if let Some(api) = spec.release_api {
        let lookup = tokio::select! {
            biased;
            _ = cancel.changed() => return Err(crate::download::DOWNLOAD_CANCELLED.into()),
            result = wanxiang::github_text(api) => result.and_then(|json| release_asset_package(&json, spec)),
        };
        lookup.unwrap_or_else(|error| {
            tracing::warn!(model = spec.id, %error, "Grammar release lookup failed; requiring Content-Length");
            RemotePackage {
                version: spec.default_version.into(),
                source: api.into(),
                download_url: spec.download_url.into(),
                download_bytes: None,
            }
        })
    } else {
        RemotePackage {
            version: spec.default_version.into(),
            source: spec.download_url.into(),
            download_url: spec.download_url.into(),
            download_bytes: (spec.id == RERANKER_ID).then_some(spec.default_size),
        }
    };
    let client = wanxiang::addon_client(Duration::from_secs(24 * 60 * 60), true)?;
    let response = tokio::select! {
        biased;
        _ = cancel.changed() => return Err(crate::download::DOWNLOAD_CANCELLED.into()),
        response = client.get(&package.download_url).send() => response
            .map_err(|error| format!("语法模型下载失败：{error}"))?
            .error_for_status()
            .map_err(|error| format!("语法模型下载失败：{error}"))?,
    };
    let expected = package
        .download_bytes
        .or(response.content_length())
        .ok_or("语法模型下载缺少可校验的文件大小")?;
    if response
        .content_length()
        .is_some_and(|size| size != expected)
    {
        return Err("语法模型发布大小与下载大小不符".into());
    }
    wanxiang::verify_disk_space(wanxiang::available_disk_space(root)?, expected)?;
    package.download_bytes = Some(expected);
    let path = wanxiang::save_grammar_stream(
        root,
        response.bytes_stream(),
        expected,
        cancel,
        &|percent, message| {
            core.emit(CoreEvent::InstallProgress(InstallProgress {
                stage: "wanxiang-grammar-download".into(),
                percent: u32::from(percent),
                message: message.into(),
            }));
        },
    )
    .await?;
    Ok((path, package))
}

pub async fn manage_model(
    core: &Arc<Core>,
    model_id: &str,
    installed: bool,
    host: &impl SchemeHost,
) -> Result<GrammarModelsOverview, CoreError> {
    let spec = downloadable_spec(model_id)
        .ok_or_else(|| CoreError::Other(format!("不支持的语法模型：{model_id}")))?;
    let result: Result<_, String> = async {
        let reranker = spec.id == RERANKER_ID;
        let supported = if reranker { keytao_core::ime_lm_available() } else { wanxiang::grammar_supported() };
        if installed && !supported {
            return Err("当前平台未加载语法模型插件".into());
        }
        let root = host.user_root()?;
        if installed {
            crate::deploy::ensure_not_using_libjd(core, &root)
                .map_err(|error| error.to_string())?;
        }
        crate::package_migration::ensure_before_write(core, &root)
            .await
            .map_err(|error| error.to_string())?;
        if spec.id == WANXIANG_HANS_ID {
            wanxiang::migrate_isolated_grammar(core, &root)?;
        }
        let mut cancel = core.download_cancel.subscribe();
        cancel.borrow_and_update();
        core.emit(CoreEvent::InstallProgress(InstallProgress {
            stage: "wanxiang-grammar-download".into(),
            percent: 0,
            message: if installed {
                format!("正在准备{}…", spec.short_name)
            } else {
                format!("正在删除{}…", spec.short_name)
            },
        }));

        if !reranker {
            migrate_legacy_root_model(&root, spec.file_name, spec.manifest_file);
        }
        let relative_path = store_relative_path(spec.file_name);
        let target_path = wanxiang::safe_target(&root, &relative_path)?;
        if installed {
            let mut receipt = InstallReceipt::new(&root)?;
            let model = if target_path.is_file() {
                let (sha256, size) = wanxiang::fingerprint(&target_path)?;
                if reranker && (sha256 != RERANKER_SHA256 || size != spec.default_size) {
                    return Err("已有水杉模型与发行文件不符，已保留原文件".into());
                }
                wanxiang::verify_download_with_limit(size, Some(size), wanxiang::MAX_GRAMMAR_BYTES)?;
                read_model_manifest(&root, spec)?.unwrap_or(GrammarModel {
                    version: "local".into(),
                    size,
                    sha256,
                })
            } else {
                let (path, package) = download_spec_model(core, &receipt.work, spec, &mut cancel).await?;
                if cancel.has_changed().unwrap_or(false) {
                    return Err(crate::download::DOWNLOAD_CANCELLED.into());
                }
                let (sha256, size) = wanxiang::fingerprint(path.as_ref())?;
                if reranker && (sha256 != RERANKER_SHA256 || size != spec.default_size) {
                    return Err("水杉候选重排模型校验失败".into());
                }
                wanxiang::verify_download_with_limit(
                    size,
                    package.download_bytes,
                    wanxiang::MAX_GRAMMAR_BYTES,
                )?;
                receipt.replace(&relative_path, path.as_ref(), sha256.clone())?;
                GrammarModel {
                    version: package.version,
                    size,
                    sha256,
                }
            };
            write_model_manifest(&root, spec, Some(&model))?;
            receipt.finish()?;
            for pkg in crate::runtime_materialize::installed_packages_using_grammar_model(
                core, &root, spec.id,
            )
            .map_err(|error| error.to_string())?
            {
                core.emit(CoreEvent::InstallProgress(InstallProgress {
                    stage: "wanxiang-grammar-deploy".into(),
                    percent: 95,
                    message: format!("正在部署 {pkg}…"),
                }));
                host.deploy_package(&pkg).await?;
            }
        } else {
            let known_model = read_model_manifest(&root, spec)?;
            let affected = crate::runtime_materialize::installed_packages_using_grammar_model(
                core, &root, spec.id,
            )
            .map_err(|error| error.to_string())?;
            if target_path.is_file() && !known_model.as_ref().is_some_and(|model| {
                wanxiang::fingerprint(&target_path)
                    .is_ok_and(|(sha, size)| sha == model.sha256 && size == model.size)
            }) {
                return Err("语法模型已修改或没有所有权记录，已保留原文件".into());
            }
            if spec.id == WANXIANG_HANS_ID && wanxiang::legacy_grammar_needs_redeploy(core, &root)? {
                host.deploy_package(wanxiang::SCHEMA_ID).await?;
            }
            for pkg in affected {
                core.emit(CoreEvent::InstallProgress(InstallProgress {
                    stage: "wanxiang-grammar-deploy".into(),
                    percent: 95,
                    message: format!("正在重新部署 {pkg}…"),
                }));
                let ids = crate::runtime_materialize::available_schema_ids(core, &root, &pkg).map_err(|e| e.to_string())?;
                let previous = crate::runtime_materialize::choices_for(&root, &pkg, &ids).map_err(|e| e.to_string())?;
                let mut next = previous.clone();
                if reranker { next.rerankers.clear(); } else { next.models.retain(|_, id| id != spec.id); }
                deploy_choices(&root, &pkg, &previous, &next, host).await.map_err(|e| e.to_string())?;
            }
            crate::runtime_materialize::forget_uninstalled_model(&root, spec.id).map_err(|e| e.to_string())?;
            if target_path.is_file() {
                fs::remove_file(&target_path)
                    .map_err(|error| format!("删除语法模型失败：{error}"))?;
            }
            write_model_manifest(&root, spec, None)?;
        }

        core.emit(CoreEvent::InstallProgress(InstallProgress {
            stage: "done".into(),
            percent: 100,
            message: if installed {
                format!("{}已安装", spec.short_name)
            } else {
                format!("{}已删除", spec.short_name)
            },
        }));
        status(core, &root).map_err(|error| error.to_string())
    }
    .await;
    result.map_err(CoreError::Other)
}

pub async fn refresh_schema_model_status(
    core: &Core, root: &Path, host: &impl SchemeHost,
) -> Result<GrammarModelsOverview, CoreError> {
    use crate::runtime_materialize as runtime;
    let mut overview = status(core, root)?;
    for key in runtime::pending_model_deployments(root)? {
        let deploy = async {
            if runtime::package_installed(core, root, &key)? {
                let deployed = runtime::choices_for(root, &key, &[])?;
                host.deploy_package(&key).await.map_err(CoreError::Other)?;
                runtime::finish_model_migration(root, &key, &deployed)?;
            }
            Ok::<(), CoreError>(())
        }.await;
        if let Err(error) = deploy {
            overview.migration_errors.push(format!("{key}：{error}"));
        }
    }
    Ok(overview)
}

fn schema_for_edit(
    core: &Core, root: &Path, key: &str, requested: Option<&str>,
) -> Result<(String, crate::runtime_materialize::ModelChoices), CoreError> {
    use crate::runtime_materialize as runtime;
    if key == crate::addon::EASY_EN_ADDON_ID || !runtime::package_installed(core, root, key)? {
        return Err(CoreError::Other("请选择已安装的独立 Rime 方案".into()));
    }
    let ids = runtime::available_schema_ids(core, root, key)?;
    let id = match requested {
        Some(id) if ids.iter().any(|candidate| candidate == id) => id.to_owned(),
        Some(_) => return Err(CoreError::Other("所选输入方案不在当前方案包中或未启用".into())),
        None => runtime::preferred_schema(root, key, &ids)
            .ok_or_else(|| CoreError::Other("没有可用的输入方案".into()))?,
    };
    Ok((id, runtime::choices_for(root, key, &ids)?))
}

pub async fn set_schema_reranker(
    core: &Core, key: &str, schema_id: &str, enabled: bool, host: &impl SchemeHost,
) -> Result<GrammarModelsOverview, CoreError> {
    set_reranker(core, key, Some(schema_id), enabled, host).await
}

pub async fn set_package_reranker(
    core: &Core, key: &str, enabled: bool, host: &impl SchemeHost,
) -> Result<GrammarModelsOverview, CoreError> {
    set_reranker(core, key, None, enabled, host).await
}

async fn set_reranker(
    core: &Core, key: &str, schema_id: Option<&str>, enabled: bool, host: &impl SchemeHost,
) -> Result<GrammarModelsOverview, CoreError> {
    let root = host.user_root().map_err(CoreError::Other)?;
    crate::deploy::ensure_not_using_libjd(core, &root)?;
    crate::package_migration::ensure_before_write(core, &root).await?;
    let (id, previous) = schema_for_edit(core, &root, key, schema_id)?;
    if enabled && (!keytao_core::ime_lm_available() || model_path(&root, RERANKER_ID).is_none()) {
        return Err(CoreError::Other("启用前需安装水杉插件和候选重排模型".into()));
    }
    let mut next = previous.clone();
    if enabled { next.rerankers.insert(id); } else { next.rerankers.remove(&id); }
    deploy_choices(&root, key, &previous, &next, host).await?;
    if enabled && previous != next {
        keytao_core::library_usage::model_enabled(&root, RERANKER_ID);
    }
    status(core, &root)
}

pub async fn set_schema_model(
    core: &Core, key: &str, schema_id: &str, model_id: Option<&str>, host: &impl SchemeHost,
) -> Result<GrammarModelsOverview, CoreError> {
    set_model(core, key, Some(schema_id), model_id, host).await
}

pub async fn set_package_model(
    core: &Core, key: &str, model_id: Option<&str>, host: &impl SchemeHost,
) -> Result<GrammarModelsOverview, CoreError> {
    set_model(core, key, None, model_id, host).await
}

async fn set_model(
    core: &Core, key: &str, schema_id: Option<&str>, model_id: Option<&str>, host: &impl SchemeHost,
) -> Result<GrammarModelsOverview, CoreError> {
    let root = host.user_root().map_err(CoreError::Other)?;
    crate::deploy::ensure_not_using_libjd(core, &root)?;
    crate::package_migration::ensure_before_write(core, &root).await?;
    let (id, previous) = schema_for_edit(core, &root, key, schema_id)?;
    if key == wanxiang::SCHEMA_ID || (model_id == Some(WANXIANG_HANS_ID) && model_path(&root, WANXIANG_HANS_ID).is_none()) {
        wanxiang::migrate_isolated_grammar(core, &root).map_err(CoreError::Other)?;
    }
    let mut next = previous.clone();
    if let Some(model) = model_id {
        let spec = find_spec(model).ok_or_else(|| CoreError::Other(format!("不支持的语法模型：{model}")))?;
        if !wanxiang::grammar_supported() { return Err(CoreError::Other("当前平台未加载语法模型插件".into())); }
        if model_path(&root, model).is_none() {
            return Err(CoreError::Other(format!("请先在「语法模型」中下载{}", spec.name)));
        }
        next.models.insert(id, model.into());
    } else {
        next.models.remove(&id);
    }
    if key == wanxiang::SCHEMA_ID && model_id.is_none() && previous == next
        && wanxiang::legacy_grammar_needs_redeploy(core, &root).map_err(CoreError::Other)? {
        host.deploy_package(key).await.map_err(CoreError::Other)?;
    }
    deploy_choices(&root, key, &previous, &next, host).await?;
    if let Some(model) = model_id && previous != next {
        keytao_core::library_usage::model_enabled(&root, model);
    }
    status(core, &root)
}

async fn deploy_choices(
    root: &Path, key: &str, previous: &crate::runtime_materialize::ModelChoices,
    next: &crate::runtime_materialize::ModelChoices, host: &impl SchemeHost,
) -> Result<(), CoreError> {
    use crate::runtime_materialize as runtime;
    let changed = runtime::set_choices(root, key, previous, next)?;
    if !changed && !runtime::pending_model_deployments(root)?.contains(key) { return Ok(()); }
    if let Err(error) = host.deploy_package(key).await {
        runtime::set_choices(root, key, next, previous)?;
        host.deploy_package(key).await.map_err(|restore| CoreError::Other(format!("{error}；恢复原部署失败：{restore}")))?;
        runtime::finish_model_migration(root, key, previous)?;
        return Err(CoreError::Other(error));
    }
    runtime::finish_model_migration(root, key, next)?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use keytao_core::RuntimeDirs;

    #[cfg(all(not(target_os = "ios"), any(target_os = "macos", target_os = "linux")))]
    #[tokio::test]
    async fn schema_model_migration_and_switching_compile_each_child_independently() {
        use crate::scheme_host::tests::AddonHost;
        use std::sync::atomic::Ordering;

        let temp = tempfile::tempdir().unwrap();
        let root = temp.path();
        let host = AddonHost::new(root);
        host.write_bundled_keytao();
        let key = "builtin/keytao";
        let a = "keytao";
        let b = "keytao-yjl";
        let shared = crate::deploy::deploy_shared_data_dir(&host.core, root);
        let defaults = shared.join("default.yaml");
        let data = fs::read_to_string(&defaults).unwrap().replace("  - schema: keytao\n", "  - schema: keytao\n  - schema: keytao-yjl\n");
        fs::write(defaults, data).unwrap();
        let grammar = OCTAGRAM_HANS_ID;
        let a_schema = shared.join(format!("{a}.schema.yaml"));
        let source = format!("{}layout: {{grammar: {{language: {grammar}}}}}\ngrammar: {{__include: layout/grammar}}\n", fs::read_to_string(&a_schema).unwrap());
        fs::write(&a_schema, &source).unwrap();
        fs::write(shared.join(format!("{b}.schema.yaml")), source.replace("schema_id: keytao,", "schema_id: keytao-yjl,")).unwrap();
        let spec = find_spec(grammar).unwrap();
        let weights = root.join(store_relative_path(spec.file_name));
        fs::create_dir_all(weights.parent().unwrap()).unwrap();
        fs::write(&weights, b"fixture weights").unwrap();
        manage_model(&host.core, grammar, true, &host).await.unwrap();
        let runtime = RuntimeDirs::isolated_user_data_dir(root, key).unwrap();
        fs::create_dir_all(&runtime).unwrap();
        fs::write(runtime.join(".keytao-current-schema"), b).unwrap();
        let old = crate::managed_custom::set_patch("", "wanxiang-grammar", Some(&managed_patch_for(grammar).unwrap())).unwrap();
        for id in [a, b] {
            fs::write(runtime.join(format!("{id}.custom.yaml")), &old).unwrap();
        }
        fs::write(root.join(RuntimeDirs::SETTINGS_FILE), serde_json::json!({
            "package_grammar_models": {key: grammar}, "unrelated": "keep"
        }).to_string()).unwrap();
        let compiled = |schema: &str| -> serde_yaml::Value {
            serde_yaml::from_slice(&fs::read(runtime.join(format!("build/{schema}.schema.yaml"))).unwrap()).unwrap()
        };
        host.fail_deploys.store(1, Ordering::SeqCst);
        let pending = refresh_schema_model_status(&host.core, root, &host).await.unwrap();
        assert_eq!(pending.migration_errors.len(), 1);
        let migrated = refresh_schema_model_status(&host.core, root, &host).await.unwrap();
        assert!(migrated.migration_errors.is_empty());
        assert_eq!(migrated.schema_models[key], BTreeMap::from([(b.to_owned(), grammar.into())]));
        assert_eq!(compiled(a)["grammar"]["language"].as_str(), Some(""));
        assert_eq!(compiled(b)["grammar"]["language"].as_str(), Some(grammar));
        fs::write(runtime.join(".keytao-current-schema"), a).unwrap();
        assert_eq!(status(&host.core, root).unwrap().schema_models, migrated.schema_models);
        assert!(set_schema_model(&host.core, key, "foreign", Some(grammar), &host).await.is_err());

        set_schema_model(&host.core, key, a, Some(grammar), &host).await.unwrap();
        set_schema_model(&host.core, key, a, Some(grammar), &host).await.unwrap();
        let usage = serde_json::from_slice::<serde_json::Value>(&fs::read(root.join(".keytao-library-usage.json")).unwrap()).unwrap();
        assert_eq!(usage["models"][grammar], 1);
        assert!(crate::package_orphans::report(&host.core, root).unwrap().files.iter()
            .all(|file| !file.path.starts_with(".keytao-library-usage.")));
        // Simulate a process exit after persisting a user edit but before deploy.
        let before = crate::runtime_materialize::choices_for(root, key, &[]).unwrap();
        let mut after = before.clone();
        after.models.remove(b);
        crate::runtime_materialize::set_choices(root, key, &before, &after).unwrap();
        assert!(crate::runtime_materialize::pending_model_deployments(root).unwrap().contains(key));
        assert_eq!(compiled(b)["grammar"]["language"].as_str(), Some(grammar));
        let recovered = refresh_schema_model_status(&host.core, root, &host).await.unwrap();
        assert!(recovered.migration_errors.is_empty());
        assert!(!crate::runtime_materialize::pending_model_deployments(root).unwrap().contains(key));
        assert!(runtime.join(spec.file_name).is_file());
        assert_eq!(compiled(a)["grammar"]["language"].as_str(), Some(grammar));
        assert_eq!(compiled(b)["grammar"]["language"].as_str(), Some(""));
        let other = find_spec(WANXIANG_HANS_ID).unwrap();
        fs::write(root.join(store_relative_path(other.file_name)), b"other weights").unwrap();
        manage_model(&host.core, other.id, true, &host).await.unwrap();
        set_schema_model(&host.core, key, b, Some(other.id), &host).await.unwrap();
        manage_model(&host.core, grammar, false, &host).await.unwrap();
        assert_eq!(compiled(a)["grammar"]["language"].as_str(), Some(""));
        assert_eq!(compiled(b)["grammar"]["language"].as_str(), Some(other.id));
        assert!(!runtime.join(spec.file_name).exists());
        assert!(runtime.join(other.file_name).is_file());
        assert_eq!(serde_json::from_slice::<serde_json::Value>(&fs::read(root.join(RuntimeDirs::SETTINGS_FILE)).unwrap()).unwrap()["unrelated"], "keep");

        if let Some(weights) = std::env::var_os("KEYTAO_TEST_RERANKER_WEIGHTS") {
            fs::copy(weights, root.join(store_relative_path(RERANKER.file_name))).unwrap();
            manage_model(&host.core, RERANKER_ID, true, &host).await.unwrap();
            let native = fs::read_to_string(&a_schema).unwrap().replace("engine: {translators: [table_translator]}", "engine: {translators: [table_translator], filters: [ime_lm_filter]}");
            fs::write(&a_schema, &native).unwrap();
            // Replace A's native filter list and append the same filter in B's
            // custom patch. Both configurations must yield exactly one filter.
            let replace = "patch:\n  engine/filters: [uniquifier]\n";
            let append = "patch:\n  engine/filters/+: [uniquifier, ime_lm_filter]\n";
            fs::write(runtime.join(format!("{a}.custom.yaml")), replace).unwrap();
            fs::write(runtime.join(format!("{b}.custom.yaml")), append).unwrap();
            let count_filter = |id: &str, name: &str| compiled(id)["engine"]["filters"]
                .as_sequence().unwrap().iter().filter(|filter| filter.as_str() == Some(name)).count();
            // Previous versions linked this basename, which every native ime_lm
            // filter resolves by default. The new deployment retires that link.
            fs::hard_link(root.join(store_relative_path(RERANKER.file_name)), runtime.join(RERANKER.file_name)).unwrap();
            set_schema_reranker(&host.core, key, a, true, &host).await.unwrap();
            assert_eq!(compiled(a)["ime_lm_filter"]["model"].as_str(), Some(RERANKER_RUNTIME_FILE));
            assert_eq!(count_filter(a, "ime_lm_filter@ime_lm_filter"), 1);
            assert_eq!(count_filter(a, "ime_lm_filter"), 0);
            assert_eq!(count_filter(a, "uniquifier"), 1, "{}", fs::read_to_string(runtime.join(format!("{a}.custom.yaml"))).unwrap());
            assert!(compiled(b)["ime_lm_filter"]["model"].is_null());
            assert!(compiled(b)["engine"]["filters"].as_sequence().unwrap().iter().any(|f| f.as_str() == Some("ime_lm_filter")));
            assert!(!runtime.join(RERANKER.file_name).exists());
            assert!(runtime.join(RERANKER_RUNTIME_FILE).exists());
            set_schema_reranker(&host.core, key, b, true, &host).await.unwrap();
            assert_eq!(count_filter(b, "ime_lm_filter@ime_lm_filter"), 1);
            assert_eq!(count_filter(b, "ime_lm_filter"), 0);
            assert_eq!(count_filter(b, "uniquifier"), 1);
            // A package update may now also ship the filter B already appends.
            fs::write(shared.join(format!("{b}.schema.yaml")), native.replace("schema_id: keytao,", "schema_id: keytao-yjl,")).unwrap();
            set_schema_reranker(&host.core, key, a, false, &host).await.unwrap();
            assert_eq!(count_filter(b, "ime_lm_filter@ime_lm_filter"), 1, "{}", serde_yaml::to_string(&compiled(b)["engine"]["filters"]).unwrap());
            assert_eq!(count_filter(b, "ime_lm_filter"), 0);
            assert_eq!(count_filter(b, "uniquifier"), 1);
            assert_eq!(count_filter(a, "ime_lm_filter"), 0);
            assert_eq!(crate::managed_custom::strip(&fs::read_to_string(runtime.join(format!("{a}.custom.yaml"))).unwrap()).unwrap(), replace);
            assert_eq!(compiled(b)["ime_lm_filter"]["model"].as_str(), Some(RERANKER_RUNTIME_FILE));
            assert!(runtime.join(RERANKER_RUNTIME_FILE).exists());
            let alias = "patch:\n  engine/filters: [ime_lm_filter@private_model, uniquifier]\n";
            fs::write(runtime.join(format!("{b}.custom.yaml")), alias).unwrap();
            host.deploy_package(key).await.unwrap();
            assert_eq!(count_filter(b, "ime_lm_filter@private_model"), 1);
            assert_eq!(count_filter(b, "ime_lm_filter@ime_lm_filter"), 0);
            assert_eq!(compiled(b)["private_model"]["model"].as_str(), Some(RERANKER_RUNTIME_FILE));
            manage_model(&host.core, RERANKER_ID, false, &host).await.unwrap();
            assert!(!runtime.join(RERANKER_RUNTIME_FILE).exists());
            assert_eq!(compiled(b)["grammar"]["language"].as_str(), Some(other.id));
        }
    }

    #[test]
    fn reranker_selection_is_independent_and_damaged_weights_are_rejected() {
        use crate::runtime_materialize::{package_grammar_model, reranker_packages, update_package_grammar_model, update_reranker};
        let dir = tempfile::tempdir().unwrap();
        let root = dir.path();
        update_package_grammar_model(root, "local-a", Some(OCTAGRAM_HANS_ID)).unwrap();
        update_reranker(root, "local-a", true).unwrap();
        update_reranker(root, "local-b", true).unwrap();
        update_reranker(root, "local-a", false).unwrap();
        assert_eq!(package_grammar_model(root, "local-a").unwrap().as_deref(), Some(OCTAGRAM_HANS_ID));
        assert_eq!(reranker_packages(root).unwrap(), ["local-b".to_string()].into());
        assert!(managed_patch_for(RERANKER_ID).is_none());
        let path = root.join(store_relative_path(RERANKER.file_name));
        fs::create_dir_all(path.parent().unwrap()).unwrap();
        fs::write(&path, vec![0; RERANKER.default_size as usize]).unwrap();
        assert!(model_path(root, RERANKER_ID).is_none());
    }

    #[tokio::test]
    #[cfg(target_os = "macos")]
    #[ignore = "Requires a bundled ime_lm plugin and the official model release"]
    async fn reranker_release_download_enable_disable_and_uninstall() {
        use crate::scheme_host::tests::AddonHost;
        let dir = tempfile::tempdir().unwrap();
        let root = dir.path();
        let host = AddonHost::new(root);
        host.write_bundled_keytao();
        let key = "builtin/keytao";
        let runtime = RuntimeDirs::isolated_user_data_dir(root, key).unwrap();
        fs::create_dir_all(&runtime).unwrap();
        let contains_filter = || fs::read_dir(&runtime).unwrap().filter_map(Result::ok)
            .any(|entry| entry.file_name().to_string_lossy().ends_with(".custom.yaml")
                && fs::read_to_string(entry.path()).unwrap().contains("ime_lm_filter"));
        let overview = manage_model(&host.core, RERANKER_ID, true, &host).await.unwrap();
        assert!(overview.models.iter().any(|m| m.id == RERANKER_ID && m.installed));
        assert!(!runtime.join(RERANKER_RUNTIME_FILE).exists());
        assert!(!contains_filter());
        let gram = find_spec(OCTAGRAM_HANS_ID).unwrap();
        fs::write(root.join(store_relative_path(gram.file_name)), b"fixture").unwrap();
        crate::runtime_materialize::update_package_grammar_model(root, key, Some(gram.id)).unwrap();
        set_package_reranker(&host.core, key, true, &host).await.unwrap();
        assert!(verified_reranker(&runtime.join(RERANKER_RUNTIME_FILE)));
        assert!(contains_filter());
        let compiled = || -> serde_yaml::Value {
            serde_yaml::from_slice(&fs::read(runtime.join("build/keytao.schema.yaml")).unwrap()).unwrap()
        };
        let enabled = compiled();
        assert_eq!(enabled["grammar"]["language"].as_str(), Some(gram.id));
        assert_eq!(enabled["ime_lm_filter"]["model"].as_str(), Some(RERANKER_RUNTIME_FILE));
        assert!(enabled["engine"]["filters"].as_sequence().unwrap()
            .iter().any(|filter| filter.as_str() == Some("ime_lm_filter@ime_lm_filter")));
        set_package_reranker(&host.core, key, false, &host).await.unwrap();
        assert!(!runtime.join(RERANKER_RUNTIME_FILE).exists());
        assert!(!contains_filter());
        let disabled = compiled();
        assert_eq!(disabled["grammar"]["language"].as_str(), Some(gram.id));
        assert!(!disabled["engine"]["filters"].as_sequence().unwrap()
            .iter().any(|filter| filter.as_str().is_some_and(|name| name.starts_with("ime_lm_filter"))));
        assert!(model_path(root, RERANKER_ID).is_some());
        manage_model(&host.core, RERANKER_ID, false, &host).await.unwrap();
        assert!(model_path(root, RERANKER_ID).is_none());
    }

    #[test]
    fn catalog_contains_four_models_with_distinct_ids_and_patches() {
        assert_eq!(CATALOG.len(), 4);
        for spec in CATALOG {
            assert!(find_spec(spec.id).is_some());
            let patch = managed_patch_for(spec.id).unwrap();
            assert!(patch.contains(&format!("grammar/language: {}", spec.id)));
            assert!(!spec.description.is_empty());
        }
        assert!(
            managed_patch_for(WANXIANG_HANS_ID)
                .unwrap()
                .contains("collocation_penalty: -14")
        );
        assert!(
            !managed_patch_for(OCTAGRAM_HANS_ID)
                .unwrap()
                .contains("collocation_penalty:")
        );
    }

    #[tokio::test]
    #[cfg(not(target_os = "ios"))]
    async fn switching_between_multiple_grammar_models_updates_runtime_cleanly() {
        use crate::scheme_host::tests::AddonHost;
        let dir = tempfile::tempdir().unwrap();
        let root = dir.path();
        let host = AddonHost::new(root);
        host.write_bundled_keytao();
        let runtime = RuntimeDirs::isolated_user_data_dir(root, "builtin/keytao").unwrap();
        fs::create_dir_all(&runtime).unwrap();

        for id in [WANXIANG_HANS_ID, OCTAGRAM_HANS_ID] {
            let spec = find_spec(id).unwrap();
            let path = root.join(store_relative_path(spec.file_name));
            fs::create_dir_all(path.parent().unwrap()).unwrap();
            fs::write(&path, format!("fixture-{id}")).unwrap();
            let (sha256, size) = wanxiang::fingerprint(&path).unwrap();
            write_model_manifest(
                root,
                spec,
                Some(&GrammarModel {
                    version: spec.default_version.into(),
                    size,
                    sha256,
                }),
            )
            .unwrap();
        }
        // Downloaded models live under models/, never directly in the Rime root.
        assert!(!root.join("wanxiang-lts-zh-hans.gram").exists());
        assert!(!root.join("zh-hans-t-essay-bgw.gram").exists());
        // Before enabling on builtin/keytao, neither model is linked into its runtime.
        assert!(!runtime.join("wanxiang-lts-zh-hans.gram").exists());
        assert!(!runtime.join("zh-hans-t-essay-bgw.gram").exists());

        let overview = set_package_model(&host.core, "builtin/keytao", Some(OCTAGRAM_HANS_ID), &host)
            .await
            .unwrap();
        assert_eq!(
            overview.package_models.get("builtin/keytao").map(String::as_str),
            Some(OCTAGRAM_HANS_ID)
        );
        assert!(runtime.join("zh-hans-t-essay-bgw.gram").is_file());
        assert!(!runtime.join("wanxiang-lts-zh-hans.gram").exists());

        // Switching to Wanxiang Hans removes the old linked .gram and links the new one.
        let overview = set_package_model(&host.core, "builtin/keytao", Some(WANXIANG_HANS_ID), &host)
            .await
            .unwrap();
        assert_eq!(
            overview.package_models.get("builtin/keytao").map(String::as_str),
            Some(WANXIANG_HANS_ID)
        );
        assert!(runtime.join("wanxiang-lts-zh-hans.gram").is_file());
        assert!(!runtime.join("zh-hans-t-essay-bgw.gram").exists());

        // Disabling removes the linked .gram cleanly.
        let overview = set_package_model(&host.core, "builtin/keytao", None, &host)
            .await
            .unwrap();
        assert!(!overview.package_models.contains_key("builtin/keytao"));
        assert!(!runtime.join("wanxiang-lts-zh-hans.gram").exists());
        // Model remains stored under models/ and is never placed at root/.
        assert!(root.join(store_relative_path("wanxiang-lts-zh-hans.gram")).is_file());
        assert!(!root.join("wanxiang-lts-zh-hans.gram").exists());
    }

    #[test]
    #[cfg(not(target_os = "ios"))]
    fn legacy_root_migration_preserves_a_user_replacement() {
        let dir = tempfile::tempdir().unwrap();
        let root = dir.path();
        let spec = find_spec(OCTAGRAM_HANS_ID).unwrap();
        let legacy = root.join(spec.file_name);
        fs::write(&legacy, b"old managed model").unwrap();
        let (sha256, size) = wanxiang::fingerprint(&legacy).unwrap();
        write_model_manifest(root, spec, Some(&GrammarModel { version: "fixture".into(), sha256, size })).unwrap();
        fs::write(&legacy, b"personal model").unwrap();
        migrate_legacy_root_model(root, spec.file_name, spec.manifest_file);
        assert_eq!(fs::read(legacy).unwrap(), b"personal model");
        assert!(!root.join(store_relative_path(spec.file_name)).exists());
    }

    #[tokio::test]
    #[cfg(not(target_os = "ios"))]
    async fn failed_uninstall_keeps_selected_package_and_shared_model_for_retry() {
        use crate::scheme_host::tests::AddonHost;
        use std::sync::atomic::Ordering;
        let temp = tempfile::tempdir().unwrap();
        let root = temp.path();
        let host = AddonHost::new(root);
        host.write_bundled_keytao();
        let key = "builtin/keytao";
        let runtime = RuntimeDirs::isolated_user_data_dir(root, key).unwrap();
        fs::create_dir_all(&runtime).unwrap();
        let spec = find_spec(OCTAGRAM_HANS_ID).unwrap();
        let shared = root.join(store_relative_path(spec.file_name));
        fs::create_dir_all(shared.parent().unwrap()).unwrap();
        fs::write(&shared, b"installed fixture").unwrap();
        manage_model(&host.core, spec.id, true, &host).await.unwrap();
        set_package_model(&host.core, key, Some(spec.id), &host).await.unwrap();
        host.fail_deploys.store(1, Ordering::SeqCst);
        assert!(manage_model(&host.core, spec.id, false, &host).await.is_err());
        assert!(!crate::runtime_materialize::pending_model_deployments(root).unwrap().contains(key));
        assert!(read_model_manifest(root, spec).unwrap().is_some());
        assert!(shared.is_file() && runtime.join(spec.file_name).is_file());
        assert_eq!(crate::runtime_materialize::package_grammar_model(root, key).unwrap().as_deref(), Some(spec.id));
        let overview = manage_model(&host.core, spec.id, false, &host).await.unwrap();
        assert!(!overview.package_models.contains_key(key));
        assert!(!shared.exists() && !runtime.join(spec.file_name).exists());
    }

    #[test]
    #[cfg(not(target_os = "ios"))]
    fn unselected_package_never_auto_links_models_from_store() {
        let dir = tempfile::tempdir().unwrap();
        let root = dir.path();
        let bundled = root.join("bundled");
        fs::create_dir_all(&bundled).unwrap();
        let model = root.join(store_relative_path("zh-hans-t-essay-bgw.gram"));
        fs::create_dir_all(model.parent().unwrap()).unwrap();
        fs::write(&model, b"fixture-bgw").unwrap();

        let runtime = RuntimeDirs::isolated_user_data_dir(root, "local-demo").unwrap();
        let mut sources = BTreeMap::new();
        sources.insert(
            "demo.schema.yaml".to_owned(),
            b"schema:\n  schema_id: demo\ngrammar:\n  language: zh-hans-t-essay-bgw\n".to_vec(),
        );
        sources.insert(
            "default.custom.yaml".to_owned(),
            b"patch:\n  schema_list:\n    - schema: demo\n".to_vec(),
        );
        crate::runtime_materialize::prepare_runtime_for_test(
            root,
            &bundled,
            "local-demo",
            sources,
            None,
            None,
        )
        .unwrap();
        // Because package_grammar_models has no entry for local-demo, the model must not be linked.
        assert!(!runtime.join("zh-hans-t-essay-bgw.gram").exists());
        assert!(!root.join("zh-hans-t-essay-bgw.gram").exists());
    }
}
