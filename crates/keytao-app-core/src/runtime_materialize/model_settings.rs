use super::*;

#[derive(Clone, Default, Deserialize, Serialize)]
#[serde(default)]
pub(super) struct Settings {
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    pending_english_refresh: bool,
    wanxiang_grammar_packages: BTreeSet<String>,
    package_grammar_models: BTreeMap<String, String>,
    reranker_packages: BTreeSet<String>,
    schema_models: BTreeMap<String, BTreeMap<String, String>>,
    reranker_schemas: BTreeMap<String, BTreeSet<String>>,
    pending_model_deployments: BTreeSet<String>,
    #[serde(flatten)]
    other: serde_json::Map<String, serde_json::Value>,
}

#[derive(Clone, Default, PartialEq, Eq)]
pub(crate) struct ModelChoices {
    pub(crate) models: BTreeMap<String, String>,
    pub(crate) rerankers: BTreeSet<String>,
}

impl Settings {
    fn choices(&self, key: &str) -> ModelChoices {
        ModelChoices {
            models: self.schema_models.get(key).cloned().unwrap_or_default(),
            rerankers: self.reranker_schemas.get(key).cloned().unwrap_or_default(),
        }
    }

    fn has_legacy(&self, key: &str) -> bool {
        self.wanxiang_grammar_packages.contains(key)
            || self.package_grammar_models.contains_key(key)
            || self.reranker_packages.contains(key)
    }

    fn migrate(&mut self, key: &str, schema: &str) -> bool {
        let old_wanxiang = self.wanxiang_grammar_packages.remove(key);
        let old_model = self.package_grammar_models.remove(key);
        let reranker = self.reranker_packages.remove(key);
        let changed = old_wanxiang || old_model.is_some() || reranker;
        if let Some(model) = old_model
            .filter(|id| crate::grammar_models::find_spec(id).is_some())
            .or_else(|| old_wanxiang.then(|| crate::grammar_models::WANXIANG_HANS_ID.into()))
        {
            self.schema_models
                .entry(key.into())
                .or_default()
                .entry(schema.into())
                .or_insert(model);
        }
        if reranker {
            self.reranker_schemas
                .entry(key.into())
                .or_default()
                .insert(schema.into());
        }
        if changed {
            self.pending_model_deployments.insert(key.into());
        }
        changed
    }
}

pub(crate) fn pending_english_refresh(root: &Path) -> Result<bool, CoreError> {
    Ok(read_settings(root)?.pending_english_refresh)
}

pub(crate) fn set_pending_english_refresh(root: &Path, pending: bool) -> Result<(), CoreError> {
    edit_settings(root, |settings| {
        let previous = std::mem::replace(&mut settings.pending_english_refresh, pending);
        previous != pending
    })?;
    Ok(())
}

pub(super) fn read_settings(root: &Path) -> Result<Settings, CoreError> {
    Ok(read_optional(&safe(root, RuntimeDirs::SETTINGS_FILE)?)?
        .map(|bytes| serde_json::from_slice(&bytes))
        .transpose()?
        .unwrap_or_default())
}

pub(super) fn edit_settings(
    root: &Path,
    update: impl FnOnce(&mut Settings) -> bool,
) -> Result<bool, CoreError> {
    let lock = safe(root, "scheme-packages/.model-settings.lock")?;
    fs::create_dir_all(lock.parent().unwrap())?;
    let _lock = crate::package_fs::file_lease(&lock, true)?;
    let mut settings = read_settings(root)?;
    if !update(&mut settings) {
        return Ok(false);
    }
    write_file(
        &safe(root, RuntimeDirs::SETTINGS_FILE)?,
        &serde_json::to_vec(&settings)?,
    )?;
    Ok(true)
}

pub(crate) fn preferred_schema(root: &Path, key: &str, schemas: &[String]) -> Option<String> {
    RuntimeDirs::isolated_user_data_dir(root, key)
        .and_then(|dir| {
            fs::read_to_string(dir.join(".keytao-current-schema"))
                .ok()
                .map(|id| id.trim().to_owned())
                .filter(|id| schemas.contains(id))
                .or_else(|| keytao_core::current_schema_id_from_dir(&dir))
        })
        .filter(|id| schemas.contains(id))
        .or_else(|| schemas.first().cloned())
}

