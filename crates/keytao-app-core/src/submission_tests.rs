use super::*;
use crate::{AppEnv, CoreEvent, EventSink, Platform};
use serde_json::json;
use std::{path::Path, sync::Arc};
use tokio::{
    io::{AsyncReadExt, AsyncWriteExt},
    net::TcpListener,
};

struct NullSink;
impl EventSink for NullSink {
    fn emit(&self, _: CoreEvent) {}
}

fn open_core(path: &Path) -> Arc<Core> {
    let core = Core::new(
        AppEnv {
            data_dir: path.into(),
            cache_dir: path.join("cache"),
            resource_dir: path.join("resources"),
            app_version: "test".into(),
            platform: Platform::MacOs,
        },
        Arc::new(NullSink),
    )
    .unwrap();
    core.import_legacy_state(Some("stored-token".into()), Some(json!({"id":7})), true)
        .unwrap();
    core
}

async fn server(responses: Vec<(&str, Value)>) -> (String, tokio::task::JoinHandle<Vec<String>>) {
    server_with_hook(responses, |_| {}).await
}

async fn server_with_hook(
    responses: Vec<(&str, Value)>,
    received: impl Fn(usize) + Send + Sync + 'static,
) -> (String, tokio::task::JoinHandle<Vec<String>>) {
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let url = format!("http://{}", listener.local_addr().unwrap());
    let responses: Vec<_> = responses
        .into_iter()
        .map(|(status, body)| (status.to_string(), body.to_string()))
        .collect();
    let handle = tokio::spawn(async move {
        let mut requests = Vec::new();
        for (status, body) in responses {
            let request = tokio::time::timeout(std::time::Duration::from_secs(30), async {
                let (mut stream, _) = listener.accept().await.unwrap();
                let mut bytes = Vec::new();
                let mut buffer = [0; 4096];
                loop {
                    let n = stream.read(&mut buffer).await.unwrap();
                    assert_ne!(n, 0);
                    bytes.extend_from_slice(&buffer[..n]);
                    if let Some(end) = bytes.windows(4).position(|w| w == b"\r\n\r\n") {
                        let headers = String::from_utf8_lossy(&bytes[..end]);
                        let length = headers.lines().find_map(|line| line.to_ascii_lowercase()
                            .strip_prefix("content-length: ").map(|s| s.parse::<usize>().unwrap())).unwrap_or(0);
                        if bytes.len() >= end + 4 + length { break; }
                    }
                }
                received(requests.len());
                stream.write_all(format!("HTTP/1.1 {status}\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}", body.len()).as_bytes()).await.unwrap();
                String::from_utf8(bytes).unwrap()
            }).await.expect("local HTTP fixture timed out");
            requests.push(request);
        }
        requests
    });
    (url, handle)
}

fn batches_empty() -> Value {
    json!({"batches":[],"pagination":{"page":1,"pageSize":100,"total":0,"totalPages":0}})
}

fn phrases_empty() -> Value {
    json!({"phrases":[],"pagination":{"page":1,"pageSize":6,"total":0,"totalPages":0}})
}

fn word(word: &str, code: &str) -> SubmissionWord {
    SubmissionWord {
        word: word.into(),
        code: code.into(),
        remark: None,
    }
}

fn automatic(entries: Vec<SubmissionWord>) -> ContributionEntries {
    ContributionEntries { package: "builtin/keytao".into(), entries, explicit_consent: None }
}

fn payload(request: &str) -> Value {
    serde_json::from_str(request.split_once("\r\n\r\n").unwrap().1).unwrap()
}

