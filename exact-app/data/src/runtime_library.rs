//! Library, Cloud Account, Scheme Profile Sync, User Words (single/batch/edit/compare/stock),
//! and Rime Dictionary Editor (filtered browse + exact row counts + recode/restore) handlers.

use crate::core_runtime::RuntimeState;
use crate::shapes::{
    AccountStatsModel, ActionResult, ContributionDraftItem, DictChainEntry, DictChainModel,
    DictPage, DictRow, PendingSyncDeletionModel, SubmissionPreviewModel, UserWordItem,
};

pub(crate) async fn load_account_stats(state: &RuntimeState) -> AccountStatsModel {
    let app_state = state.core.state();
    if app_state.auth_token.is_none() || app_state.user.is_none() {
        return AccountStatsModel::default();
    }
    let sync_state = keytao_app_core::scheme_sync::sync_state(&state.core);
    let sync_summary = sync_state
        .get("lastSyncedAt")
        .or_else(|| sync_state.get("last_synced_at"))
        .and_then(|v| v.as_str())
        .filter(|s| !s.is_empty())
        .map(|s| format!("上次方案同步：{s}"))
        .unwrap_or_else(|| "已关联云端配置同步".into());

    let contribution_drafts: Vec<ContributionDraftItem> =
        keytao_app_core::submission::dictionary_contribution_drafts(&state.core)
            .unwrap_or_default()
            .into_iter()
            .enumerate()
            .map(|(idx, draft)| {
                let sample: Vec<String> = draft
                    .items
                    .iter()
                    .take(4)
                    .map(|it| format!("{}({})", it.word, it.code))
                    .collect();
                let mut summary = sample.join("、");
                if draft.items.len() > 4 {
                    summary.push_str(&format!(" 等 {} 条", draft.items.len()));
                }
                ContributionDraftItem {
                    index: idx as f64,
                    package_key: "keytao".into(),
                    schema_id: draft.batch_id.unwrap_or_else(|| format!("草稿 #{}", idx + 1)),
                    item_count: draft.items.len() as f64,
                    summary,
                }
            })
            .collect();

    // Refresh pending words cache in background so user word cards show "待审核" badges.
    if let Ok(pending) = keytao_app_core::submission::pending_user_words(&state.core).await {
        let mut set = state
            .pending_words
            .lock()
            .unwrap_or_else(|e| e.into_inner());
        set.clear();
        for w in pending {
            set.insert((w.word, w.code));
        }
    }

    match keytao_app_core::account::get_account_stats(&state.core).await {
        Ok(stats) => AccountStatsModel {
            logged_in: true,
            batches_count: stats.batches_count as f64,
            pull_requests_count: stats.pull_requests_count as f64,
            submitted_batches: stats.submitted_batches as f64,
            published_batches: stats.published_batches as f64,
            sync_summary,
            contribution_drafts,
        },
        Err(_) => AccountStatsModel {
            logged_in: true,
            batches_count: 0.0,
            pull_requests_count: 0.0,
            submitted_batches: 0.0,
            published_batches: 0.0,
            sync_summary,
            contribution_drafts,
        },
    }
}

pub(crate) async fn load_user_words(state: &RuntimeState, scheme: &str) -> Vec<UserWordItem> {
    if scheme.trim().is_empty() {
        return Vec::new();
    }
    let _guard = state.install_lock.lock().await;
    let Ok(words) =
        keytao_app_core::user_words::list_user_words(&state.core, scheme, &state.host.root)
    else {
        return Vec::new();
    };
    let compare_map = state
        .word_comparisons
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .get(scheme)
        .cloned()
        .unwrap_or_default();
    let pending_set = state
        .pending_words
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .clone();

    let mut items: Vec<UserWordItem> = words
        .into_iter()
        .map(|w| {
            let key = format!("{}\t{}", w.word, w.code);
            let (compare_status, compare_note) = if w.remove {
                ("removed".to_string(), "已屏蔽原厂词条".to_string())
            } else if pending_set.contains(&(w.word.clone(), w.code.clone())) {
                ("pending".to_string(), "待平台审核".to_string())
            } else {
                compare_map.get(&key).cloned().unwrap_or_default()
            };
            UserWordItem {
                id: w.id as f64,
                word: w.word,
                code: w.code,
                weight: w.weight.unwrap_or_default(),
                compare_status,
                compare_note,
                removed: w.remove,
            }
        })
        .collect();
    items.sort_by_key(|item| item.removed);
    items
}

pub(crate) async fn search_stock_words(
    state: &RuntimeState,
    scheme: &str,
    query: &str,
) -> Vec<UserWordItem> {
    if scheme.trim().is_empty() || query.trim().is_empty() {
        return Vec::new();
    }
    let _guard = state.install_lock.lock().await;
    let removed_set: std::collections::HashSet<(String, String)> =
        keytao_app_core::user_words::list_user_words(&state.core, scheme, &state.host.root)
            .unwrap_or_default()
            .into_iter()
            .filter(|w| w.remove)
            .map(|w| (w.word, w.code))
            .collect();
    let Ok(words) = keytao_app_core::user_words::search_stock_words(&state.core, scheme, query.trim())
    else {
        return Vec::new();
    };
    words
        .into_iter()
        .take(30)
        .map(|w| {
            let is_removed = removed_set.contains(&(w.word.clone(), w.code.clone()));
            UserWordItem {
                id: w.id as f64,
                word: w.word,
                code: w.code,
                weight: w.weight.unwrap_or_default(),
                compare_status: if is_removed { "removed".into() } else { "stock".into() },
                compare_note: if is_removed { "已屏蔽原厂词".into() } else { "原厂词库".into() },
                removed: is_removed,
            }
        })
        .collect()
}