pub(crate) fn available_schema_ids(
    core: &Core,
    root: &Path,
    key: &str,
) -> Result<Vec<String>, CoreError> {
    let schemas = if key.starts_with("builtin/") {
        let source = crate::deploy::deploy_shared_data_dir(core, root);
        let files = crate::package_schemas::directory_schemas(&source)?;
        crate::package_schemas::enumerate(key, &files, None)?
    } else {
        crate::package_schemas::package_schemas(core, key)?
    };
    Ok(schemas
        .into_iter()
        .filter(|schema| schema.selected && schema.id != EASY_EN_ADDON_ID)
        .map(|schema| schema.id)
        .collect())
}

pub(crate) fn choices_for(
    root: &Path,
    key: &str,
    schemas: &[String],
) -> Result<ModelChoices, CoreError> {
    let settings = read_settings(root)?;
    if !settings.has_legacy(key) {
        return Ok(settings.choices(key));
    }
    if let Some(id) = preferred_schema(root, key, schemas) {
        edit_settings(root, |settings| settings.migrate(key, &id))?;
        return Ok(read_settings(root)?.choices(key));
    }
    Ok(settings.choices(key))
}

pub(crate) fn set_choices(
    root: &Path,
    key: &str,
    expected: &ModelChoices,
    choices: &ModelChoices,
) -> Result<bool, CoreError> {
    let mut conflict = false;
    let changed = edit_settings(root, |settings| {
        if settings.choices(key) != *expected {
            conflict = true;
            return false;
        }
        if settings.choices(key) == *choices {
            return false;
        }
        if choices.models.is_empty() {
            settings.schema_models.remove(key);
        } else {
            settings
                .schema_models
                .insert(key.into(), choices.models.clone());
        }
        if choices.rerankers.is_empty() {
            settings.reranker_schemas.remove(key);
        } else {
            settings
                .reranker_schemas
                .insert(key.into(), choices.rerankers.clone());
        }
        settings.pending_model_deployments.insert(key.to_owned());
        true
    })?;
    if conflict {
        return Err(CoreError::Other("方案模型设置已更改，请刷新后重试".into()));
    }
    Ok(changed)
}

pub(crate) type SchemaModelMap = BTreeMap<String, BTreeMap<String, String>>;
pub(crate) type RerankerSchemaMap = BTreeMap<String, BTreeSet<String>>;

pub(crate) fn pending_model_deployments(root: &Path) -> Result<BTreeSet<String>, CoreError> {
    Ok(read_settings(root)?.pending_model_deployments)
}

pub(crate) fn finish_model_migration(
    root: &Path,
    key: &str,
    deployed: &ModelChoices,
) -> Result<(), CoreError> {
    edit_settings(root, |settings| {
        settings.choices(key) == *deployed && settings.pending_model_deployments.remove(key)
    })
    .map(|_| ())
}

pub(crate) fn forget_uninstalled_model(root: &Path, model: &str) -> Result<(), CoreError> {
    edit_settings(root, |settings| {
        if model == crate::grammar_models::RERANKER_ID {
            let changed =
                !settings.reranker_schemas.is_empty() || !settings.reranker_packages.is_empty();
            settings.reranker_schemas.clear();
            settings.reranker_packages.clear();
            return changed;
        }
        let mut changed = false;
        if model == crate::grammar_models::WANXIANG_HANS_ID {
            changed = !settings.wanxiang_grammar_packages.is_empty();
            settings.wanxiang_grammar_packages.clear();
        }
        settings.package_grammar_models.retain(|_, id| {
            changed |= id == model;
            id != model
        });
        settings.schema_models.retain(|_, models| {
            models.retain(|_, id| {
                changed |= id == model;
                id != model
            });
            !models.is_empty()
        });
        changed
    })
    .map(|_| ())
}

