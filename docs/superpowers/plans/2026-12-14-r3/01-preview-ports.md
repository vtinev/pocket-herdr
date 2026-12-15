# 01. pocketd lists the loopback ports a preview can open (`preview.ports`)

**Scope:** `pocketd/crates/agents/src/proc.rs`, `pocketd/crates/pocketd/src/preview.rs` (new),
`pocketd/crates/pocketd/src/main.rs`, `pocketd/crates/pocketd/src/serve.rs`,
`pocketd/crates/pocketd/tests/preview.rs` (new).
Do not touch anything else. Do not commit.

Executes release plan `../2026-12-14-previews-gallery.md` §A, first checkbox ("List the ports").
Names come from `00-contracts.md`: RPC `preview.ports`, module `preview.rs`,
`pub fn listening(proc: &Proc) -> Vec<Listener>`.

**Prerequisites:** none. This plan is independent of every other plan in this folder.
Proof the starting point is as expected (must print `ok`):

```sh
grep -q 'pub fn started_ms' pocketd/crates/agents/src/proc.rs && ! test -e pocketd/crates/pocketd/src/preview.rs && echo ok
```

## What the kernel gives (measured on this machine, 2026-12-14)

`/proc/net/tcp` and `/proc/net/tcp6` hold one socket per line after a header line. Split on
whitespace: field 1 is `local_address` as `HEXADDR:HEXPORT`, field 3 is the state (`0A` is
LISTEN, `01` is ESTABLISHED), field 9 is the socket inode. IPv4 addresses are 8 hex digits in
little-endian byte order; IPv6 are 32 hex digits (four little-endian 32-bit words). These lines
were captured from real sockets (Python bound them, then `/proc/net/tcp*` was read):

| local_address | means | state | inode | result |
|---|---|---|---|---|
| `0100007F:1436` | 127.0.0.1:5174 | 0A | 398275 | port 5174, `127.0.0.1` |
| `00000000:1439` | 0.0.0.0:5177 | 0A | 398278 | port 5177, `127.0.0.1` |
| `00000000000000000000000001000000:1435` | [::1]:5173 | 0A | 398274 | port 5173, `::1` |
| `00000000000000000000000000000000:1437` | [::]:5175 | 0A | 398276 | port 5175, `127.0.0.1` |
| `0000000000000000FFFF00000100007F:1438` | [::ffff:127.0.0.1]:5176 | 0A | 398277 | port 5176, `127.0.0.1` |
| `0100007F:BB76` | 127.0.0.1:47990 (a client) | 01 | 398279 | left out: not listening |
| `FEFFFF0A:0035` | 10.255.255.254:53 | 0A | 10254 | left out: not reachable through loopback |

`/proc/<pid>/fd/<n>` of a socket is a symlink whose target text is `socket:[398275]`.
`/proc/self/status` has a line `Uid:\t1000\t1000\t1000\t1000` (real uid first).

## Behaviour (rules)

1. `preview.ports` takes no params and returns `{"ports": [...]}`, each item
   `{"port": u16, "address": "127.0.0.1" | "::1", "program": string|null, "cwd": string|null}`.
   It is read-only. It works without herdr-core: it is dispatched BEFORE `connected(&self.hc)?`.
2. A line counts only when its state field is exactly `0A`, its port is not 0 and its inode is
   not 0. The header line fails these checks by itself (its field 3 is `st`).
3. Address mapping (anything else is left out):
   `0100007F`, `00000000`, `00000000000000000000000000000000`,
   `0000000000000000FFFF00000100007F` → `127.0.0.1`; `00000000000000000000000001000000` → `::1`.
   Why: a socket bound to every address is reached through `127.0.0.1`; `127.0.0.53` or a LAN
   address is not reachable through the forward and must not be offered.
4. pocketd's own uid is the first number of the `Uid:` line of `<proc>/self/status`. If it
   cannot be read, the answer is `[]`.
5. A socket is kept only when some process whose `Uid:` equals pocketd's own uid holds it
   (one of its `fd` links reads `socket:[<inode>]`). Processes are visited in ascending pid
   order and the first holder wins. A socket nobody readable holds is left out; another
   user's process is left out even if its fd folder is readable.
6. `program` is `<proc>/<pid>/comm` without its trailing newline (null if missing or empty);
   `cwd` is the target of the `<proc>/<pid>/cwd` link (null if unreadable).
7. Sorted by port. When one port appears twice (0.0.0.0 and ::, as sshd does), keep one
   entry, the `127.0.0.1` one.
8. A missing `/proc` (or missing `net/tcp6`) is not an error: what can be read is used; with
   nothing readable the answer is `{"ports": []}`.

Tests use the real `pocketd serve` binary with `POCKET_PROC_ROOT` pointing at a fake tree
(`Proc::system()` reads that variable; pocketd is a binary crate so tests cannot call
`listening` directly). The test harness already sets `POCKET_PROC_ROOT=<home>/no-proc` by
default, which gives rule 8.

