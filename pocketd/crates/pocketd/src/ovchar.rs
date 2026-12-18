//! Ovchar (Bulgarian: shepherd), the backend of sessions PocketDevDesk keeps itself: the
//! supervisor's sessions (`pocketd supervisor`) as terminal records, so everything
//! built on herdr-core's records (agent detection, logs, chats) works on them. Address
//! `ov-<id>`, the id carrying the supervisor's generation (`g<gen>-<n>`). What runs, where
//! and since when come from `/proc`, as for a tmux pane.

use agents::proc::Proc;
use agents::Agent;
use hc::types::{Foreground, Status, Terminal};
use serde_json::Value;
use std::collections::HashMap;

/// The address prefix of an Ovchar session.
pub const PREFIX: &str = "ov-";

/// The launch label of the phone's shell.
pub const SHELL_LABEL: &str = "shell";

/// Said of a session an earlier supervisor ran: its state is gone, and it is never
/// adopted (by pid or otherwise), so it is not known to have finished well.
pub const LOST: &str = "PocketDevDesk restarted on this machine: this session's state was lost";

/// What an Ovchar agent can do now. Its screen is not rendered yet (no terminal
/// emulation), so nothing that reads it: no screen, keys, answers, interrupt or model, and
/// a line goes only to a shell, whose input needs no screen to check.
const AGENT_GRANTS: &[&str] = &["history", "end"];
const SHELL_GRANTS: &[&str] = &["send", "end"];

/// Why the rest is not granted, for the phone to show.
const NOT_YET: &str = "Ovchar sessions don't show their screen yet, so this isn't available";

/// Methods `serve --backend ovchar` refuses, as `hello` reports them.
pub const UNSUPPORTED: &[&str] = &[
    "screen.read",
    "screen.subscribe",
    "agent.keys",
    "agent.interrupt",
    "agent.models",
    "agent.set_model",
    "ask.answer",
];

/// The supervisor's id in a `ov-` address.
pub fn session_id(address: &str) -> Option<&str> {
    address.strip_prefix(PREFIX).filter(|id| !id.is_empty())
}

/// The generation in a supervisor id (`g<gen>-<n>`).
pub fn generation_of(id: &str) -> Option<u64> {
    id.strip_prefix('g')?.split_once('-')?.0.parse().ok()
}

/// The records of a `list` reply: running and exited sessions, then lost ones.
pub fn terminals(list: &Value, proc: &Proc) -> Vec<Terminal> {
    let mut out = Vec::new();
    for s in list["sessions"].as_array().into_iter().flatten() {
        let (Some(id), Some(pid)) = (s["id"].as_str(), s["pid"].as_i64()) else {
            continue;
        };
        let pid = pid as i32;
        let running = s["state"] == "running";
        let cwd = |pid: i32| proc.cwd(pid).map(|p| p.to_string_lossy().into_owned());
        let foreground = running
            .then(|| proc.foreground(pid))
            .flatten()
            .map(|fg| Foreground {
                pid: fg,
                name: proc.comm(fg).unwrap_or_default(),
                argv: proc.cmdline(fg),
                cwd: cwd(fg).unwrap_or_default(),
            });
        let session_cwd = s["cwd"].as_str().unwrap_or_default().to_string();
        out.push(Terminal {
            address: format!("{PREFIX}{id}"),
            argv: strings(&s["argv"]),
            cwd: running.then(|| cwd(pid)).flatten().unwrap_or(session_cwd),
            created_ms: proc.started_ms(pid).unwrap_or(0),
            name: None,
            title: None,
            labels: labels(s["label"].as_str().unwrap_or_default()),
            state: if running { "live" } else { "finished" }.to_string(),
            status: None,
            status_ms: None,
            foreground,
            exit_code: s["exit"]["code"].as_i64().map(|c| c as i32),
            finished_ms: None,
        });
    }
    for l in list["lost"].as_array().into_iter().flatten() {
        let Some(id) = l["id"].as_str() else { continue };
        out.push(Terminal {
            address: format!("{PREFIX}{id}"),
            argv: Vec::new(),
            cwd: String::new(),
            created_ms: 0,
            name: None,
            title: None,
            labels: labels(l["label"].as_str().unwrap_or_default()),
            state: "finished".to_string(),
            status: Some(Status {
                state: "error".into(),
                kind: None,
                msg: Some(LOST.into()),
                title: None,
                progress: None,
                app: None,
            }),
            status_ms: None,
            foreground: None,
            // Never an exit code: a lost session is not known to have finished well.
            exit_code: None,
            finished_ms: None,
        });
    }
    out
}

