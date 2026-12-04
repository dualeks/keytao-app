//! Prediction behavior through a real librime session and a controlled provider.

#[path = "support/smoke_fixture.rs"]
mod smoke_fixture;

use keytao_core::key_policy::{
    candidate_arrow_key, CandidatePanelLayout, XK_BACK_SPACE, XK_DOWN, XK_ESCAPE, XK_LEFT,
    XK_RIGHT, XK_SPACE, XK_TAB, XK_UP,
};
use keytao_core::{
    english_mode, ImeRuntime, ImeRuntimeSession, ImeState, InputContextPolicy, KeyProcessResult,
    PredictionItem, PredictionKind, PredictionProvider, PredictionRequest, RIME_MOD_CONTROL,
    RIME_MOD_SUPER, RIME_RELEASE_MASK,
};
use std::path::{Path, PathBuf};
use std::sync::mpsc::{self, Receiver, RecvTimeoutError, Sender};
use std::sync::{Arc, Mutex, MutexGuard, PoisonError};
use std::time::Duration;

static LIBRIME: Mutex<()> = Mutex::new(());
const TIMEOUT: Duration = Duration::from_secs(5);
const QUIET: Duration = Duration::from_millis(350);
const AUTO: &str = r#"{"enabled":true,"delayMs":0,"contextChars":4}"#;
const SPACE: &str = r#"{"enabled":true,"trigger":"space","delayMs":0}"#;

struct Request {
    context: String,
    reply: Sender<Vec<PredictionItem>>,
}

struct FakeProvider(Sender<Request>);

impl PredictionProvider for FakeProvider {
    fn predict(&self, request: &PredictionRequest) -> Result<Vec<PredictionItem>, String> {
        assert!(request.composing.is_none());
        let (reply, result) = mpsc::channel();
        self.0
            .send(Request {
                context: request.context.clone(),
                reply,
            })
            .map_err(|error| error.to_string())?;
        result
            .recv_timeout(TIMEOUT)
            .map_err(|error| error.to_string())
    }
}

struct Fixture {
    dir: PathBuf,
    runtime: ImeRuntime,
    session: ImeRuntimeSession,
    requests: Receiver<Request>,
    arrivals: Receiver<()>,
    _librime: MutexGuard<'static, ()>,
}

impl Fixture {
    fn new(settings: Option<&str>, remove_editor: bool) -> Self {
        let librime = LIBRIME.lock().unwrap_or_else(PoisonError::into_inner);
        let worktree = Path::new(env!("CARGO_MANIFEST_DIR"))
            .ancestors()
            .nth(2)
            .unwrap();
        let name = smoke_fixture::scratch_dir("prediction");
        let dir = worktree.join("target").join(name.file_name().unwrap());
        smoke_fixture::write(&dir).unwrap();
        if remove_editor {
            let schema = dir.join(format!("{}.schema.yaml", smoke_fixture::SCHEMA_ID));
            let text = std::fs::read_to_string(&schema).unwrap();
            std::fs::write(schema, text.replace("    - express_editor\n", "")).unwrap();
        }
        if let Some(settings) = settings {
            write_settings(&dir, settings);
        }
        let runtime = ImeRuntime::with_dirs(&dir, dir.to_string_lossy());
        runtime.init().unwrap();
        let session = runtime.create_session().unwrap();
        let (requests, request_rx) = mpsc::channel();
        runtime.set_prediction_provider(Some(Arc::new(FakeProvider(requests))));
        let (arrivals, arrival_rx) = mpsc::channel();
        session.set_state_callback(Some(Arc::new(move || {
            let _ = arrivals.send(());
        })));
        Self {
            dir,
            runtime,
            session,
            requests: request_rx,
            arrivals: arrival_rx,
            _librime: librime,
        }
    }

    fn key(&self, key: u32) -> KeyProcessResult {
        self.session.process_key_result(key, 0).unwrap()
    }

    fn commit_word(&self, index: usize) {
        let state = self
            .session
            .process_keys_result(&[(b'a'.into(), 0); 2])
            .unwrap()
            .state;
        assert!(!state.prediction);
        assert_eq!(state.preedit, smoke_fixture::CODE);
        let state = self.session.select_candidate_on_page(index).unwrap();
        assert_eq!(
            state.committed.as_deref(),
            Some(smoke_fixture::WORDS[index])
        );
        assert!(state.preedit.is_empty() && state.candidates.is_empty());
    }

