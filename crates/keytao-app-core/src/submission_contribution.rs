use super::*;
use std::collections::BTreeSet;

const DESCRIPTION: &str = "KeyTao 词库编辑器";

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct ContributionEntries {
    pub package: String,
    pub entries: Vec<SubmissionWord>,
    pub explicit_consent: Option<bool>,
}

#[derive(Debug, Deserialize)]
pub struct ContributionOrder {
    pub code: String,
    pub words: Vec<String>,
}

#[derive(Debug, Serialize)]
pub struct ContributionOutcome {
    pub preview: Option<SubmissionPreview>,
    pub message: String,
}

fn unchanged(message: &str) -> ContributionOutcome {
    ContributionOutcome {
        preview: None,
        message: message.into(),
    }
}

fn preference_path(core: &Core, account: i64) -> std::path::PathBuf {
    core.env()
        .data_dir
        .join(format!("dictionary-contribution-{account}.json"))
}

pub fn contribution_enabled(core: &Core) -> Result<bool, CoreError> {
    preference_for(core, account_id(core)?)
}

fn preference_for(core: &Core, account: i64) -> Result<bool, CoreError> {
    match std::fs::read(preference_path(core, account)) {
        Ok(bytes) => Ok(serde_json::from_slice(&bytes)?),
        Err(err) if err.kind() == std::io::ErrorKind::NotFound => Ok(false),
        Err(err) => Err(err.into()),
    }
}

pub fn set_contribution_enabled(
    core: &Core,
    expected_account_id: i64,
    enabled: bool,
) -> Result<(), CoreError> {
    if account_id(core)? != expected_account_id {
        return Err(CoreError::Permission("登录账号已切换".into()));
    }
    crate::scheme_files::write_file_atomic(
        &preference_path(core, expected_account_id),
        &serde_json::to_vec(&enabled)?,
    )?;
    Ok(())
}

pub fn dictionary_contribution_drafts(core: &Core) -> Result<Vec<SubmissionPreview>, CoreError> {
    Ok(read_drafts(core, account_id(core)?)?
        .into_iter()
        .filter(|draft| draft.dictionary_contribution)
        .collect())
}

fn phrase_word(word: &str) -> bool {
    (2..=8).contains(&word.chars().count()) && word.chars().all(|c|
        matches!(c, '\u{3400}'..='\u{4dbf}' | '\u{4e00}'..='\u{9fff}' | '\u{20000}'..='\u{2fa1f}'))
}

fn phrase_code(code: &str) -> bool {
    (1..=6).contains(&code.len()) && code.bytes().all(|b| b.is_ascii_lowercase())
}

pub async fn draft_dictionary_contribution(
    core: &Core,
    expected_account_id: i64,
    schema_id: &str,
    entries: ContributionEntries,
    order: Option<ContributionOrder>,
) -> Result<ContributionOutcome, CoreError> {
    let _lock = SUBMISSION_LOCK.lock().await;
    draft_at(
        core,
        expected_account_id,
        schema_id,
        entries,
        order,
        API_BASE,
    )
    .await
}

