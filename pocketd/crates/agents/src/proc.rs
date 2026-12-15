//! What `/proc` says about processes and sockets (Linux). Elsewhere every answer is empty.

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

    /// Whether this `/proc` can be read at all: it holds the boot time. Without one (another
    /// system, or a test without a fake `/proc`) no start time is ever known.
    pub fn available(&self) -> bool {
        self.root.join("stat").is_file()
    }

    /// Field 22 of `/proc/<pid>/stat`: clock ticks after boot. Claude Code records it as
    /// `procStart`, so a reused pid is told from the process that wrote the file.
    pub fn start_ticks(&self, pid: i32) -> Option<u64> {
        let stat = std::fs::read_to_string(self.root.join(pid.to_string()).join("stat")).ok()?;
        // The name (field 2) is in parentheses and may hold spaces: count after the last `)`.
        let rest = &stat[stat.rfind(')')? + 1..];
        rest.split_whitespace().nth(19)?.parse().ok()
    }

    /// The direct children of `pid`, from every thread's `task/<tid>/children`.
    pub fn children(&self, pid: i32) -> Vec<i32> {
        let mut out = Vec::new();
        let tasks = self.root.join(pid.to_string()).join("task");
        for task in std::fs::read_dir(tasks).into_iter().flatten().flatten() {
            let Ok(text) = std::fs::read_to_string(task.path().join("children")) else {
                continue;
            };
            out.extend(
                text.split_whitespace()
                    .filter_map(|p| p.parse::<i32>().ok()),
            );
        }
        out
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
}
