//! When a process started, from `/proc` (Linux). Elsewhere every answer is `None`.

use std::path::{Path, PathBuf};

/// Clock ticks per second of `/proc/<pid>/stat`'s start time; 100 on every Linux pocketd runs on.
const TICKS_PER_SEC: u64 = 100;

pub struct Proc {
    root: PathBuf,
}

impl Proc {
    /// The machine's `/proc`; `POCKET_PROC_ROOT` stands in for it in tests.
    pub fn system() -> Proc {
        let root = std::env::var_os("POCKET_PROC_ROOT")
            .map_or_else(|| PathBuf::from("/proc"), PathBuf::from);
        Proc { root }
    }

    pub fn at(root: &Path) -> Proc {
        Proc {
            root: root.to_path_buf(),
        }
    }

    /// Field 22 of `/proc/<pid>/stat`: clock ticks after boot. Claude Code records it as
    /// `procStart`, so a reused pid is told from the process that wrote the file.
    pub fn start_ticks(&self, pid: i32) -> Option<u64> {
        let stat = std::fs::read_to_string(self.root.join(pid.to_string()).join("stat")).ok()?;
        // The name (field 2) is in parentheses and may hold spaces: count after the last `)`.
        let rest = &stat[stat.rfind(')')? + 1..];
        rest.split_whitespace().nth(19)?.parse().ok()
    }

    /// When `pid` started, epoch ms.
    pub fn started_ms(&self, pid: i32) -> Option<u64> {
        let stat = std::fs::read_to_string(self.root.join("stat")).ok()?;
        let btime: u64 = stat
            .lines()
            .find_map(|l| l.strip_prefix("btime "))?
            .trim()
            .parse()
            .ok()?;
        Some(btime * 1000 + self.start_ticks(pid)? * 1000 / TICKS_PER_SEC)
    }
}
