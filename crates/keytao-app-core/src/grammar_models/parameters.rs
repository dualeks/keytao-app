use super::*;

pub type ModelParameters = BTreeMap<String, i32>;
pub type SchemaModelParameters = BTreeMap<String, BTreeMap<String, ModelParameters>>;

#[derive(Debug, Serialize)]
pub struct ModelParameter {
    pub key: &'static str,
    pub label: &'static str,
    pub description: &'static str,
    pub min: i32,
    pub max: i32,
    pub default_value: i32,
}

impl GrammarModelSpec {
    pub(super) fn parameters(&self) -> Vec<ModelParameter> {
        let parameter = |key, label, description, min, max, default_value| ModelParameter {
            key,
            label,
            description,
            min,
            max,
            default_value,
        };
        if reranker_spec(self.id).is_some() {
            return vec![
                parameter(
                    "max_sentences",
                    "重排范围",
                    "拼音翻译器最多生成多少个整句供水杉择优。候选越多，模型可比较的范围越大。",
                    1,
                    RERANKER_MAX_SENTENCES,
                    RERANKER_MAX_SENTENCES,
                ),
                parameter(
                    "sentence_cutoff_percent",
                    "备选整句允许分差（%）",
                    "相邻备选整句得分允许相差的比例。数值越高，越多整句有机会参与重排。未调整时沿用方案设置。",
                    0,
                    100,
                    10,
                ),
            ];
        }
        let wanxiang = self.wanxiang_tuned;
        vec![
            parameter(
                "collocation_min_length",
                "强搭配最短长度",
                "搭配达到这个字数时使用常规搭配分。低于此长度的局部匹配使用弱搭配分。",
                2,
                9,
                2,
            ),
            parameter(
                "collocation_max_length",
                "搭配查询长度",
                "控制每次搭配查询向前后取字的范围，数值越大，能利用的上下文越长。",
                2,
                9,
                if wanxiang { 6 } else { 5 },
            ),
            parameter(
                "collocation_penalty",
                "搭配分",
                "命中常规搭配时加到模型得分的数值。越接近零，越倾向选用这类搭配。",
                -100,
                0,
                if wanxiang { -14 } else { -12 },
            ),
            parameter(
                "non_collocation_penalty",
                "无搭配分",
                "找不到搭配时的基础分。数值越低，模型越偏向有搭配记录的组合。",
                -100,
                0,
                if wanxiang { -6 } else { -12 },
            ),
            parameter(
                "weak_collocation_penalty",
                "弱搭配分",
                "短于强搭配长度、且仅部分匹配时使用的分数。数值越低，这类组合越难排在前面。",
                -100,
                0,
                if wanxiang { -100 } else { -24 },
            ),
            parameter(
                "rear_penalty",
                "句尾搭配分",
                "词语命中模型中的句尾记录时使用的分数，越接近零，句尾匹配越容易排在前面。",
                -100,
                0,
                -18,
            ),
            parameter(
                "max_homophones",
                "同音候选上限",
                "拼音翻译器为每个音节组合保留的同音词数量。增加上限可比较更多组句组合。",
                1,
                32,
                if wanxiang { 8 } else { 7 },
            ),
            parameter(
                "max_homographs",
                "同码候选上限",
                "码表翻译器对同一编码最多比较的候选词数。数值越大，参与组句的同码词越多。",
                1,
                32,
                7,
            ),
            parameter(
                "contextual_suggestions",
                "上文联想",
                "设为 1 时，翻译器会参考之前输入的文字。设为 0 时关闭上文联想。",
                0,
                1,
                1,
            ),
        ]
    }

