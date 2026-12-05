use super::*;
use keytao_core::{ComposingSnapshot, PredictionKind};
use serde_json::{Value, json};
use std::{
    io::{BufRead, BufReader, ErrorKind, Read, Write},
    net::{TcpListener, TcpStream},
    sync::mpsc,
    thread::{self, JoinHandle},
};
use tempfile::TempDir;

fn fixture() -> (TempDir, TcpListener, HttpPredictionProvider) {
    let state = tempfile::tempdir_in(env!("CARGO_MANIFEST_DIR")).unwrap();
    let socket = TcpListener::bind("127.0.0.1:0").unwrap();
    let provider = HttpPredictionProvider::new(
        &format!("http://{}", socket.local_addr().unwrap()),
        state.path().join(STATE_FILE),
    );
    (state, socket, provider)
}

fn write_token(provider: &HttpPredictionProvider, token: Option<&str>, version: u64) {
    let mut file = fs::File::create(&provider.state_file).unwrap();
    serde_json::to_writer(&mut file, &json!({"auth_token": token})).unwrap();
    file.set_modified(SystemTime::UNIX_EPOCH + Duration::from_secs(version))
        .unwrap();
}

fn request(context: &str) -> PredictionRequest {
    PredictionRequest {
        context: context.into(),
        composing: None,
    }
}

fn respond(
    listener: &TcpListener,
    status: &'static str,
    response: &'static str,
) -> JoinHandle<(String, Value)> {
    receive_request(listener, move |stream| {
        write!(
            stream,
            "HTTP/1.1 {status}\r\nContent-Length: {}\r\nConnection: close\r\nServer-Timing: auth;dur=1.5, model;dur=2, total;dur=3.5\r\n\r\n{response}",
            response.len(),
        ).unwrap();
    })
}

fn receive_request(
    listener: &TcpListener,
    respond: impl FnOnce(&mut TcpStream) + Send + 'static,
) -> JoinHandle<(String, Value)> {
    let listener = listener.try_clone().unwrap();
    thread::spawn(move || {
        let (stream, _) = listener.accept().unwrap();
        stream
            .set_read_timeout(Some(Duration::from_secs(5)))
            .unwrap();
        let mut stream = BufReader::new(stream);
        let mut headers = String::new();
        loop {
            let mut line = String::new();
            assert_ne!(stream.read_line(&mut line).unwrap(), 0);
            if line == "\r\n" {
                break;
            }
            headers.push_str(&line);
        }
        let length = headers
            .lines()
            .find_map(|line| line.strip_prefix("content-length: ")?.parse().ok())
            .unwrap();
        let mut body = vec![0; length];
        stream.read_exact(&mut body).unwrap();
        respond(stream.get_mut());
        (headers, serde_json::from_slice(&body).unwrap())
    })
}

fn assert_no_request(listener: &TcpListener) {
    listener.set_nonblocking(true).unwrap();
    assert!(matches!(listener.accept(), Err(error) if error.kind() == ErrorKind::WouldBlock));
    listener.set_nonblocking(false).unwrap();
}

#[test]
fn parses_success_and_omits_unknown_kinds() {
    let (_state, listener, provider) = fixture();
    write_token(&provider, Some("test-token"), 1);
    let server = respond(
        &listener,
        "200 OK",
        r#"{"items":[
        {"text":"甲","kind":"word"},{"text":"乙丙","kind":"phrase"},
        {"text":"丁。","kind":"sentence"},{"text":"☁","kind":"emoji"},
        {"text":"格式","kind":"correction","replace":"格试","deleteChars":5,"commitText":"格式不太对"},
        {"text":"戊","kind":"unknown"}] }"#,
    );

    let items = provider
        .predict(&request(&format!("prefix{} ", "测".repeat(64))))
        .unwrap();
    assert_eq!(
        items,
        [
            PredictionItem {
                text: "甲".into(),
                kind: PredictionKind::Word,
                replace: None,
                delete_chars: None,
                commit_text: None,
            },
            PredictionItem {
                text: "乙丙".into(),
                kind: PredictionKind::Phrase,
                replace: None,
                delete_chars: None,
                commit_text: None,
            },
            PredictionItem {
                text: "丁。".into(),
                kind: PredictionKind::Sentence,
                replace: None,
                delete_chars: None,
                commit_text: None,
            },
            PredictionItem {
                text: "☁".into(),
                kind: PredictionKind::Emoji,
                replace: None,
                delete_chars: None,
                commit_text: None,
            },
            PredictionItem {
                text: "格式".into(),
                kind: PredictionKind::Correction,
                replace: Some("格试".into()),
                delete_chars: Some(5),
                commit_text: Some("格式不太对".into()),
            },
        ]
    );
    let (headers, body) = server.join().unwrap();
    assert!(headers.starts_with("POST /api/ai/predict HTTP/1.1\r\n"));
    assert!(headers.contains("\r\nauthorization: Bearer test-token\r\n"));
    assert_eq!(body, json!({"context": "测".repeat(64)}));
}