#[tokio::test]
async fn automatic_contributions_require_owner_schema_consent_and_filter_private_input() {
    let dir = tempfile::tempdir().unwrap();
    let core = open_core(dir.path());
    let run = |account, schema, entries| {
        contribution::draft_at(&core, account, schema, automatic(entries), None, "http://127.0.0.1:1")
    };
    assert!(!contribution_enabled(&core).unwrap());
    assert!(matches!(
        run(7, "keytao", vec![]).await,
        Err(CoreError::Permission(_))
    ));
    set_contribution_enabled(&core, 7, true).unwrap();
    assert!(matches!(
        run(8, "keytao", vec![]).await,
        Err(CoreError::Permission(_))
    ));
    assert!(run(7, "pinyin", vec![]).await.is_err());
    let mut annotated = word("私人", "abc");
    annotated.remark = Some("personal".into());
    let result = run(
        7,
        "keytao",
        vec![annotated, word("123456", "abc"), word("电话", "123")],
    )
    .await
    .unwrap();
    assert!(result.preview.is_none());
    core.import_legacy_state(Some("second-token".into()), Some(json!({"id":8})), true)
        .unwrap();
    core.update_state(|state| state.user = Some(json!({"id":8})))
        .unwrap();
    assert!(!contribution_enabled(&core).unwrap());
    assert!(set_contribution_enabled(&core, 7, false).is_err());
}

#[tokio::test]
async fn automatic_new_words_batch_checks_official_pending_and_only_writes_a_draft() {
    check_new_words_draft(false).await;
}

#[tokio::test]
async fn matching_schema_in_an_imported_package_cannot_contribute() {
    let dir = tempfile::tempdir().unwrap();
    let core = open_core(dir.path());
    set_contribution_enabled(&core, 7, true).unwrap();
    for schema in ["keytao", "keytao-dz", "keytao-bj", "keytao-yjl"] {
        for (consent, reorder) in [(None, false), (Some(true), false), (None, true)] {
            let entries = ContributionEntries {
                package: "local-keytao".into(),
                entries: if reorder { vec![] } else { vec![word("私词", "sss")] },
                explicit_consent: consent,
            };
            let order = reorder.then(|| ContributionOrder { code: "sss".into(), words: vec!["私词".into(), "示词".into()] });
            let error = contribution::draft_at(&core, 7, schema, entries, order, "http://127.0.0.1:1").await.unwrap_err();
            assert!(error.to_string().contains("官方键道6方案包"));
        }
        assert!(validate_source(&core, "keytao", schema).is_err());
        assert!(validate_source(&core, "builtin/keytao", schema).is_ok());
        assert!(prepare_submission(&core, "local-keytao", schema, vec![]).await.unwrap_err()
            .to_string().contains("官方键道6方案包"));
    }
    assert!(validate_source(&core, "builtin/keytao", "custom").is_err());
    assert!(serde_json::from_value::<ContributionEntries>(json!({"entries":[]})).is_err());
    assert!(dictionary_contribution_drafts(&core).unwrap().is_empty());
}

#[test]
fn personal_cloud_archive_requires_matching_official_content_to_contribute() {
    let dir = tempfile::tempdir().unwrap();
    let core = open_core(dir.path());
    let archive = |body: &str| crate::packages::archive_from_files(&[
        ("keytao.schema.yaml".into(), body.as_bytes().to_vec()),
    ]).unwrap();
    let official = archive("official bytes");
    let changed = archive("different bytes");
    let store = |source: &str, bytes: &[u8], origin| {
        crate::packages::store_cloud_archive_reader(
            &core, "keytao", None, source, None, std::io::Cursor::new(bytes), dir.path(), origin,
        ).unwrap();
    };
    let eligible = || validate_source(&core, "keytao", "keytao-yjl").is_ok();
    store("cloud", &official, Some("https://storage.invalid/package"));
    assert!(!eligible());
    store("official", &official, None);
    assert!(!eligible());
    store("official", &official, Some("https://release.invalid/KeyTao.zip"));
    assert!(eligible());
    store("cloud", &official, Some("https://storage.invalid/package"));
    assert!(eligible());
    store("cloud", &changed, Some("https://storage.invalid/package"));
    assert!(!eligible());
}