pub(crate) async fn search_dict(
    state: &RuntimeState,
    scheme: String,
    schema_id: String,
    query: String,
    exact_code: bool,
    table: String,
    modified_only: bool,
    homographs_only: bool,
    offset: usize,
) -> DictPage {
    if scheme.trim().is_empty() || schema_id.trim().is_empty() {
        return DictPage::default();
    }
    let core = state.core.clone();
    let root = state.host.root.clone();
    let table_opt = (!table.trim().is_empty()).then(|| table.trim().to_string());
    const PAGE_SIZE: usize = 40;

    tokio::task::spawn_blocking(move || {
        let _ = keytao_app_core::dictionary_editor::ensure_runtime(&core, &root, &scheme);
        match keytao_app_core::dictionary_editor::browse_filtered(
            &root,
            &scheme,
            &schema_id,
            &query,
            exact_code,
            offset,
            PAGE_SIZE,
            table_opt.as_deref(),
            modified_only,
            homographs_only,
        ) {
            Ok(page) => {
                let total = page.total;
                let row_len = page.rows.len();
                let start_row = if total == 0 || row_len == 0 {
                    0
                } else {
                    offset + 1
                };
                let end_row = if row_len == 0 { 0 } else { offset + row_len };
                let total_pages = if total == 0 {
                    1
                } else {
                    (total + PAGE_SIZE - 1) / PAGE_SIZE
                };
                DictPage {
                    total: total as f64,
                    start_row: start_row as f64,
                    end_row: end_row as f64,
                    total_pages: total_pages as f64,
                    tables: page.tables,
                    rows: page
                        .rows
                        .into_iter()
                        .map(|r| DictRow {
                            word: r.word,
                            code: r.code,
                            weight: r.weight,
                            table: r.table,
                            overridden: r.overridden,
                        })
                        .collect(),
                }
            }
            Err(_) => DictPage::default(),
        }
    })
    .await
    .unwrap_or_default()
}

pub(crate) fn candidate_codes(
    state: &RuntimeState,
    package: &str,
    schema: &str,
    word: &str,
) -> ActionResult {
    if package.trim().is_empty() || schema.trim().is_empty() || word.trim().is_empty() {
        return ActionResult {
            ok: false,
            message: String::new(),
        };
    }
    let _ = keytao_app_core::dictionary_editor::ensure_runtime(
        &state.core,
        &state.host.root,
        package,
    );
    match keytao_app_core::dictionary_editor::candidate_codes(
        &state.host.root,
        package,
        schema,
        word,
    ) {
        Ok(codes) => ActionResult {
            ok: true,
            message: if codes.is_empty() {
                "无推荐候选编码".into()
            } else {
                format!("推荐编码：{}", codes.join(" / "))
            },
        },
        Err(err) => ActionResult {
            ok: false,
            message: format!("查询推荐编码失败：{err}"),
        },
    }
}

// ---------------------------------------------------------------------------
// Mutations
// ---------------------------------------------------------------------------

pub(crate) async fn account_login(
    state: &RuntimeState,
    name: &str,
    password: &str,
) -> ActionResult {
    let _guard = state.install_lock.lock().await;
    if name.trim().is_empty() || password.is_empty() {
        return ActionResult {
            ok: false,
            message: "请输入用户名和密码".into(),
        };
    }
    state.events.begin("login", "正在登录键道词库平台…");
    match keytao_app_core::account::keytao_login(&state.core, name.trim().into(), password.into())
        .await
    {
        Ok(session) => {
            let user_json = serde_json::to_value(&session.user).unwrap_or_default();
            let display = user_json
                .get("nickname")
                .or_else(|| user_json.get("username"))
                .or_else(|| user_json.get("name"))
                .and_then(|v| v.as_str())
                .unwrap_or(name.trim());
            let msg = format!("已登录账号 {display}");
            state.events.finish(true, &msg);
            ActionResult {
                ok: true,
                message: msg,
            }
        }
        Err(err) => {
            let msg = format!("登录失败：{err}");
            state.events.finish(false, &msg);
            ActionResult {
                ok: false,
                message: msg,
            }
        }
    }
}

pub(crate) async fn account_logout(state: &RuntimeState) -> ActionResult {
    let _guard = state.install_lock.lock().await;
    match state.core.clear_auth() {
        Ok(()) => ActionResult {
            ok: true,
            message: "已退出当前账号".into(),
        },
        Err(err) => ActionResult {
            ok: false,
            message: format!("退出登录失败：{err}"),
        },
    }
}

pub(crate) async fn account_sync_user_dict(state: &RuntimeState) -> ActionResult {
    let _guard = state.install_lock.lock().await;
    let Some(token) = state.core.state().auth_token else {
        return ActionResult {
            ok: false,
            message: "请先登录键道账号后再同步词库".into(),
        };
    };
    state.events.begin("sync_dict", "正在与云端同步个人词库…");
    match keytao_app_core::account::sync_user_dictionary(&state.core, &state.host, token, None).await
    {
        Ok(res) => {
            let msg = if res.pending {
                let m = format!(
                    "同步检测到待确认删除（本地 {} / 云端 {}）：{}",
                    res.local_deletions.len(),
                    res.server_deletions.len(),
                    res.message
                );
                *state
                    .pending_sync_deletions
                    .lock()
                    .unwrap_or_else(|e| e.into_inner()) = Some(res);
                m
            } else {
                *state
                    .pending_sync_deletions
                    .lock()
                    .unwrap_or_else(|e| e.into_inner()) = None;
                format!("云端词库同步完成（共 {} 条）：{}", res.count, res.message)
            };
            state.events.finish(true, &msg);
            ActionResult {
                ok: true,
                message: msg,
            }
        }
        Err(err) => {
            let msg = format!("云端词库同步失败：{err}");
            state.events.finish(false, &msg);
            ActionResult {
                ok: false,
                message: msg,
            }
        }
    }
}

