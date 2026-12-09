//! Runs against the real herdr-core on this machine, read-only methods only.
//! `POCKET_LIVE_HC=1 cargo test -p hc --test live`

use hc::{socket_path, Env, Hc};
use serde_json::json;

fn enabled() -> bool {
    std::env::var("POCKET_LIVE_HC").as_deref() == Ok("1")
}

#[tokio::test]
async fn hello_and_terminal_list_succeed() {
    if !enabled() {
        return;
    }
    let path = socket_path("default", &Env::from_process()).unwrap();
    let hc = Hc::connect(&path).await.unwrap();
    let list: hc::types::ListResult = hc.call("terminal.list", json!({})).await.unwrap();
    assert!(list.terminals.iter().all(|t| !t.address.is_empty()));
}