#[tokio::test]
async fn one_time_consent_checks_official_pending_and_creates_only_one_draft() {
    check_new_words_draft(true).await;
}

#[tokio::test]
async fn one_time_consent_rejects_unchecked_foreign_accounts_and_orders() {
    let dir = tempfile::tempdir().unwrap();
    let core = open_core(dir.path());
    set_contribution_enabled(&core, 7, true).unwrap();
    let selected = |checked| serde_json::from_value(json!({
        "package": "builtin/keytao", "explicitConsent": checked, "entries": [word("新词", "aaa")]
    })).unwrap();
    let run = |account, schema, checked, order| contribution::draft_at(
        &core, account, schema, selected(checked), order, "http://127.0.0.1:1"
    );
    assert!(matches!(run(7, "keytao", false, None).await, Err(CoreError::Permission(_))));
    assert!(matches!(run(8, "keytao", true, None).await, Err(CoreError::Permission(_))));
    assert!(matches!(run(7, "pinyin", true, None).await, Err(CoreError::Other(_))));
    let order = ContributionOrder { code: "aaa".into(), words: vec!["后词".into(), "前词".into()] };
    assert!(matches!(run(7, "keytao", true, Some(order)).await, Err(CoreError::Permission(_))));
    assert!(contribution_enabled(&core).unwrap());
    assert!(dictionary_contribution_drafts(&core).unwrap().is_empty());
    core.update_state(|state| { state.user = None; state.auth_token = None; }).unwrap();
    assert!(matches!(run(7, "keytao", true, None).await, Err(CoreError::Permission(_))));
}

#[tokio::test]
async fn consent_client_never_uses_the_account_present_at_construction_by_accident() {
    let dir = tempfile::tempdir().unwrap();
    let core = open_core(dir.path());
    core.update_state(|state| {
        state.user = Some(json!({"id":8}));
        state.auth_token = Some("other-token".into());
    }).unwrap();
    let (url, requests) = server(vec![("200 OK", batches_empty())]).await;
    let api = ApiClient::for_account(&core, &url, 7);
    assert!(matches!(api.request(Method::GET, "/probe", None).await, Err(CoreError::Permission(_))));
    core.update_state(|state| {
        state.user = Some(json!({"id":7}));
        state.auth_token = Some("owner-token".into());
    }).unwrap();
    api.request(Method::GET, "/probe", None).await.unwrap();
    let requests = requests.await.unwrap();
    assert_eq!(requests.len(), 1);
    assert!(requests[0].contains("Bearer owner-token"));
}

#[tokio::test]
async fn one_time_consent_stops_before_upload_if_account_switches_during_checks() {
    let dir = tempfile::tempdir().unwrap();
    let core = open_core(dir.path());
    let changed = Arc::clone(&core);
    let (url, handle) = server_with_hook(vec![("200 OK", batches_empty())], move |_| {
        changed.update_state(|state| {
            state.user = Some(json!({"id":8}));
            state.auth_token = Some("second-test-token".into());
        }).unwrap();
    }).await;
    let selected = ContributionEntries { explicit_consent: Some(true), ..automatic(vec![word("新词", "aaa")]) };
    let result = contribution::draft_at(&core, 7, "keytao", selected, None, &url).await;
    assert!(matches!(result, Err(CoreError::Permission(_))));
    let requests = handle.await.unwrap();
    assert_eq!(requests.len(), 1);
    assert!(requests[0].starts_with("GET /api/batches?status=Draft"));
    for account in [7, 8] {
        assert!(read_drafts(&core, account).unwrap().is_empty());
    }
}