/// The labels herdr-core gives a launch from the phone, and where it lives.
fn labels(label: &str) -> HashMap<String, String> {
    let mut labels = HashMap::from([
        ("pocket-backend".to_string(), "ovchar".to_string()),
        ("pocket-label".to_string(), label.to_string()),
        (agents::STARTED_LABEL.to_string(), "1".to_string()),
    ]);
    if label == SHELL_LABEL {
        labels.insert("pocket-kind".into(), "shell".into());
    }
    labels
}

fn strings(v: &Value) -> Vec<String> {
    v.as_array()
        .into_iter()
        .flatten()
        .filter_map(|a| a.as_str().map(str::to_string))
        .collect()
}

/// Marks an Ovchar agent: its backend, what it can do, and why not the rest. `launch`
/// belongs to the machine, not to an agent.
pub fn mark(agent: &mut Agent) {
    let grants = if agent.kind == agents::AgentKind::Shell {
        SHELL_GRANTS
    } else {
        AGENT_GRANTS
    };
    agent.backend = Some("ovchar".into());
    agent.capabilities = Some(grants.iter().map(|g| g.to_string()).collect());
    agent.unavailable_reasons = agents::CAPABILITIES
        .iter()
        .filter(|c| **c != "launch" && !grants.contains(c))
        .map(|c| (c.to_string(), NOT_YET.to_string()))
        .collect();
}