pub(crate) fn load_pending_sync_deletions(state: &RuntimeState) -> PendingSyncDeletionModel {
    let guard = state
        .pending_sync_deletions
        .lock()
        .unwrap_or_else(|e| e.into_inner());
    match guard.as_ref() {
        Some(res) if res.pending => {
            let local_preview: Vec<String> = res
                .local_deletions
                .iter()
                .take(5)
                .map(|d| format!("{}({})", d.word, d.code))
                .collect();
            let server_preview: Vec<String> = res
                .server_deletions
                .iter()
                .take(5)
                .map(|d| format!("{}({})", d.word, d.code))
                .collect();
            let mut parts = Vec::new();
            if !res.local_deletions.is_empty() {
                parts.push(format!(
                    "将删除本地 {} 条：{}",
                    res.local_deletions.len(),
                    local_preview.join("、")
                ));
            }
            if !res.server_deletions.is_empty() {
                parts.push(format!(
                    "将删除云端 {} 条：{}",
                    res.server_deletions.len(),
                    server_preview.join("、")
                ));
            }
            PendingSyncDeletionModel {
                pending: true,
                local_count: res.local_deletions.len() as f64,
                server_count: res.server_deletions.len() as f64,
                summary: if parts.is_empty() {
                    res.message.clone()
                } else {
                    parts.join("；")
                },
            }
        }
        _ => PendingSyncDeletionModel::default(),
    }
}

pub(crate) async fn confirm_user_dict_sync(state: &RuntimeState, confirm: bool) -> ActionResult {
    let _guard = state.install_lock.lock().await;
    let pending = state
        .pending_sync_deletions
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .take();
    if !confirm {
        return ActionResult {
            ok: true,
            message: "已取消待确认删除，保留本地和云端词条".into(),
        };
    }
    let Some(prev) = pending else {
        return ActionResult {
            ok: false,
            message: "当前没有待确认的云端删除项".into(),
        };
    };
    let Some(token) = state.core.state().auth_token else {
        return ActionResult {
            ok: false,
            message: "请先登录键道账号后再确认同步".into(),
        };
    };
    let confirmation = keytao_app_core::account::UserDictionaryDeletionConfirmation {
        local_deletions: prev.local_deletions,
        server_deletions: prev.server_deletions,
    };
    state.events.begin("sync_dict", "正在确认并完成个人词库云端同步…");
    match keytao_app_core::account::sync_user_dictionary(
        &state.core,
        &state.host,
        token,
        Some(confirmation),
    )
    .await
    {
        Ok(res) => {
            if res.pending {
                *state
                    .pending_sync_deletions
                    .lock()
                    .unwrap_or_else(|e| e.into_inner()) = Some(res.clone());
            }
            let msg = format!("已确认并完成个人词库同步（共 {} 条）：{}", res.count, res.message);
            state.events.finish(true, &msg);
            ActionResult {
                ok: true,
                message: msg,
            }
        }
        Err(err) => {
            let msg = format!("确认词库同步失败：{err}");
            state.events.finish(false, &msg);
            ActionResult {
                ok: false,
                message: msg,
            }
        }
    }
}

pub(crate) async fn upload_scheme_profile(state: &RuntimeState) -> ActionResult {
    let _guard = state.install_lock.lock().await;
    state.events.begin("profile_upload", "正在上传方案配置到云端…");
    match keytao_app_core::scheme_sync::upload_profile(&state.core).await {
        Ok(_) => {
            let msg = "已上传当前方案配置到云端".to_string();
            state.events.finish(true, &msg);
            ActionResult {
                ok: true,
                message: msg,
            }
        }
        Err(err) => {
            let msg = format!("上传方案配置失败：{err}");
            state.events.finish(false, &msg);
            ActionResult {
                ok: false,
                message: msg,
            }
        }
    }
}

pub(crate) async fn fetch_and_apply_scheme_profile(state: &RuntimeState) -> ActionResult {
    let _guard = state.install_lock.lock().await;
    state
        .events
        .begin("profile_sync", "正在从云端拉取并应用方案配置…");
    match keytao_app_core::scheme_sync::fetch_profile(&state.core).await {
        Ok(profile) => {
            match keytao_app_core::scheme_sync::apply_profile(
                &state.core,
                profile,
                &state.host.root,
            )
            .await
            {
                Ok(_) => {
                    let msg = "已拉取并应用云端方案配置".to_string();
                    state.events.finish(true, &msg);
                    ActionResult {
                        ok: true,
                        message: msg,
                    }
                }
                Err(err) => {
                    let msg = format!("应用云端方案配置失败：{err}");
                    state.events.finish(false, &msg);
                    ActionResult {
                        ok: false,
                        message: msg,
                    }
                }
            }
        }
        Err(err) => {
            let msg = format!("拉取云端配置失败：{err}");
            state.events.finish(false, &msg);
            ActionResult {
                ok: false,
                message: msg,
            }
        }
    }
}

