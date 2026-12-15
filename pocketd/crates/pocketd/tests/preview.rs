//! `preview.ports`: the loopback ports the person's own programs listen on.

mod common;

use common::*;
use serde_json::{json, Value};
use std::fs;
use std::os::unix::fs::symlink;
use std::path::Path;

/// Real lines from /proc/net/tcp (header included), captured 2026-12-14.
const TCP: &str = "  sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode
   4: 00000000:1439 00000000:0000 0A 00000000:00000000 00:00000000 00000000  1000        0 398278 1 000000008504db0c 100 0 0 10 0
  11: 0100007F:1436 00000000:0000 0A 00000000:00000001 00:00000000 00000000  1000        0 398275 2 000000000b29922f 100 0 0 10 0
  13: 0100007F:BB76 0100007F:1436 01 00000000:00000000 00:00000000 00000000  1000        0 398279 2 000000009a106696 20 0 0 10 -1
   6: FEFFFF0A:0035 00000000:0000 0A 00000000:00000000 00:00000000 00000000     0        0 10254 1 000000009b8acf09 100 0 0 10 0
   1: 0100007F:22B8 00000000:0000 0A 00000000:00000000 00:00000000 00000000     0        0 16765 1 000000001bf93109 100 0 0 10 0
   0: 0100007F:A9FB 00000000:0000 0A 00000000:00000000 00:00000000 00000000  1000        0 106283 1 0000000059fe8f21 100 0 0 10 0
   9: 00000000:0016 00000000:0000 0A 00000000:00000000 00:00000000 00000000     0        0 11430 1 0000000002c3558d 100 0 0 10 0
";

/// Real lines from /proc/net/tcp6, captured 2026-12-14.
const TCP6: &str = "  sl  local_address                         remote_address                        st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode
   0: 00000000000000000000000000000000:1437 00000000000000000000000000000000:0000 0A 00000000:00000000 00:00000000 00000000  1000        0 398276 1 00000000228869ad 100 0 0 10 0
   2: 0000000000000000FFFF00000100007F:1438 00000000000000000000000000000000:0000 0A 00000000:00000000 00:00000000 00000000  1000        0 398277 1 00000000b997c4d6 100 0 0 10 0
   3: 00000000000000000000000001000000:1435 00000000000000000000000000000000:0000 0A 00000000:00000000 00:00000000 00000000  1000        0 398274 1 000000009881690b 100 0 0 10 0
   0: 00000000000000000000000000000000:0016 00000000000000000000000000000000:0000 0A 00000000:00000000 00:00000000 00000000     0        0 11432 1 000000005cb596b5 100 0 0 10 0
";

/// A fake /proc whose own user (`self`) is uid 1000.
fn fake_proc(root: &Path) {
    fs::create_dir_all(root.join("net")).unwrap();
    fs::create_dir_all(root.join("self")).unwrap();
    fs::write(root.join("net/tcp"), TCP).unwrap();
    fs::write(root.join("net/tcp6"), TCP6).unwrap();
    fs::write(
        root.join("self/status"),
        "Name:\tpocketd\nUid:\t1000\t1000\t1000\t1000\n",
    )
    .unwrap();
}

/// A process `pid` of user `uid` holding the given socket inodes.
fn process(root: &Path, pid: i32, uid: u32, comm: &str, cwd: &str, inodes: &[u64]) {
    let p = root.join(pid.to_string());
    fs::create_dir_all(p.join("fd")).unwrap();
    fs::write(
        p.join("status"),
        format!("Name:\t{comm}\nUid:\t{uid}\t{uid}\t{uid}\t{uid}\n"),
    )
    .unwrap();
    fs::write(p.join("comm"), format!("{comm}\n")).unwrap();
    symlink(cwd, p.join("cwd")).unwrap();
    symlink("/dev/null", p.join("fd").join("0")).unwrap();
    for (n, inode) in inodes.iter().enumerate() {
        symlink(
            format!("socket:[{inode}]"),
            p.join("fd").join((n + 3).to_string()),
        )
        .unwrap();
    }
}

