//! Which terminals pocketd serves: herdr-core's, tmux's, both, or the supervisor's own.

use crate::tmux::{Tmux, TmuxError};
use serde_json::{json, Value};
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};

/// `pocketd serve --backend hc|tmux|both|ovchar`. Ovchar is never mixed with the
/// others: its sessions are the supervisor's own (`pocketd supervisor`).
#[derive(Clone, Copy, Debug, PartialEq, Eq, clap::ValueEnum)]
pub enum Backend {
    Hc,
    Tmux,
    Both,
    Ovchar,
}

impl Backend {
    /// herdr-core's terminals are served.
    pub fn hc(self) -> bool {
        matches!(self, Backend::Hc | Backend::Both)
    }

    /// tmux's panes are served.
    pub fn tmux(self) -> bool {
        matches!(self, Backend::Tmux | Backend::Both)
    }

    /// The supervisor's sessions are served.
    pub fn ovchar(self) -> bool {
        self == Backend::Ovchar
    }

    /// The flag's own word, as `hello` reports it.
    pub fn as_str(self) -> &'static str {
        match self {
            Backend::Hc => "hc",
            Backend::Tmux => "tmux",
            Backend::Both => "both",
            Backend::Ovchar => "ovchar",
        }
    }
}

/// herdr-core's socket for `session`: `POCKET_HC_SOCKET` (tests), else the usual path.
pub fn hc_socket(session: &str) -> Result<PathBuf, hc::HcError> {
    match std::env::var_os("POCKET_HC_SOCKET") {
        Some(p) => Ok(PathBuf::from(p)),
        None => hc::socket_path(session, &hc::Env::from_process()),
    }
}

/// An executable file at `path`.
fn executable(path: &Path) -> bool {
    std::fs::metadata(path).is_ok_and(|m| m.is_file() && m.permissions().mode() & 0o111 != 0)
}

/// `hc` on `PATH`, or where its installer puts it (the app's own check, the same places).
fn hc_installed() -> bool {
    let on_path = std::env::var_os("PATH").is_some_and(|path| {
        std::env::split_paths(&path)
            .filter(|dir| dir.is_absolute())
            .any(|dir| executable(&dir.join("hc")))
    });
    let home = std::env::var_os("HOME").map(PathBuf::from);
    on_path
        || home.is_some_and(|h| {
            executable(&h.join(".local/bin/hc")) || executable(&h.join(".cargo/bin/hc"))
        })
}

/// `pocketd backends`: what this machine has, as one JSON value. Changes nothing: herdr-core
/// is only connected to (and hung up on), tmux is asked `-V` and `list-sessions`, which
/// never start a server.
pub async fn detect(session: &str) -> Value {
    let hc_running = hc_socket(session)
        .is_ok_and(|socket| std::os::unix::net::UnixStream::connect(socket).is_ok());
    let tmux = Tmux::from_env();
    let (installed, version, server) = match tmux.run(&["-V"]).await {
        Err(TmuxError::Missing) => (false, None, false),
        // There, but not answering: no version, and no second question.
        Err(_) => (true, None, false),
        Ok(out) => {
            let version = out.trim().strip_prefix("tmux ").map(str::to_string);
            let server = tmux.run(&["list-sessions"]).await.is_ok();
            (true, version, server)
        }
    };
    // Asked for `hello` only: a supervisor that is not running is not started.
    let ovchar = match crate::supervisor::runtime_dir() {
        Ok(dir) => match crate::supervisor::client::Client::connect(&dir).await {
            Ok(c) => json!({"running": true, "generation": c.generation}),
            Err(_) => json!({"running": false}),
        },
        Err(_) => json!({"running": false}),
    };
    // Whether a logout ends Ovchar's sessions here: read, never changed.
    let user = std::env::var("USER").unwrap_or_default();
    let (logout, why) = crate::ovchar::logout(Path::new("/"), &user);
    let mut ovchar = ovchar;
    ovchar["logout"] = json!(logout);
    if let Some(why) = why {
        ovchar["logout_reason"] = json!(why);
    }
    json!({
        "hc": {"installed": hc_installed(), "running": hc_running},
        "tmux": {"installed": installed, "server": server, "version": version},
        "ovchar": ovchar,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use clap::ValueEnum;

    #[test]
    fn each_backend_says_what_it_serves() {
        let cases = [
            (Backend::Hc, true, false, false, "hc"),
            (Backend::Tmux, false, true, false, "tmux"),
            (Backend::Both, true, true, false, "both"),
            (Backend::Ovchar, false, false, true, "ovchar"),
        ];
        for (b, hc, tmux, ovchar, word) in cases {
            assert_eq!(
                (b.hc(), b.tmux(), b.ovchar(), b.as_str()),
                (hc, tmux, ovchar, word),
                "{b:?}"
            );
            // The flag's word is the same word.
            assert_eq!(Backend::from_str(word, false), Ok(b));
        }
        assert!(Backend::from_str("herdr", false).is_err());
    }
}