pub(crate) async fn set_contribution_enabled(state: &RuntimeState, enabled: bool) -> ActionResult {
    let _guard = state.install_lock.lock().await;
    let account_id = state
        .core
        .state()
        .user
        .as_ref()
        .and_then(|u| u.get("id").and_then(|v| v.as_i64()))
        .unwrap_or(0);
    if account_id <= 0 {
        return ActionResult {
            ok: false,
            message: "请先登录账号后再调整词库共建开关".into(),
        };
    }
    match keytao_app_core::submission::set_contribution_enabled(&state.core, account_id, enabled) {
        Ok(()) => ActionResult {
            ok: true,
            message: if enabled {
                "已开启加词平台自动贡献草稿".into()
            } else {
                "已关闭加词平台自动贡献草稿".into()
            },
        },
        Err(err) => ActionResult {
            ok: false,
            message: format!("更新词库共建设置失败：{err}"),
        },
    }
}

pub(crate) async fn add_user_word(
    state: &RuntimeState,
    scheme: &str,
    word: &str,
    code: &str,
    weight: &str,
) -> ActionResult {
    let _guard = state.install_lock.lock().await;
    let w = word.trim();
    let c = code.trim();
    if w.is_empty() || c.is_empty() {
        return ActionResult {
            ok: false,
            message: "请填写词语和编码".into(),
        };
    }
    let weight_opt = (!weight.trim().is_empty()).then(|| weight.trim().to_string());
    match keytao_app_core::user_words::add_user_word(
        &state.core,
        scheme,
        &state.host.root,
        w,
        c,
        weight_opt,
    ) {
        Ok(m) => ActionResult {
            ok: true,
            message: if m.already_exists {
                format!("词条「{w} / {c}」已存在")
            } else {
                format!("已添加自造词「{w}」({c})，点击「部署生效」即可使用")
            },
        },
        Err(err) => ActionResult {
            ok: false,
            message: format!("添加自造词失败：{err}"),
        },
    }
}

pub(crate) async fn add_user_words_batch(
    state: &RuntimeState,
    scheme: &str,
    text: &str,
) -> ActionResult {
    let _guard = state.install_lock.lock().await;
    if text.trim().is_empty() {
        return ActionResult {
            ok: false,
            message: "请输入要批量添加的词条（每行：词语 编码）".into(),
        };
    }
    match keytao_app_core::user_words::add_user_words_batch(
        &state.core,
        scheme,
        &state.host.root,
        text,
    ) {
        Ok(res) => ActionResult {
            ok: true,
            message: format!(
                "批量添加完成：新增 {} 条 · 重复 {} 条 · 无效 {} 行",
                res.added_count,
                res.duplicate_count,
                res.invalid_lines.len()
            ),
        },
        Err(err) => ActionResult {
            ok: false,
            message: format!("批量添加失败：{err}"),
        },
    }
}

pub(crate) async fn update_user_word(
    state: &RuntimeState,
    scheme: &str,
    id: u32,
    expected_word: &str,
    expected_code: &str,
    word: &str,
    code: &str,
    weight: &str,
) -> ActionResult {
    let _guard = state.install_lock.lock().await;
    let weight_opt = (!weight.trim().is_empty()).then(|| weight.trim().to_string());
    match keytao_app_core::user_words::update_user_word(
        &state.core,
        scheme,
        &state.host.root,
        id,
        expected_word,
        expected_code,
        word.trim(),
        code.trim(),
        weight_opt,
    ) {
        Ok(_) => ActionResult {
            ok: true,
            message: format!("已更新自造词「{}」({})", word.trim(), code.trim()),
        },
        Err(err) => ActionResult {
            ok: false,
            message: format!("更新自造词失败：{err}"),
        },
    }
}

pub(crate) async fn delete_user_word(
    state: &RuntimeState,
    scheme: &str,
    id: u32,
    word: &str,
    code: &str,
) -> ActionResult {
    let _guard = state.install_lock.lock().await;
    match keytao_app_core::user_words::delete_user_word(
        &state.core,
        scheme,
        &state.host.root,
        id,
        word,
        code,
    ) {
        Ok(_) => ActionResult {
            ok: true,
            message: format!("已删除自造词「{word}」({code})"),
        },
        Err(err) => ActionResult {
            ok: false,
            message: format!("删除自造词失败：{err}"),
        },
    }
}

pub(crate) async fn compare_user_words(state: &RuntimeState, scheme: &str) -> ActionResult {
    let _guard = state.install_lock.lock().await;
    match keytao_app_core::user_words::compare_user_words(&state.core, scheme, &state.host.root) {
        Ok(list) => {
            let mut conflicts = 0usize;
            let mut same = 0usize;
            let mut map = std::collections::HashMap::new();
            for item in list {
                let note = match item.status.as_str() {
                    "code_taken" => {
                        conflicts += 1;
                        format!("同码已有：{}", item.words.join("、"))
                    }
                    "word_has_code" => {
                        conflicts += 1;
                        format!("原厂编码：{}", item.codes.join(" / "))
                    }
                    "same" | "exact" => {
                        same += 1;
                        "与原厂一致".into()
                    }
                    _ => "新词条".into(),
                };
                map.insert(
                    format!("{}\t{}", item.entry.word, item.entry.code),
                    (item.status, note),
                );
            }
            let total = map.len();
            state
                .word_comparisons
                .lock()
                .unwrap_or_else(|e| e.into_inner())
                .insert(scheme.to_string(), map);
            ActionResult {
                ok: true,
                message: format!("已比对 {total} 条自造词：冲突 {conflicts} 条 · 重复 {same} 条"),
            }
        }
        Err(err) => ActionResult {
            ok: false,
            message: format!("原厂词库比对失败：{err}"),
        },
    }
}

