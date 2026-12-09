use crate::HcError;
use std::path::PathBuf;

pub struct Env {
    pub xdg_runtime_dir: Option<PathBuf>,
    pub uid: u32,
}

impl Env {
    pub fn from_process() -> Env {
        Env {
            xdg_runtime_dir: std::env::var_os("XDG_RUNTIME_DIR")
                .filter(|v| !v.is_empty())
                .map(PathBuf::from),
            uid: rustix::process::getuid().as_raw(),
        }
    }
}

/// `$XDG_RUNTIME_DIR/herdr-core/<session>.sock`, falling back to
/// `/run/user/<uid>/herdr-core/` for a non-interactive SSH session.
pub fn socket_path(session: &str, env: &Env) -> Result<PathBuf, HcError> {
    let safe = !session.is_empty()
        && session.len() <= 64
        && session
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b == b'_' || b == b'-');
    if !safe {
        return Err(HcError::InvalidSession(session.to_string()));
    }
    let base = match &env.xdg_runtime_dir {
        Some(dir) => dir.clone(),
        None => PathBuf::from(format!("/run/user/{}", env.uid)),
    };
    Ok(base.join("herdr-core").join(format!("{session}.sock")))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn env(xdg: Option<&str>, uid: u32) -> Env {
        Env {
            xdg_runtime_dir: xdg.map(PathBuf::from),
            uid,
        }
    }

    #[test]
    fn uses_xdg_runtime_dir() {
        let p = socket_path("default", &env(Some("/run/x"), 1000)).unwrap();
        assert_eq!(p, PathBuf::from("/run/x/herdr-core/default.sock"));
    }

    #[test]
    fn falls_back_to_run_user_uid() {
        let p = socket_path("default", &env(None, 1000)).unwrap();
        assert_eq!(p, PathBuf::from("/run/user/1000/herdr-core/default.sock"));
    }

    #[test]
    fn rejects_unsafe_session() {
        for bad in ["../x", "a b", "", "a/b", &"x".repeat(65)] {
            assert!(
                matches!(
                    socket_path(bad, &env(None, 1)),
                    Err(HcError::InvalidSession(_))
                ),
                "{bad:?} must be rejected"
            );
        }
    }
}