async fn check_new_words_draft(explicit: bool) {
    let dir = tempfile::tempdir().unwrap();
    let core = open_core(dir.path());
    if !explicit {
        set_contribution_enabled(&core, 7, true).unwrap();
    }
    let (url, handle) = server(vec![
        ("200 OK",batches_empty()),
        ("200 OK",json!({"batches":[{"status":"Submitted","pullRequests":[{"status":"Pending","code":"bbbb","word":"待审"}],"_count":{"pullRequests":1}}],"pagination":{"page":1,"totalPages":1}})),
        ("200 OK",json!({"results":[
            {"word":"已有","type":"Phrase","suggestion":"ccc","suggestionStatus":"available","wordExists":[{"code":"ccc"}]},
            {"word":"新词","type":"Phrase","suggestion":"aaa","suggestionStatus":"available","wordExists":[]}
        ]})),
        ("200 OK",json!({"results":[{"id":"0","conflict":{"hasConflict":false}}],"warnings":[]})),
        ("200 OK",json!({"batch":{"id":"draft-1","status":"Draft","creatorId":7},"contentVersion":1})),
    ]).await;
    let mut private = word("私人", "abc");
    private.remark = Some("personal".into());
    let entries = vec![private, word("123456", "abc"), word("新词", "aaa"), word("已有", "ccc"), word("待审", "bbbb")];
    let payload = if explicit {
        json!({"package":"builtin/keytao","explicitConsent":true,"entries":entries})
    } else {
        json!({"package":"builtin/keytao","entries":entries})
    };
    let result = contribution::draft_at(
        &core,
        7,
        "keytao-yjl",
        serde_json::from_value(payload).unwrap(),
        None,
        &url,
    )
    .await
    .unwrap();
    assert_eq!(result.preview.unwrap().items, vec![word("新词", "aaa")]);
    assert_eq!(dictionary_contribution_drafts(&core).unwrap().len(), 1);
    assert_eq!(contribution_enabled(&core).unwrap(), !explicit);
    let requests = handle.await.unwrap();
    assert!(requests.iter().all(|request| !request.contains("私人") && !request.contains("123456")));
    assert!(requests[2].starts_with("POST /api/phrases/infer-batch "));
    assert!(
        !requests
            .iter()
            .any(|r| r.lines().next().unwrap().contains("/submit "))
    );
}

#[tokio::test]
async fn order_draft_uses_free_cloud_weight_and_validates_it_again_on_explicit_submit() {
    let dir = tempfile::tempdir().unwrap();
    let core = open_core(dir.path());
    set_contribution_enabled(&core, 7, true).unwrap();
    let (url,handle) = server(vec![
        ("200 OK",json!({"at":[{"word":"后词","code":"abc","weight":101},{"word":"前词","code":"abc","weight":100}]})),
        ("200 OK",json!({"chains":[{"type":"Phrase","code":"abc","status":"reorder","orderedWords":["后词","前词"]}],"reservedWeights":{"abc|Phrase":[100,101,102]}})),
        ("200 OK",batches_empty()),("200 OK",batches_empty()),
        ("200 OK",json!({"results":[{"id":"0","conflict":{"hasConflict":false}}],"warnings":[]})),
        ("200 OK",json!({"batch":{"id":"order","status":"Draft","creatorId":7},"contentVersion":1})),
        ("200 OK",json!({"batch":{"id":"order","creatorId":7,"status":"Draft","contentVersion":1,"pullRequests":[{"word":"前词","oldWord":"前词","code":"abc","action":"Change","type":"Phrase","weight":104}]}})),
        ("200 OK",json!({"batch":{"id":"order","creatorId":7,"status":"Draft","contentVersion":1,"pullRequests":[{"word":"前词","oldWord":"前词","code":"abc","action":"Change","type":"Phrase","weight":103}]}})),
        ("200 OK",json!({"batch":{"id":"order","status":"Submitted","contentVersion":2}})),
    ]).await;
    let order = ContributionOrder {
        code: "abc".into(),
        words: vec!["后词".into(), "前词".into()],
    };
    let preview = contribution::draft_at(&core, 7, "keytao", automatic(vec![]), Some(order), &url)
        .await
        .unwrap()
        .preview
        .unwrap();
    assert_eq!(preview.order_weights["前词"], 103);
    assert!(submit_at(&core, preview.clone(), &url).await.is_err());
    assert_eq!(
        submit_at(&core, preview, &url).await.unwrap().status,
        "Submitted"
    );
    let requests = handle.await.unwrap();
    assert_eq!(
        payload(&requests[1])["chains"][0]["entries"][0]["word"],
        "前词"
    );
    assert_eq!(payload(&requests[5])["items"][0]["action"], "Change");
    assert!(requests[8].starts_with("POST /api/batches/order/submit "));
}

