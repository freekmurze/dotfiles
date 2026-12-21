//! Template: copy to `tests/parity.rs` in the Rust app. Replays `PARITY_DIR/requests.json`
//! in-process and writes `PARITY_DIR/rust.json` for `compare.py`. Skipped unless PARITY_DIR is set.
//!
//!   PARITY_DIR=$PWD/parity PARITY_APP_KEY=... cargo test --test parity -- --nocapture
//!
//! Every run copies `PARITY_DIR/fixture.sqlite` to `rust.sqlite` first, so POST/DELETE requests
//! replay against the same starting data each time (set PARITY_FIXTURE to use another file).
//! App-specific env goes in PARITY_RUST_ENV ("K=V,K=V"); it overrides the defaults below.
//! No edits to this file should be needed. It deliberately does NOT use `refresh_database`:
//! every side must read a copy of the same fixture database. Redirects are not followed.
//! Check the installed docs (testing.md) if any call below has moved.

use laravel::Application;
use laravel::testing::prelude::*;
use serde_json::Value;

fn parity_dir() -> String {
    std::env::var("PARITY_DIR").unwrap_or_else(|_| ".".into())
}

fn parity_app() -> Application {
    let dir = parity_dir();
    let database = format!("{dir}/rust.sqlite");
    if std::env::var("PARITY_DIR").is_ok() {
        let fixture = std::env::var("PARITY_FIXTURE").unwrap_or_else(|_| format!("{dir}/fixture.sqlite"));
        for suffix in ["", "-wal", "-shm", "-journal"] {
            let _ = std::fs::remove_file(format!("{database}{suffix}"));
        }
        std::fs::copy(&fixture, &database).unwrap_or_else(|e| panic!("fixture {fixture}: {e}"));
    }
    let mut env: Vec<(String, String)> = vec![
        ("APP_ENV".into(), "testing".into()),
        ("APP_DEBUG".into(), "false".into()),
        ("APP_KEY".into(), std::env::var("PARITY_APP_KEY").unwrap_or_default()),
        ("DB_CONNECTION".into(), "sqlite".into()),
        ("DATABASE_URL".into(), format!("sqlite://{database}")),
        ("CACHE_STORE".into(), "memory".into()),
        ("SESSION_DRIVER".into(), "memory".into()),
        ("QUEUE_CONNECTION".into(), "sync".into()),
    ];
    for pair in std::env::var("PARITY_RUST_ENV").unwrap_or_default().split(',') {
        if let Some((key, value)) = pair.split_once('=') {
            env.push((key.trim().into(), value.into()));
        }
    }
    app::configure().for_testing(env!("CARGO_MANIFEST_DIR")).with_envs(env).create()
}

#[laravel::test(app = parity_app)]
async fn replay_requests(app: Application) {
    if std::env::var("PARITY_DIR").is_err() {
        return;
    }
    let dir = parity_dir();
    let scheme = std::env::var("PARITY_AUTH_SCHEME").unwrap_or_else(|_| "Bearer".into());
    let read = |name: &str| std::fs::read_to_string(format!("{dir}/{name}"));
    let requests: Vec<Value> = serde_json::from_str(&read("requests.json").unwrap()).unwrap();
    let tokens: Value = read("tokens.json").ok().map(|t| serde_json::from_str(&t).unwrap()).unwrap_or(Value::Null);
    let substitute = |text: &str| {
        let mut text = text.to_owned();
        if let Some(map) = tokens.as_object() {
            for (key, token) in map {
                text = text.replace(&format!("{{token:{key}}}"), token.as_str().unwrap_or_default());
            }
        }
        text
    };

    let mut out = Vec::new();
    for request in requests {
        let method = request["m"].as_str().unwrap();
        let uri = substitute(request["u"].as_str().unwrap());
        let mut pending = match method {
            "GET" => app.get(&uri),
            "POST" => app.post(&uri),
            "PUT" => app.put(&uri),
            "PATCH" => app.patch(&uri),
            "DELETE" => app.delete(&uri),
            other => panic!("unsupported method {other}"),
        };
        pending = pending.header("accept", "application/json");
        // "as" may be missing, null, a string or a number.
        let who = match request.get("as") {
            None | Some(Value::Null) => None,
            Some(Value::String(s)) => Some(s.clone()),
            Some(other) => Some(other.to_string()),
        };
        if let Some(key) = &who {
            let token = tokens[key].as_str().unwrap_or_else(|| panic!("no token for {key}"));
            pending = pending.header("authorization", format!("{scheme} {token}"));
        }
        if let Some(headers) = request.get("h").and_then(Value::as_object) {
            for (name, value) in headers {
                pending = pending.header(&name.to_lowercase(), substitute(value.as_str().unwrap()));
            }
        }
        if let Some(body) = request.get("b").filter(|b| !b.is_null()) {
            pending = pending.json(serde_json::from_str::<Value>(&substitute(&body.to_string())).unwrap());
        }
        let response = pending.await;
        out.push(json!({
            "req": format!("{method} {}{}", request["u"].as_str().unwrap(), who.map(|w| format!(" as {w}")).unwrap_or_default()),
            "status": response.status().as_u16(),
            "content_type": response.header("content-type").unwrap_or_default(),
            "body": response.text(),
        }));
    }
    std::fs::write(format!("{dir}/rust.json"), serde_json::to_string_pretty(&out).unwrap()).unwrap();
}