## Steps

- [ ] 1. **Add the failing tests.** Create `pocketd/crates/pocketd/tests/preview.rs` with
  exactly this content (style copied from `tests/fs.rs` and `tests/chat_rebind.rs`):

```rust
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
    fs::write(root.join("self/status"), "Name:\tpocketd\nUid:\t1000\t1000\t1000\t1000\n").unwrap();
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
        symlink(format!("socket:[{inode}]"), p.join("fd").join((n + 3).to_string())).unwrap();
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
        .map(|p| (p["port"].as_u64().unwrap(), p["address"].as_str().unwrap().to_string()))
        .collect()
}

#[test]
fn ipv4_and_ipv6_listeners_come_sorted_by_port_with_program_and_folder() {
    let dir = tempfile::tempdir().unwrap();
    let root = dir.path().join("proc");
    fake_proc(&root);
    process(&root, 4242, 1000, "node", "/home/u/app", &[398278, 398274, 398275, 398276, 398277]);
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
    process(&root, 4242, 1000, "node", "/home/u/app", &[398279, 10254, 398275]);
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
```

  Check: it compiles and all six tests fail (today `preview.ports` answers
  `unknown method preview.ports`, so the `assert!(r.get("error").is_none())` fires):

```sh
(cd pocketd && cargo test -p pocketd --test preview) ; echo "exit=$?  (expected: non-zero, 6 failed)"
```

- [ ] 2. **Add what `Proc` needs.** In `pocketd/crates/agents/src/proc.rs`, inside
  `impl Proc`, after the closing `}` of `pub fn started_ms` (the last method, which ends with
  `Some(btime * 1000 + self.start_ticks(pid)? * 1000 / TICKS_PER_SEC)` and `}`), add:

```rust

    /// Every process id under the root, ascending.
    pub fn pids(&self) -> Vec<i32> {
        let mut out: Vec<i32> = std::fs::read_dir(&self.root)
            .into_iter()
            .flatten()
            .flatten()
            .filter_map(|e| e.file_name().to_str()?.parse().ok())
            .collect();
        out.sort_unstable();
        out
    }

    /// The real user id of `pid`, from the `Uid:` line of `/proc/<pid>/status`.
    pub fn uid(&self, pid: i32) -> Option<u32> {
        self.status_uid(&pid.to_string())
    }

    /// The real user id of this process, from `/proc/self/status`.
    pub fn own_uid(&self) -> Option<u32> {
        self.status_uid("self")
    }

    fn status_uid(&self, entry: &str) -> Option<u32> {
        let status = std::fs::read_to_string(self.root.join(entry).join("status")).ok()?;
        status
            .lines()
            .find_map(|l| l.strip_prefix("Uid:"))?
            .split_whitespace()
            .next()?
            .parse()
            .ok()
    }

    /// The socket inodes `pid` holds open: each `/proc/<pid>/fd/<n>` link to
    /// `socket:[<inode>]`. Empty when the folder cannot be read (another user's process).
    pub fn socket_inodes(&self, pid: i32) -> Vec<u64> {
        let fds = self.root.join(pid.to_string()).join("fd");
        std::fs::read_dir(fds)
            .into_iter()
            .flatten()
            .flatten()
            .filter_map(|e| {
                let target = std::fs::read_link(e.path()).ok()?;
                target
                    .to_str()?
                    .strip_prefix("socket:[")?
                    .strip_suffix(']')?
                    .parse()
                    .ok()
            })
            .collect()
    }

    /// The program name, from `/proc/<pid>/comm`.
    pub fn comm(&self, pid: i32) -> Option<String> {
        let text = std::fs::read_to_string(self.root.join(pid.to_string()).join("comm")).ok()?;
        let name = text.trim_end();
        (!name.is_empty()).then(|| name.to_string())
    }

    /// The working folder, from the `/proc/<pid>/cwd` link.
    pub fn cwd(&self, pid: i32) -> Option<PathBuf> {
        std::fs::read_link(self.root.join(pid.to_string()).join("cwd")).ok()
    }

    /// A file under `/proc/net` (`tcp`, `tcp6`) as text.
    pub fn net(&self, name: &str) -> Option<String> {
        std::fs::read_to_string(self.root.join("net").join(name)).ok()
    }
```

  `PathBuf` is already imported at the top (`use std::path::{Path, PathBuf};`). Also change
  the first line of the file from
  `//! When a process started, from `/proc` (Linux). Elsewhere every answer is `None`.` to
  `//! What `/proc` says about processes and sockets (Linux). Elsewhere every answer is empty.`

  Check: `(cd pocketd && cargo build -p agents)` succeeds.

- [ ] 3. **Write the module.** Create `pocketd/crates/pocketd/src/preview.rs` with exactly:

```rust
//! Web preview: the loopback ports the person's own programs listen on, read from `/proc`.

use agents::proc::Proc;
use serde::Serialize;
use std::collections::HashMap;

/// A listening TCP port the phone can preview.
#[derive(Debug, Serialize)]
pub struct Listener {
    pub port: u16,
    /// `127.0.0.1` or `::1`: where the forward connects on the machine.
    pub address: &'static str,
    pub program: Option<String>,
    pub cwd: Option<String>,
}

/// The listening ports held by processes of pocketd's own user, sorted by port, one per port.
pub fn listening(proc: &Proc) -> Vec<Listener> {
    let Some(own) = proc.own_uid() else {
        return Vec::new();
    };
    let mut sockets: HashMap<u64, (u16, &'static str)> = HashMap::new();
    for name in ["tcp", "tcp6"] {
        for line in proc.net(name).unwrap_or_default().lines() {
            if let Some((port, address, inode)) = parse_line(line) {
                sockets.insert(inode, (port, address));
            }
        }
    }
    let mut out = Vec::new();
    if sockets.is_empty() {
        return out;
    }
    for pid in proc.pids() {
        if proc.uid(pid) != Some(own) {
            continue;
        }
        for inode in proc.socket_inodes(pid) {
            // `remove`: the first holder (lowest pid) wins and a socket is listed once.
            if let Some((port, address)) = sockets.remove(&inode) {
                out.push(Listener {
                    port,
                    address,
                    program: proc.comm(pid),
                    cwd: proc.cwd(pid).map(|p| p.to_string_lossy().into_owned()),
                });
            }
        }
    }
    // One entry per port; `127.0.0.1` sorts before `::1` for the same port.
    out.sort_by_key(|l| (l.port, l.address != "127.0.0.1"));
    out.dedup_by_key(|l| l.port);
    out
}

/// `(port, address, inode)` of one line of `/proc/net/tcp` or `tcp6` when it is a listening
/// socket reachable through loopback; `None` for every other line, the header included.
fn parse_line(line: &str) -> Option<(u16, &'static str, u64)> {
    let f: Vec<&str> = line.split_whitespace().collect();
    if f.len() < 10 || f[3] != "0A" {
        return None;
    }
    let (addr, port) = f[1].split_once(':')?;
    let port = u16::from_str_radix(port, 16).ok().filter(|p| *p != 0)?;
    let inode: u64 = f[9].parse().ok().filter(|i| *i != 0)?;
    let address = match addr {
        "0100007F"
        | "00000000"
        | "00000000000000000000000000000000"
        | "0000000000000000FFFF00000100007F" => "127.0.0.1",
        "00000000000000000000000001000000" => "::1",
        _ => return None,
    };
    Some((port, address, inode))
}
```

  Then in `pocketd/crates/pocketd/src/main.rs` add `mod preview;` between `mod mods;` and
  `mod project;`:

```rust
mod mods;
mod preview;
mod project;
```

  Check: `(cd pocketd && cargo build -p pocketd)` succeeds. A `dead_code` warning that
  `listening` is never used is expected until step 4; do not add `#[allow]`.

- [ ] 4. **Dispatch the RPC.** In `pocketd/crates/pocketd/src/serve.rs`, in
  `async fn dispatch`, find:

```rust
        if method == "agent.set_model" {
            return self.set_model(params).await;
        }
        let hc = connected(&self.hc)?;
```

  and insert between the `}` and `let hc = ...`:

```rust
        if method == "preview.ports" {
            return Ok(json!({"ports": crate::preview::listening(&Proc::system())}));
        }
```

  (`Proc` and `json!` are already imported in serve.rs.)

  Check: the six tests pass.

```sh
(cd pocketd && cargo test -p pocketd --test preview)
```

- [ ] 5. **Format and lint.** Run `(cd pocketd && cargo fmt)` then
  `(cd pocketd && cargo clippy --all-targets -- -D warnings)`. If clippy complains about code
  this plan added, fix the code; never add `#[allow(...)]`. Also run the agents crate tests to
  prove nothing else moved: `(cd pocketd && cargo test -p agents proc)`.

## Final check

```sh
set -e
(cd pocketd && cargo test -p pocketd --test preview)
(cd pocketd && cargo test -p agents)
(cd pocketd && cargo fmt --check)
(cd pocketd && cargo clippy --all-targets -- -D warnings)
grep -q 'pub fn listening(proc: &Proc) -> Vec<Listener>' pocketd/crates/pocketd/src/preview.rs
grep -q '"preview.ports"' pocketd/crates/pocketd/src/serve.rs
grep -q '^mod preview;' pocketd/crates/pocketd/src/main.rs
grep -q 'pub fn socket_inodes' pocketd/crates/agents/src/proc.rs
grep -q 'pub fn own_uid' pocketd/crates/agents/src/proc.rs
! grep -n 'allow(' pocketd/crates/pocketd/src/preview.rs
echo "plan 01 ok"
```