pub(crate) fn resolve_model_settings(
    core: &Core,
    root: &Path,
) -> Result<(SchemaModelMap, RerankerSchemaMap, Vec<String>), CoreError> {
    let settings = read_settings(root)?;
    let legacy: BTreeSet<_> = settings
        .wanxiang_grammar_packages
        .iter()
        .chain(settings.package_grammar_models.keys())
        .chain(&settings.reranker_packages)
        .collect();
    let mut errors = Vec::new();
    if legacy.is_empty() {
        return Ok((settings.schema_models, settings.reranker_schemas, errors));
    }
    for key in legacy {
        let migrate = || -> Result<(), CoreError> {
            if super::package_installed(core, root, key)? {
                let schemas = available_schema_ids(core, root, key)?;
                if schemas.is_empty() {
                    return Err(CoreError::Other("找不到已启用的输入方案".into()));
                }
                choices_for(root, key, &schemas)?;
            }
            Ok(())
        };
        if let Err(error) = migrate() {
            errors.push(format!("{key}：{error}"));
        }
    }
    let settings = read_settings(root)?;
    Ok((settings.schema_models, settings.reranker_schemas, errors))
}

pub fn all_package_grammar_models(root: &Path) -> Result<BTreeMap<String, String>, CoreError> {
    let settings = read_settings(root)?;
    let mut result: BTreeMap<_, _> = settings
        .wanxiang_grammar_packages
        .into_iter()
        .map(|key| (key, crate::grammar_models::WANXIANG_HANS_ID.into()))
        .collect();
    result.extend(settings.package_grammar_models);
    for (key, models) in settings.schema_models {
        let runtime = RuntimeDirs::isolated_user_data_dir(root, &key);
        let preferred = runtime
            .as_deref()
            .and_then(keytao_core::current_schema_id_from_dir)
            .or_else(|| models.keys().next().cloned());
        if let Some(model) = preferred.and_then(|id| models.get(&id)) {
            result.insert(key, model.clone());
        }
    }
    Ok(result)
}

pub fn package_grammar_model(root: &Path, key: &str) -> Result<Option<String>, CoreError> {
    Ok(all_package_grammar_models(root)?.remove(key))
}

pub(super) fn packages_with_model(root: &Path, model: &str) -> Result<BTreeSet<String>, CoreError> {
    let settings = read_settings(root)?;
    let mut keys: BTreeSet<String> = settings
        .package_grammar_models
        .into_iter()
        .filter_map(|(key, id)| (model == id).then_some(key))
        .collect();
    if model == crate::grammar_models::WANXIANG_HANS_ID {
        keys.extend(settings.wanxiang_grammar_packages);
    }
    keys.extend(
        settings
            .schema_models
            .into_iter()
            .filter_map(|(key, ids)| ids.values().any(|id| id == model).then_some(key)),
    );
    Ok(keys)
}

pub fn wanxiang_grammar_packages(root: &Path) -> Result<BTreeSet<String>, CoreError> {
    packages_with_model(root, crate::grammar_models::WANXIANG_HANS_ID)
}

pub fn wanxiang_grammar_enabled(root: &Path, key: &str) -> Result<bool, CoreError> {
    Ok(wanxiang_grammar_packages(root)?.contains(key))
}

pub(crate) fn reranker_packages(root: &Path) -> Result<BTreeSet<String>, CoreError> {
    let settings = read_settings(root)?;
    let mut keys = settings.reranker_packages;
    keys.extend(settings.reranker_schemas.into_keys());
    Ok(keys)
}

#[cfg(test)]
pub(crate) fn update_package_grammar_model(
    root: &Path,
    key: &str,
    model: Option<&str>,
) -> Result<bool, CoreError> {
    let schema = key.strip_prefix("builtin/").unwrap_or(key).to_string();
    let mut choices = choices_for(root, key, std::slice::from_ref(&schema))?;
    let previous = choices.clone();
    if let Some(model) = model {
        choices.models.insert(schema, model.into());
    } else {
        choices.models.remove(&schema);
    }
    set_choices(root, key, &previous, &choices)
}

#[cfg(test)]
pub(crate) fn update_reranker(root: &Path, key: &str, enabled: bool) -> Result<bool, CoreError> {
    let schema = key.strip_prefix("builtin/").unwrap_or(key).to_string();
    let mut choices = choices_for(root, key, std::slice::from_ref(&schema))?;
    let previous = choices.clone();
    if enabled {
        choices.rerankers.insert(schema);
    } else {
        choices.rerankers.remove(&schema);
    }
    set_choices(root, key, &previous, &choices)
}
