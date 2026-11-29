use std::{
    collections::{BTreeMap, BTreeSet},
    fs,
    path::Path,
};

use serde_yaml::Value;

const FILTER: &str = "lua_filter@*keytao_grammar_hint";
pub(crate) const SCRIPT: &str = include_str!("keytao_grammar_hint.lua");
pub(crate) const SCRIPT_PATH: &str = "lua/keytao_grammar_hint.lua";
const MAX_INCLUDE_DEPTH: usize = 4;

fn valid_language(language: &str) -> bool {
    !language.is_empty()
        && !matches!(language, "." | "..")
        && !language.contains(['/', '\\', '\0'])
}

fn read_yaml(path: &Path) -> Result<Option<Value>, String> {
    match fs::read(path) {
        Ok(content) => crate::upload_bundle::read_rime_yaml(&content)
            .map(Some)
            .map_err(|error| format!("Invalid {}: {error}", path.display())),
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => Ok(None),
        Err(error) => Err(error.to_string()),
    }
}

fn parse_language_field(value: &Value) -> Option<Option<String>> {
    match value {
        Value::String(language) => Some(
            valid_language(language)
                .then(|| language.clone()),
        ),
        Value::Null => Some(None),
        _ => None,
    }
}

fn resolve_yaml_pointer<'a>(doc: &'a Value, pointer: &str) -> Option<&'a Value> {
    let trimmed = pointer.trim_start_matches('/');
    if trimmed.is_empty() {
        return Some(doc);
    }
    let mut current = doc;
    for part in trimmed.split('/') {
        if part.is_empty() {
            continue;
        }
        current = current.as_mapping()?.get(Value::String(part.to_owned()))?;
    }
    Some(current)
}

fn load_reference(root: &Path, reference: &str) -> Option<Value> {
    let (file_spec, pointer) = match reference.split_once(':') {
        Some((file, pointer)) => (file.trim(), pointer.trim()),
        None => (reference.trim(), ""),
    };
    if file_spec.is_empty() {
        return None;
    }
    let file_name = if file_spec.ends_with(".yaml") || file_spec.ends_with(".yml") {
        file_spec.to_owned()
    } else {
        format!("{file_spec}.yaml")
    };
    let path = crate::packages::safe_path(root, &file_name).ok()?;
    let doc = read_yaml(&path).ok()??;
    resolve_yaml_pointer(&doc, pointer).cloned()
}

fn collect_references(value: &Value) -> Vec<&str> {
    match value {
        Value::String(reference) => vec![reference.as_str()],
        Value::Sequence(items) => items.iter().filter_map(Value::as_str).collect(),
        _ => Vec::new(),
    }
}

/// Returns `Some(Some(lang))` when a valid `grammar.language` is set,
/// `Some(None)` when explicitly cleared to `""` or `null`, or `None` when not specified.
fn extract_grammar_language(root: &Path, value: &Value, depth: usize) -> Option<Option<String>> {
    let mapping = value.as_mapping()?;
    let directive_language = |key: &str| {
        if depth >= MAX_INCLUDE_DEPTH {
            return None;
        }
        let target = mapping.get(key)?;
        let entries = match target {
            Value::Sequence(items) => items.as_slice(),
            _ => std::slice::from_ref(target),
        };
        entries.iter().rev().find_map(|entry| {
            if let Some(reference) = entry.as_str() {
                extract_grammar_language(root, &load_reference(root, reference)?, depth + 1)
            } else {
                extract_grammar_language(root, entry, depth + 1)
            }
        })
    };
    let mut found = directive_language("__include");

    if let Some(grammar) = mapping.get(Value::String("grammar".into())) {
        if let Some(grammar_map) = grammar.as_mapping() {
            if depth < MAX_INCLUDE_DEPTH {
                for directive in ["__include", "__patch"] {
                    if let Some(target) = grammar_map.get(Value::String(directive.into())) {
                        for reference in collect_references(target) {
                            if let Some(referenced) = load_reference(root, reference) {
                                if let Some(lang) = referenced
                                    .get("language")
                                    .and_then(parse_language_field)
                                {
                                    found = Some(lang);
                                }
                            }
                        }
                    }
                }
            }
            if let Some(lang) = grammar_map
                .get(Value::String("language".into()))
                .and_then(parse_language_field)
            {
                found = Some(lang);
            }
        } else if grammar.is_null() {
            found = Some(None);
        }
    }

    if let Some(lang) = mapping
        .get(Value::String("grammar/language".into()))
        .and_then(parse_language_field)
    {
        found = Some(lang);
    }

    for patch_key in ["patch", "patch/+"] {
        if let Some(patch) = mapping.get(Value::String(patch_key.into())) {
            if let Some(lang) = extract_grammar_language(root, patch, depth + 1) {
                found = Some(lang);
            }
        }
    }

    directive_language("__patch").or(found)
}