pub(crate) async fn edit_dictionary_entry(
    state: &RuntimeState,
    package: &str,
    schema: &str,
    old_code: &str,
    old_word: &str,
    new_code: &str,
    replacement_word: &str,
    restore: bool,
) -> ActionResult {
    let _guard = state.install_lock.lock().await;
    let root = &state.host.root;
    if let Err(err) = keytao_app_core::dictionary_editor::ensure_runtime(&state.core, root, package)
    {
        return ActionResult {
            ok: false,
            message: format!("准备词库运行时失败：{err}"),
        };
    }

    // Fetch exact ordered list for `old_code` so `expected` matches core's optimistic check.
    let existing: Vec<String> = match keytao_app_core::dictionary_editor::browse_filtered(
        root, package, schema, old_code, true, 0, 200, None, false, false,
    ) {
        Ok(page) => page.rows.into_iter().map(|r| r.word).collect(),
        Err(err) => {
            return ActionResult {
                ok: false,
                message: format!("读取同码词条失败：{err}"),
            }
        }
    };

    let account_id = state
        .core
        .state()
        .user
        .as_ref()
        .and_then(|u| u.get("id").and_then(|v| v.as_i64()));

    let recode = if restore {
        None
    } else {
        let nc = new_code.trim();
        let rw = if replacement_word.trim().is_empty() {
            old_word
        } else {
            replacement_word.trim()
        };
        if nc.is_empty() {
            return ActionResult {
                ok: false,
                message: "请填写新的编码".into(),
            };
        }
        Some((old_word, nc, rw))
    };

    match keytao_app_core::dictionary_editor::edit(
        &state.core,
        account_id,
        root,
        package,
        schema,
        old_code,
        &existing,
        &existing,
        recode,
        restore,
    ) {
        Ok(_) => ActionResult {
            ok: true,
            message: if restore {
                format!("已恢复编码 {old_code} 的原厂词条（部署后生效）")
            } else {
                format!(
                    "已将「{old_word}」({old_code}) 修改为「{}」({})，部署后生效",
                    if replacement_word.trim().is_empty() {
                        old_word
                    } else {
                        replacement_word.trim()
                    },
                    new_code.trim()
                )
            },
        },
        Err(err) => ActionResult {
            ok: false,
            message: format!("编辑词库词条失败：{err}"),
        },
    }
}

pub(crate) async fn deploy_active_package(
    state: &RuntimeState,
    package_key: &str,
) -> ActionResult {
    let _guard = state.install_lock.lock().await;
    let root = &state.host.root;
    let active_key = keytao_core::engine_choice::active_package(root);
    let target = if package_key.trim().is_empty() {
        active_key.clone()
    } else {
        Some(package_key.trim().to_string())
    };
    let uses_jd = keytao_app_core::libjd::input_engine(root)
        == keytao_core::engine_choice::PackageEngine::LibjdEngine;

    if let Some(ref key) = target {
        let converted = keytao_app_core::libjd::imported_package_ready(&state.core, key);
        if (uses_jd || converted) && key != "easy_en" {
            state
                .events
                .begin_for("libjd", key, &format!("正在更新 {key} 的 ime-jd 词库…"));
            match keytao_app_core::libjd::refresh_package(&state.core, root, key, None).await {
                Ok(Some(skipped)) => {
                    if uses_jd {
                        let msg = if skipped > 0 {
                            format!("已更新 ime-jd 词库（跳过 {skipped} 条不兼容词条）")
                        } else {
                            "已更新 ime-jd 词库".into()
                        };
                        state.events.finish(true, &msg);
                        return ActionResult {
                            ok: true,
                            message: msg,
                        };
                    }
                }
                Ok(None) if uses_jd && active_key.as_deref() == Some(key.as_str()) => {
                    return match keytao_app_core::libjd::import_package(&state.core, root, key, None)
                        .await
                    {
                        Ok(skipped) => {
                            let msg = if skipped > 0 {
                                format!("已转换并更新 ime-jd 词库（跳过 {skipped} 条不兼容词条）")
                            } else {
                                "已转换并更新 ime-jd 词库".into()
                            };
                            state.events.finish(true, &msg);
                            ActionResult {
                                ok: true,
                                message: msg,
                            }
                        }
                        Err(err) => {
                            let msg = format!("更新 ime-jd 词库失败：{err}");
                            state.events.finish(false, &msg);
                            ActionResult {
                                ok: false,
                                message: msg,
                            }
                        }
                    };
                }
                Ok(None) => {}
                Err(err) => {
                    let msg = format!("更新 ime-jd 词库失败：{err}");
                    state.events.finish(false, &msg);
                    return ActionResult {
                        ok: false,
                        message: msg,
                    };
                }
            }
        }
    }

    state.events.begin("deploy_pkg", "正在部署词库更改…");
    if let Some(key) = target {
        match keytao_app_core::deploy::deploy_package(&state.core, root, &key).await {
            Ok(()) => {
                let msg = format!("已重新部署 {key} 词库");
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
                    message: format!("部署词库失败：{err}"),
                }
            }
        }
    } else {
        match state.host.deploy_default().await {
            Ok(res) => {
                state.events.finish(res.success, &res.message);
                ActionResult {
                    ok: res.success,
                    message: res.message,
                }
            }
            Err(err) => {
                state.events.finish(false, &err);
                ActionResult {
                    ok: false,
                    message: format!("部署失败：{err}"),
                }
            }
        }
    }
}

