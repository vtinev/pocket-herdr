//! Which terminals pocketd serves: herdr-core's, tmux's, or both.
// Used from plan 06 on (serve --backend), which removes this line.
#![allow(dead_code)]

use crate::tmux::{Tmux, TmuxError};
use serde_json::{json, Value};
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};

/// `pocketd serve --backend hc|tmux|both`.
#[derive(Clone, Copy, Debug, PartialEq, Eq, clap::ValueEnum)]
pub enum Backend {
    Hc,
    Tmux,
    Both,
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

    /// The flag's own word, as `hello` reports it.
    pub fn as_str(self) -> &'static str {
        match self {
            Backend::Hc => "hc",
            Backend::Tmux => "tmux",
            Backend::Both => "both",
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
    json!({
        "hc": {"installed": hc_installed(), "running": hc_running},
        "tmux": {"installed": installed, "server": server, "version": version},
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use clap::ValueEnum;

    #[test]
    fn each_backend_says_what_it_serves() {
        let cases = [
            (Backend::Hc, true, false, "hc"),
            (Backend::Tmux, false, true, "tmux"),
            (Backend::Both, true, true, "both"),
        ];
        for (b, hc, tmux, word) in cases {
            assert_eq!((b.hc(), b.tmux(), b.as_str()), (hc, tmux, word), "{b:?}");
            // The flag's word is the same word.
            assert_eq!(Backend::from_str(word, false), Ok(b));
        }
        assert!(Backend::from_str("herdr", false).is_err());
    }
}