fn resolve_schema_grammar_language(root: &Path, schema: &Value, custom: &Value) -> Option<String> {
    let mut language = extract_grammar_language(root, schema, 0).flatten();
    if let Some(override_lang) = extract_grammar_language(root, custom, 0) {
        language = override_lang;
    }
    language
}

pub(crate) fn shipped_grammar_languages(
    root: &Path,
    schemas: &BTreeSet<String>,
) -> BTreeMap<String, String> {
    let mut result = BTreeMap::new();
    for id in schemas {
        for relative in [format!("{id}.schema.yaml"), format!("{id}.custom.yaml")] {
            if let Ok(path) = crate::packages::safe_path(root, &relative)
                && let Ok(Some(config)) = read_yaml(&path)
                && let Some(Some(language)) = extract_grammar_language(root, &config, 0)
            {
                result.insert(relative, language);
            }
        }
    }
    result
}

pub(crate) fn ensure_grammar_model_for_schemas(
    root: &Path,
    schemas: &BTreeSet<String>,
    addon_defaults: Option<&BTreeMap<String, String>>,
    model_id: Option<&str>,
) -> Result<bool, String> {
    let mut changed = false;
    let managed_patch = if cfg!(target_os = "ios") {
        None
    } else {
        model_id.and_then(crate::grammar_models::managed_patch_for)
    };
    for id in schemas {
        if id == crate::addon::EASY_EN_ADDON_ID {
            continue;
        }
        let result = (|| -> Result<(), String> {
            let schema_file = format!("{id}.schema.yaml");
            let schema_path = crate::packages::safe_path(root, &schema_file)?;
            let Some(schema) = read_yaml(&schema_path)? else {
                return Err("Active schema is unavailable".into());
            };
            let relative = format!("{id}.custom.yaml");
            let path = crate::packages::safe_path(root, &relative)?;
            let content = match fs::read_to_string(&path) {
                Ok(content) => content,
                Err(error) if error.kind() == std::io::ErrorKind::NotFound => String::new(),
                Err(error) => return Err(error.to_string()),
            };
            let without_wanxiang =
                crate::managed_custom::set_patch(&content, "wanxiang-grammar", None)?;
            let without_managed =
                crate::managed_custom::set_patch(&without_wanxiang, "grammar-hint", None)?;
            let custom: Value =
                serde_yaml::from_str(&without_managed).map_err(|error| error.to_string())?;
            let (source, native_language) = match extract_grammar_language(root, &custom, 0) {
                Some(language) => (&relative, language),
                None => (&schema_file, extract_grammar_language(root, &schema, 0).flatten()),
            };
            let patch = if let Some(defaults) = addon_defaults {
                // An unrelated edit to the same file does not opt into its shipped model.
                let shipped = native_language
                    .as_ref()
                    .is_some_and(|lang| defaults.get(source) == Some(lang));
                managed_patch.as_deref().or(shipped.then_some("{grammar/language: ''}"))
            } else if native_language.is_none() {
                managed_patch.as_deref()
            } else {
                None
            };
            let updated =
                crate::managed_custom::set_patch(&without_wanxiang, "wanxiang-grammar", patch)?;
            changed |= crate::managed_custom::write_custom(root, &relative, &content, &updated)?;
            Ok(())
        })();
        if let Err(error) = result {
            tracing::warn!(schema = id, %error, "Skipped managed grammar model patch");
        }
    }
    Ok(changed)
}

