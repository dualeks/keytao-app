use serde_yaml::Value;
use std::{collections::BTreeSet, path::Path};

const FILTER: &str = "ime_lm_filter";
const TICKET: &str = "ime_lm_filter@ime_lm_filter";
type Components = Vec<(Value, String)>;

fn append(entries: &mut Components, branch: &str, values: &[Value]) {
    for value in values {
        entries.push((value.clone(), format!("{branch}/@{}", entries.len())));
    }
}

// Read only the requested branch. Rime allows a list to be replaced, appended to,
// or edited by index, both in the schema and in referenced custom patches.
fn apply(
    root: &Path,
    doc: &Value,
    node: &Value,
    path: &str,
    branch: &str,
    depth: usize,
    entries: &mut Components,
) {
    if depth > 16 {
        return;
    }
    let suffix = path.strip_prefix(branch);
    if suffix == Some("") && !node.is_mapping() {
        entries.clear();
        if let Some(items) = node.as_sequence() {
            append(entries, branch, items);
        }
        return;
    }
    if suffix == Some("/+") {
        if let Some(extra) = node.as_sequence() {
            append(entries, branch, extra);
        }
        return;
    }
    if let Some(reference) = suffix.and_then(|s| s.strip_prefix("/@")) {
        let (index, insert) = if reference == "next" {
            (entries.len(), true)
        } else {
            let (offset, position, insert) =
                if let Some(position) = reference.strip_prefix("after ") {
                    (1, position, true)
                } else if let Some(position) = reference.strip_prefix("before ") {
                    (0, position, true)
                } else {
                    (0, reference, false)
                };
            let index = if position == "last" {
                (entries.len() + offset).saturating_sub(1)
            } else if let Ok(index) = position.parse::<usize>() {
                index.saturating_add(offset)
            } else {
                return;
            };
            (index.min(entries.len()), insert)
        };
        let entry = (node.clone(), path.to_owned());
        if insert || index == entries.len() {
            entries.insert(index, entry);
        } else {
            entries[index] = entry;
        }
        return;
    }
    let Some(map) = node.as_mapping() else { return };
    let apply_directive = |value: &Value, entries: &mut Components| {
        let directives = value
            .as_sequence()
            .map(Vec::as_slice)
            .unwrap_or_else(|| std::slice::from_ref(value));
        for entry in directives {
            if let Some(reference) = entry.as_str() {
                crate::grammar_hint::with_reference(root, doc, reference, |doc, node| {
                    apply(root, doc, node, path, branch, depth + 1, entries);
                });
            } else {
                apply(root, doc, entry, path, branch, depth + 1, entries);
            }
        }
    };
    if let Some(include) = map.get("__include") {
        apply_directive(include, entries);
    }
    let mut keys: Vec<_> = map.keys().filter_map(Value::as_str).collect();
    keys.sort_unstable();
    for key in keys {
        let next = if path.is_empty() && matches!(key, "patch" | "patch/+") {
            String::new()
        } else if path.is_empty() {
            key.to_owned()
        } else {
            format!("{path}/{key}")
        };
        let next = next.strip_suffix("/=").unwrap_or(&next);
        if next.is_empty() || next == "engine" || next.starts_with(branch) {
            apply(root, doc, &map[key], next, branch, depth + 1, entries);
        }
    }
    if let Some(patch) = map.get("__patch") {
        apply_directive(patch, entries);
    }
}

fn components(root: &Path, schema: &Value, custom: &Value, branch: &str) -> Components {
    let mut entries = Vec::new();
    apply(root, schema, schema, "", branch, 0, &mut entries);
    for (index, (_, selector)) in entries.iter_mut().enumerate() {
        *selector = format!("{branch}/@{index}");
    }
    apply(root, custom, custom, "", branch, 0, &mut entries);
    entries
}

pub(crate) fn translator_namespaces(
    root: &Path,
    schema: &Value,
    custom: &Value,
    class: &str,
) -> BTreeSet<String> {
    components(root, schema, custom, "engine/translators")
        .into_iter()
        .filter_map(|(entry, _)| {
            let ticket = entry.as_str()?;
            let (name, namespace) = ticket.split_once('@').unwrap_or((ticket, "translator"));
            (name == class).then(|| namespace.to_owned())
        })
        .collect()
}