pub(super) async fn draft_at(
    core: &Core,
    account: i64,
    schema: &str,
    entries: ContributionEntries,
    order: Option<ContributionOrder>,
    url: &str,
) -> Result<ContributionOutcome, CoreError> {
    validate_source(core, &entries.package, schema)?;
    let api = ApiClient::for_account(core, url, account);
    let ContributionEntries { mut entries, explicit_consent: consent, .. } = entries;
    let new_words = order.is_none();
    let check_consent = || {
        if account_id(core)? != account {
            return Err(CoreError::Permission("登录账号已切换".into()));
        }
        let allowed = match consent {
            Some(checked) => checked && new_words,
            None => preference_for(core, account)?,
        };
        if !allowed {
            return Err(CoreError::Permission("请先授权本次词条贡献或开启自动草稿".into()));
        }
        Ok(())
    };
    check_consent()?;
    if entries.len() > 500 || (order.is_some() && !entries.is_empty()) {
        return Err(CoreError::Other(
            "请分别处理同码调序和新增词条，每批最多 500 条".into(),
        ));
    }
    let mut weights = BTreeMap::new();
    let mut seen = HashSet::new();
    entries.retain(|e| {
        e.remark.is_none()
            && phrase_word(&e.word)
            && phrase_code(&e.code)
            && seen.insert((e.word.clone(), e.code.clone()))
    });
    if let Some(order) = order {
        if !phrase_code(&order.code)
            || !(2..=8).contains(&order.words.len())
            || !order.words.iter().all(|w| phrase_word(w))
            || order.words.iter().collect::<HashSet<_>>().len() != order.words.len()
        {
            return Ok(unchanged("此候选链保留在个人词库"));
        }
        let response = api
            .request(
                Method::GET,
                &format!("/api/phrases/context?code={}&type=Phrase", order.code),
                None,
            )
            .await?;
        let mut current = Vec::new();
        for row in response["at"].as_array().ok_or_else(invalid_response)? {
            let word = row["word"]
                .as_str()
                .ok_or_else(invalid_response)?
                .to_owned();
            let weight = serde_json::from_value::<i32>(row["weight"].clone())?;
            if row["code"] != order.code || weight < 100 {
                return Err(invalid_response());
            }
            current.push((word, weight));
        }
        current.sort_by_key(|(_, weight)| *weight);
        if current.len() != order.words.len()
            || !order
                .words
                .iter()
                .all(|w| current.iter().any(|(s, _)| s == w))
        {
            return Ok(unchanged("本地与官方同码词组不同，保留个人顺序"));
        }
        if current.iter().map(|(w, _)| w).eq(&order.words) {
            return Ok(unchanged("云端顺序已一致"));
        }
        let chain: Vec<_> = current
            .iter()
            .map(|(word, weight)| json!({"word":word,"weight":weight,"source":"current"}))
            .collect();
        check_consent()?;
        let assessment = api
            .request(
                Method::POST,
                "/api/phrases/commonness-order",
                Some(json!({"chains":[{"type":"Phrase","code":order.code,"entries":chain}]})),
            )
            .await?;
        let assessed = &assessment["chains"][0];
        if assessed["code"] != order.code || assessed["type"] != "Phrase" {
            return Err(invalid_response());
        }
        match assessed["status"].as_str() {
            Some("ask") => return Ok(unchanged("常见度判断需要人工确认，已保留个人顺序")),
            Some("keep") => return Ok(unchanged("常见度评估建议保留官方顺序")),
            Some("reorder") if assessed["orderedWords"] != json!(order.words) => {
                return Ok(unchanged("常见度评估与本地排序不同，已保留个人顺序"));
            }
            Some("reorder") => (),
            _ => return Err(invalid_response()),
        }
        let reserved: Vec<i32> = serde_json::from_value(
            assessment["reservedWeights"][format!("{}|Phrase", order.code)].clone(),
        )?;
        weights = order_weights(&current, &order.words, &reserved)?;
        entries = order
            .words
            .into_iter()
            .filter(|w| weights.contains_key(w))
            .map(|word| SubmissionWord {
                word,
                code: order.code.clone(),
                remark: None,
            })
            .collect();
    }
    if entries.is_empty() {
        return Ok(unchanged("没有符合公共词库规则的词组"));
    }
    let codes: BTreeSet<_> = entries.iter().map(|e| e.code.clone()).collect();
    let mut preview = SubmissionPreview {
        account_id: account,
        items: entries,
        already_published: vec![],
        already_pending: vec![],
        conflicts: vec![],
        warnings: vec![],
        batch_id: None,
        content_version: None,
        warning_digest: None,
        dictionary_contribution: true,
        order_weights: weights,
    };
    // One lookup also recovers a draft whose creation response was lost.
    for status in ["Draft", "Submitted"] {
        for batch in relevant_batches(&api, &codes, status).await? {
            let prs = batch["pullRequests"]
                .as_array()
                .ok_or_else(invalid_response)?;
            if status == "Draft"
                && batch["creatorId"] == account
                && batch["description"] == DESCRIPTION
                && prs.len() == preview.items.len()
                && preview.items.iter().all(|entry| {
                    prs.iter().any(|p| {
                        same_key(p, entry)
                            && p["type"] == "Phrase"
                            && p["remark"].is_null()
                            && match preview.order_weights.get(&entry.word) {
                                Some(w) => {
                                    p["action"] == "Change"
                                        && p["oldWord"] == entry.word
                                        && p["weight"] == *w
                                }
                                None => p["action"] == "Create",
                            }
                    })
                })
            {
                attach_batch(&mut preview, &batch)?;
                check_consent()?;
                save_draft(core, &preview)?;
                return Ok(ContributionOutcome {
                    preview: Some(preview),
                    message: "已找到云端草稿".into(),
                });
            }
            if !preview.order_weights.is_empty()
                && prs.iter().any(|p| {
                    p["status"] != "Rejected"
                        && p["code"].as_str().is_some_and(|c| codes.contains(c))
                })
            {
                return Ok(unchanged("同码链已有草稿或待审变更，请先处理已有批次"));
            }
            preview.items.retain(|entry| {
                !prs.iter()
                    .any(|p| p["status"] != "Rejected" && same_key(p, entry))
            });
        }
    }
    if preview.order_weights.is_empty() && !preview.items.is_empty() {
        check_consent()?;
        let words: BTreeSet<_> = preview.items.iter().map(|entry| &entry.word).collect();
        let inferred = api
            .request(
                Method::POST,
                "/api/phrases/infer-batch",
                Some(json!({"words":words})),
            )
            .await?;
        let rows = inferred["results"]
            .as_array()
            .ok_or_else(invalid_response)?;
        if rows.len() != words.len() {
            return Err(invalid_response());
        }
        let mut eligible = HashSet::new();
        for (word, row) in words.into_iter().zip(rows) {
            if row["word"] != *word {
                return Err(invalid_response());
            }
            let existing = row["wordExists"].as_array().ok_or_else(invalid_response)?;
            if existing.is_empty()
                && row["suggestionStatus"] == "available"
                && row["type"] == "Phrase"
                && let Some(code) = row["suggestion"].as_str()
            {
                eligible.insert((word.clone(), code.to_owned()));
            }
        }
        preview
            .items
            .retain(|entry| eligible.contains(&(entry.word.clone(), entry.code.clone())));
    }
    if preview.items.is_empty() {
        return Ok(unchanged(
            "词组已收录、已有草稿或待审，或编码未通过平台校验",
        ));
    }
    let mut items: Vec<_> = preview
        .items
        .iter()
        .enumerate()
        .map(|(index, entry)| {
            let mut item = json!({"id":index.to_string(),"action":"Create","word":entry.word,
            "code":entry.code,"type":"Phrase"});
            if let Some(weight) = preview.order_weights.get(&entry.word) {
                item["action"] = json!("Change");
                item["oldWord"] = json!(entry.word);
                item["weight"] = json!(weight);
            }
            item
        })
        .collect();
    check_consent()?;
    let checked = api
        .request(
            Method::POST,
            "/api/pull-requests/check-conflicts-batch",
            Some(json!({"items":items})),
        )
        .await?;
    let results = checked["results"].as_array().ok_or_else(invalid_response)?;
    if results.len() != items.len() {
        return Err(invalid_response());
    }
    let mut allowed = BTreeSet::new();
    for (index, row) in results.iter().enumerate() {
        if row["id"] != index.to_string() {
            return Err(invalid_response());
        }
        if !row["conflict"]["hasConflict"]
            .as_bool()
            .ok_or_else(invalid_response)?
        {
            allowed.insert(index.to_string());
        }
    }
    if !preview.order_weights.is_empty() && allowed.len() != items.len() {
        return Ok(unchanged("同码链存在冲突，已保留个人顺序"));
    }
    let warnings = checked["warnings"]
        .as_array()
        .ok_or_else(invalid_response)?;
    preview.warnings = warnings
        .iter()
        .filter(|w| w["id"].as_str().is_some_and(|i| allowed.contains(i)))
        .cloned()
        .collect();
    preview.items = preview
        .items
        .into_iter()
        .enumerate()
        .filter(|(i, _)| allowed.contains(&i.to_string()))
        .map(|(_, e)| e)
        .collect();
    items.retain(|v| allowed.contains(v["id"].as_str().unwrap()));
    if items.is_empty() {
        return Ok(unchanged("词条存在冲突，请在平台核对"));
    }
    check_consent()?;
    let created = api
        .request(
            Method::POST,
            "/api/pull-requests/batch",
            Some(json!({"items":items,"batchDescription":DESCRIPTION,"dictionaryDraft":true})),
        )
        .await?;
    let mut batch = created["batch"].clone();
    if batch["creatorId"] != account {
        return Err(invalid_response());
    }
    if batch["status"] == "Submitted" {
        return Ok(unchanged("相同的词库变更已在审核中"));
    }
    if batch["status"] != "Draft" {
        return Err(invalid_response());
    }
    batch["contentVersion"] = created["contentVersion"].clone();
    attach_batch(&mut preview, &batch)?;
    check_consent()?;
    save_draft(core, &preview)?;
    Ok(ContributionOutcome {
        preview: Some(preview),
        message: "已保存到云端草稿，确认后可送审".into(),
    })
}

