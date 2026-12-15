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
