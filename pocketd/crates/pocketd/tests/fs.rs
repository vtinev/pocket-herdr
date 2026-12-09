//! Browsing and reading files on the machine: never through a shell, always capped.

mod common;

use common::*;
use serde_json::{json, Value};
use std::fs;

fn phone(dir: &std::path::Path) -> (FakeHc, Phone) {
    let hc = FakeHc::start(dir, vec![]);
    let mut phone = Phone::start(dir, &hc.path);
    phone.hello();
    (hc, phone)
}

fn names(r: &Value) -> Vec<String> {
    r["result"]["entries"]
        .as_array()
        .unwrap()
        .iter()
        .map(|e| e["name"].as_str().unwrap().to_string())
        .collect()
}

#[test]
fn folders_come_first_then_names_and_dotfiles_are_flagged() {
    let dir = tempfile::tempdir().unwrap();
    let w = dir.path().join("w");
    fs::create_dir_all(w.join("src")).unwrap();
    fs::write(w.join("b.txt"), "bb").unwrap();
    fs::write(w.join("A.md"), "a").unwrap();
    fs::write(w.join(".env"), "x").unwrap();
    let (_hc, mut phone) = phone(dir.path());
    let r = phone.call("fs.list", json!({"path": w}));
    assert_eq!(names(&r), ["src", ".env", "A.md", "b.txt"]);
    let entries = r["result"]["entries"].as_array().unwrap();
    assert_eq!(entries[0]["kind"], "dir");
    assert_eq!(entries[1]["hidden"], true);
    assert_eq!(entries[3]["size"], 2);
}

#[test]
fn tilde_is_the_home_folder_and_relative_paths_are_refused() {
    let dir = tempfile::tempdir().unwrap();
    fs::write(dir.path().join("notes.txt"), "hi").unwrap();
    let (_hc, mut phone) = phone(dir.path());
    let r = phone.call("fs.read", json!({"path": "~/notes.txt"}));
    assert_eq!(r["result"]["text"], "hi");
    let r = phone.call("fs.read", json!({"path": "notes.txt"}));
    assert_eq!(r["error"]["code"], -32602, "{r}");
}

#[test]
fn odd_names_are_just_names() {
    let dir = tempfile::tempdir().unwrap();
    let odd = dir.path().join("a $(touch pwned) 'q' `x`");
    fs::create_dir_all(&odd).unwrap();
    fs::write(odd.join("f.txt"), "ok").unwrap();
    let (_hc, mut phone) = phone(dir.path());
    let r = phone.call("fs.list", json!({"path": odd}));
    assert_eq!(names(&r), ["f.txt"]);
    let r = phone.call("fs.read", json!({"path": odd.join("f.txt")}));
    assert_eq!(r["result"]["text"], "ok");
    assert!(!dir.path().join("pwned").exists());
}

#[test]
fn a_missing_path_says_so() {
    let dir = tempfile::tempdir().unwrap();
    let (_hc, mut phone) = phone(dir.path());
    let r = phone.call("fs.read", json!({"path": dir.path().join("nope")}));
    assert_eq!(r["error"]["data"]["kind"], "not_found", "{r}");
    let r = phone.call("fs.read", json!({"path": dir.path()}));
    assert_eq!(r["error"]["data"]["kind"], "is_dir", "{r}");
}

#[test]
fn big_files_are_cut_with_a_note() {
    let dir = tempfile::tempdir().unwrap();
    let big = dir.path().join("big.log");
    fs::write(&big, "x".repeat(2 * 1024 * 1024 + 10)).unwrap();
    let (_hc, mut phone) = phone(dir.path());
    let r = phone.call("fs.read", json!({"path": big}));
    assert_eq!(r["result"]["truncated"], true);
    assert_eq!(r["result"]["size"], 2 * 1024 * 1024 + 10);
    assert_eq!(r["result"]["text"].as_str().unwrap().len(), 2 * 1024 * 1024);
}

#[test]
fn binary_files_are_not_shown_as_text() {
    let dir = tempfile::tempdir().unwrap();
    let bin = dir.path().join("a.out");
    fs::write(&bin, [0x7f, b'E', b'L', b'F', 0, 0, 1, 2]).unwrap();
    let (_hc, mut phone) = phone(dir.path());
    let r = phone.call("fs.read", json!({"path": bin}));
    assert_eq!(r["result"]["binary"], true);
    assert!(r["result"].get("text").is_none());
}

#[test]
fn images_come_back_as_bytes() {
    let dir = tempfile::tempdir().unwrap();
    let png = dir.path().join("shot.png");
    fs::write(&png, [0x89, b'P', b'N', b'G', 0, 1]).unwrap();
    let (_hc, mut phone) = phone(dir.path());
    let r = phone.call("fs.read", json!({"path": png}));
    assert_eq!(r["result"]["image"], true);
    assert_eq!(r["result"]["base64"], "iVBORwAB");
}

fn unbase64(s: &str) -> Vec<u8> {
    let alpha = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = Vec::new();
    let mut buf = 0u32;
    let mut bits = 0;
    for c in s.bytes().filter(|&c| c != b'=') {
        buf = buf << 6 | alpha.iter().position(|&a| a == c).unwrap() as u32;
        bits += 6;
        if bits >= 8 {
            bits -= 8;
            out.push((buf >> bits) as u8);
        }
    }
    out
}

#[test]
fn any_file_downloads_in_pieces() {
    let dir = tempfile::tempdir().unwrap();
    let f = dir.path().join("blob.bin");
    let data: Vec<u8> = (0..2_500_000u32).map(|i| (i % 251) as u8).collect();
    fs::write(&f, &data).unwrap();
    let (_hc, mut phone) = phone(dir.path());
    let mut got = Vec::new();
    loop {
        let r = phone.call("fs.chunk", json!({"path": f, "offset": got.len()}));
        let res = &r["result"];
        assert_eq!(res["size"], 2_500_000, "{r}");
        let piece = unbase64(res["data"].as_str().unwrap());
        assert!(piece.len() <= 1024 * 1024);
        got.extend(piece);
        if res["eof"] == true {
            break;
        }
    }
    assert_eq!(got, data);
}

#[test]
fn a_folder_or_missing_file_does_not_download() {
    let dir = tempfile::tempdir().unwrap();
    let (_hc, mut phone) = phone(dir.path());
    let r = phone.call("fs.chunk", json!({"path": dir.path(), "offset": 0}));
    assert_eq!(r["error"]["data"]["kind"], "is_dir", "{r}");
    let r = phone.call(
        "fs.chunk",
        json!({"path": dir.path().join("nope"), "offset": 0}),
    );
    assert_eq!(r["error"]["data"]["kind"], "not_found", "{r}");
}