fn same_key(pr: &Value, entry: &SubmissionWord) -> bool {
    pr["word"] == entry.word && pr["code"] == entry.code
}

fn attach_batch(preview: &mut SubmissionPreview, batch: &Value) -> Result<(), CoreError> {
    let id = batch["id"].as_str().ok_or_else(invalid_response)?;
    batch_path(id)?;
    preview.batch_id = Some(id.into());
    preview.content_version = Some(
        batch["contentVersion"]
            .as_u64()
            .ok_or_else(invalid_response)?,
    );
    Ok(())
}

fn order_weights(
    current: &[(String, i32)],
    order: &[String],
    reserved: &[i32],
) -> Result<BTreeMap<String, i32>, CoreError> {
    if current.iter().any(|(_, w)| !reserved.contains(w)) {
        return Err(invalid_response());
    }
    let mut last = 99i32;
    let mut result = BTreeMap::new();
    for word in order {
        let weight = current
            .iter()
            .find(|(w, _)| w == word)
            .ok_or_else(invalid_response)?
            .1;
        if weight > last {
            last = weight;
        } else {
            loop {
                last = last.checked_add(1).ok_or_else(invalid_response)?;
                if !reserved.contains(&last) {
                    break;
                }
            }
            result.insert(word.clone(), last);
        }
    }
    Ok(result)
}