pub(crate) fn set_follow_account_sync(state: &RuntimeState, enabled: bool) -> ActionResult {
    match keytao_app_core::scheme_sync::set_preferences(
        &state.core,
        Some(enabled),
        None,
        None,
        None,
    ) {
        Ok(_) => ActionResult {
            ok: true,
            message: if enabled {
                "已开启跟随账号自动同步方案配置".into()
            } else {
                "已关闭跟随账号自动同步".into()
            },
        },
        Err(err) => ActionResult {
            ok: false,
            message: format!("更新账号同步开关失败：{err}"),
        },
    }
}

pub(crate) fn set_reduce_motion(state: &RuntimeState, enabled: bool) -> ActionResult {
    match state.core.update_state(|s| s.reduce_motion = enabled) {
        Ok(()) => ActionResult {
            ok: true,
            message: if enabled {
                "已开启减少动态效果".into()
            } else {
                "已恢复默认动态效果".into()
            },
        },
        Err(err) => ActionResult {
            ok: false,
            message: format!("更新动效设置失败：{err}"),
        },
    }
}

pub(crate) async fn set_user_word_removed(
    state: &RuntimeState,
    scheme: &str,
    word: &str,
    code: &str,
    remove: bool,
) -> ActionResult {
    let _guard = state.install_lock.lock().await;
    let w = word.trim();
    let c = code.trim();
    if w.is_empty() || c.is_empty() {
        return ActionResult {
            ok: false,
            message: "请指定要操作的词条与编码".into(),
        };
    }
    match keytao_app_core::user_words::set_user_word_removed(
        &state.core,
        scheme,
        &state.host.root,
        w,
        c,
        remove,
    ) {
        Ok(()) => ActionResult {
            ok: true,
            message: if remove {
                format!("已屏蔽原厂词条「{w}」({c})，部署后生效")
            } else {
                format!("已恢复原厂词条「{w}」({c})，部署后生效")
            },
        },
        Err(err) => ActionResult {
            ok: false,
            message: format!("操作原厂词条失败：{err}"),
        },
    }
}

pub(crate) async fn load_dict_chain(
    state: &RuntimeState,
    scheme: String,
    schema_id: String,
    code: String,
    word_for_codes: String,
) -> DictChainModel {
    let trimmed_code = code.trim().to_string();
    if scheme.trim().is_empty() || schema_id.trim().is_empty() || trimmed_code.is_empty() {
        return DictChainModel::default();
    }
    let core = state.core.clone();
    let root = state.host.root.clone();
    tokio::task::spawn_blocking(move || {
        let _ = keytao_app_core::dictionary_editor::ensure_runtime(&core, &root, &scheme);
        let entries: Vec<DictChainEntry> = match keytao_app_core::dictionary_editor::browse_filtered(
            &root,
            &scheme,
            &schema_id,
            &trimmed_code,
            true,
            0,
            200,
            None,
            false,
            false,
        ) {
            Ok(page) => page
                .rows
                .into_iter()
                .enumerate()
                .map(|(idx, r)| DictChainEntry {
                    word: r.word,
                    weight: r.weight,
                    table: r.table,
                    overridden: r.overridden,
                    rank: (idx + 1) as f64,
                })
                .collect(),
            Err(_) => Vec::new(),
        };
        let target_word = if !word_for_codes.trim().is_empty() {
            word_for_codes.trim().to_string()
        } else {
            entries
                .first()
                .map(|e| e.word.clone())
                .unwrap_or_default()
        };
        let candidate_codes = if target_word.is_empty() {
            Vec::new()
        } else {
            keytao_app_core::dictionary_editor::candidate_codes(
                &root,
                &scheme,
                &schema_id,
                &target_word,
            )
            .unwrap_or_default()
        };
        DictChainModel {
            code: trimmed_code,
            entries,
            candidate_codes,
        }
    })
    .await
    .unwrap_or_default()
}