    pub(crate) fn validate_parameters(&self, values: &ModelParameters) -> Result<(), CoreError> {
        let parameters = self.parameters();
        for (key, value) in values {
            let spec = parameters
                .iter()
                .find(|spec| spec.key == key)
                .ok_or_else(|| CoreError::Other(format!("未知模型参数：{key}")))?;
            if !(spec.min..=spec.max).contains(value) {
                return Err(CoreError::Other(format!(
                    "{}的范围为 {} 至 {}",
                    spec.label, spec.min, spec.max
                )));
            }
        }
        let value = |key| {
            parameters
                .iter()
                .find(|spec| spec.key == key)
                .map(|spec| values.get(key).copied().unwrap_or(spec.default_value))
        };
        if let (Some(min), Some(max)) = (
            value("collocation_min_length"),
            value("collocation_max_length"),
        ) && min > max
        {
            return Err(CoreError::Other(
                "强搭配最短长度不能超过搭配查询长度".into(),
            ));
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn catalog_validates_limits_combinations_and_model_specific_keys() {
        for model in CATALOG.iter().chain(RERANKERS.iter().map(|release| &release.spec)) {
            let defaults = model
                .parameters()
                .into_iter()
                .map(|p| (p.key.into(), p.default_value))
                .collect();
            model.validate_parameters(&defaults).unwrap();
            assert!(
                model
                    .validate_parameters(&ModelParameters::from([("foreign".into(), 0)]))
                    .is_err()
            );
        }
        let gram = find_spec(OCTAGRAM_HANS_ID).unwrap();
        assert!(
            gram.validate_parameters(&ModelParameters::from([(
                "collocation_min_length".into(),
                7
            )]))
            .is_err()
        );
        assert!(
            gram.validate_parameters(&ModelParameters::from([(
                "contextual_suggestions".into(),
                2
            )]))
            .is_err()
        );
        assert!(
            gram.validate_parameters(&ModelParameters::from([("max_sentences".into(), 5)]))
                .is_err()
        );
        assert!(
            RERANKER
                .validate_parameters(&ModelParameters::from([("max_sentences".into(), 10)]))
                .is_err()
        );
        assert!(
            RERANKER
                .validate_parameters(&ModelParameters::from([(
                    "sentence_cutoff_percent".into(),
                    -1
                )]))
                .is_err()
        );
    }
}

#[cfg(test)]
pub(crate) fn managed_patch_for(id: &str, overrides: Option<&ModelParameters>) -> Option<String> {
    managed_patch_for_schema(id, id, overrides, |_| Default::default())
}

pub(crate) fn managed_patch_for_schema(
    id: &str,
    language: &str,
    overrides: Option<&ModelParameters>,
    namespaces: impl Fn(&str) -> std::collections::BTreeSet<String>,
) -> Option<String> {
    let spec = find_spec(id)?;
    let mut fields = vec![format!("grammar/language: {language}")];
    for param in spec.parameters() {
        let value = overrides.and_then(|values| values.get(param.key));
        // The essay presets inherit penalties from the schema or Octagram until explicitly tuned.
        if value.is_none() && !spec.wanxiang_tuned && param.key.ends_with("_penalty") {
            continue;
        }
        let value = value.copied().unwrap_or(param.default_value);
        let classes: &[&str] = match param.key {
            "contextual_suggestions" => &["script_translator", "table_translator"],
            "max_homophones" => &["script_translator"],
            "max_homographs" => &["table_translator"],
            _ => &[],
        };
        let group = if classes.is_empty() {
            "grammar"
        } else {
            "translator"
        };
        let scalar = if param.key == "contextual_suggestions" {
            (value != 0).to_string()
        } else {
            value.to_string()
        };
        fields.push(format!("{group}/{}: {scalar}", param.key));
        if overrides.is_some_and(|values| values.contains_key(param.key)) {
            let names: std::collections::BTreeSet<_> =
                classes.iter().flat_map(|class| namespaces(class)).collect();
            for namespace in names.iter().filter(|ns| ns.as_str() != group) {
                let path = serde_json::to_string(&format!("{namespace}/{}", param.key)).unwrap();
                fields.push(format!("{path}: {scalar}"));
            }
        }
    }
    Some(format!("{{{}}}", fields.join(", ")))
}
