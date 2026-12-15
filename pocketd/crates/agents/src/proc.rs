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

    /// The process group in front of `pid`'s terminal: field 8 (`tpgid`) of
    /// `/proc/<pid>/stat`. For a tmux pane's shell this is the job it runs now, the agent.
    /// `None` without a terminal (`-1`), or when the file cannot be read.
    pub fn foreground(&self, pid: i32) -> Option<i32> {
        let stat = std::fs::read_to_string(self.root.join(pid.to_string()).join("stat")).ok()?;
        // The name (field 2) is in parentheses and may hold spaces: count after the last `)`.
        let rest = &stat[stat.rfind(')')? + 1..];
        let tpgid: i32 = rest.split_whitespace().nth(5)?.parse().ok()?;
        (tpgid > 0).then_some(tpgid)
    }

    /// The arguments `pid` was started with, from `/proc/<pid>/cmdline` (NUL-separated,
    /// with a NUL after the last). Empty when the file cannot be read.
    pub fn cmdline(&self, pid: i32) -> Vec<String> {
        let Ok(bytes) = std::fs::read(self.root.join(pid.to_string()).join("cmdline")) else {
            return Vec::new();
        };
        let mut out: Vec<String> = bytes
            .split(|b| *b == 0)
            .map(|a| String::from_utf8_lossy(a).into_owned())
            .collect();
        if out.last().is_some_and(String::is_empty) {
            out.pop();
        }
        out
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// `/proc/<pid>/stat` in `root` for a process named `name` whose `tpgid` is `tpgid`.
    /// The other fields are copied from a real zsh's line.
    fn stat(root: &Path, pid: i32, name: &str, tpgid: i32) {
        let dir = root.join(pid.to_string());
        std::fs::create_dir_all(&dir).unwrap();
        std::fs::write(
            dir.join("stat"),
            format!("{pid} ({name}) S 2194 {pid} {pid} 34816 {tpgid} 4194304 239 724 0 0 0 0 0 0 20 0 1 0 7754194 7954432 997\n"),
        )
        .unwrap();
    }

    #[test]
    fn the_foreground_is_the_terminals_process_group() {
        let dir = tempfile::tempdir().unwrap();
        stat(dir.path(), 100, "zsh", 4242);
        // A name with spaces and a `)` is still read after its last `)`.
        stat(dir.path(), 101, "my ) shell 7", 77);
        stat(dir.path(), 102, "sshd", -1);
        stat(dir.path(), 103, "init", 0);
        let proc = Proc::at(dir.path());
        assert_eq!(proc.foreground(100), Some(4242));
        assert_eq!(proc.foreground(101), Some(77));
        assert_eq!(proc.foreground(102), None);
        assert_eq!(proc.foreground(103), None);
        assert_eq!(proc.foreground(999), None);
    }

    #[test]
    fn a_cut_off_stat_has_no_foreground() {
        let dir = tempfile::tempdir().unwrap();
        std::fs::create_dir_all(dir.path().join("5")).unwrap();
        std::fs::write(dir.path().join("5/stat"), "5 (zsh) S 1 5 5").unwrap();
        assert_eq!(Proc::at(dir.path()).foreground(5), None);
    }

    #[test]
    fn the_command_line_is_split_on_nul() {
        let dir = tempfile::tempdir().unwrap();
        let cases: [(i32, &[u8], &[&str]); 5] = [
            (
                1,
                b"claude\0--resume\0x y\0",
                &["claude", "--resume", "x y"],
            ),
            // A process that rewrote its arguments may leave out the last NUL.
            (2, b"node\0/usr/bin/codex", &["node", "/usr/bin/codex"]),
            (3, b"", &[]),
            (4, b"a\0\0b\0", &["a", "", "b"]),
            (5, b"caf\xe9\0", &["caf\u{fffd}"]),
        ];
        for (pid, bytes, _) in &cases {
            let p = dir.path().join(pid.to_string());
            std::fs::create_dir_all(&p).unwrap();
            std::fs::write(p.join("cmdline"), bytes).unwrap();
        }
        let proc = Proc::at(dir.path());
        for (pid, _, want) in cases {
            assert_eq!(proc.cmdline(pid), want, "pid {pid}");
        }
        assert!(proc.cmdline(999).is_empty());
    }
}