#[tokio::test]
async fn lost_draft_response_is_recovered_from_owner_batch_without_a_second_write() {
    let dir = tempfile::tempdir().unwrap();
    let core = open_core(dir.path());
    set_contribution_enabled(&core, 7, true).unwrap();
    let draft = json!({"id":"recovered","status":"Draft","creatorId":7,"contentVersion":4,
        "description":"KeyTao 词库编辑器","_count":{"pullRequests":1},"pullRequests":[
            {"word":"新词","code":"aaa","type":"Phrase","action":"Create","status":"Pending"}]});
    let (url, handle) = server(vec![
        (
            "200 OK",
            json!({"batches":[draft.clone()],"pagination":{"page":1,"totalPages":1}}),
        ),
        ("200 OK", json!({"batch":draft})),
    ])
    .await;
    let outcome = contribution::draft_at(&core, 7, "keytao", automatic(vec![word("新词", "aaa")]), None, &url)
        .await
        .unwrap();
    assert_eq!(
        outcome.preview.unwrap().batch_id.as_deref(),
        Some("recovered")
    );
    assert!(handle.await.unwrap().iter().all(|r| r.starts_with("GET ")));
}

#[test]
fn submission_account_requires_positive_id_and_token() {
    let dir = tempfile::tempdir().unwrap();
    let core = open_core(dir.path());
    for (id, token, expected) in [
        (Some(7), Some("stored-token"), Some(7)),
        (Some(0), Some("stored-token"), None),
        (Some(-1), Some("stored-token"), None),
        (None, Some("stored-token"), None),
        (Some(7), Some(" \t"), None),
        (Some(7), None, None),
    ] {
        core.update_state(|state| {
            state.user = id.map(|id| json!({"id": id}));
            state.auth_token = token.map(str::to_owned);
        })
        .unwrap();
        match expected {
            Some(id) => assert_eq!(account_id(&core).unwrap(), id),
            None => assert!(matches!(
                account_id(&core),
                Err(CoreError::Permission(message)) if message == "请先登录 KeyTao 账号"
            )),
        }
    }
}

