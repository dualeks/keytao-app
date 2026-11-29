use serde_yaml::Value;
use std::path::Path;

const FILTER: &str = "ime_lm_filter";
const TICKET: &str = "ime_lm_filter@ime_lm_filter";
type Filters = Vec<(Value, String)>;

fn append(filters: &mut Filters, values: &[Value]) {
    for value in values {
        filters.push((value.clone(), format!("engine/filters/@{}", filters.len())));
    }
}

// Read only the filter branch. Rime allows a list to be replaced, appended to,
// or edited by index, both in the schema and in referenced custom patches.
fn apply(root: &Path, doc: &Value, node: &Value, path: &str, depth: usize, filters: &mut Filters) {
    if depth > 16 {
        return;
    }
    if path == "engine/filters" && !node.is_mapping() {
        filters.clear();
        if let Some(items) = node.as_sequence() {
            append(filters, items);
        }
        return;
    }
    if path == "engine/filters/+" {
        if let Some(extra) = node.as_sequence() {
            append(filters, extra);
        }
        return;
    }
    if let Some(reference) = path.strip_prefix("engine/filters/@") {
        let (index, insert) = if reference == "next" {
            (filters.len(), true)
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
                (filters.len() + offset).saturating_sub(1)
            } else if let Ok(index) = position.parse::<usize>() {
                index.saturating_add(offset)
            } else {
                return;
            };
            (index.min(filters.len()), insert)
        };
        let entry = (node.clone(), path.to_owned());
        if insert || index == filters.len() {
            filters.insert(index, entry);
        } else {
            filters[index] = entry;
        }
        return;
    }
    let Some(map) = node.as_mapping() else { return };
    let apply_directive = |value: &Value, filters: &mut Filters| {
        let entries = value
            .as_sequence()
            .map(Vec::as_slice)
            .unwrap_or_else(|| std::slice::from_ref(value));
        for entry in entries {
            if let Some(reference) = entry.as_str() {
                crate::grammar_hint::with_reference(root, doc, reference, |doc, node| {
                    apply(root, doc, node, path, depth + 1, filters);
                });
            } else {
                apply(root, doc, entry, path, depth + 1, filters);
            }
        }
    };
    if let Some(include) = map.get("__include") {
        apply_directive(include, filters);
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
        if next.is_empty()
            || next == "engine"
            || next == "engine/filters"
            || next.starts_with("engine/filters/")
        {
            apply(root, doc, &map[key], next, depth + 1, filters);
        }
    }
    if let Some(patch) = map.get("__patch") {
        apply_directive(patch, filters);
    }
}

pub(super) fn reranker_patch(root: &Path, schema: &Value, custom: &Value) -> Vec<String> {
    let mut filters = Vec::new();
    apply(root, schema, schema, "", 0, &mut filters);
    for (index, (_, selector)) in filters.iter_mut().enumerate() {
        *selector = format!("engine/filters/@{index}");
    }
    apply(root, custom, custom, "", 0, &mut filters);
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
    let mut patch = vec![format!(
        "{model_key}: {}",
        crate::grammar_models::RERANKER_RUNTIME_FILE
    )];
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
        patch.push(format!("engine/filters/+: [{TICKET}]"));
    }
    patch
}