/// Whether a logout ends Ovchar's sessions on this host, read from `root` (`/`), changing
/// nothing: `("keeps", None)`, `("ends", why)` or `("unknown", why)`.
///
/// logind with `KillUserProcesses=yes` kills everything in the login session at its end,
/// and the supervisor `supervisor.start` detaches is still in that session (lingering does
/// not save it). Not set, the commented default in the shipped `logind.conf` is this
/// build's. Without systemd nothing kills it: it has no terminal and ignores SIGHUP.
// shortcut: `KillOnlyUsers` and `KillExcludeUsers` are not read; a host using them is
// reported by `KillUserProcesses` alone.
pub fn logout(root: &std::path::Path, user: &str) -> (&'static str, Option<String>) {
    if !root.join("run/systemd/system").is_dir() {
        return ("keeps", None);
    }
    let mut files = vec![root.join("etc/systemd/logind.conf")];
    for dir in [
        "usr/lib/systemd/logind.conf.d",
        "etc/systemd/logind.conf.d",
        "run/systemd/logind.conf.d",
    ] {
        let mut drop_ins: Vec<_> = std::fs::read_dir(root.join(dir))
            .into_iter()
            .flatten()
            .flatten()
            .map(|e| e.path())
            .filter(|p| p.extension().is_some_and(|x| x == "conf"))
            .collect();
        drop_ins.sort();
        files.extend(drop_ins);
    }
    let mut set = None;
    let mut shipped = None;
    for f in &files {
        let Ok(text) = std::fs::read_to_string(f) else {
            continue;
        };
        for line in text.lines() {
            let line = line.trim();
            let (commented, line) = match line.strip_prefix('#') {
                Some(rest) => (true, rest.trim()),
                None => (false, line),
            };
            let Some(v) = line.strip_prefix("KillUserProcesses=") else {
                continue;
            };
            let yes = matches!(v.trim(), "yes" | "true" | "on" | "1");
            if commented {
                shipped.get_or_insert(yes);
            } else {
                set = Some(yes);
            }
        }
    }
    match set.or(shipped) {
        Some(false) => ("keeps", None),
        Some(true) => (
            "ends",
            Some(format!(
                "logind ends {user}'s processes at logout (KillUserProcesses=yes): Ovchar's \
                 sessions end with the last SSH connection"
            )),
        ),
        None => (
            "unknown",
            Some("logind's KillUserProcesses is not set anywhere it can be read".into()),
        ),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn ids_and_generations_come_from_the_address() {
        assert_eq!(session_id("ov-g2-7"), Some("g2-7"));
        assert_eq!(session_id("ov-"), None);
        assert_eq!(session_id("tmux-%1"), None);
        assert_eq!(generation_of("g2-7"), Some(2));
        assert_eq!(generation_of("g-7"), None);
        assert_eq!(generation_of("2-7"), None);
    }

    #[test]
    fn a_lost_session_is_finished_with_its_reason_and_no_exit_code() {
        let list = json!({"generation": 2, "sessions": [], "lost": [
            {"id": "g1-1", "generation": 1, "label": "shell", "state": "lost"},
            {"id": "g1-2", "generation": 1, "label": "claude", "state": "lost"}
        ]});
        let ts = terminals(&list, &Proc::at(std::path::Path::new("/nonexistent")));
        assert_eq!(ts.len(), 2);
        let shell = &ts[0];
        assert_eq!(shell.address, "ov-g1-1");
        assert_eq!(shell.state, "finished");
        assert_eq!(shell.exit_code, None);
        assert_eq!(
            shell.status.as_ref().and_then(|s| s.msg.as_deref()),
            Some(LOST)
        );
        assert_eq!(
            shell.labels.get("pocket-kind").map(String::as_str),
            Some("shell")
        );
        assert!(!ts[1].labels.contains_key("pocket-kind"));
    }

    #[test]
    fn an_exited_session_keeps_its_exit_code_and_folder() {
        let list = json!({"generation": 1, "lost": [], "sessions": [
            {"id": "g1-3", "generation": 1, "label": "shell", "argv": ["/bin/sh"],
             "cwd": "/tmp", "pid": 999999, "state": "exited",
             "exit": {"code": 2, "signal": null}}
        ]});
        let ts = terminals(&list, &Proc::at(std::path::Path::new("/nonexistent")));
        assert_eq!(ts[0].address, "ov-g1-3");
        assert_eq!(ts[0].state, "finished");
        assert_eq!(ts[0].exit_code, Some(2));
        assert_eq!(ts[0].cwd, "/tmp");
        assert_eq!(ts[0].argv, ["/bin/sh"]);
        assert!(ts[0].foreground.is_none());
    }

    fn host(files: &[(&str, &str)], systemd: bool) -> tempfile::TempDir {
        let root = tempfile::tempdir().unwrap();
        if systemd {
            std::fs::create_dir_all(root.path().join("run/systemd/system")).unwrap();
        }
        for (path, text) in files {
            let p = root.path().join(path);
            std::fs::create_dir_all(p.parent().unwrap()).unwrap();
            std::fs::write(p, text).unwrap();
        }
        root
    }

    #[test]
    fn a_logout_keeps_sessions_unless_logind_kills_them() {
        let conf = "etc/systemd/logind.conf";
        // (files on the host, systemd running, what a logout does)
        type Case<'a> = (&'a [(&'a str, &'a str)], bool, &'a str);
        let cases: &[Case] = &[
            (&[], false, "keeps"),
            (&[(conf, "[Login]\n#KillUserProcesses=no\n")], true, "keeps"),
            (&[(conf, "[Login]\n#KillUserProcesses=yes\n")], true, "ends"),
            (&[(conf, "[Login]\nKillUserProcesses=yes\n")], true, "ends"),
            (
                &[
                    (conf, "[Login]\nKillUserProcesses=yes\n"),
                    (
                        "etc/systemd/logind.conf.d/10-keep.conf",
                        "[Login]\nKillUserProcesses=no\n",
                    ),
                ],
                true,
                "keeps",
            ),
            (&[(conf, "[Login]\n")], true, "unknown"),
        ];
        for (files, systemd, want) in cases {
            let root = host(files, *systemd);
            let (got, why) = logout(root.path(), "me");
            assert_eq!(got, *want, "{files:?}");
            assert_eq!(why.is_some(), *want != "keeps", "{files:?}");
        }
    }
}