#[test]
fn ignores_non_200_response() {
    let (_state, listener, provider) = fixture();
    write_token(&provider, Some("test-token"), 1);
    let server = respond(
        &listener,
        "429 Too Many Requests",
        r#"{"items":[{"text":"甲","kind":"word"}]}"#,
    );
    assert!(provider.predict(&request("测试")).unwrap().is_empty());
    server.join().unwrap();
}

#[test]
fn ignores_timeout() {
    let (_state, listener, provider) = fixture();
    write_token(&provider, Some("test-token"), 1);
    let (done, hold) = mpsc::channel();
    let server = receive_request(&listener, move |stream| {
        stream
            .write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 12\r\n\r\n")
            .unwrap();
        hold.recv_timeout(Duration::from_secs(6)).unwrap();
    });
    let started = Instant::now();
    assert!(provider.predict(&request("测试")).unwrap().is_empty());
    assert!(started.elapsed() >= REQUEST_TIMEOUT);
    done.send(()).unwrap();
    server.join().unwrap();
}

#[test]
fn missing_or_null_token_sends_no_request() {
    let (_state, listener, provider) = fixture();
    assert!(provider.predict(&request("测试")).unwrap().is_empty());
    fs::write(&provider.state_file, b"{}").unwrap();
    assert!(provider.predict(&request("测试")).unwrap().is_empty());
    write_token(&provider, None, 1);
    assert!(provider.predict(&request("测试")).unwrap().is_empty());
    assert_no_request(&listener);
}

#[test]
fn rereads_token_when_state_file_changes() {
    let (_state, listener, provider) = fixture();
    for (version, token) in [(1, "first-token"), (2, "next-token")] {
        write_token(&provider, Some(token), version);
        let server = respond(&listener, "200 OK", r#"{"items":[]}"#);
        provider.predict(&request("测试")).unwrap();
        let (headers, _) = server.join().unwrap();
        assert!(headers.contains(&format!("\r\nauthorization: Bearer {token}\r\n")));
    }
    write_token(&provider, None, 3);
    assert!(provider.predict(&request("测试")).unwrap().is_empty());
    assert_no_request(&listener);
}

#[test]
fn bounds_composing_body_and_skips_invalid_requests() {
    let (_state, listener, provider) = fixture();
    write_token(&provider, Some("test-token"), 1);
    let request = PredictionRequest {
        context: String::new(),
        composing: Some(ComposingSnapshot {
            input: " valid input ".into(),
            candidates: vec![
                String::new(),
                "含\u{0000}控制字元".into(),
                "测".repeat(17),
                "一".into(),
                "二".into(),
                "三".into(),
                "四".into(),
                "五".into(),
                "六".into(),
            ],
        }),
    };
    let server = respond(&listener, "200 OK", r#"{"items":[]}"#);
    provider.predict(&request).unwrap();
    let (_, body) = server.join().unwrap();
    assert_eq!(
        body,
        json!({"context": "", "composing": {"input": "valid input", "candidates": ["一", "二", "三", "四", "五"]}})
    );

    let mut invalid = request.clone();
    invalid.composing.as_mut().unwrap().input = "控制".into();
    assert!(provider.predict(&invalid).unwrap().is_empty());
    invalid.composing.as_mut().unwrap().input = "x".repeat(33);
    assert!(provider.predict(&invalid).unwrap().is_empty());
    invalid.composing.as_mut().unwrap().input = " ".into();
    assert!(provider.predict(&invalid).unwrap().is_empty());
    invalid.composing = None;
    assert!(provider.predict(&invalid).unwrap().is_empty());
    invalid.context = "  ".into();
    assert!(provider.predict(&invalid).unwrap().is_empty());
    invalid.context = "含\u{0000}控制字元".into();
    assert!(provider.predict(&invalid).unwrap().is_empty());
    assert_no_request(&listener);
}