#[tokio::test]
async fn submit_follows_server_payload_and_warning_snapshot_contract() {
    let dir = tempfile::tempdir().unwrap();
    let core = open_core(dir.path());
    let warning =
        json!({"id":"0","word":"existing","code":"abcd","weight":2,"impact":"fixture warning"});
    let mut submit_warning = warning.clone();
    submit_warning["id"] = json!("91");
    let digest = "a".repeat(64);
    let (url, handle) = server(vec![
        ("200 OK", batches_empty()),
        ("200 OK", phrases_empty()),
        ("200 OK", json!({"results":[{"id":"0","conflict":{"hasConflict":false}}],"warnings":[warning.clone()]})),
        ("200 OK", batches_empty()),
        ("200 OK", json!({"batch":{"id":"batch-1","status":"Draft","contentVersion":0},"contentVersion":1,"pullRequests":[{"id":91}]})),
        ("400 Bad Request", json!({"error":"confirm","requiresConfirmation":true,"batchId":"batch-1","contentVersion":1,"warningDigest":digest,"warnings":[submit_warning]})),
        ("200 OK", json!({"batch":{"id":"batch-1","status":"Submitted","contentVersion":2}})),
    ]).await;
    let mut entry = word("new word", "abcd");
    entry.remark = Some("fixture remark".into());
    let preview = prepare_submission_at(&core, vec![entry.clone()], &url)
        .await
        .unwrap();
    assert_eq!(preview.warnings, vec![warning]);
    let result = submit_at(&core, preview, &url).await.unwrap();
    assert_eq!(result.status, "Submitted");
    assert_eq!(result.items, vec![entry]);
    assert!(result.confirmation.is_none());
    let requests = handle.await.unwrap();
    let paths: Vec<_> = requests
        .iter()
        .map(|request| request.lines().next().unwrap())
        .collect();
    assert_eq!(
        paths,
        vec![
            "GET /api/batches?onlyMine=true&page=1&pageSize=100 HTTP/1.1",
            "GET /api/phrases/by-word?word=new+word&page=1 HTTP/1.1",
            "POST /api/pull-requests/check-conflicts-batch HTTP/1.1",
            "GET /api/batches?onlyMine=true&page=1&pageSize=100 HTTP/1.1",
            "POST /api/pull-requests/batch HTTP/1.1",
            "POST /api/batches/batch-1/submit HTTP/1.1",
            "POST /api/batches/batch-1/submit HTTP/1.1",
        ]
    );
    assert_eq!(
        payload(&requests[2]),
        json!({"items":[{"id":"0","action":"Create","word":"new word","code":"abcd","type":"Phrase"}]})
    );
    assert_eq!(
        payload(&requests[4]),
        json!({"items":[{"action":"Create","word":"new word","code":"abcd","type":"Phrase","remark":"fixture remark"}]})
    );
    assert_eq!(
        payload(&requests[5]),
        json!({"confirmed":false,"expectedContentVersion":1})
    );
    assert_eq!(
        payload(&requests[6]),
        json!({"confirmed":true,"expectedContentVersion":1,"expectedWarningDigest":digest})
    );
    assert!(requests.iter().all(|request| {
        request
            .to_ascii_lowercase()
            .contains("authorization: bearer stored-token\r\n")
    }));
}

#[tokio::test]
async fn already_published_word_on_second_public_page_is_skipped() {
    let dir = tempfile::tempdir().unwrap();
    let core = open_core(dir.path());
    let (url, handle) = server(vec![
        ("200 OK", batches_empty()),
        ("200 OK", json!({"phrases":[
            {"word":"published","code":"aaaa"},{"word":"published","code":"aaab"},
            {"word":"published","code":"aaac"},{"word":"published","code":"aaad"},
            {"word":"published","code":"aaae"},{"word":"published","code":"aaaf"}
        ],"pagination":{"page":1,"pageSize":6,"total":7,"totalPages":2}})),
        ("200 OK", json!({"phrases":[{"word":"published","code":"bbbb"}],"pagination":{"page":2,"pageSize":6,"total":7,"totalPages":2}})),
    ]).await;
    let entry = word("published", "bbbb");
    let preview = prepare_submission_at(&core, vec![entry.clone()], &url)
        .await
        .unwrap();
    assert!(preview.items.is_empty());
    assert_eq!(preview.already_published, vec![entry]);
    let requests = handle.await.unwrap();
    assert_eq!(requests.len(), 3);
    assert!(requests[2].starts_with("GET /api/phrases/by-word?word=published&page=2 HTTP/1.1"));
}