    fn request(&self, context: &str) -> Request {
        let request = self
            .requests
            .recv_timeout(TIMEOUT)
            .expect("prediction request");
        assert_eq!(request.context, context);
        request
    }

    fn publish(&self, request: Request, texts: &[&str]) -> ImeState {
        request.reply.send(items(texts)).unwrap();
        self.arrivals
            .recv_timeout(TIMEOUT)
            .expect("prediction state callback");
        let state = self.session.peek_state();
        assert!(state.prediction);
        assert!(state.committed.is_none());
        state
    }

    fn expect_no_request(&self) {
        assert!(matches!(
            self.requests.recv_timeout(QUIET),
            Err(RecvTimeoutError::Timeout)
        ));
        assert!(!self.session.peek_state().prediction);
    }
}

impl Drop for Fixture {
    fn drop(&mut self) {
        self.session.set_state_callback(None);
        let _ = self.runtime.shutdown();
        let _ = std::fs::remove_dir_all(&self.dir);
    }
}

fn write_settings(dir: &Path, settings: &str) {
    std::fs::write(
        dir.join(english_mode::SETTINGS_FILE),
        format!(r#"{{"cloudPrediction":{settings}}}"#),
    )
    .unwrap();
}

fn items(texts: &[&str]) -> Vec<PredictionItem> {
    texts
        .iter()
        .map(|text| PredictionItem {
            text: (*text).to_owned(),
            kind: PredictionKind::Phrase,
        })
        .collect()
}

#[test]
fn auto_prediction_wraps_arrows_and_tab_commits_the_highlight() {
    let fixture = Fixture::new(Some(AUTO), false);
    let result = fixture
        .session
        .process_keys_result(&[(b'a'.into(), 0), (b'a'.into(), 0), (XK_SPACE, 0)])
        .unwrap();
    assert_eq!(result.state.committed.as_deref(), Some("甲"));
    let state = fixture.publish(
        fixture.request("甲"),
        &[
            "一",
            "二",
            "三",
            "四",
            "五",
            "六",
            "七",
            "接著🙂寫",
            "九",
            "十",
        ],
    );
    assert!(fixture.session.state().prediction);
    assert!(state.preedit.is_empty());
    assert_eq!(state.page, 0);
    assert!(state.is_last_page);
    assert_eq!(state.candidates.len(), 8);
    assert_eq!(state.highlighted_candidate_index, 0);
    assert!(state
        .candidates
        .iter()
        .all(|candidate| candidate.comment.as_deref() == Some("☁")));
    assert_eq!(serde_json::to_value(&state).unwrap()["prediction"], true);
    for (key, expected) in [
        (XK_UP, 7),
        (XK_DOWN, 0),
        (XK_RIGHT, 1),
        (XK_LEFT, 0),
        (XK_LEFT, 7),
    ] {
        assert!(!fixture.session.should_bypass_key(key, 0));
        let mapped = candidate_arrow_key(
            key,
            0,
            &fixture.session.peek_state(),
            CandidatePanelLayout::Vertical,
        );
        let result = fixture.key(mapped);
        assert!(result.accepted && result.state.prediction);
        assert_eq!(result.state.highlighted_candidate_index, expected);
    }
    assert!(!fixture.session.should_bypass_key(XK_TAB, 0));
    let committed = fixture.key(XK_TAB);
    assert!(committed.accepted && !committed.state.prediction);
    assert_eq!(committed.state.committed.as_deref(), Some("接著🙂寫"));
    assert!(fixture.session.state().committed.is_none());
    fixture.request("接著🙂寫").reply.send(Vec::new()).unwrap();
}

#[test]
fn a_key_invalidates_in_flight_results_and_only_the_latest_queued_request_runs() {
    let fixture = Fixture::new(Some(AUTO), false);
    fixture.commit_word(0);
    let stale = fixture.request("甲");
    fixture.commit_word(1);
    fixture.commit_word(2);
    stale.reply.send(items(&["stale"])).unwrap();
    let latest = fixture.request("甲乙丙");
    assert!(fixture.arrivals.try_recv().is_err());
    assert!(!fixture.session.peek_state().prediction);
    let state = fixture.publish(latest, &["current"]);
    assert_eq!(state.candidates[0].text, "current");
}

#[test]
fn enter_and_disabled_digits_follow_native_behavior_and_escape_is_consumed() {
    let fixture = Fixture::new(Some(AUTO), false);
    let native_enter = fixture.session.process_enter().unwrap();
    let native_digit = fixture.key(b'2'.into());
    assert!(!native_enter.accepted && native_enter.state.committed.is_none());

    fixture.commit_word(0);
    fixture.publish(fixture.request("甲"), &["one", "two"]);
    let enter = fixture.session.process_enter().unwrap();
    assert_eq!(enter.accepted, native_enter.accepted);
    assert_eq!(
        serde_json::to_value(enter.state).unwrap(),
        serde_json::to_value(native_enter.state).unwrap()
    );

    fixture.commit_word(1);
    fixture.publish(fixture.request("甲乙"), &["one", "two"]);
    let digit = fixture.key(b'2'.into());
    assert_eq!(digit.accepted, native_digit.accepted);
    assert_eq!(
        serde_json::to_value(digit.state).unwrap(),
        serde_json::to_value(native_digit.state).unwrap()
    );

    fixture.commit_word(2);
    fixture.publish(fixture.request("甲乙丙"), &["next"]);
    assert!(!fixture.session.should_bypass_key(XK_ESCAPE, 0));
    let escaped = fixture.key(XK_ESCAPE);
    assert!(escaped.accepted && !escaped.state.prediction && escaped.state.committed.is_none());
    assert!(!fixture.session.peek_state().prediction);
}

#[test]
fn enabled_digits_and_candidate_selection_commit_but_composition_cleanup_does_not() {
    let fixture = Fixture::new(
        Some(r#"{"enabled":true,"delayMs":0,"digitSelect":true}"#),
        false,
    );
    fixture.commit_word(0);
    fixture.publish(fixture.request("甲"), &["一", "二"]);
    assert!(!fixture.session.should_bypass_key(b'2'.into(), 0));
    let digit = fixture.key(b'2'.into());
    assert!(digit.accepted);
    assert_eq!(digit.state.committed.as_deref(), Some("二"));

    fixture.publish(fixture.request("甲二"), &["三", "四"]);
    let picked = fixture.session.select_candidate_on_page(0).unwrap();
    assert_eq!(picked.committed.as_deref(), Some("三"));
    fixture.publish(fixture.request("甲二三"), &["四", "五"]);
    let picked = fixture.session.select_candidate_global(1).unwrap();
    assert_eq!(picked.committed.as_deref(), Some("五"));
    fixture.publish(fixture.request("甲二三五"), &["next"]);
    let committed = fixture.session.commit_composition().unwrap();
    assert!(!committed.prediction && committed.committed.is_none());
    fixture.expect_no_request();

    fixture.commit_word(1);
    fixture.publish(fixture.request("甲二三五乙"), &["next"]);
    let cleared = fixture.session.clear_composition().unwrap();
    assert!(!cleared.prediction && cleared.committed.is_none());
    fixture.expect_no_request();
}

#[test]
fn private_commits_and_passed_through_edits_leave_no_prediction_history() {
    let fixture = Fixture::new(Some(AUTO), false);
    fixture.session.set_input_policy(InputContextPolicy {
        composing: true,
        learning: false,
    });
    fixture.commit_word(0);
    fixture.expect_no_request();

    fixture
        .session
        .set_input_policy(InputContextPolicy::default());
    fixture.commit_word(1);
    let before_edit = fixture.request("乙");
    assert!(fixture.session.should_bypass_key(XK_BACK_SPACE, 0));
    before_edit.reply.send(items(&["stale"])).unwrap();
    fixture.commit_word(2);
    let current = fixture.request("丙");
    assert!(fixture.arrivals.try_recv().is_err());
    fixture.publish(current, &["next"]);

    fixture.runtime.clear_prediction_context();
    assert!(!fixture.session.peek_state().prediction);
    fixture.commit_word(3);
    fixture.request("丁").reply.send(Vec::new()).unwrap();
}

#[test]
fn missing_settings_disable_prediction_and_reload_arms_space_only_after_a_commit() {
    let fixture = Fixture::new(None, false);
    fixture.commit_word(0);
    fixture.expect_no_request();
    write_settings(
        &fixture.dir,
        r#"{"enabled":true,"trigger":"space","delayMs":2000}"#,
    );
    fixture.runtime.reload_without_deploy().unwrap();
    fixture.runtime.prewarm(Some(&fixture.session)).unwrap();
    let _ = fixture.arrivals.try_recv();
    fixture.runtime.clear_prediction_context();
    assert!(fixture.session.should_bypass_key(XK_SPACE, 0));
    let unarmed = fixture.key(XK_SPACE);
    assert!(!unarmed.accepted && unarmed.state.committed.is_none());
    fixture.expect_no_request();

    fixture.commit_word(1);
    fixture.expect_no_request();
    assert!(fixture
        .session
        .should_bypass_key(XK_SPACE, RIME_RELEASE_MASK));
    fixture
        .session
        .process_key_result(b'a'.into(), RIME_RELEASE_MASK)
        .unwrap();
    assert!(!fixture.session.should_bypass_key(XK_SPACE, 0));
    let armed = fixture
        .session
        .process_keys_result(&[(b'a'.into(), RIME_RELEASE_MASK), (XK_SPACE, 0)])
        .unwrap();
    assert!(armed.accepted && armed.state.committed.is_none());
    fixture.publish(fixture.request("乙"), &["next"]);

    let visible = fixture.key(XK_SPACE);
    assert_eq!(visible.accepted, unarmed.accepted);
    assert!(!visible.state.prediction && visible.state.committed.is_none());
    fixture.expect_no_request();
}

#[test]
fn space_trigger_disarms_on_unaccepted_key_press() {
    let fixture = Fixture::new(Some(SPACE), false);
    fixture.commit_word(0);

    let passthrough = fixture
        .session
        .process_key_result(b's'.into(), RIME_MOD_CONTROL)
        .unwrap();
    assert!(!passthrough.accepted && passthrough.state.committed.is_none());
    assert!(passthrough.state.preedit.is_empty() && passthrough.state.candidates.is_empty());

    let space = fixture.key(XK_SPACE);
    assert!(!space.accepted && space.state.committed.is_none());
    fixture.expect_no_request();
}

#[test]
fn space_trigger_disarms_on_bypassed_key_press() {
    let fixture = Fixture::new(Some(SPACE), false);
    fixture.commit_word(0);
    assert!(fixture
        .session
        .should_bypass_key(b'v'.into(), RIME_MOD_SUPER));

    let space = fixture.key(XK_SPACE);
    assert!(!space.accepted && space.state.committed.is_none());
    fixture.expect_no_request();
}

#[test]
fn space_trigger_disarms_before_later_space_in_same_batch() {
    let fixture = Fixture::new(Some(SPACE), false);
    fixture.commit_word(0);

    let result = fixture
        .session
        .process_keys_result(&[(b's'.into(), RIME_MOD_CONTROL), (XK_SPACE, 0)])
        .unwrap();
    assert!(!result.accepted && result.state.committed.is_none());
    fixture.expect_no_request();
}

#[test]
fn raw_input_and_enter_fallback_never_reach_prediction_history() {
    let fixture = Fixture::new(Some(AUTO), true);
    assert_eq!(fixture.key(b'z'.into()).state.preedit, "z");
    let raw = fixture.session.commit_raw_input().unwrap();
    assert_eq!(raw.committed.as_deref(), Some("z"));
    fixture.expect_no_request();

    assert_eq!(fixture.key(b'z'.into()).state.preedit, "z");
    let entered = fixture.session.process_enter().unwrap();
    assert!(entered.accepted);
    assert_eq!(entered.state.committed.as_deref(), Some("z"));
    fixture.expect_no_request();

    fixture
        .session
        .process_keys_result(&[(b'a'.into(), 0); 2])
        .unwrap();
    let committed = fixture.session.commit_composition().unwrap();
    assert_eq!(committed.committed.as_deref(), Some("甲"));
    fixture.request("甲").reply.send(Vec::new()).unwrap();
    drop(fixture);

    let fixture = Fixture::new(Some(AUTO), false);
    fixture
        .session
        .process_keys_result(&[(b'a'.into(), 0); 2])
        .unwrap();
    let entered = fixture.session.process_enter().unwrap();
    assert!(entered.accepted);
    assert_eq!(entered.state.committed.as_deref(), Some("aa"));
    fixture.expect_no_request();
}
