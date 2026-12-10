//! A viewed terminal's screen streams to the phone: batched output, a hash after quiet,
//! resizes, and the attach closes when nobody looks.

mod common;

use common::*;
use serde_json::{json, Value};
use std::path::Path;

fn unbase64(s: &str) -> Vec<u8> {
    let val = |c: u8| match c {
        b'A'..=b'Z' => c - b'A',
        b'a'..=b'z' => c - b'a' + 26,
        b'0'..=b'9' => c - b'0' + 52,
        b'+' => 62,
        _ => 63,
    };
    let mut out = Vec::new();
    for chunk in s.trim_end_matches('=').as_bytes().chunks(4) {
        let mut n = 0u32;
        for (i, c) in chunk.iter().enumerate() {
            n |= u32::from(val(*c)) << (18 - 6 * i);
        }
        out.extend_from_slice(&n.to_be_bytes()[1..=chunk.len() - 1]);
    }
    out
}

fn start(dir: &Path) -> (FakeHc, Phone) {
    let hc = FakeHc::start(dir, vec![claude_terminal("t1", "/w", "idle")]);
    let mut phone = Phone::start(dir, &hc.path);
    phone.hello();
    (hc, phone)
}

fn subscribe(phone: &mut Phone) -> Value {
    let r = phone.call("screen.subscribe", json!({"terminal": "t1"}));
    assert!(r["error"].is_null(), "{r}");
    r["result"].clone()
}

/// Decoded bytes of `screen.data` notifications until `want` bytes arrived; their seqs.
fn collect(phone: &mut Phone, want: usize) -> (Vec<u8>, Vec<u64>) {
    let (mut bytes, mut seqs) = (Vec::new(), Vec::new());
    while bytes.len() < want {
        let n = phone.notification("screen.data");
        bytes.extend(unbase64(n["params"]["b64"].as_str().unwrap()));
        seqs.push(n["params"]["seq"].as_u64().unwrap());
    }
    (bytes, seqs)
}

#[test]
fn subscribe_gives_size_and_a_second_one_the_same_sub() {
    let dir = tempfile::tempdir().unwrap();
    let (_hc, mut phone) = start(dir.path());
    let a = subscribe(&mut phone);
    assert_eq!(
        (a["cols"].as_u64(), a["rows"].as_u64()),
        (Some(132), Some(40))
    );
    let b = subscribe(&mut phone);
    assert_eq!(a["sub"], b["sub"]);
}

#[test]
fn output_arrives_in_order_and_the_view_never_writes() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone) = start(dir.path());
    let sub = subscribe(&mut phone)["sub"].clone();
    hc.wait_until(|h| h.attaches().len() == 1);
    hc.push_data(b"redraw ");
    hc.push_data(b"then more");
    let (bytes, seqs) = collect(&mut phone, 16);
    assert_eq!(bytes, b"redraw then more");
    assert!(seqs.windows(2).all(|w| w[0] < w[1]), "{seqs:?}");
    let n = phone.notification("screen.hash");
    assert_eq!(n["params"]["sub"], sub);
    assert!(hc.raw_sent().is_empty());
    assert_eq!(
        hc.attaches()[0],
        json!({"terminal": "t1", "cols": 132, "rows": 40, "resumed": true})
    );
}

#[test]
fn hash_follows_quiet() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone) = start(dir.path());
    hc.set_screens(&["one\ntwo"]);
    subscribe(&mut phone);
    hc.wait_until(|h| h.attaches().len() == 1);
    hc.push_data(b"x");
    let (_, seqs) = collect(&mut phone, 1);
    let h = phone.notification("screen.hash");
    assert_eq!(h["params"]["seq"], json!(seqs.last().unwrap()));
    let read = phone.call("screen.read", json!({"terminal": "t1"}));
    assert_eq!(h["params"]["hash"], read["result"]["screen_hash"]);
}

#[test]
fn resize_is_forwarded() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone) = start(dir.path());
    hc.set_screens(&["a"]);
    subscribe(&mut phone);
    hc.wait_until(|h| h.attaches().len() == 1);
    hc.set_size(100, 30);
    hc.push_data(b"x");
    let n = phone.notification("screen.resize");
    assert_eq!(n["params"]["cols"], 100);
    assert_eq!(n["params"]["rows"], 30);
    assert!(hc.wait_until(|h| h.attaches().len() == 2));
    assert_eq!(
        hc.attaches()[1],
        json!({"terminal": "t1", "cols": 100, "rows": 30, "resumed": true})
    );
    assert!(
        hc.wait_until(|h| h.closes() == 1),
        "the old attach is closed"
    );
    // The new attach streams.
    hc.push_data(b"again");
    let (bytes, _) = collect(&mut phone, 6);
    assert!(bytes.ends_with(b"again"), "{bytes:?}");
}

#[test]
fn unsubscribe_closes_attach() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone) = start(dir.path());
    let sub = subscribe(&mut phone)["sub"].clone();
    hc.wait_until(|h| h.attaches().len() == 1);
    let r = phone.call("screen.unsubscribe", json!({"sub": sub}));
    assert!(r["error"].is_null(), "{r}");
    assert!(hc.wait_until(|h| h.closes() == 1));
}

#[test]
fn link_loss_closes_attach() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone) = start(dir.path());
    subscribe(&mut phone);
    hc.wait_until(|h| h.attaches().len() == 1);
    phone.stdin.take();
    assert!(hc.wait_until(|h| h.closes() == 1));
}

#[test]
fn ended_terminal_says_closed() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone) = start(dir.path());
    let sub = subscribe(&mut phone)["sub"].clone();
    hc.wait_until(|h| h.attaches().len() == 1);
    hc.end_view("killed");
    let n = phone.notification("screen.closed");
    assert_eq!(n["params"], json!({"sub": sub, "reason": "killed"}));
    // A new subscribe makes a fresh stream.
    let again = subscribe(&mut phone);
    assert_ne!(again["sub"], sub);
}