pub(crate) async fn edit_dict_chain(
    state: &RuntimeState,
    package: &str,
    schema: &str,
    code: &str,
    op: &str,
    word: &str,
    target_code: &str,
    replacement_word: &str,
) -> ActionResult {
    let _guard = state.install_lock.lock().await;
    let root = &state.host.root;
    let c = code.trim();
    let w = word.trim();
    if package.trim().is_empty() || schema.trim().is_empty() || c.is_empty() {
        return ActionResult {
            ok: false,
            message: "请先选择要编辑的编码".into(),
        };
    }
    if let Err(err) = keytao_app_core::dictionary_editor::ensure_runtime(&state.core, root, package)
    {
        return ActionResult {
            ok: false,
            message: format!("准备词库运行时失败：{err}"),
        };
    }
    let existing: Vec<String> = match keytao_app_core::dictionary_editor::browse_filtered(
        root, package, schema, c, true, 0, 200, None, false, false,
    ) {
        Ok(page) => page.rows.into_iter().map(|r| r.word).collect(),
        Err(err) => {
            return ActionResult {
                ok: false,
                message: format!("读取同码词链失败：{err}"),
            }
        }
    };
    let mut ordered = existing.clone();
    let mut restore = false;
    let mut recode_owned: Option<(String, String, String)> = None;
    let summary: String;

    match op {
        "move_up" => {
            let Some(pos) = ordered.iter().position(|x| x == w) else {
                return ActionResult { ok: false, message: format!("词链中未找到「{w}」") };
            };
            if pos == 0 {
                return ActionResult { ok: true, message: format!("「{w}」已在首位") };
            }
            ordered.swap(pos - 1, pos);
            summary = format!("已上移「{w}」至第 {} 位（部署后生效）", pos);
        }
        "move_down" => {
            let Some(pos) = ordered.iter().position(|x| x == w) else {
                return ActionResult { ok: false, message: format!("词链中未找到「{w}」") };
            };
            if pos + 1 >= ordered.len() {
                return ActionResult { ok: true, message: format!("「{w}」已在末位") };
            }
            ordered.swap(pos, pos + 1);
            summary = format!("已下移「{w}」至第 {} 位（部署后生效）", pos + 2);
        }
        "pin" => {
            let Some(pos) = ordered.iter().position(|x| x == w) else {
                return ActionResult { ok: false, message: format!("词链中未找到「{w}」") };
            };
            let item = ordered.remove(pos);
            ordered.insert(0, item);
            summary = format!("已将「{w}」置顶至编码 {c} 首位（部署后生效）");
        }
        "hide" => {
            let before = ordered.len();
            ordered.retain(|x| x != w);
            if ordered.len() == before {
                return ActionResult { ok: false, message: format!("词链中未找到「{w}」") };
            }
            summary = format!("已从编码 {c} 隐藏「{w}」（部署后生效）");
        }
        "insert" => {
            if w.is_empty() {
                return ActionResult { ok: false, message: "请输入要插入的新词语".into() };
            }
            if ordered.iter().any(|x| x == w) {
                return ActionResult { ok: false, message: format!("编码 {c} 中已存在「{w}」") };
            }
            ordered.push(w.to_string());
            summary = format!("已向编码 {c} 插入新词「{w}」（部署后生效）");
        }
        "recode" => {
            let nc = target_code.trim();
            let rw = if replacement_word.trim().is_empty() {
                w
            } else {
                replacement_word.trim()
            };
            if w.is_empty() || nc.is_empty() {
                return ActionResult { ok: false, message: "请填写原词条与目标新编码".into() };
            }
            recode_owned = Some((w.to_string(), nc.to_string(), rw.to_string()));
            summary = format!("已将「{w}」({c}) 改码为「{rw}」({nc})，部署后生效");
        }
        "restore" => {
            restore = true;
            summary = format!("已还原编码 {c} 的原厂同码顺序与词条（部署后生效）");
        }
        other => {
            return ActionResult {
                ok: false,
                message: format!("不支持的词链操作：{other}"),
            };
        }
    }

    let account_id = state
        .core
        .state()
        .user
        .as_ref()
        .and_then(|u| u.get("id").and_then(|v| v.as_i64()));
    let recode_ref = recode_owned
        .as_ref()
        .map(|(a, b, c)| (a.as_str(), b.as_str(), c.as_str()));

    match keytao_app_core::dictionary_editor::edit(
        &state.core,
        account_id,
        root,
        package,
        schema,
        c,
        &existing,
        &ordered,
        recode_ref,
        restore,
    ) {
        Ok(()) => ActionResult {
            ok: true,
            message: summary,
        },
        Err(err) => ActionResult {
            ok: false,
            message: format!("更新同码词链失败：{err}"),
        },
    }
}

pub(crate) async fn prepare_word_submission(
    state: &RuntimeState,
    package: &str,
    schema: &str,
    words_json: &str,
) -> ActionResult {
    let _guard = state.install_lock.lock().await;
    let entries: Vec<keytao_app_core::submission::SubmissionWord> = if words_json.trim().is_empty() {
        let Ok(list) =
            keytao_app_core::user_words::list_user_words(&state.core, package, &state.host.root)
        else {
            return ActionResult {
                ok: false,
                message: "读取本地自造词失败".into(),
            };
        };
        list.into_iter()
            .filter(|w| !w.remove)
            .map(|w| keytao_app_core::submission::SubmissionWord {
                word: w.word,
                code: w.code,
                remark: None,
            })
            .collect()
    } else {
        match serde_json::from_str::<Vec<keytao_app_core::submission::SubmissionWord>>(words_json) {
            Ok(v) => v,
            Err(err) => {
                return ActionResult {
                    ok: false,
                    message: format!("解析待提交词条失败：{err}"),
                };
            }
        }
    };
    if entries.is_empty() {
        return ActionResult {
            ok: false,
            message: "没有可提交的自造词条".into(),
        };
    }
    let effective_schema = if schema.trim().is_empty() {
        "keytao"
    } else {
        schema.trim()
    };
    state
        .events
        .begin("word_submit", "正在检查词条冲突并准备提交到键道加词平台…");
    match keytao_app_core::submission::prepare_submission(
        &state.core,
        package,
        effective_schema,
        entries,
    )
    .await
    {
        Ok(preview) => {
            let msg = format!(
                "检测完成：可提交 {} 条 · 已发布 {} 条 · 待审核 {} 条 · 冲突 {} 条 · 提醒 {} 条",
                preview.items.len(),
                preview.already_published.len(),
                preview.already_pending.len(),
                preview.conflicts.len(),
                preview.warnings.len()
            );
            *state
                .pending_submission
                .lock()
                .unwrap_or_else(|e| e.into_inner()) = Some(preview);
            state.events.finish(true, &msg);
            ActionResult {
                ok: true,
                message: msg,
            }
        }
        Err(err) => {
            let msg = format!("准备词条提交失败：{err}");
            state.events.finish(false, &msg);
            ActionResult {
                ok: false,
                message: msg,
            }
        }
    }
}