fn ports(home: &Path, proc_root: Option<&Path>) -> Value {
    let hc = FakeHc::start(home, vec![]);
    let root = proc_root.map(|r| r.to_string_lossy().into_owned());
    let env: Vec<(&str, &str)> = match &root {
        Some(r) => vec![("POCKET_PROC_ROOT", r.as_str())],
        None => vec![],
    };
    let mut phone = Phone::start_with(home, &hc.path, &env);
    phone.hello();
    let r = phone.call("preview.ports", json!({}));
    assert!(r.get("error").is_none(), "{r}");
    r["result"]["ports"].clone()
}

fn port_list(ports: &Value) -> Vec<(u64, String)> {
    ports
        .as_array()
        .unwrap()
        .iter()
        .map(|p| {
            (
                p["port"].as_u64().unwrap(),
                p["address"].as_str().unwrap().to_string(),
            )
        })
        .collect()
}

#[test]
fn ipv4_and_ipv6_listeners_come_sorted_by_port_with_program_and_folder() {
    let dir = tempfile::tempdir().unwrap();
    let root = dir.path().join("proc");
    fake_proc(&root);
    process(
        &root,
        4242,
        1000,
        "node",
        "/home/u/app",
        &[398278, 398274, 398275, 398276, 398277],
    );
    let ports = ports(dir.path(), Some(&root));
    assert_eq!(
        port_list(&ports),
        [
            (5173, "::1".to_string()),
            (5174, "127.0.0.1".to_string()),
            (5175, "127.0.0.1".to_string()),
            (5176, "127.0.0.1".to_string()),
            (5177, "127.0.0.1".to_string()),
        ]
    );
    assert_eq!(ports[0]["program"], "node");
    assert_eq!(ports[0]["cwd"], "/home/u/app");
}

#[test]
fn another_users_socket_is_left_out() {
    let dir = tempfile::tempdir().unwrap();
    let root = dir.path().join("proc");
    fake_proc(&root);
    process(&root, 300, 0, "nginx", "/", &[16765]);
    process(&root, 4242, 1000, "node", "/home/u/app", &[398275]);
    let ports = ports(dir.path(), Some(&root));
    assert_eq!(port_list(&ports), [(5174, "127.0.0.1".to_string())]);
}

#[test]
fn a_socket_with_no_readable_owner_is_left_out() {
    let dir = tempfile::tempdir().unwrap();
    let root = dir.path().join("proc");
    fake_proc(&root);
    // 106283 (port 43515) is listening, but no process folder holds it.
    process(&root, 4242, 1000, "node", "/home/u/app", &[398275]);
    let ports = ports(dir.path(), Some(&root));
    assert_eq!(port_list(&ports), [(5174, "127.0.0.1".to_string())]);
}

#[test]
fn non_listening_and_non_loopback_sockets_are_left_out() {
    let dir = tempfile::tempdir().unwrap();
    let root = dir.path().join("proc");
    fake_proc(&root);
    // 398279 is an established client socket; 10254 listens on 10.255.255.254:53.
    process(
        &root,
        4242,
        1000,
        "node",
        "/home/u/app",
        &[398279, 10254, 398275],
    );
    let ports = ports(dir.path(), Some(&root));
    assert_eq!(port_list(&ports), [(5174, "127.0.0.1".to_string())]);
}

#[test]
fn a_port_on_both_families_is_listed_once_through_ipv4() {
    let dir = tempfile::tempdir().unwrap();
    let root = dir.path().join("proc");
    fake_proc(&root);
    // 11432 is [::]:22, 11430 is 0.0.0.0:22: one entry.
    process(&root, 4242, 1000, "sshd", "/", &[11432, 11430]);
    let ports = ports(dir.path(), Some(&root));
    assert_eq!(port_list(&ports), [(22, "127.0.0.1".to_string())]);
    assert_eq!(ports[0]["program"], "sshd");
}

#[test]
fn no_proc_gives_no_ports_and_no_error() {
    let dir = tempfile::tempdir().unwrap();
    // The harness points POCKET_PROC_ROOT at <home>/no-proc, which does not exist.
    let ports = ports(dir.path(), None);
    assert_eq!(ports, json!([]));
}
