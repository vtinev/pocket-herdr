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
fn subscribe_gives_the_size() {
    let dir = tempfile::tempdir().unwrap();
    let (_hc, mut phone) = start(dir.path());
    let a = subscribe(&mut phone);
    assert_eq!(
        (a["cols"].as_u64(), a["rows"].as_u64()),
        (Some(132), Some(40))
    );
}

#[test]
fn each_subscribe_is_its_own_stream() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone) = start(dir.path());
    let a = subscribe(&mut phone)["sub"].clone();
    let b = subscribe(&mut phone)["sub"].clone();
    assert_ne!(a, b);
    assert!(hc.wait_until(|h| h.attaches().len() == 2), "two attaches");
    // The first one going away leaves the second streaming.
    let r = phone.call("screen.unsubscribe", json!({"sub": a}));
    assert!(r["error"].is_null(), "{r}");
    assert!(hc.wait_until(|h| h.closes() == 1));
    hc.push_data(b"still here");
    let n = phone.notification("screen.data");
    assert_eq!(n["params"]["sub"], b);
    assert_eq!(
        unbase64(n["params"]["b64"].as_str().unwrap()),
        b"still here"
    );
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

/// Notifications from pocketd, in order, until `done` says stop; each is `(method, params)`.
fn until(phone: &mut Phone, mut done: impl FnMut(&str, &Value) -> bool) {
    loop {
        let m = phone.next_message();
        let method = m["method"].as_str().unwrap_or_default().to_string();
        if done(&method, &m["params"]) {
            return;
        }
    }
}

#[test]
fn a_hash_never_covers_output_that_landed_while_reading() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone) = start(dir.path());
    hc.set_screens(&["one", "two"]);
    subscribe(&mut phone);
    hc.wait_until(|h| h.attaches().len() == 1);
    hc.push_during_next_read(b"b");
    hc.push_data(b"a");
    let mut hashes = Vec::new();
    let mut data_seqs = Vec::new();
    until(&mut phone, |method, p| {
        match method {
            "screen.data" => data_seqs.push(p["seq"].as_u64().unwrap()),
            "screen.hash" => hashes.push(p["seq"].as_u64().unwrap()),
            _ => {}
        }
        !hashes.is_empty()
    });
    // The first hash read a screen that already had "b": it is for the data that carried it.
    assert!(
        data_seqs.len() >= 2 && hashes == vec![*data_seqs.last().unwrap()],
        "data {data_seqs:?} hashes {hashes:?}"
    );
}

#[test]
fn no_hash_before_the_redraw_after_a_resize() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone) = start(dir.path());
    hc.set_screens(&["a"]);
    subscribe(&mut phone);
    hc.wait_until(|h| h.attaches().len() == 1);
    hc.set_size(100, 30);
    hc.push_data(b"x");
    let mut resized = false;
    until(&mut phone, |method, _| {
        resized |= method == "screen.resize";
        resized
    });
    assert!(hc.wait_until(|h| h.attaches().len() == 2));
    hc.push_data(b"redraw");
    let mut redrawn = false;
    until(&mut phone, |method, p| {
        match method {
            "screen.data" => redrawn |= p["seq"] == json!(2),
            "screen.hash" => {
                assert!(redrawn, "a hash arrived before the redraw: {p}");
                assert_eq!(p["seq"], json!(2));
                return true;
            }
            _ => {}
        }
        false
    });
}

#[test]
fn a_slow_link_gets_one_reset_and_no_data_until_it_drains() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone) = start(dir.path());
    subscribe(&mut phone);
    hc.wait_until(|h| h.attaches().len() == 1);
    phone.stall(true);
    let chunk = vec![b'z'; 64 * 1024];
    // 1.5 MiB: under the flood limit, far over what a stalled link may hold.
    for _ in 0..24 {
        hc.push_data(&chunk);
    }
    phone.stall(false);
    // Everything that was queued comes, then exactly one reset.
    let mut before = 0;
    until(&mut phone, |method, p| {
        if method == "screen.data" {
            before += unbase64(p["b64"].as_str().unwrap()).len();
        }
        method == "screen.reset"
    });
    assert!(before < 24 * chunk.len(), "{before} bytes were all queued");
    // After the drain a new attach is opened; its redraw is the next data, nothing between.
    assert!(hc.wait_until(|h| h.attaches().len() == 2), "re-attached");
    hc.push_data(b"redraw");
    until(&mut phone, |method, p| {
        assert_ne!(method, "screen.reset", "a second reset");
        if method == "screen.data" {
            assert_eq!(unbase64(p["b64"].as_str().unwrap()), b"redraw");
            return true;
        }
        false
    });
}