pub(crate) fn load_submission_preview(state: &RuntimeState) -> SubmissionPreviewModel {
    let guard = state
        .pending_submission
        .lock()
        .unwrap_or_else(|e| e.into_inner());
    let Some(p) = guard.as_ref() else {
        return SubmissionPreviewModel::default();
    };
    let mut details = Vec::new();
    for item in p.items.iter().take(12) {
        details.push(format!("待提交：{} ({})", item.word, item.code));
    }
    if p.items.len() > 12 {
        details.push(format!("…以及其他 {} 条待提交词条", p.items.len() - 12));
    }
    for c in p.conflicts.iter().take(6) {
        let word = c.get("word").and_then(|v| v.as_str()).unwrap_or("");
        let code = c.get("code").and_then(|v| v.as_str()).unwrap_or("");
        let reason = c
            .get("reason")
            .or_else(|| c.get("message"))
            .and_then(|v| v.as_str())
            .unwrap_or("编码冲突");
        details.push(format!("冲突：{word}({code}) — {reason}"));
    }
    for w in p.warnings.iter().take(6) {
        let msg = w
            .get("message")
            .or_else(|| w.get("reason"))
            .and_then(|v| v.as_str())
            .unwrap_or_else(|| w.as_str().unwrap_or("平台提醒"));
        details.push(format!("提醒：{msg}"));
    }
    let summary = format!(
        "可提交 {} 条 · 已发布 {} 条 · 审核中 {} 条 · 冲突 {} 条 · 提醒 {} 条",
        p.items.len(),
        p.already_published.len(),
        p.already_pending.len(),
        p.conflicts.len(),
        p.warnings.len()
    );
    SubmissionPreviewModel {
        ready: !p.items.is_empty() && p.conflicts.is_empty(),
        ready_count: p.items.len() as f64,
        conflict_count: p.conflicts.len() as f64,
        warning_count: p.warnings.len() as f64,
        summary,
        details,
    }
}

pub(crate) async fn confirm_word_submission(state: &RuntimeState) -> ActionResult {
    let _guard = state.install_lock.lock().await;
    let preview = state
        .pending_submission
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .take();
    let Some(preview) = preview else {
        return ActionResult {
            ok: false,
            message: "请先点击「检测并准备提交」".into(),
        };
    };
    state
        .events
        .begin("word_submit", "正在提交词条到键道加词平台…");
    match keytao_app_core::submission::submit(&state.core, preview).await {
        Ok(res) => {
            if let Some(confirm_preview) = res.confirmation {
                let msg = format!(
                    "平台返回 {} 条附加提醒，请核对后再次点击「确认提交」",
                    confirm_preview.warnings.len()
                );
                *state
                    .pending_submission
                    .lock()
                    .unwrap_or_else(|e| e.into_inner()) = Some(confirm_preview);
                state.events.finish(true, &msg);
                return ActionResult {
                    ok: true,
                    message: msg,
                };
            }
            let msg = format!(
                "已成功提交 {} 条词条（批次 {}，状态：{}）",
                res.items.len(),
                res.batch_id,
                res.status
            );
            state.events.finish(true, &msg);
            ActionResult {
                ok: true,
                message: msg,
            }
        }
        Err(err) => {
            let msg = format!("提交到加词平台失败：{err}");
            state.events.finish(false, &msg);
            ActionResult {
                ok: false,
                message: msg,
            }
        }
    }
}

pub(crate) fn clear_submission_preview(state: &RuntimeState) -> ActionResult {
    *state
        .pending_submission
        .lock()
        .unwrap_or_else(|e| e.into_inner()) = None;
    ActionResult {
        ok: true,
        message: "已取消待提交预览".into(),
    }
}

pub(crate) async fn submit_contribution_draft(
    state: &RuntimeState,
    index: usize,
) -> ActionResult {
    let _guard = state.install_lock.lock().await;
    let drafts = match keytao_app_core::submission::dictionary_contribution_drafts(&state.core) {
        Ok(v) => v,
        Err(err) => {
            return ActionResult {
                ok: false,
                message: format!("读取共建草稿失败：{err}"),
            };
        }
    };
    let Some(draft) = drafts.into_iter().nth(index) else {
        return ActionResult {
            ok: false,
            message: "未找到对应的共建草稿".into(),
        };
    };
    state
        .events
        .begin("contribution_submit", "正在提交词库共建草稿到键道平台…");
    match keytao_app_core::submission::submit(&state.core, draft).await {
        Ok(res) => {
            if let Some(confirm_preview) = res.confirmation {
                let msg = format!(
                    "共建草稿返回 {} 条提醒，已在下方「提交预览」打开，核对后点击确认提交",
                    confirm_preview.warnings.len()
                );
                *state
                    .pending_submission
                    .lock()
                    .unwrap_or_else(|e| e.into_inner()) = Some(confirm_preview);
                state.events.finish(true, &msg);
                return ActionResult {
                    ok: true,
                    message: msg,
                };
            }
            let msg = format!(
                "已提交共建草稿（{} 条词条，批次 {}）",
                res.items.len(),
                res.batch_id
            );
            state.events.finish(true, &msg);
            ActionResult {
                ok: true,
                message: msg,
            }
        }
        Err(err) => {
            let msg = format!("提交共建草稿失败：{err}");
            state.events.finish(false, &msg);
            ActionResult {
                ok: false,
                message: msg,
            }
        }
    }
}