#[tokio::test]
async fn own_pending_word_beyond_three_item_batch_preview_is_not_resubmitted() {
    let dir = tempfile::tempdir().unwrap();
    let core = open_core(dir.path());
    let first_three = json!([
        {"word":"one","code":"aaaa","action":"Create","status":"Pending"},
        {"word":"two","code":"aaab","action":"Create","status":"Pending"},
        {"word":"three","code":"aaac","action":"Create","status":"Pending"},
    ]);
    let mut all_prs = first_three.as_array().unwrap().clone();
    all_prs.push(json!({"word":"pending","code":"bbbb","action":"Create","status":"Pending"}));
    let (url, handle) = server(vec![
        ("200 OK", json!({"batches":[{"id":"batch-1","status":"Submitted","pullRequests":first_three,"_count":{"pullRequests":4}}],"pagination":{"page":1,"pageSize":100,"total":101,"totalPages":2}})),
        ("200 OK", json!({"batch":{"id":"batch-1","status":"Submitted","pullRequests":all_prs}})),
        ("200 OK", json!({"batches":[{"id":"batch-old","status":"Rejected","pullRequests":[],"_count":{"pullRequests":0}}],"pagination":{"page":2,"pageSize":100,"total":101,"totalPages":2}})),
    ]).await;
    let entry = word("pending", "bbbb");
    let preview = prepare_submission_at(&core, vec![entry.clone()], &url)
        .await
        .unwrap();
    assert!(preview.items.is_empty());
    assert_eq!(preview.already_pending, vec![entry]);
    let requests = handle.await.unwrap();
    assert_eq!(requests.len(), 3);
    assert!(requests[1].starts_with("GET /api/batches/batch-1 HTTP/1.1"));
    assert!(requests[2].starts_with("GET /api/batches?onlyMine=true&page=2&pageSize=100 HTTP/1.1"));
}

#[tokio::test]
async fn interrupted_submission_resumes_its_draft_without_showing_it_as_pending() {
    let dir = tempfile::tempdir().unwrap();
    let core = open_core(dir.path());
    let conflicts = json!({"results":[{"id":"0","conflict":{"hasConflict":false}}],"warnings":[]});
    let (url, handle) = server(vec![
        ("200 OK", batches_empty()),
        ("200 OK", phrases_empty()),
        ("200 OK", conflicts.clone()),
        ("200 OK", batches_empty()),
        ("200 OK", json!({"batch":{"id":"recoverable","status":"Draft","contentVersion":0},"contentVersion":1})),
        ("429 Too Many Requests", json!({"error":"fixture limit"})),
        ("200 OK", json!({"batches":[{"id":"recoverable","status":"Draft","pullRequests":[{"word":"new","code":"bbbb","action":"Create","status":"Pending"}],"_count":{"pullRequests":1}}],"pagination":{"page":1,"pageSize":100,"total":1,"totalPages":1}})),
        ("200 OK", phrases_empty()),
        ("200 OK", conflicts),
        ("200 OK", json!({"batch":{"id":"recoverable","creatorId":7,"status":"Draft","contentVersion":1,"pullRequests":[{"word":"new","code":"bbbb","action":"Create","type":"Phrase","remark":null,"weight":1}]}})),
        ("200 OK", json!({"batch":{"id":"recoverable","status":"Submitted","contentVersion":2}})),
    ]).await;
    let entry = word("new", "bbbb");
    let preview = prepare_submission_at(&core, vec![entry.clone()], &url)
        .await
        .unwrap();
    assert!(submit_at(&core, preview, &url).await.is_err());
    let core = open_core(dir.path());
    let preview = prepare_submission_at(&core, vec![entry], &url)
        .await
        .unwrap();
    assert!(preview.already_pending.is_empty());
    assert_eq!(preview.batch_id.as_deref(), Some("recoverable"));
    let result = submit_at(&core, preview, &url).await.unwrap();
    assert_eq!(result.status, "Submitted");
    let requests = handle.await.unwrap();
    assert_eq!(
        requests
            .iter()
            .filter(|request| request.starts_with("POST /api/pull-requests/batch "))
            .count(),
        1
    );
    assert!(requests[9].starts_with("GET /api/batches/recoverable HTTP/1.1"));
    assert_eq!(
        payload(&requests[10]),
        json!({"confirmed":false,"expectedContentVersion":1})
    );
}