pub(crate) fn ensure_for_schemas(root: &Path, schemas: &BTreeSet<String>) -> Result<bool, String> {
    let mut changed = false;
    let mut needed = false;
    let mut uncertain = false;
    for id in schemas {
        let result = (|| -> Result<(), String> {
            let schema_path = crate::packages::safe_path(root, &format!("{id}.schema.yaml"))?;
            let Some(schema) = read_yaml(&schema_path)? else {
                return Err("Active schema is unavailable".into());
            };
            let relative = format!("{id}.custom.yaml");
            let path = crate::packages::safe_path(root, &relative)?;
            let content = match fs::read_to_string(&path) {
                Ok(content) => content,
                Err(error) if error.kind() == std::io::ErrorKind::NotFound => String::new(),
                Err(error) => return Err(error.to_string()),
            };
            let original = crate::managed_custom::set_patch(&content, "grammar-hint", None)?;
            let custom: Value =
                serde_yaml::from_str(&original).map_err(|error| error.to_string())?;
            let has_grammar =
                !cfg!(target_os = "ios") && resolve_schema_grammar_language(root, &schema, &custom).is_some();
            if has_grammar {
                let script = crate::packages::safe_path(root, SCRIPT_PATH)?;
                let existing = match fs::read(&script) {
                    Ok(bytes) => Some(bytes),
                    Err(error) if error.kind() == std::io::ErrorKind::NotFound => None,
                    Err(error) => return Err(error.to_string()),
                };
                if existing
                    .as_deref()
                    .is_some_and(|bytes| bytes != SCRIPT.as_bytes())
                {
                    return Err("User-modified grammar hint script was preserved".into());
                }
                if existing.is_none() {
                    fs::create_dir_all(script.parent().unwrap())
                        .map_err(|error| error.to_string())?;
                    crate::scheme_files::write_file_atomic(&script, SCRIPT.as_bytes())
                        .map_err(|error| error.to_string())?;
                    changed = true;
                }
                needed = true;
            }
            // Deduplication must see the marked candidates after the Lua filter yields them.
            let patch = (has_grammar && !original.contains(FILTER))
                .then_some("{engine/filters/@before 0: lua_filter@*keytao_grammar_hint}");
            let updated = crate::managed_custom::set_patch(&original, "grammar-hint", patch)?;
            changed |= crate::managed_custom::write_custom(root, &relative, &content, &updated)?;
            Ok(())
        })();
        if let Err(error) = result {
            uncertain = true;
            tracing::warn!(schema = id, %error, "Skipped grammar hint filter patch");
        }
    }
    if !needed && !uncertain {
        changed |= crate::managed_custom::strip_file(root, SCRIPT_PATH)?;
    }
    Ok(changed)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[cfg(not(target_os = "ios"))]
    #[test]
    fn lssp_repeated_layout_patches_allow_grammar_selection() {
        let dir = tempfile::tempdir().unwrap();
        let id = "triple_pinyin_lssp";
        let path = dir.path().join(format!("{id}.schema.yaml"));
        let schema = "schema: {schema_id: triple_pinyin_lssp}\nengine: {filters: [uniquifier]}\nlayout:\n  algebra:\n    __patch: layout:/one\n    __patch: layout:/two\n";
        fs::write(&path, schema).unwrap();
        let schemas = BTreeSet::from([id.to_owned()]);
        let defaults = shipped_grammar_languages(dir.path(), &schemas);
        assert!(
            ensure_grammar_model_for_schemas(
                dir.path(),
                &schemas,
                Some(&defaults),
                Some(crate::grammar_models::WANXIANG_HANS_ID),
            )
            .unwrap()
        );
        assert!(ensure_for_schemas(dir.path(), &schemas).unwrap());
        let custom = fs::read_to_string(dir.path().join(format!("{id}.custom.yaml"))).unwrap();
        assert!(custom.contains("grammar/language: wanxiang-lts-zh-hans"));
        assert!(custom.contains("engine/filters/@before 0: lua_filter@*keytao_grammar_hint"));
        assert_eq!(fs::read_to_string(path).unwrap(), schema);
    }

    #[test]
    fn registers_for_schema_custom_and_included_grammar_configs() {
        let dir = tempfile::tempdir().unwrap();
        fs::write(
            dir.path().join("wanxiang.schema.yaml"),
            "schema:\n  schema_id: wanxiang\ngrammar:\n  language: wanxiang-lts-zh-hans\n",
        )
        .unwrap();
        fs::write(
            dir.path().join("rime_ice.schema.yaml"),
            "schema:\n  schema_id: rime_ice\n",
        )
        .unwrap();
        fs::write(
            dir.path().join("rime_ice.custom.yaml"),
            "patch:\n  grammar/language: wanxiang-lts-zh-hans\n",
        )
        .unwrap();
        fs::write(
            dir.path().join("grammar.yaml"),
            "patch:\n  grammar:\n    language: custom-model\n",
        )
        .unwrap();
        fs::write(
            dir.path().join("frost.schema.yaml"),
            "schema:\n  schema_id: frost\n",
        )
        .unwrap();
        fs::write(
            dir.path().join("frost.custom.yaml"),
            "patch:\n  __include: grammar:/patch\n",
        )
        .unwrap();
        fs::write(
            dir.path().join("plain.schema.yaml"),
            "schema:\n  schema_id: plain\n",
        )
        .unwrap();

        let schemas = BTreeSet::from([
            "wanxiang".to_owned(),
            "rime_ice".to_owned(),
            "frost".to_owned(),
            "plain".to_owned(),
        ]);

        let configured = shipped_grammar_languages(dir.path(), &schemas);
        assert_eq!(
            configured,
            BTreeMap::from([
                ("frost.custom.yaml".to_owned(), "custom-model".to_owned()),
                ("rime_ice.custom.yaml".to_owned(), "wanxiang-lts-zh-hans".to_owned()),
                ("wanxiang.schema.yaml".to_owned(), "wanxiang-lts-zh-hans".to_owned()),
            ])
        );

        assert!(ensure_for_schemas(dir.path(), &schemas).unwrap());
        assert!(dir.path().join(SCRIPT_PATH).is_file());
        for id in ["wanxiang", "rime_ice", "frost"] {
            let content = fs::read_to_string(dir.path().join(format!("{id}.custom.yaml"))).unwrap();
            assert!(content.contains(FILTER), "{id} missing filter");
        }
        assert!(!dir.path().join("plain.custom.yaml").exists());
        assert!(!ensure_for_schemas(dir.path(), &schemas).unwrap());
    }

    #[test]
    fn custom_empty_language_disables_and_cleans_up_script() {
        let dir = tempfile::tempdir().unwrap();
        fs::write(
            dir.path().join("wanxiang.schema.yaml"),
            "schema:\n  schema_id: wanxiang\ngrammar:\n  language: wanxiang-lts-zh-hans\n",
        )
        .unwrap();
        let schemas = BTreeSet::from(["wanxiang".to_owned()]);
        assert!(ensure_for_schemas(dir.path(), &schemas).unwrap());
        assert!(dir.path().join(SCRIPT_PATH).is_file());

        // User explicitly disables grammar in custom yaml.
        fs::write(
            dir.path().join("wanxiang.custom.yaml"),
            "patch:\n  grammar/language: ''\n",
        )
        .unwrap();
        assert!(ensure_for_schemas(dir.path(), &schemas).unwrap());
        assert!(!dir.path().join(SCRIPT_PATH).exists());
        assert_eq!(
            fs::read_to_string(dir.path().join("wanxiang.custom.yaml")).unwrap(),
            "patch:\n  grammar/language: ''\n"
        );
    }

    #[test]
    fn user_modified_script_is_preserved() {
        let dir = tempfile::tempdir().unwrap();
        fs::write(
            dir.path().join("wanxiang.schema.yaml"),
            "grammar:\n  language: wanxiang-lts-zh-hans\n",
        )
        .unwrap();
        fs::create_dir_all(dir.path().join("lua")).unwrap();
        fs::write(dir.path().join(SCRIPT_PATH), "-- custom\n").unwrap();
        let schemas = BTreeSet::from(["wanxiang".to_owned()]);
        assert!(!ensure_for_schemas(dir.path(), &schemas).unwrap());
        assert_eq!(
            fs::read_to_string(dir.path().join(SCRIPT_PATH)).unwrap(),
            "-- custom\n"
        );
        assert!(!crate::managed_custom::strip_file(dir.path(), SCRIPT_PATH).unwrap());
    }
}