pub(super) fn reranker_patch(
    root: &Path,
    schema: &Value,
    custom: &Value,
    model_file: &str,
    max_sentences: i32,
    sentence_cutoff_percent: Option<i32>,
) -> Vec<String> {
    let filters = components(root, schema, custom, "engine/filters");
    let mut matches = filters.iter().filter_map(|(value, selector)| {
        let name = value.as_str()?;
        if name == FILTER {
            Some((selector, FILTER, true))
        } else {
            name.strip_prefix("ime_lm_filter@")
                .map(|namespace| (selector, namespace, false))
        }
    });
    let first = matches.next();
    let namespace = first.map_or(FILTER, |(_, ns, _)| ns);
    let model_key = serde_json::to_string(&format!("{namespace}/model")).unwrap();
    let mut patch = vec![format!("{model_key}: {model_file}")];
    if let Some((selector, _, bare)) = first {
        // A bare Rime filter ticket uses the shared "filter" namespace.
        // Give the managed model its own namespace without changing any other filter.
        if bare {
            patch.push(format!("{selector}: {TICKET}"));
        }
        for (selector, _, _) in matches {
            // Non-scalar entries are ignored by Rime's component factory. Use
            // the originating selector so later @before insertions cannot shift it.
            patch.push(format!("{selector}: []"));
        }
    } else {
        // KeyTao first merges this map into the custom patch with `patch/+`.
        // The outer /= leaves a literal @next/= in that patch. When Rime
        // applies it to the schema, this appends after existing @last and
        // @next edits without replacing either the filter list or those edits.
        patch.push(format!("engine/filters/@next/=/=: {TICKET}"));
    }
    for namespace in translator_namespaces(root, schema, custom, "script_translator") {
        let key = serde_json::to_string(&format!("{namespace}/max_sentences")).unwrap();
        patch.push(format!("{key}: {max_sentences}"));
        if let Some(percent) = sentence_cutoff_percent {
            let key =
                serde_json::to_string(&format!("{namespace}/sentence_cutoff_threshold")).unwrap();
            patch.push(format!("{key}: {}", f64::from(percent) / 100.0));
        }
    }
    patch
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn sentence_settings_follow_active_script_translator_namespaces() {
        let root = tempfile::tempdir().unwrap();
        std::fs::write(
            root.path().join("base.schema.yaml"),
            "engine: {translators: [script_translator@old, script_translator@custom], filters: [ime_lm_filter@sentence]}",
        ).unwrap();
        let schema = serde_yaml::from_str("__include: base.schema:/").unwrap();
        let custom = serde_yaml::from_str(
            "patch: {engine/translators/@0: table_translator@replacement, engine/translators/+: [script_translator]}",
        ).unwrap();
        let patch = |custom, cutoff| -> Value {
            let settings = reranker_patch(root.path(), &schema, custom, keytao_core::MANAGED_SENTENCE_25M_MODEL_FILE, 9, cutoff);
            serde_yaml::from_str(&format!("{{{}}}", settings.join(", "))).unwrap()
        };
        let overridden = patch(&custom, Some(35));
        for namespace in ["custom", "translator"] {
            assert_eq!(
                overridden[format!("{namespace}/max_sentences")].as_i64(),
                Some(9)
            );
            assert_eq!(
                overridden[format!("{namespace}/sentence_cutoff_threshold")].as_f64(),
                Some(0.35)
            );
        }
        assert_eq!(
            overridden["sentence/model"].as_str(),
            Some(keytao_core::MANAGED_SENTENCE_25M_MODEL_FILE)
        );
        assert!(overridden["old/max_sentences"].is_null());
        assert!(overridden["replacement/max_sentences"].is_null());
        assert!(patch(&custom, None)["custom/sentence_cutoff_threshold"].is_null());
        let table_only =
            serde_yaml::from_str("patch: {engine/translators: [table_translator]}").unwrap();
        assert_eq!(patch(&table_only, Some(100)).as_mapping().unwrap().len(), 1);
    }
}