async fn relevant_batches(
    api: &ApiClient<'_>,
    codes: &BTreeSet<String>,
    status: &str,
) -> Result<Vec<Value>, CoreError> {
    let owner = if status == "Draft" {
        "&onlyMine=true"
    } else {
        ""
    };
    let search = if codes.len() == 1 {
        format!("&search={}", codes.first().unwrap())
    } else {
        String::new()
    };
    let mut found = Vec::new();
    for page in 1..=100 {
        let path = format!("/api/batches?status={status}{owner}{search}&page={page}&pageSize=100");
        let response = api.request(Method::GET, &path, None).await?;
        let pagination: Pagination = serde_json::from_value(response["pagination"].clone())?;
        if pagination.page != page || pagination.total_pages > 100 {
            return Err(invalid_response());
        }
        for batch in response["batches"]
            .as_array()
            .ok_or_else(invalid_response)?
        {
            if batch["status"] != status {
                return Err(invalid_response());
            }
            let prs = batch["pullRequests"]
                .as_array()
                .ok_or_else(invalid_response)?;
            let count = batch["_count"]["pullRequests"]
                .as_u64()
                .ok_or_else(invalid_response)?;
            if count < prs.len() as u64 {
                return Err(invalid_response());
            }
            if count == prs.len() as u64
                && !prs
                    .iter()
                    .any(|p| p["code"].as_str().is_some_and(|c| codes.contains(c)))
            {
                continue;
            }
            if count > prs.len() as u64
                || (status == "Draft" && batch["description"] == DESCRIPTION)
            {
                let id = batch["id"].as_str().ok_or_else(invalid_response)?;
                let detail = api.request(Method::GET, &batch_path(id)?, None).await?;
                let live = &detail["batch"];
                if live["id"] != id || live["status"] != status {
                    return Err(CoreError::Other("云端批次已变更，请重试".into()));
                }
                found.push(live.clone());
            } else {
                found.push(batch.clone());
            }
        }
        if page >= pagination.total_pages {
            return Ok(found);
        }
    }
    Err(invalid_response())
}
